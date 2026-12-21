//! Seeing Steam's overlay and menu from gamescope's X servers: the socket
//! half of `steam_overlay`, which says what the properties add up to.
//! Untested -- it needs gamescope -- so it only reads and feeds `Screen`.
//!
//! Never blocks the chord's loop: each server is read on a thread of its own,
//! and every failure is one stderr line and no watcher. A kill switch that
//! stalls on a display call is the bug the painter process exists to avoid.
//!
//! `GOTG_OVERLAY_STEAM_FILE=<path>` stands in for all of it: the file's
//! existence is the overlay's state, so the e2e can touch and remove it.

use crate::say;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};

use x11rb::connection::Connection as _;
use x11rb::protocol::Event;
use x11rb::protocol::xproto::{
    Atom, AtomEnum, ChangeWindowAttributesAux, ConnectionExt as _, EventMask, MapState, Window,
};
use x11rb::rust_connection::RustConnection;

use crate::steam_overlay::{Props, Reading, Screen, Shown, displays};

#[derive(Debug)]
pub enum Watcher {
    File(PathBuf),
    X(Box<XWatcher>),
}

impl Watcher {
    /// The file if one is named, else a thread on each of gamescope's X
    /// servers, else nothing watched.
    pub fn from_env() -> Option<Self> {
        if let Some(path) = std::env::var_os("GOTG_OVERLAY_STEAM_FILE").filter(|p| !p.is_empty()) {
            return Some(Self::File(path.into()));
        }
        std::env::var_os("GAMESCOPE_WAYLAND_DISPLAY")?;
        Some(Self::X(Box::new(XWatcher::spawn())))
    }

    /// What Steam shows now. The file is an overlay window with the input.
    pub fn read(&mut self) -> Reading {
        match self {
            Self::File(path) => Reading {
                window: path.exists().then_some(Shown::Input),
                ..Reading::default()
            },
            Self::X(watcher) => watcher.read(),
        }
    }
}

type Failure = Box<dyn std::error::Error>;

/// One server's latest reading, written by its thread.
type Slot = Arc<Mutex<Reading>>;

/// Every X call -- connecting included -- is on a thread of its own, so a
/// server that stops answering (a game holding a grab, an Xwayland that hung)
/// leaves its last reading behind and never the chord's loop waiting.
#[derive(Debug)]
pub struct XWatcher {
    slots: Vec<Slot>,
}

impl XWatcher {
    /// The game's display, and every other one whose root gamescope keeps its
    /// focus on -- Steam's, when the game has an Xwayland of its own.
    fn spawn() -> Self {
        let own = std::env::var("DISPLAY").ok();
        let sockets: Vec<String> = std::fs::read_dir("/tmp/.X11-unix")
            .map(|dir| {
                dir.flatten()
                    .filter_map(|e| e.file_name().into_string().ok())
                    .collect()
            })
            .unwrap_or_default();
        let mut slots = Vec::new();
        for (i, name) in displays(own.as_deref(), sockets.iter().map(String::as_str))
            .into_iter()
            .enumerate()
        {
            let is_own = i == 0 && own.as_deref().is_some_and(|d| !d.is_empty());
            let slot = Slot::default();
            let theirs = Arc::clone(&slot);
            let spawned = std::thread::Builder::new()
                .name(format!("steam-x{name}"))
                .spawn(move || watch(&name, is_own, &theirs));
            if spawned.is_ok() {
                slots.push(slot);
            }
        }
        Self { slots }
    }

    fn read(&mut self) -> Reading {
        self.slots
            .iter()
            .map(|slot| *slot.lock().unwrap_or_else(PoisonError::into_inner))
            .fold(Reading::default(), Reading::with)
    }
}

