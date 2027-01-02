//! sway's IPC ($SWAYSOCK): its windows in `placement`'s terms, and events.
//! `Sway` is the socket, the painter's alone.

use std::io::{self, Read, Write};
use std::os::fd::{AsRawFd, RawFd};
use std::os::unix::net::UnixStream;
use std::time::Duration;

use serde_json::Value;

use crate::placement::{Rect, Window};

const MAGIC: &[u8; 6] = b"i3-ipc";
const HEADER: usize = 14;
pub const GET_TREE: u32 = 4;
pub const SUBSCRIBE: u32 = 2;
/// A tree is a few hundred kilobytes on a busy desktop; past this is not sway.
const LONGEST: usize = 64 << 20;

/// One message to sway.
pub fn encode(kind: u32, payload: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(HEADER + payload.len());
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(&(payload.len() as u32).to_ne_bytes());
    out.extend_from_slice(&kind.to_ne_bytes());
    out.extend_from_slice(payload);
    out
}

/// A message's length and type, from its header.
pub fn header(bytes: &[u8; HEADER]) -> Option<(usize, u32)> {
    if &bytes[..6] != MAGIC {
        return None;
    }
    let len = u32::from_ne_bytes(bytes[6..10].try_into().ok()?) as usize;
    let kind = u32::from_ne_bytes(bytes[10..14].try_into().ok()?);
    (len <= LONGEST).then_some((len, kind))
}

fn rect(node: &Value, key: &str) -> Rect {
    let field = |name: &str| {
        node[key][name]
            .as_i64()
            .and_then(|v| i32::try_from(v).ok())
            .unwrap_or(0)
    };
    Rect {
        x: field("x"),
        y: field("y"),
        w: field("width"),
        h: field("height"),
    }
}

/// Every window in a `get_tree` reply, tiled and floating, Wayland and
/// Xwayland alike, each with the output it is on.
pub fn windows(tree: &Value) -> Vec<Window> {
    let mut found = Vec::new();
    walk(tree, None, &mut found);
    found
}

fn walk(node: &Value, output: Option<(&str, Rect)>, found: &mut Vec<Window>) {
    let output = match (node["type"].as_str(), node["name"].as_str()) {
        // The scratchpad's output: nothing there is on a screen.
        (Some("output"), Some("__i3")) => return,
        (Some("output"), Some(name)) => Some((name, rect(node, "rect"))),
        _ => output,
    };
    let pid = node["pid"]
        .as_i64()
        .and_then(|p| i32::try_from(p).ok())
        .unwrap_or(0);
    if pid > 0
        && let Some((name, output_rect)) = output
    {
        let outer = rect(node, "rect");
        let inner = rect(node, "window_rect");
        let drawn = if inner.w > 0 && inner.h > 0 {
            Rect {
                x: outer.x + inner.x,
                y: outer.y + inner.y,
                ..inner
            }
        } else {
            outer
        };
        found.push(Window {
            pid,
            rect: drawn,
            output: name.to_owned(),
            output_rect,
            focused: node["focused"].as_bool().unwrap_or(false),
            fullscreen: node["fullscreen_mode"].as_i64().unwrap_or(0) != 0,
            visible: node["visible"].as_bool().unwrap_or(false),
        });
    }
    for key in ["nodes", "floating_nodes"] {
        if let Some(children) = node[key].as_array() {
            for child in children {
                walk(child, output, found);
            }
        }
    }
}

/// Two connections to sway: one asked for the tree, one subscribed to what
/// changes it -- sway sends events only to a connection that asks for them.
#[derive(Debug)]
pub struct Sway {
    commands: UnixStream,
    events: UnixStream,
}

fn read_message(stream: &mut UnixStream) -> io::Result<(u32, Vec<u8>)> {
    let mut head = [0u8; HEADER];
    stream.read_exact(&mut head)?;
    let (len, kind) = header(&head).ok_or_else(|| io::Error::other("not sway's IPC"))?;
    let mut body = vec![0u8; len];
    stream.read_exact(&mut body)?;
    Ok((kind, body))
}

