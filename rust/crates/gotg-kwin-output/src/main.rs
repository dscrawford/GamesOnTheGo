//! `hold gotg 1280x800` keeps `Virtual-gotg` until killed (KWin drops a
//! client's outputs with its connection) and prints `ready Virtual-gotg`;
//! `check` asks whether KWin offers this program the protocol at all.

use std::io::Write as _;
use std::process::ExitCode;

use gotg_kwin_output::{Command, output_name, parse};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_output::{self, WlOutput};
use wayland_client::protocol::wl_registry::{self, WlRegistry};
use wayland_client::{Connection, Dispatch, Proxy, QueueHandle, WEnum};

/// KDE's screencast protocol, from the copy beside this crate (protocols/,
/// from plasma-wayland-protocols).
#[allow(missing_debug_implementations, clippy::all, unused_imports)]
mod screencast {
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/zkde-screencast-unstable-v1.xml");
    }
    use self::__interfaces::*;

    wayland_scanner::generate_client_code!("protocols/zkde-screencast-unstable-v1.xml");
}

use screencast::zkde_screencast_stream_unstable_v1::{Event as StreamEvent, ZkdeScreencastStreamUnstableV1};
use screencast::zkde_screencast_unstable_v1::{Pointer, ZkdeScreencastUnstableV1};

const SCREENCAST: &str = "zkde_screencast_unstable_v1";

#[derive(Debug, Default)]
struct Held {
    created: bool,
    failed: Option<String>,
    closed: bool,
    outputs: Vec<String>,
}

impl Dispatch<WlRegistry, GlobalListContents> for Held {
    fn event(
        _: &mut Self,
        registry: &WlRegistry,
        event: wl_registry::Event,
        _: &GlobalListContents,
        _: &Connection,
        qh: &QueueHandle<Self>,
    ) {
        // The virtual output arrives as a new global after the request.
        if let wl_registry::Event::Global {
            name,
            interface,
            version,
        } = event
            && interface == WlOutput::interface().name
        {
            registry.bind::<WlOutput, _, _>(name, version.min(4), qh, ());
        }
    }
}

impl Dispatch<WlOutput, ()> for Held {
    fn event(
        state: &mut Self,
        _: &WlOutput,
        event: wl_output::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Name { name } = event {
            state.outputs.push(name);
        }
    }
}

impl Dispatch<ZkdeScreencastUnstableV1, ()> for Held {
    fn event(
        _: &mut Self,
        _: &ZkdeScreencastUnstableV1,
        _: <ZkdeScreencastUnstableV1 as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZkdeScreencastStreamUnstableV1, ()> for Held {
    fn event(
        state: &mut Self,
        _: &ZkdeScreencastStreamUnstableV1,
        event: StreamEvent,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            StreamEvent::Created { .. } => state.created = true,
            StreamEvent::Failed { error } => state.failed = Some(error),
            StreamEvent::Closed => state.closed = true,
            _ => {}
        }
    }
}

fn run(command: Command) -> Result<(), String> {
    let conn = Connection::connect_to_env().map_err(|e| format!("no Wayland display: {e}"))?;
    let (globals, mut queue) =
        registry_queue_init::<Held>(&conn).map_err(|e| format!("Wayland registry: {e}"))?;
    let qh = queue.handle();
    let offered = globals
        .contents()
        .with_list(|list| list.iter().find(|g| g.interface == SCREENCAST).map(|g| g.version));
    let version = match offered {
        Some(v) if v >= 2 => v,
        Some(v) => {
            return Err(format!(
                "KWin's {SCREENCAST} is version {v}; a virtual output needs 2"
            ));
        }
        None => {
            return Err(format!(
                "KWin does not offer {SCREENCAST} to this program (no .desktop file grants it, or not KWin)"
            ));
        }
    };
    let Command::Hold { name, width, height } = command else {
        return Ok(());
    };
    let mut held = Held::default();
    for global in globals.contents().clone_list() {
        if global.interface == WlOutput::interface().name {
            globals
                .registry()
                .bind::<WlOutput, _, _>(global.name, global.version.min(4), &qh, ());
        }
    }
    let screencast: ZkdeScreencastUnstableV1 = globals
        .bind(&qh, 2..=version.min(6), ())
        .map_err(|e| format!("binding {SCREENCAST}: {e}"))?;
    queue.roundtrip(&mut held).map_err(|e| e.to_string())?;
    let want = output_name(&name);
    if held.outputs.contains(&want) {
        return Err(format!("{want} already exists: another holder has it"));
    }
    let to_int = |n: u32| i32::try_from(n).map_err(|_| format!("size {n} too large"));
    let stream = screencast.stream_virtual_output(
        name,
        to_int(width)?,
        to_int(height)?,
        1.0,
        WEnum::Value(Pointer::Hidden).into(),
        &qh,
        (),
    );
    let mut ready = false;
    loop {
        queue.blocking_dispatch(&mut held).map_err(|e| e.to_string())?;
        if let Some(error) = held.failed.take() {
            stream.close();
            return Err(format!("KWin would not make {want}: {error}"));
        }
        if held.closed {
            stream.close();
            return Err(format!("KWin closed {want}"));
        }
        if !ready && held.created && held.outputs.contains(&want) {
            ready = true;
            let mut out = std::io::stdout();
            writeln!(out, "ready {want}").and_then(|()| out.flush()).ok();
        }
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let command = match parse(&args) {
        Ok(command) => command,
        Err(message) => {
            eprintln!("gotg-kwin-output: {message}");
            return ExitCode::from(2);
        }
    };
    match run(command) {
        Ok(()) => ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("gotg-kwin-output: {message}");
            ExitCode::from(1)
        }
    }
}