/// A server's thread: connect, then publish what it says until it goes.
fn watch(name: &str, is_own: bool, slot: &Slot) {
    let mut server = match Server::open(name) {
        Ok(server) if is_own || server.is_gamescope_root() => server,
        Ok(_) => return,
        Err(error) => {
            if is_own {
                say!("not watching Steam on {name}: {error}");
            }
            return;
        }
    };
    say!("watching Steam on {name}");
    let publish = |screen: &Screen| *slot.lock().unwrap_or_else(PoisonError::into_inner) = screen.reading();
    publish(&server.screen);
    loop {
        match server.connection.wait_for_event() {
            Ok(event) => server.take(event),
            Err(error) => {
                say!("no longer watching Steam on {name}: {error}");
                publish(&Screen::default());
                return;
            }
        }
        // Whatever else has queued, so one reading covers it.
        while let Ok(Some(event)) = server.connection.poll_for_event() {
            server.take(event);
        }
        publish(&server.screen);
    }
}

/// `STEAM_OVERLAY`, `STEAM_INPUT_FOCUS`, `_NET_WM_WINDOW_OPACITY`, then the
/// root's focus properties.
const NAMES: [&[u8]; 6] = [
    b"STEAM_OVERLAY",
    b"STEAM_INPUT_FOCUS",
    b"_NET_WM_WINDOW_OPACITY",
    b"GAMESCOPE_FOCUSED_APP",
    b"GAMESCOPE_FOCUSED_WINDOW",
    b"GAMESCOPE_FOCUSED_APP_GFX",
];
const FOCUSED_APP: usize = 3;
const FOCUSED_WINDOW: usize = 4;
const FOCUSED_GFX: usize = 5;
const FOCUS: [usize; 3] = [FOCUSED_APP, FOCUSED_WINDOW, FOCUSED_GFX];

struct Server {
    name: String,
    connection: RustConnection,
    root: Window,
    atoms: [Atom; 6],
    screen: Screen,
}

impl std::fmt::Debug for Server {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Server")
            .field("name", &self.name)
            .field("screen", &self.screen)
            .finish_non_exhaustive()
    }
}

impl Server {
    fn open(name: &str) -> Result<Self, Failure> {
        let (connection, screen) = RustConnection::connect(Some(name))?;
        let root = connection.setup().roots[screen].root;
        let root_width = connection.setup().roots[screen].width_in_pixels;
        let mut atoms = [0; 6];
        for (slot, atom_name) in atoms.iter_mut().zip(NAMES) {
            *slot = connection.intern_atom(false, atom_name)?.reply()?.atom;
        }
        connection.change_window_attributes(
            root,
            &ChangeWindowAttributesAux::new()
                .event_mask(EventMask::SUBSTRUCTURE_NOTIFY | EventMask::PROPERTY_CHANGE),
        )?;
        let mut server = Self {
            name: name.to_owned(),
            connection,
            root,
            atoms,
            screen: Screen {
                root_width: Some(root_width.into()),
                ..Screen::default()
            },
        };
        let children = server.connection.query_tree(root)?.reply()?.children;
        for child in children {
            server.watch(child);
        }
        server.read_focus();
        server.connection.flush()?;
        Ok(server)
    }

    /// gamescope writes its focus on the root of its first Xwayland alone,
    /// even when nothing is focused.
    fn is_gamescope_root(&self) -> bool {
        self.connection
            .get_property(false, self.root, self.atoms[FOCUSED_WINDOW], AtomEnum::ANY, 0, 1)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .is_some_and(|reply| reply.type_ != u32::from(AtomEnum::NONE))
    }

    fn read_focus(&mut self) {
        self.screen.focused_app = self.root_cardinal(FOCUSED_APP);
        self.screen.focused_window = self.root_cardinal(FOCUSED_WINDOW);
        self.screen.focused_gfx = self.root_cardinal(FOCUSED_GFX);
    }

    fn root_cardinal(&self, atom: usize) -> Option<u32> {
        self.connection
            .get_property(false, self.root, self.atoms[atom], AtomEnum::ANY, 0, 1)
            .ok()
            .and_then(|cookie| cookie.reply().ok())
            .and_then(|reply| reply.value32().and_then(|mut v| v.next()))
    }

