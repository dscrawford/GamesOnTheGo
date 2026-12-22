//! Hotkeys typed into an X client through XTEST, and its window title read
//! back: melonDS's live rows. XTEST reaches whatever window has the focus on
//! any Xwayland (cage's, sway's, gamescope's), so the press waits for the
//! program's own window to have it.

use std::time::{Duration, Instant};

use x11rb::connection::Connection as _;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt as _, Window};
use x11rb::protocol::xtest::ConnectionExt as _;
use x11rb::rust_connection::RustConnection;

/// How long a key is held, and left up after: a hotkey is a press the
/// emulator saw go down between two of its frames (`EmuInstance::inputProcess`).
const HOLD: Duration = Duration::from_millis(100);

/// The keys a table may name, as X keysyms.
pub fn keysym(name: &str) -> Option<u32> {
    Some(match name {
        "Home" => 0xff50,
        "Prior" => 0xff55,
        "Next" => 0xff56,
        "End" => 0xff57,
        "Insert" => 0xff63,
        "Shift_L" => 0xffe1,
        // Ryujinx's res_scale_up and screenshot as switch.nix binds them.
        "F6" => 0xffc3,
        "F8" => 0xffc5,
        "F9" => 0xffc6,
        "F10" => 0xffc7,
        "F11" => 0xffc8,
        "F12" => 0xffc9,
        _ => return None,
    })
}

/// 1 when a title's `[fps/target]` (melonDS's, `EmuThread.cpp`) says the
/// game runs past five quarters of its target, 0 when it does not.
pub fn speed(title: &str) -> Option<u32> {
    let inside = title.strip_prefix('[')?.split(']').next()?;
    let (fps, target) = inside.split_once('/')?;
    let (fps, target) = (fps.parse::<u32>().ok()?, target.parse::<u32>().ok()?);
    (target > 0).then(|| u32::from(fps * 4 > target * 5))
}

#[derive(Debug)]
pub struct Keys {
    conn: RustConnection,
    root: Window,
}

impl Keys {
    pub fn open(display: Option<&str>) -> Result<Self, String> {
        let (conn, screen) = x11rb::connect(display).map_err(|e| format!("X: {e}"))?;
        conn.xtest_get_version(2, 2)
            .map_err(|e| format!("XTEST: {e}"))?
            .reply()
            .map_err(|e| format!("XTEST: {e}"))?;
        let root = conn.setup().roots[screen].root;
        Ok(Self { conn, root })
    }

    fn class_is(&self, window: Window, class: &str) -> bool {
        let Some(reply) = self
            .conn
            .get_property(false, window, AtomEnum::WM_CLASS, AtomEnum::STRING, 0, 64)
            .ok()
            .and_then(|c| c.reply().ok())
        else {
            return false;
        };
        reply
            .value
            .split(|b| *b == 0)
            .any(|part| part.eq_ignore_ascii_case(class.as_bytes()))
    }

    /// Until `class`'s window, or one of its children, has the focus.
    pub fn focused(&self, class: &str, deadline: Instant) -> Result<(), String> {
        loop {
            let mut at = self
                .conn
                .get_input_focus()
                .map_err(|e| e.to_string())?
                .reply()
                .map_err(|e| e.to_string())?
                .focus;
            while at > 1 && at != self.root {
                if self.class_is(at, class) {
                    return Ok(());
                }
                at = match self.conn.query_tree(at).ok().and_then(|t| t.reply().ok()) {
                    Some(tree) => tree.parent,
                    None => break,
                };
            }
            if Instant::now() >= deadline {
                return Err(format!("{class} does not have the focus"));
            }
            std::thread::sleep(Duration::from_millis(200));
        }
    }

    fn keycode(&self, sym: u32) -> Result<u8, String> {
        let setup = self.conn.setup();
        let (low, high) = (setup.min_keycode, setup.max_keycode);
        let map = self
            .conn
            .get_keyboard_mapping(low, high - low + 1)
            .map_err(|e| e.to_string())?
            .reply()
            .map_err(|e| e.to_string())?;
        let per = usize::from(map.keysyms_per_keycode.max(1));
        let at = map
            .keysyms
            .chunks(per)
            .position(|syms| syms.contains(&sym))
            .ok_or_else(|| format!("no key for keysym {sym:#x}"))?;
        u8::try_from(at)
            .ok()
            .and_then(|at| low.checked_add(at))
            .ok_or_else(|| format!("no key for keysym {sym:#x}"))
    }

