//! Seeing Steam's overlay and menu from gamescope's X servers: the socket
//! half of `steam_overlay`, which says what the properties add up to.
//! Untested -- it needs gamescope -- so it only reads and feeds `Screen`.
//!
//! Never blocks the chord's loop on anything but the server's own replies to
//! a few property reads, and every failure is one stderr line and no watcher:
//! a kill switch that stalls on a display call is the bug the painter process
//! exists to avoid.
//!
//! `GOTG_OVERLAY_STEAM_FILE=<path>` stands in for all of it: the file's
//! existence is the overlay's state, so the e2e can touch and remove it.

use crate::say;
use std::path::PathBuf;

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
    /// The file if one is named, else gamescope's X servers, else nothing
    /// watched.
    pub fn from_env() -> Option<Self> {
        if let Some(path) = std::env::var_os("GOTG_OVERLAY_STEAM_FILE").filter(|p| !p.is_empty()) {
            return Some(Self::File(path.into()));
        }
        std::env::var_os("GAMESCOPE_WAYLAND_DISPLAY")?;
        match XWatcher::open() {
            Ok(watcher) => {
                say!("watching Steam on {}", watcher.names().join(" "));
                Some(Self::X(Box::new(watcher)))
            }
            Err(error) => {
                say!("not watching Steam's overlay: {error}");
                None
            }
        }
    }

    /// What Steam shows, after taking in whatever X has said. The file is an
    /// overlay window with the input.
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

#[derive(Debug)]
pub struct XWatcher {
    servers: Vec<Server>,
}

impl XWatcher {
    /// The game's display, and every other one whose root gamescope keeps its
    /// focus on -- Steam's, when the game has an Xwayland of its own.
    fn open() -> Result<Self, Failure> {
        let own = std::env::var("DISPLAY").ok();
        let sockets: Vec<String> = std::fs::read_dir("/tmp/.X11-unix")
            .map(|dir| {
                dir.flatten()
                    .filter_map(|e| e.file_name().into_string().ok())
                    .collect()
            })
            .unwrap_or_default();
        let mut servers = Vec::new();
        let mut first_error = None;
        for (i, name) in displays(own.as_deref(), sockets.iter().map(String::as_str))
            .into_iter()
            .enumerate()
        {
            let is_own = i == 0 && own.as_deref().is_some_and(|d| !d.is_empty());
            match Server::open(&name) {
                Ok(server) if is_own || server.is_gamescope_root() => servers.push(server),
                Ok(_) => {}
                Err(error) if is_own => first_error = Some(error),
                Err(_) => {}
            }
        }
        if servers.is_empty() {
            return Err(first_error.unwrap_or_else(|| "no gamescope X server".into()));
        }
        Ok(Self { servers })
    }

    fn names(&self) -> Vec<&str> {
        self.servers.iter().map(|s| s.name.as_str()).collect()
    }

    fn read(&mut self) -> Reading {
        // Every server drained each time, so none of them queues events.
        self.servers
            .iter_mut()
            .map(Server::reading)
            .fold(Reading::default(), Reading::with)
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
    /// The server went away: not read again.
    dead: bool,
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
            dead: false,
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

    fn reading(&mut self) -> Reading {
        while !self.dead {
            match self.connection.poll_for_event() {
                Ok(Some(event)) => self.take(event),
                Ok(None) => break,
                Err(error) => {
                    say!("no longer watching Steam on {}: {error}", self.name);
                    self.dead = true;
                    self.screen = Screen::default();
                }
            }
        }
        self.screen.reading()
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