    /// Property changes on `id` from now on, and what it carries now.
    fn watch(&mut self, id: Window) {
        let _ = self.connection.change_window_attributes(
            id,
            &ChangeWindowAttributesAux::new().event_mask(EventMask::PROPERTY_CHANGE),
        );
        self.read(id);
    }

    fn read(&mut self, id: Window) {
        match self.props(id) {
            Ok(props) => self.screen.windows.note(id, props),
            // Gone between the event and the read.
            Err(_) => self.screen.windows.gone(id),
        }
    }

    fn props(&self, id: Window) -> Result<Props, Failure> {
        let attributes = self.connection.get_window_attributes(id)?;
        let geometry = self.connection.get_geometry(id)?;
        let cardinals = [0, 1, 2].map(|i| {
            self.connection
                .get_property(false, id, self.atoms[i], AtomEnum::CARDINAL, 0, 1)
        });
        // A window with no opacity property is opaque to gamescope; Steam hides
        // its overlay by setting 0, so missing must not read as hidden.
        let mut value = [0u32, 0, u32::MAX];
        for (slot, cookie) in value.iter_mut().zip(cardinals) {
            if let Some(found) = cookie?.reply()?.value32().and_then(|mut v| v.next()) {
                *slot = found;
            }
        }
        Ok(Props {
            overlay: value[0] != 0,
            input_focus: value[1],
            opacity: value[2],
            width: geometry.reply()?.width.into(),
            mapped: attributes.reply()?.map_state == MapState::VIEWABLE,
        })
    }

    fn take(&mut self, event: Event) {
        match event {
            Event::CreateNotify(e) => self.watch(e.window),
            Event::DestroyNotify(e) => self.screen.windows.gone(e.window),
            Event::MapNotify(e) => self.read(e.window),
            Event::UnmapNotify(e) => self.read(e.window),
            Event::ConfigureNotify(e) => self.screen.windows.resized(e.window, e.width.into()),
            Event::PropertyNotify(e)
                if e.window == self.root && FOCUS.iter().any(|&i| e.atom == self.atoms[i]) =>
            {
                self.read_focus()
            }
            Event::PropertyNotify(e) if self.atoms[..3].contains(&e.atom) => self.read(e.window),
            _ => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, Instant};

    fn until(mut what: impl FnMut() -> bool) -> bool {
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(5) {
            if what() {
                return true;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        false
    }

    /// Against a real X server named in GOTG_TEST_X (an Xvfb), whose root
    /// window carries a STEAM_OVERLAY child set up by the caller, and whose pid
    /// is GOTG_TEST_X_PID: a stopped server must not stall `read`.
    #[test]
    #[ignore = "needs an X server: GOTG_TEST_X=:7 GOTG_TEST_X_PID=<pid>"]
    fn a_server_that_stops_answering_does_not_stall_the_reading() {
        let name = std::env::var("GOTG_TEST_X").expect("GOTG_TEST_X");
        let pid: i32 = std::env::var("GOTG_TEST_X_PID")
            .expect("pid")
            .parse()
            .expect("pid");
        let slot = Slot::default();
        let theirs = Arc::clone(&slot);
        std::thread::spawn(move || watch(&name, true, &theirs));
        let mut watcher = XWatcher { slots: vec![slot] };
        assert!(
            until(|| watcher.read().window == Some(Shown::Input)),
            "sees the overlay"
        );
        // SAFETY: stopping and continuing a test's own Xvfb.
        unsafe { libc::kill(pid, libc::SIGSTOP) };
        let start = Instant::now();
        for _ in 0..100 {
            watcher.read();
        }
        // SAFETY: as above.
        unsafe { libc::kill(pid, libc::SIGCONT) };
        assert!(
            start.elapsed() < Duration::from_millis(50),
            "{:?}",
            start.elapsed()
        );
    }
}