    fn key(&self, code: u8, down: bool) -> Result<(), String> {
        let kind = if down {
            x11rb::protocol::xproto::KEY_PRESS_EVENT
        } else {
            x11rb::protocol::xproto::KEY_RELEASE_EVENT
        };
        self.conn
            .xtest_fake_input(kind, code, 0, self.root, 0, 0, 0)
            .map_err(|e| e.to_string())?;
        // A round trip, so the server has taken the key before the hold starts.
        self.conn
            .get_input_focus()
            .map_err(|e| e.to_string())?
            .reply()
            .map(drop)
            .map_err(|e| e.to_string())
    }

    /// Down in order and up in reverse, held for a frame or more.
    pub fn press(&self, chord: &[String]) -> Result<(), String> {
        let codes = chord
            .iter()
            .map(|name| keysym(name).ok_or_else(|| format!("unknown key {name}")))
            .map(|sym| self.keycode(sym?))
            .collect::<Result<Vec<_>, _>>()?;
        let mut result = Ok(());
        let mut down = 0;
        for &code in &codes {
            if let Err(e) = self.key(code, true) {
                result = Err(e);
                break;
            }
            down += 1;
        }
        std::thread::sleep(HOLD);
        for &code in codes[..down].iter().rev() {
            let up = self.key(code, false);
            if result.is_ok() {
                result = up;
            }
        }
        std::thread::sleep(HOLD);
        result
    }

    /// Qt drops the first key XTEST sends a window (seen on melonDS under
    /// cage's Xwayland), so a Shift tap goes first: it is bound to nothing.
    pub fn wake(&self) -> Result<(), String> {
        self.press(&["Shift_L".to_owned()])
    }

    /// The title of `class`'s window that says a speed, read as `speed`.
    pub fn speed(&self, class: &str) -> Option<u32> {
        let utf8 = self
            .conn
            .intern_atom(false, b"UTF8_STRING")
            .ok()?
            .reply()
            .ok()?
            .atom;
        let name = self
            .conn
            .intern_atom(false, b"_NET_WM_NAME")
            .ok()?
            .reply()
            .ok()?
            .atom;
        let tree = self.conn.query_tree(self.root).ok()?.reply().ok()?;
        tree.children
            .iter()
            .filter(|w| self.class_is(**w, class))
            .find_map(|w| {
                let title = self
                    .conn
                    .get_property(false, *w, name, utf8, 0, 256)
                    .ok()?
                    .reply()
                    .ok()?;
                speed(&String::from_utf8_lossy(&title.value))
            })
    }
}

/// Where a ring kept in `file` is: the value written there, or the first of
/// `order` (the one the launch starts on) when there is none.
pub fn stored_at(file: &std::path::Path, order: &[String]) -> usize {
    std::fs::read_to_string(file)
        .ok()
        .and_then(|v| order.iter().position(|o| *o == v.trim()))
        .unwrap_or(0)
}

/// Presses from `from` to `to` on a ring of `len`, always forwards.
pub fn presses(from: usize, to: usize, len: usize) -> usize {
    (to + len - from % len) % len
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_melonds_title_says_whether_it_runs_fast() {
        assert_eq!(speed("[60/60] melonDS 1.1"), Some(0));
        assert_eq!(speed("[59/60] melonDS 1.1"), Some(0));
        assert_eq!(speed("[75/60] melonDS 1.1"), Some(0));
        assert_eq!(speed("[76/60] melonDS 1.1"), Some(1));
        assert_eq!(speed("[217/60] melonDS 1.1"), Some(1));
        assert_eq!(speed("melonDS 1.1"), None, "paused");
        assert_eq!(speed("[p1] [60/60] melonDS 1.1"), None);
        assert_eq!(speed("[60/0] x"), None);
    }

    #[test]
    fn a_ring_is_stepped_forwards_from_where_it_was_kept() {
        let order: Vec<String> = ["off", "on"].map(String::from).to_vec();
        let dir = std::env::temp_dir().join(format!("gotg-keys-ring-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        let file = dir.join("video.swap");
        assert_eq!(stored_at(&file, &order), 0, "none kept: the launch's");
        std::fs::write(&file, "on\n").expect("write");
        assert_eq!(stored_at(&file, &order), 1);
        std::fs::write(&file, "sideways").expect("write");
        assert_eq!(stored_at(&file, &order), 0);
        assert_eq!(presses(0, 1, 2), 1);
        assert_eq!(presses(1, 1, 2), 0);
        assert_eq!(presses(1, 0, 2), 1);
        assert_eq!(presses(2, 1, 3), 2);
        std::fs::remove_dir_all(dir).ok();
    }

    #[test]
    fn only_the_keys_a_table_may_name_are_known() {
        assert_eq!(keysym("Prior"), Some(0xff55));
        assert_eq!(keysym("Home"), Some(0xff50));
        assert_eq!(keysym("F1"), None, "melonDS's own state keys");
        assert_eq!(keysym("F11"), Some(0xffc8));
    }
}