impl Sway {
    pub fn connect(path: &str) -> io::Result<Self> {
        let open = || -> io::Result<UnixStream> {
            let stream = UnixStream::connect(path)?;
            // A sway that stopped answering costs the bar a second, not the painter.
            stream.set_read_timeout(Some(Duration::from_secs(1)))?;
            stream.set_write_timeout(Some(Duration::from_secs(1)))?;
            Ok(stream)
        };
        let commands = open()?;
        let mut events = open()?;
        events.write_all(&encode(SUBSCRIBE, br#"["window","workspace","output"]"#))?;
        let (_, reply) = read_message(&mut events)?;
        if !String::from_utf8_lossy(&reply).contains("true") {
            return Err(io::Error::other("sway refused the subscription"));
        }
        events.set_nonblocking(true)?;
        Ok(Self { commands, events })
    }

    pub fn tree(&mut self) -> io::Result<Value> {
        self.commands.write_all(&encode(GET_TREE, b""))?;
        let (_, body) = read_message(&mut self.commands)?;
        serde_json::from_slice(&body).map_err(io::Error::other)
    }

    /// The descriptor that is readable when something changed.
    pub fn events_fd(&self) -> RawFd {
        self.events.as_raw_fd()
    }

    /// Whatever events have come, read and dropped: any of them is a reason
    /// to read the tree again. False once sway has gone.
    pub fn drain(&mut self) -> bool {
        let mut buf = [0u8; 16 << 10];
        loop {
            match self.events.read(&mut buf) {
                Ok(0) => return false,
                Ok(_) => {}
                Err(e) if e.kind() == io::ErrorKind::WouldBlock => return true,
                Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
                Err(_) => return false,
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_message_is_framed_as_i3s_and_its_header_read_back() {
        let bytes = encode(GET_TREE, b"[]");
        assert_eq!(&bytes[..6], b"i3-ipc");
        let head: [u8; HEADER] = bytes[..HEADER].try_into().expect("a header");
        assert_eq!(header(&head), Some((2, GET_TREE)));
        let mut foreign = head;
        foreign[0] = b'x';
        assert_eq!(header(&foreign), None);
    }

    // Cut down from a real `swaymsg -t get_tree`: a tiled Wayland window, a
    // floating Xwayland one, a split container, the scratchpad, two outputs.
    const TREE: &str = r#"{
      "type": "root", "name": "root", "rect": {"x":0,"y":0,"width":4480,"height":1440},
      "nodes": [
        {"type": "output", "name": "__i3", "rect": {"x":0,"y":0,"width":1920,"height":1080},
         "nodes": [{"type": "workspace", "name": "__i3_scratch",
           "floating_nodes": [{"type":"floating_con","pid":9,"visible":false,
             "rect":{"x":0,"y":0,"width":500,"height":500},"window_rect":{"x":0,"y":0,"width":500,"height":500}}]}]},
        {"type": "output", "name": "DP-1", "rect": {"x":0,"y":0,"width":1920,"height":1080},
         "nodes": [{"type": "workspace", "name": "1", "rect": {"x":0,"y":0,"width":1920,"height":1080},
           "nodes": [{"type": "con", "layout": "splith", "rect": {"x":0,"y":0,"width":1920,"height":1080},
             "nodes": [{"type":"con","pid":4242,"app_id":"foot","focused":true,"visible":true,"fullscreen_mode":0,
               "rect":{"x":0,"y":0,"width":960,"height":1080},"window_rect":{"x":2,"y":2,"width":956,"height":1076}}]}],
           "floating_nodes": [{"type":"floating_con","pid":4300,"shell":"xwayland","visible":true,"fullscreen_mode":1,
             "rect":{"x":100,"y":50,"width":800,"height":600},"window_rect":{"x":0,"y":0,"width":800,"height":600}}]}]},
        {"type": "output", "name": "HDMI-A-1", "rect": {"x":1920,"y":0,"width":2560,"height":1440},
         "nodes": [{"type": "workspace", "name": "2",
           "nodes": [{"type":"con","pid":4500,"visible":false,
             "rect":{"x":1920,"y":0,"width":2560,"height":1440},"window_rect":{"x":0,"y":0,"width":0,"height":0}}]}]}
      ]
    }"#;

    #[test]
    fn every_window_is_read_with_its_output_and_the_scratchpad_is_not() {
        let tree: Value = serde_json::from_str(TREE).expect("json");
        let found = windows(&tree);
        let pids: Vec<i32> = found.iter().map(|w| w.pid).collect();
        assert_eq!(pids, vec![4242, 4300, 4500]);
        let tiled = &found[0];
        assert_eq!(
            tiled.rect,
            Rect {
                x: 2,
                y: 2,
                w: 956,
                h: 1076
            }
        );
        assert_eq!(tiled.output, "DP-1");
        assert!(tiled.focused && tiled.visible && !tiled.fullscreen);
        let floating = &found[1];
        assert!(floating.fullscreen && !floating.focused);
        assert_eq!(
            floating.rect,
            Rect {
                x: 100,
                y: 50,
                w: 800,
                h: 600
            }
        );
        let away = &found[2];
        assert_eq!(away.output, "HDMI-A-1");
        assert_eq!(
            away.output_rect,
            Rect {
                x: 1920,
                y: 0,
                w: 2560,
                h: 1440
            }
        );
        // No content size said: the container's.
        assert_eq!(
            away.rect,
            Rect {
                x: 1920,
                y: 0,
                w: 2560,
                h: 1440
            }
        );
        assert!(!away.visible);
    }
}
