//! The window the bar is drawn in, over whatever game is running.
//!
//! "Over the game" is a different request to every display server this runs
//! under, so there are three ways in and the first that fits is taken:
//!
//!   gamescope (a Deck in Game Mode)
//!       An X11 window with GAMESCOPE_EXTERNAL_OVERLAY set: gamescope's one
//!       external-overlay slot, which mangoapp uses too. It sits above the
//!       game and below Steam's own overlay (steamcompmgr.hpp: zpos 2 vs 3).
//!       On Steam's X server, xwayland 0, not the game's: gamescope takes
//!       the overlay from that one alone, and a game in Game Mode -- and so
//!       this, started beside it -- has another server's DISPLAY. Opened on
//!       the game's, the window was there and never drawn. (Not a layer
//!       surface on gamescope's socket, which it would also take: gamescope
//!       3.16 keeps painting one after it is destroyed and crashes, and this
//!       destroys its window every time the bar goes up. docs/overlay-research.md.)
//!   a compositor with layer-shell (sway, Hyprland, KDE)
//!       A layer-shell surface on the overlay layer, which sway stacks above
//!       fullscreen windows. No input and no keyboard, so a click lands on
//!       the game. On sway, over the game's window alone (`placement`).
//!   anything else with X11 (cage, which QA runs games in, has no layer-shell)
//!       An override-redirect window with an empty input shape: wlroots draws
//!       unmanaged X11 windows above fullscreen ones, and nothing clicks it.
//!
//! The window exists only while the bar is on screen: a hidden overlay that
//! stays mapped costs a fullscreen game its direct scanout on wlroots, and
//! holds gamescope's slot from mangoapp.

use crate::say;
use std::ffi::{CStr, c_int, c_void};
use std::fmt;
use std::os::fd::{AsFd, AsRawFd, FromRawFd, OwnedFd};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

use sdl3_sys::everything::*;
use wayland_client::backend::{Backend, ObjectId};
use wayland_client::globals::{GlobalList, GlobalListContents, registry_queue_init};
use wayland_client::protocol::wl_buffer::{self, WlBuffer};
use wayland_client::protocol::wl_output::{self, WlOutput};
use wayland_client::protocol::wl_shm::{self, WlShm};
use wayland_client::protocol::wl_shm_pool::WlShmPool;
use wayland_client::protocol::wl_surface::WlSurface;
use wayland_client::protocol::{wl_compositor::WlCompositor, wl_region::WlRegion, wl_registry::WlRegistry};
use wayland_client::{Connection, Dispatch, EventQueue, Proxy, QueueHandle};
use wayland_protocols_wlr::layer_shell::v1::client::zwlr_layer_shell_v1::{Layer, ZwlrLayerShellV1};
use wayland_protocols_wlr::layer_shell::v1::client::zwlr_layer_surface_v1::{
    self, Anchor, KeyboardInteractivity, ZwlrLayerSurfaceV1,
};
use x11rb::connection::Connection as _;
use x11rb::protocol::glx::ConnectionExt as _;
use x11rb::protocol::shape::{self, ConnectionExt as _};
use x11rb::protocol::xproto::{
    AtomEnum, ClipOrdering, ConfigureWindowAux, ConnectionExt as _, PropMode, StackMode, VisualClass,
};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

use std::collections::HashMap;

use crate::consoles;
use crate::icons;
use crate::output;
use crate::placement::{Place, Spot};
use crate::scene::{Align, Drawing, Label, Sprite, bar_height, panel_height};
use crate::shapes::{Colour, Mesh, Vertex, wedge};
use crate::text;

/// Lines of words kept as textures before the cache starts over.
const WORDS_KEPT: usize = 128;

/// Which way in was taken.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Gamescope,
    LayerShell,
    X11,
}

impl fmt::Display for Kind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Kind::Gamescope => "gamescope",
            Kind::LayerShell => "layer-shell",
            Kind::X11 => "x11",
        })
    }
}

/// Why there is no window: said once, on stderr, by the painter. A painter
/// that exits in silence looks exactly like a bar nobody asked for; on a Deck
/// it was "Could not get EGL display" from every GPU renderer.
#[derive(Debug)]
pub struct NoOverlay {
    pub kind: Kind,
    pub why: String,
}

impl fmt::Display for NoOverlay {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "no overlay ({}): {}", self.kind, self.why)
    }
}

// --- which way in --------------------------------------------------------------

#[derive(Debug)]
struct Probe;

impl Dispatch<WlRegistry, GlobalListContents> for Probe {
    fn event(
        _: &mut Self,
        _: &WlRegistry,
        _: <WlRegistry as Proxy>::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

/// Whether the Wayland compositor here offers layer-shell. Asked on a
/// connection of our own, before SDL picks a video driver: the answer decides
/// which driver to ask for.
fn has_layer_shell() -> bool {
    if std::env::var_os("WAYLAND_DISPLAY").is_none_or(|name| name.is_empty()) {
        return false;
    }
    let Ok(connection) = Connection::connect_to_env() else {
        return false;
    };
    let Ok((globals, _queue)) = registry_queue_init::<Probe>(&connection) else {
        return false;
    };
    globals.contents().with_list(|list| {
        list.iter()
            .any(|global| global.interface == ZwlrLayerShellV1::interface().name)
    })
}

/// DISPLAY from one process's environment, as /proc/<pid>/environ has it.
fn display_in(environ: &[u8]) -> Option<String> {
    environ
        .split(|&b| b == 0)
        .find_map(|entry| entry.strip_prefix(b"DISPLAY="))
        .filter(|value| !value.is_empty() && value.iter().all(|&b| b.is_ascii_graphic()))
        .map(|value| String::from_utf8_lossy(value).into_owned())
}

/// Steam's X display -- gamescope's xwayland 0 -- read off a `steam`
/// process of ours, else `:0`, which is what it is on every Deck (and what
/// the Decky overlays assume outright).
fn steam_display() -> String {
    let mine = unsafe { libc::getuid() };
    let found = std::fs::read_dir("/proc").ok().and_then(|entries| {
        entries.flatten().find_map(|entry| {
            let dir = entry.path();
            let comm = std::fs::read_to_string(dir.join("comm")).ok()?;
            if comm.trim() != "steam" {
                return None;
            }
            use std::os::unix::fs::MetadataExt;
            if std::fs::metadata(&dir).ok()?.uid() != mine {
                return None;
            }
            display_in(&std::fs::read(dir.join("environ")).ok()?)
        })
    });
    found.unwrap_or_else(|| ":0".to_owned())
}

/// A stream session's gamescope is nested in the host's compositor, where
/// Steam's display is the desk's Xwayland (E2c): there the game's is right.
fn gamescope_display() -> String {
    let own = std::env::var("DISPLAY").ok().filter(|name| !name.is_empty());
    gamescope_display_of(crate::painter::streamed(), own, steam_display)
}

fn gamescope_display_of(streamed: bool, own: Option<String>, steam: impl FnOnce() -> String) -> String {
    match own {
        Some(display) if streamed => display,
        _ => steam(),
    }
}

/// Where gamescope's overlay window goes and how big it is: from the top
/// left, at the size gamescope paints it -- see `output` for why that is
/// not the X screen's.
fn gamescope_screen(x_screen: SDL_Rect) -> SDL_Rect {
    let active = output::active_connector();
    let lit = if active.is_some() {
        output::lit_connectors()
    } else {
        Vec::new()
    };
    let x_size = (x_screen.w.max(1) as u32, x_screen.h.max(1) as u32);
    let (w, h) = output::painted(active.as_deref(), &lit, x_size);
    say!(
        "gamescope paints at {w}x{h} (drives {}, Steam's X screen {}x{}, lit {lit:?})",
        active.as_deref().unwrap_or("?"),
        x_screen.w,
        x_screen.h
    );
    SDL_Rect {
        x: 0,
        y: 0,
        w: w as i32,
        h: h as i32,
    }
}

/// Whether a window could be put over the game here, asked without opening
/// one: the X server the X11 way would use answers, or the compositor offers
/// layer-shell, or gamescope is there. A walk nobody can see holds the pad
/// back from the game for nothing.
pub fn drawable() -> Result<Kind, NoOverlay> {
    let kind = choose();
    let fail = |why: &str| NoOverlay {
        kind,
        why: why.to_owned(),
    };
    match kind {
        Kind::LayerShell => Ok(kind),
        Kind::Gamescope | Kind::X11 => {
            let display = std::env::var("DISPLAY").ok().filter(|name| !name.is_empty());
            let Some(display) = display else {
                return Err(fail("no DISPLAY"));
            };
            let display = if kind == Kind::Gamescope {
                gamescope_display()
            } else {
                display
            };
            RustConnection::connect(Some(&display))
                .map(|_| kind)
                .map_err(|error| fail(&format!("{display}: {error}")))
        }
    }
}

/// Only a layer surface on sway, over a game, follows its window: gamescope
/// already shows the game alone, and KWin has no $SWAYSOCK.
pub fn follows(kind: Kind, swaysock: Option<&str>, game: Option<i32>) -> bool {
    kind == Kind::LayerShell
        && swaysock.is_some_and(|sock| !sock.is_empty())
        && game.is_some_and(|pid| pid > 0)
}

pub fn choose() -> Kind {
    // Inside gamescope, Xwayland rather than its wayland socket: the overlay
    // property is an X11 one, and a native wayland surface there is a second
    // window gamescope will not put over the game.
    if std::env::var_os("GAMESCOPE_WAYLAND_DISPLAY").is_some() && std::env::var_os("DISPLAY").is_some() {
        return Kind::Gamescope;
    }
    if has_layer_shell() {
        Kind::LayerShell
    } else {
        Kind::X11
    }
}

// --- layer-shell ----------------------------------------------------------------

/// What the compositor has said about our layer surface.
#[derive(Debug, Default)]
struct LayerState {
    width: u32,
    height: u32,
    configured: bool,
    closed: bool,
    /// Each output and the name it said it has (wl_output 4).
    outputs: Vec<(WlOutput, String)>,
}

impl Dispatch<WlOutput, ()> for LayerState {
    fn event(
        state: &mut Self,
        output: &WlOutput,
        event: wl_output::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_output::Event::Name { name } = event {
            state.outputs.push((output.clone(), name));
        }
    }
}

/// The wl_output named `name`, bound; the others released.
fn bind_output(
    globals: &GlobalList,
    queue: &mut EventQueue<LayerState>,
    state: &mut LayerState,
    name: &str,
) -> Result<WlOutput, String> {
    let handle = queue.handle();
    let listed: Vec<(u32, u32)> = globals.contents().with_list(|list| {
        list.iter()
            .filter(|global| global.interface == WlOutput::interface().name)
            .map(|global| (global.name, global.version))
            .collect()
    });
    let bound: Vec<WlOutput> = listed
        .iter()
        .filter(|&&(_, version)| version >= 4)
        .map(|&(id, _)| globals.registry().bind::<WlOutput, _, _>(id, 4, &handle, ()))
        .collect();
    queue.roundtrip(state).map_err(|e| e.to_string())?;
    let chosen = state
        .outputs
        .iter()
        .find(|(_, said)| said == name)
        .map(|(output, _)| output.clone());
    for output in bound {
        if chosen.as_ref() != Some(&output) {
            output.release();
        }
    }
    state.outputs.clear();
    chosen.ok_or_else(|| format!("no output named {name}"))
}

impl Dispatch<WlRegistry, GlobalListContents> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlRegistry,
        _: <WlRegistry as Proxy>::Event,
        _: &GlobalListContents,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<WlCompositor, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlCompositor,
        _: <WlCompositor as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<WlRegion, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlRegion,
        _: <WlRegion as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrLayerShellV1, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &ZwlrLayerShellV1,
        _: <ZwlrLayerShellV1 as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<ZwlrLayerSurfaceV1, ()> for LayerState {
    fn event(
        state: &mut Self,
        layer: &ZwlrLayerSurfaceV1,
        event: zwlr_layer_surface_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        match event {
            zwlr_layer_surface_v1::Event::Configure {
                serial,
                width,
                height,
            } => {
                layer.ack_configure(serial);
                state.width = width;
                state.height = height;
                state.configured = true;
            }
            zwlr_layer_surface_v1::Event::Closed => state.closed = true,
            _ => {}
        }
    }
}

/// Our objects on SDL's Wayland connection, on a queue of our own -- or, for
/// drawing in software, on a connection and surface that are ours too.
struct LayerSurface {
    connection: Connection,
    queue: EventQueue<LayerState>,
    state: LayerState,
    shell: ZwlrLayerShellV1,
    layer: ZwlrLayerSurfaceV1,
    surface: WlSurface,
    /// The surface, when it is ours rather than SDL's.
    own: Option<WlSurface>,
    /// The size SDL was last told: a custom surface is told nothing about
    /// its size by the compositor, so SDL has to be.
    size: (u32, u32),
    /// Over the game's window, on its output; None is the whole top.
    spot: Option<Spot>,
    output: Option<WlOutput>,
}

impl LayerSurface {
    /// Make SDL's surface a layer surface on the overlay layer, `panel`
    /// pixels tall: across the top of the compositor's output, or over `spot`.
    ///
    /// # Safety
    /// `display` and `surface` are SDL's live wl_display and wl_surface, and
    /// outlive what this returns.
    unsafe fn new(
        display: *mut c_void,
        surface: *mut c_void,
        panel: u32,
        spot: Option<&Spot>,
    ) -> Result<Self, String> {
        // SAFETY: per this function's contract; foreign objects are left to SDL.
        let backend = unsafe { Backend::from_foreign_display(display.cast()) };
        let connection = Connection::from_backend(backend);
        let (globals, queue) = registry_queue_init::<LayerState>(&connection).map_err(|e| e.to_string())?;
        // SAFETY: `surface` is a live wl_surface proxy, per the contract.
        let id = unsafe { ObjectId::from_ptr(WlSurface::interface(), surface.cast()) }
            .map_err(|e| e.to_string())?;
        let surface = WlSurface::from_id(&connection, id).map_err(|e| e.to_string())?;
        Self::on(connection, &globals, queue, surface, false, panel, spot)
    }

    /// A layer surface of our own, on a connection of our own, and the
    /// compositor's shared memory to fill it from.
    fn own(panel: u32, spot: Option<&Spot>) -> Result<(Self, WlShm), String> {
        let connection = Connection::connect_to_env().map_err(|e| e.to_string())?;
        let (globals, queue) = registry_queue_init::<LayerState>(&connection).map_err(|e| e.to_string())?;
        let handle = queue.handle();
        let compositor: WlCompositor = globals.bind(&handle, 1..=4, ()).map_err(|e| e.to_string())?;
        let shm: WlShm = globals.bind(&handle, 1..=1, ()).map_err(|e| e.to_string())?;
        let surface = compositor.create_surface(&handle, ());
        let layer = Self::on(connection, &globals, queue, surface, true, panel, spot)?;
        Ok((layer, shm))
    }

    fn on(
        connection: Connection,
        globals: &GlobalList,
        mut queue: EventQueue<LayerState>,
        surface: WlSurface,
        own: bool,
        panel: u32,
        spot: Option<&Spot>,
    ) -> Result<Self, String> {
        let handle = queue.handle();
        let mut state = LayerState::default();
        let output = match spot {
            Some(spot) => Some(bind_output(globals, &mut queue, &mut state, &spot.output)?),
            None => None,
        };
        let shell: ZwlrLayerShellV1 = globals.bind(&handle, 1..=4, ()).map_err(|e| e.to_string())?;
        let compositor: WlCompositor = globals.bind(&handle, 1..=1, ()).map_err(|e| e.to_string())?;

        let layer = shell.get_layer_surface(
            &surface,
            output.as_ref(),
            Layer::Overlay,
            "gotg-overlay".into(),
            &handle,
            (),
        );
        place_layer(&layer, spot, panel);
        // -1: neither reserve room nor be pushed aside by a panel's
        // reservation. The bar goes over the game, not beside it -- and so
        // margins count from the output's corner, as a window's rect does.
        layer.set_exclusive_zone(-1);
        layer.set_keyboard_interactivity(KeyboardInteractivity::None);
        // An empty input region: the pointer goes through to the game.
        let nothing = compositor.create_region(&handle, ());
        surface.set_input_region(Some(&nothing));
        nothing.destroy();
        surface.commit();

        queue.roundtrip(&mut state).map_err(|e| e.to_string())?;
        if !state.configured || state.closed {
            layer.destroy();
            shell.destroy();
            if own {
                surface.destroy();
            }
            if let Some(output) = output {
                output.release();
            }
            return Err("the compositor did not configure the layer surface".into());
        }
        Ok(Self {
            connection,
            queue,
            state,
            shell,
            layer,
            surface: surface.clone(),
            own: own.then_some(surface),
            size: (0, 0),
            spot: spot.cloned(),
            output,
        })
    }

    /// Over another spot on the same output, in place: the compositor
    /// configures the new size, which `pump` passes on.
    fn follow(&mut self, spot: &Spot, panel: u32) -> Result<(), String> {
        place_layer(&self.layer, Some(spot), panel);
        self.surface.commit();
        self.queue.roundtrip(&mut self.state).map_err(|e| e.to_string())?;
        self.spot = Some(spot.clone());
        Ok(())
    }

    /// Whatever the compositor has said since: a new size to pass on to SDL.
    fn pump(&mut self) -> Option<(u32, u32)> {
        // SDL reads its own connection; ours, nobody else will.
        if self.own.is_some() {
            let _ = self.connection.flush();
            if let Some(guard) = self.queue.prepare_read() {
                let _ = guard.read();
            }
        }
        let _ = self.queue.dispatch_pending(&mut self.state);
        let size = (self.state.width, self.state.height);
        (size.0 > 0 && size != self.size).then(|| {
            self.size = size;
            size
        })
    }
}

/// Across the top of the output, or at a window's corner and its width.
fn place_layer(layer: &ZwlrLayerSurfaceV1, spot: Option<&Spot>, panel: u32) {
    match spot {
        Some(spot) => {
            layer.set_anchor(Anchor::Top | Anchor::Left);
            layer.set_margin(spot.rect.y, 0, 0, spot.rect.x);
            layer.set_size(spot.rect.w.max(1) as u32, panel);
        }
        None => {
            layer.set_anchor(Anchor::Top | Anchor::Left | Anchor::Right);
            layer.set_size(0, panel);
        }
    }
}

impl Drop for LayerSurface {
    fn drop(&mut self) {
        // Before SDL destroys the surface under it.
        self.layer.destroy();
        self.shell.destroy();
        if let Some(surface) = &self.own {
            surface.destroy();
        }
        if let Some(output) = &self.output {
            output.release();
        }
        let _ = self.connection.flush();
    }
}

// --- layer-shell in software -------------------------------------------------------

impl Dispatch<WlSurface, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlSurface,
        _: <WlSurface as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<WlShm, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlShm,
        _: <WlShm as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<WlShmPool, ()> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlShmPool,
        _: <WlShmPool as Proxy>::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
    }
}

impl Dispatch<WlBuffer, Arc<AtomicBool>> for LayerState {
    fn event(
        _: &mut Self,
        _: &WlBuffer,
        event: wl_buffer::Event,
        busy: &Arc<AtomicBool>,
        _: &Connection,
        _: &QueueHandle<Self>,
    ) {
        if let wl_buffer::Event::Release = event {
            busy.store(false, Ordering::Relaxed);
        }
    }
}

/// Buffers the compositor may hold at once: one on screen, one being filled.
const BUFFERS_MOST: usize = 3;

/// One wl_shm buffer and the memory behind it.
struct Buffer {
    buffer: WlBuffer,
    pool: WlShmPool,
    map: *mut u8,
    len: usize,
    width: u32,
    height: u32,
    /// The compositor has it and has not said it is done with it.
    busy: Arc<AtomicBool>,
}

impl Buffer {
    fn new(shm: &WlShm, handle: &QueueHandle<LayerState>, width: u32, height: u32) -> Result<Self, String> {
        let len = width as usize * height as usize * 4;
        // SAFETY: a name literal; the fd is checked before it is owned.
        let fd = unsafe { libc::memfd_create(c"gotg-overlay".as_ptr(), libc::MFD_CLOEXEC) };
        if fd < 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        // SAFETY: memfd_create returned a descriptor nothing else owns.
        let fd = unsafe { OwnedFd::from_raw_fd(fd) };
        // SAFETY: a descriptor we own; the length is the buffer's.
        if unsafe { libc::ftruncate(fd.as_raw_fd(), len as libc::off_t) } < 0 {
            return Err(std::io::Error::last_os_error().to_string());
        }
        // SAFETY: a fresh shared mapping of `len` bytes of our own memfd.
        let map = unsafe {
            libc::mmap(
                std::ptr::null_mut(),
                len,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_SHARED,
                fd.as_raw_fd(),
                0,
            )
        };
        if map == libc::MAP_FAILED {
            return Err(std::io::Error::last_os_error().to_string());
        }
        let pool = shm.create_pool(fd.as_fd(), len as i32, handle, ());
        let busy = Arc::new(AtomicBool::new(false));
        let buffer = pool.create_buffer(
            0,
            width as i32,
            height as i32,
            (width * 4) as i32,
            wl_shm::Format::Argb8888,
            handle,
            busy.clone(),
        );
        Ok(Self {
            buffer,
            pool,
            map: map.cast(),
            len,
            width,
            height,
            busy,
        })
    }
}

impl Drop for Buffer {
    fn drop(&mut self) {
        self.buffer.destroy();
        self.pool.destroy();
        // SAFETY: our mapping, of this length, unmapped once.
        unsafe { libc::munmap(self.map.cast(), self.len) };
    }
}

/// The bar in software when SDL has no renderer for its window: SDL's Wayland
/// driver has no framebuffer without EGL (no GPU userspace, or no VRAM left),
/// so its software renderer draws in memory, copied into wl_shm buffers here.
struct Shm {
    layer: LayerSurface,
    shm: WlShm,
    buffers: Vec<Buffer>,
    /// What SDL's software renderer draws on, the layer surface's size.
    pixels: *mut SDL_Surface,
}

impl Shm {
    fn new(panel: u32, spot: Option<&Spot>) -> Result<Self, String> {
        let (layer, shm) = LayerSurface::own(panel, spot)?;
        Ok(Self {
            layer,
            shm,
            buffers: Vec::new(),
            pixels: std::ptr::null_mut(),
        })
    }

    /// The pixels the software renderer is to draw on, made again at this
    /// size. The old ones' renderer must be gone first.
    fn resize(&mut self, width: u32, height: u32) -> Result<*mut SDL_Surface, String> {
        // SAFETY: ours, made by SDL_CreateSurface, destroyed once.
        unsafe {
            if !self.pixels.is_null() {
                SDL_DestroySurface(self.pixels);
            }
            self.pixels = SDL_CreateSurface(width as c_int, height as c_int, SDL_PIXELFORMAT_ARGB8888);
        }
        self.buffers.retain(|b| b.width == width && b.height == height);
        if self.pixels.is_null() {
            return Err(sdl_error());
        }
        Ok(self.pixels)
    }

    /// What was drawn, onto the screen: copied into a buffer the compositor
    /// is not holding, attached and committed. A frame with no buffer free is
    /// dropped; the painter draws again on the next.
    fn present(&mut self) {
        // SAFETY: the surface is live and ours; SDL keeps its fields current.
        let (width, height, pitch, from) = unsafe {
            let p = &*self.pixels;
            (p.w as u32, p.h as u32, p.pitch as usize, p.pixels.cast::<u8>())
        };
        let handle = self.layer.queue.handle();
        let free = match self.buffers.iter().position(|b| !b.busy.load(Ordering::Relaxed)) {
            Some(at) => at,
            None if self.buffers.len() < BUFFERS_MOST => match Buffer::new(&self.shm, &handle, width, height)
            {
                Ok(buffer) => {
                    self.buffers.push(buffer);
                    self.buffers.len() - 1
                }
                Err(why) => {
                    say!("no shared-memory buffer: {why}");
                    return;
                }
            },
            None => return,
        };
        let buffer = &self.buffers[free];
        let row = width as usize * 4;
        // SAFETY: both are at least `height` rows: SDL's of `pitch` bytes,
        // ours of `row`, and `row <= pitch`. They do not overlap.
        unsafe {
            for y in 0..height as usize {
                std::ptr::copy_nonoverlapping(from.add(y * pitch), buffer.map.add(y * row), row);
            }
        }
        buffer.busy.store(true, Ordering::Relaxed);
        if let Some(surface) = &self.layer.own {
            surface.attach(Some(&buffer.buffer), 0, 0);
            surface.damage(0, 0, width as i32, height as i32);
            surface.commit();
        }
        let _ = self.layer.connection.flush();
    }
}

impl Drop for Shm {
    fn drop(&mut self) {
        self.buffers.clear();
        if !self.pixels.is_null() {
            // SAFETY: ours, destroyed once, after the renderer that drew on it.
            unsafe { SDL_DestroySurface(self.pixels) };
        }
    }
}

// --- X11 -------------------------------------------------------------------------

/// A 32-bit TrueColor visual on the default screen, for a window with alpha.
fn argb_visual() -> Option<u32> {
    let (connection, screen) = RustConnection::connect(None).ok()?;
    let screen = connection.setup().roots.get(screen)?;
    screen
        .allowed_depths
        .iter()
        .filter(|depth| depth.depth == 32)
        .flat_map(|depth| &depth.visuals)
        .find(|visual| visual.class == VisualClass::TRUE_COLOR)
        .map(|visual| visual.visual_id)
}

/// Whether the X server has a GLX fbconfig on `visual`, asked over the wire.
/// SDL's GL renderer makes its context on the visual it was given without
/// asking whether any config has it.
fn glx_offers(visual: u32) -> bool {
    let Ok((connection, screen)) = RustConnection::connect(None) else {
        return false;
    };
    let Ok(cookie) = connection.glx_get_fb_configs(screen as u32) else {
        return false;
    };
    cookie
        .reply()
        .is_ok_and(|reply| has_glx_visual(&reply.property_list, reply.num_properties, visual))
}

/// GLX_VISUAL_ID among an fbconfig list's (attribute, value) pairs.
fn has_glx_visual(properties: &[u32], per_config: u32, visual: u32) -> bool {
    const GLX_VISUAL_ID: u32 = 0x800B;
    let pairs = (per_config as usize).max(1) * 2;
    properties.chunks(pairs).any(|config| {
        config
            .as_chunks::<2>()
            .0
            .iter()
            .any(|&[key, value]| key == GLX_VISUAL_ID && value == visual)
    })
}

/// A connection of our own to the X server SDL's window is on: properties,
/// shapes and stacking are anybody's to set on a window they can name.
struct X11 {
    connection: RustConnection,
    window: u32,
    raised_at: Option<Instant>,
}

impl X11 {
    fn new(window: u32) -> Option<Self> {
        let (connection, _) = RustConnection::connect(None).ok()?;
        Some(Self {
            connection,
            window,
            raised_at: None,
        })
    }

    /// gamescope's overlay slot.
    fn claim_gamescope_slot(&self) {
        let claimed = (|| -> Result<(), Box<dyn std::error::Error>> {
            let atom = self
                .connection
                .intern_atom(false, b"GAMESCOPE_EXTERNAL_OVERLAY")?
                .reply()?
                .atom;
            self.connection.change_property32(
                PropMode::REPLACE,
                self.window,
                atom,
                AtomEnum::CARDINAL,
                &[1],
            )?;
            // A round trip: SDL maps the window on a connection of its own next.
            self.connection.get_input_focus()?.reply()?;
            Ok(())
        })();
        if let Err(error) = claimed {
            say!("gamescope's overlay slot: {error}");
        }
    }

    /// Clicks go through: an input shape with nothing in it.
    fn let_input_through(&self) {
        let _ = self.connection.shape_rectangles(
            shape::SO::SET,
            shape::SK::INPUT,
            ClipOrdering::UNSORTED,
            self.window,
            0,
            0,
            &[],
        );
        let _ = self.connection.flush();
    }

    /// Override-redirect windows stack by who was raised last, so a game
    /// that goes fullscreen or raises itself after the bar came down would
    /// cover it. Twice a second rather than every frame: a restack is the X
    /// server's and the compositor's work, and the bar is only ever covered
    /// by something new.
    fn keep_on_top(&mut self) {
        let now = Instant::now();
        if self
            .raised_at
            .is_some_and(|at| now - at < Duration::from_millis(500))
        {
            return;
        }
        self.raised_at = Some(now);
        let aux = ConfigureWindowAux::new().stack_mode(StackMode::ABOVE);
        let _ = self.connection.configure_window(self.window, &aux);
        let _ = self.connection.flush();
    }
}

// --- the window -------------------------------------------------------------------

/// The bar's window, open.
pub struct Overlay {
    kind: Kind,
    window: *mut SDL_Window,
    renderer: *mut SDL_Renderer,
    screen_height: i32,
    /// In pixels, worked out once, where the window is bigger than the bar.
    bar_height: f32,
    vsync: bool,
    layer: Option<LayerSurface>,
    /// Drawing in software on a layer surface of our own, instead of SDL's window.
    shm: Option<Shm>,
    x11: Option<X11>,
    /// Each drawing at each height it has been drawn at, and its width:
    /// rasterised once. A pad's is a white silhouette, tinted per seat; a
    /// console's (the rebind's, `true`) is in its own colours.
    textures: HashMap<(u8, u32, bool), (*mut SDL_Texture, u32)>,
    /// Each line of words at each size, white coverage to be tinted, and its
    /// width and height. Bounded: a label that changes every frame (a count)
    /// must not grow this for the length of a game.
    words: HashMap<(String, u32), (*mut SDL_Texture, u32, u32)>,
    /// Scratch for a reveal's triangles, kept so a frame allocates nothing.
    swept: Vec<[f32; 2]>,
    vertices: Vec<SDL_Vertex>,
}

impl fmt::Debug for Overlay {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Overlay")
            .field("kind", &self.kind)
            .field("vsync", &self.vsync)
            .finish_non_exhaustive()
    }
}

/// SDL_GetError, copied.
fn sdl_error() -> String {
    // SAFETY: SDL_GetError never returns null.
    unsafe { CStr::from_ptr(SDL_GetError()) }
        .to_string_lossy()
        .into_owned()
}

impl Overlay {
    /// The window, or why there is none -- in which case the painter exits
    /// and the kill switch carries on without a bar.
    pub fn open() -> Result<Self, NoOverlay> {
        Self::open_as(choose(), &Place::Anywhere)
    }

    /// [`open`](Self::open), the way in already chosen, over the game's
    /// window where `place` says and this is a layer surface.
    pub fn open_as(kind: Kind, place: &Place) -> Result<Self, NoOverlay> {
        let spot = match place {
            Place::Over(spot) if kind == Kind::LayerShell => Some(spot),
            _ => None,
        };
        let fail = |why: String| NoOverlay { kind, why };
        if kind == Kind::Gamescope {
            let display = gamescope_display();
            say!("gamescope overlay on display {display}");
            // SAFETY: the painter is one thread, and nothing has read the
            // environment for X11 yet: SDL is not initialised.
            unsafe { std::env::set_var("DISPLAY", display) };
        }
        // SAFETY: SDL is used from this one thread; every pointer below is
        // SDL's own or a C string literal.
        unsafe {
            let driver = if kind == Kind::LayerShell {
                c"wayland"
            } else {
                c"x11"
            };
            SDL_SetHint(SDL_HINT_VIDEO_DRIVER, driver.as_ptr());
            if kind == Kind::X11 {
                SDL_SetHint(SDL_HINT_X11_FORCE_OVERRIDE_REDIRECT, c"1".as_ptr());
                // SDL picks an ARGB visual for GL alone: on the software
                // renderer (Xwayland under a pixman cage) the
                // clear part of the panel came out opaque black.
                if let Some(visual) = argb_visual()
                    && let Ok(id) = std::ffi::CString::new(visual.to_string())
                {
                    SDL_SetHint(SDL_HINT_VIDEO_X11_WINDOW_VISUALID, id.as_ptr());
                    if !glx_offers(visual) {
                        say!("no GLX config on visual {visual:#x}; drawing in software");
                        SDL_SetHint(SDL_HINT_RENDER_DRIVER, c"software".as_ptr());
                    }
                }
            }
            if !SDL_InitSubSystem(SDL_INIT_VIDEO) {
                return Err(fail(sdl_error()));
            }
            let mut overlay = Self {
                kind,
                window: std::ptr::null_mut(),
                renderer: std::ptr::null_mut(),
                screen_height: 800,
                bar_height: 0.0,
                vsync: false,
                layer: None,
                shm: None,
                x11: None,
                textures: HashMap::new(),
                words: HashMap::new(),
                swept: Vec::new(),
                vertices: Vec::new(),
            };
            let mut screen = SDL_Rect {
                x: 0,
                y: 0,
                w: 1280,
                h: 800,
            };
            SDL_GetDisplayBounds(SDL_GetPrimaryDisplay(), &mut screen);
            if kind == Kind::Gamescope {
                screen = gamescope_screen(screen);
            }
            // The window is the screen the bar and the panel are sized for.
            if let Some(spot) = spot {
                screen = SDL_Rect {
                    x: 0,
                    y: 0,
                    w: spot.rect.w,
                    h: spot.rect.h,
                };
            }
            overlay.screen_height = screen.h;
            let bar = bar_height(screen.h) as i64;
            // The window is as tall as a rebind's panel, not the bar: the
            // panel has to have somewhere to come down into. What is not
            // drawn on is clear, and takes no input.
            let panel = panel_height(screen.h) as i64;

            let props = SDL_CreateProperties();
            SDL_SetStringProperty(
                props,
                SDL_PROP_WINDOW_CREATE_TITLE_STRING,
                c"gotg overlay".as_ptr(),
            );
            for flag in [
                SDL_PROP_WINDOW_CREATE_TRANSPARENT_BOOLEAN,
                SDL_PROP_WINDOW_CREATE_BORDERLESS_BOOLEAN,
                SDL_PROP_WINDOW_CREATE_ALWAYS_ON_TOP_BOOLEAN,
                SDL_PROP_WINDOW_CREATE_UTILITY_BOOLEAN,
            ] {
                SDL_SetBooleanProperty(props, flag, true);
            }
            SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_FOCUSABLE_BOOLEAN, false);
            // Mapped only once it is gamescope's overlay: mapped before, it is a
            // full-screen window on Steam's server and gamescope moves focus to it.
            if kind == Kind::Gamescope {
                SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_HIDDEN_BOOLEAN, true);
            }
            if kind == Kind::LayerShell {
                SDL_SetBooleanProperty(
                    props,
                    SDL_PROP_WINDOW_CREATE_WAYLAND_SURFACE_ROLE_CUSTOM_BOOLEAN,
                    true,
                );
                SDL_SetBooleanProperty(props, SDL_PROP_WINDOW_CREATE_HIGH_PIXEL_DENSITY_BOOLEAN, true);
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, i64::from(screen.w));
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, panel);
            } else {
                // gamescope paints its overlay at the output's size and
                // origin, as mangoapp's is -- `screen` is the output there,
                // which may be bigger than the X screen the window is on;
                // elsewhere the window is the bar's strip.
                let height = if kind == Kind::Gamescope {
                    i64::from(screen.h)
                } else {
                    panel
                };
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_X_NUMBER, i64::from(screen.x));
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_Y_NUMBER, i64::from(screen.y));
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_WIDTH_NUMBER, i64::from(screen.w));
                SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_HEIGHT_NUMBER, height);
            }
            overlay.window = SDL_CreateWindowWithProperties(props);
            SDL_DestroyProperties(props);
            if overlay.window.is_null() {
                return Err(fail(sdl_error()));
            }

            overlay.renderer = SDL_CreateRenderer(overlay.window, std::ptr::null());
            // No GPU userspace this program can load (a nix build on SteamOS
            // run without the package's foreign-GL script), or no memory left
            // on the GPU: software draws a strip of flat shapes in well under
            // a frame. On X11 into SDL's window; SDL's Wayland backend has no
            // framebuffer without EGL, so there into wl_shm buffers of ours.
            if overlay.renderer.is_null() && kind == Kind::LayerShell {
                let why = sdl_error();
                say!("no renderer for the window ({why}); drawing in software on shared memory");
                SDL_DestroyWindow(overlay.window);
                overlay.window = std::ptr::null_mut();
                let shm = Shm::new(panel as u32, spot)
                    .map_err(|e| fail(format!("{why}; and no shared-memory surface: {e}")))?;
                overlay.shm = Some(shm);
                overlay.follow_the_compositor();
                if overlay.renderer.is_null() {
                    return Err(fail(format!("{why}; and no software renderer: {}", sdl_error())));
                }
                return Ok(overlay);
            }
            if overlay.renderer.is_null() {
                overlay.renderer = SDL_CreateRenderer(overlay.window, SDL_SOFTWARE_RENDERER);
            }
            if overlay.renderer.is_null() {
                return Err(fail(sdl_error()));
            }
            SDL_SetRenderDrawBlendMode(overlay.renderer, SDL_BLENDMODE_BLEND);
            // On the panel's beat, where the driver will: the slide is the one
            // thing here that moves, and a slide timed by a sleep steps.
            overlay.vsync = SDL_SetRenderVSync(overlay.renderer, 1);

            let window_props = SDL_GetWindowProperties(overlay.window);
            let x11_window = || {
                let id = SDL_GetNumberProperty(window_props, SDL_PROP_WINDOW_X11_WINDOW_NUMBER, 0);
                u32::try_from(id).ok().filter(|&id| id != 0).and_then(X11::new)
            };
            match kind {
                Kind::Gamescope => {
                    // gamescope's window is the whole screen: the bar is sized for it.
                    overlay.bar_height = bar_height(screen.h);
                    overlay.x11 = x11_window();
                    if let Some(x11) = &overlay.x11 {
                        x11.claim_gamescope_slot();
                    }
                    SDL_ShowWindow(overlay.window);
                }
                Kind::LayerShell => {
                    let display = SDL_GetPointerProperty(
                        window_props,
                        SDL_PROP_WINDOW_WAYLAND_DISPLAY_POINTER,
                        std::ptr::null_mut(),
                    );
                    let surface = SDL_GetPointerProperty(
                        window_props,
                        SDL_PROP_WINDOW_WAYLAND_SURFACE_POINTER,
                        std::ptr::null_mut(),
                    );
                    if display.is_null() || surface.is_null() {
                        return Err(fail("SDL gave no Wayland surface".into()));
                    }
                    let layer = LayerSurface::new(display, surface, panel as u32, spot).map_err(fail)?;
                    overlay.layer = Some(layer);
                    overlay.follow_the_compositor();
                }
                Kind::X11 => {
                    overlay.bar_height = bar as f32;
                    overlay.x11 = x11_window();
                    if let Some(x11) = &mut overlay.x11 {
                        x11.let_input_through();
                        x11.keep_on_top();
                    }
                }
            }
            Ok(overlay)
        }
    }

    /// Which X window and server it is on, for a log read away from the screen.
    pub fn where_shown(&self) -> String {
        match &self.x11 {
            Some(x11) => format!(
                " window=0x{:x} on DISPLAY={}",
                x11.window,
                std::env::var("DISPLAY").unwrap_or_default()
            ),
            None => String::new(),
        }
    }

    pub fn kind(&self) -> Kind {
        self.kind
    }

    /// Which SDL renderer draws it: "software" is the fallback where no GPU
    /// userspace could be loaded.
    pub fn renderer_name(&self) -> String {
        // SAFETY: the renderer is live; SDL's name is a static string or null.
        let name = unsafe { SDL_GetRendererName(self.renderer) };
        if name.is_null() {
            return "none".into();
        }
        // SAFETY: non-null and NUL-terminated.
        unsafe { CStr::from_ptr(name) }.to_string_lossy().into_owned()
    }

    /// Whether presenting waits for the panel. Where it does not, the painter
    /// paces itself, or it would draw as fast as the driver lets it.
    pub fn vsync(&self) -> bool {
        self.vsync
    }

    /// A layer surface's width is the compositor's to say, and a custom
    /// surface is told nothing about it: SDL is told here.
    fn follow_the_compositor(&mut self) {
        if self.shm.is_some() {
            let Some((width, _)) = self.shm.as_mut().and_then(|shm| shm.layer.pump()) else {
                return;
            };
            let panel = panel_height(self.screen_height) as u32;
            self.forget_textures();
            // SAFETY: the renderer is ours, its textures gone, destroyed
            // before the pixels it drew on; the new one draws on live ones.
            unsafe {
                if !self.renderer.is_null() {
                    SDL_DestroyRenderer(self.renderer);
                }
                self.renderer = match self.shm.as_mut().map(|shm| shm.resize(width, panel)) {
                    Some(Ok(pixels)) => SDL_CreateSoftwareRenderer(pixels),
                    None => std::ptr::null_mut(),
                    Some(Err(why)) => {
                        say!("no surface to draw on: {why}");
                        std::ptr::null_mut()
                    }
                };
                if !self.renderer.is_null() {
                    SDL_SetRenderDrawBlendMode(self.renderer, SDL_BLENDMODE_BLEND);
                }
            }
            return;
        }
        let Some((width, _)) = self.layer.as_mut().and_then(LayerSurface::pump) else {
            return;
        };
        let panel = panel_height(self.screen_height) as c_int;
        // SAFETY: the window is live.
        unsafe { SDL_SetWindowSize(self.window, width as c_int, panel) };
    }

    /// Follow the game's window in place; false on another output (a layer
    /// surface's is fixed) or off a window, where the painter reopens.
    pub fn follow(&mut self, spot: &Spot) -> bool {
        let layer = match (&mut self.layer, &mut self.shm) {
            (Some(layer), _) => layer,
            (None, Some(shm)) => &mut shm.layer,
            (None, None) => return false,
        };
        if layer.spot.as_ref().is_none_or(|now| now.output != spot.output) {
            return false;
        }
        if let Err(why) = layer.follow(spot, panel_height(spot.rect.h) as u32) {
            say!("could not follow the game's window: {why}");
            return false;
        }
        self.screen_height = spot.rect.h;
        self.follow_the_compositor();
        true
    }

    /// The surface's width in pixels, and the bar's and a rebind's panel's
    /// heights on it. On layer-shell the surface is the panel, so both come
    /// from its height in pixels however the output is scaled -- read live,
    /// since the compositor decides it.
    pub fn size(&self) -> (i32, f32, f32) {
        let (mut width, mut height): (c_int, c_int) = (0, 0);
        // SAFETY: the renderer is live and the pointers are to locals.
        unsafe { SDL_GetRenderOutputSize(self.renderer, &mut width, &mut height) };
        let logical_bar = bar_height(self.screen_height);
        let logical_panel = panel_height(self.screen_height);
        if self.kind == Kind::LayerShell {
            let scale = height as f32 / logical_panel;
            (width, logical_bar * scale, height as f32)
        } else {
            let scale = self.bar_height / logical_bar;
            (width, self.bar_height, logical_panel * scale)
        }
    }

    /// Whether the compositor has taken the surface away.
    pub fn closed(&self) -> bool {
        self.layer.as_ref().is_some_and(|layer| layer.state.closed)
            || self.shm.as_ref().is_some_and(|shm| shm.layer.state.closed)
    }

    /// Every texture made on the renderer, before it goes.
    fn forget_textures(&mut self) {
        // SAFETY: each texture is ours, destroyed once, before the maps forget it.
        unsafe {
            for (texture, _) in self.textures.values() {
                SDL_DestroyTexture(*texture);
            }
            for (texture, _, _) in self.words.values() {
                SDL_DestroyTexture(*texture);
            }
        }
        self.textures.clear();
        self.words.clear();
    }

    /// Flat shapes, as SDL triangles with their colours.
    fn draw_mesh(&self, mesh: &Mesh) {
        if mesh.vertices.is_empty() || mesh.indices.is_empty() {
            return;
        }
        // SAFETY: the renderer is live; the vertex and index slices outlive
        // the call, and their strides and counts are their own.
        unsafe {
            let stride = std::mem::size_of::<Vertex>() as c_int;
            let first = mesh.vertices.as_ptr();
            SDL_RenderGeometryRaw(
                self.renderer,
                std::ptr::null_mut(),
                (&raw const (*first).x).cast::<f32>(),
                stride,
                (&raw const (*first).colour).cast::<SDL_FColor>(),
                stride,
                std::ptr::null(),
                0,
                mesh.vertices.len() as c_int,
                mesh.indices.as_ptr().cast::<c_void>(),
                mesh.indices.len() as c_int,
                std::mem::size_of::<i32>() as c_int,
            );
        }
    }

    /// A drawing as a texture at this height, made the first time it is asked
    /// for. None where it cannot be drawn: the bar carries on without it.
    fn texture(&mut self, icon: u8, height: u32, picture: bool) -> Option<(*mut SDL_Texture, u32)> {
        if let Some(&found) = self.textures.get(&(icon, height, picture)) {
            return Some(found);
        }
        let (width, pixels) = if picture {
            consoles::picture(usize::from(icon), height)?
        } else {
            icons::silhouette(icon, height).or_else(|| icons::silhouette(icons::FALLBACK, height))?
        };
        // SAFETY: the renderer is live; the pixels are `width` x `height`
        // RGBA, `width * 4` bytes a row, and outlive the upload.
        let texture = unsafe {
            let texture = SDL_CreateTexture(
                self.renderer,
                SDL_PIXELFORMAT_RGBA32,
                SDL_TEXTUREACCESS_STATIC,
                width as c_int,
                height as c_int,
            );
            if texture.is_null() {
                return None;
            }
            SDL_UpdateTexture(
                texture,
                std::ptr::null(),
                pixels.as_ptr().cast(),
                (width * 4) as c_int,
            );
            SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND);
            texture
        };
        self.textures.insert((icon, height, picture), (texture, width));
        Some((texture, width))
    }

    /// A line of words as a texture, made the first time it is asked for.
    fn words_texture(&mut self, text: &str, size: u32) -> Option<(*mut SDL_Texture, u32, u32)> {
        let key = (text.to_owned(), size);
        if let Some(&found) = self.words.get(&key) {
            return Some(found);
        }
        if self.words.len() >= WORDS_KEPT {
            // SAFETY: each texture is ours, destroyed once, before the map forgets it.
            for (texture, _, _) in self.words.values() {
                unsafe { SDL_DestroyTexture(*texture) };
            }
            self.words.clear();
        }
        let mask = text::render(text, size as f32);
        if mask.width == 0 {
            return None;
        }
        let pixels: Vec<u8> = mask.coverage.iter().flat_map(|&c| [255, 255, 255, c]).collect();
        // SAFETY: the renderer is live; the pixels are width x height RGBA,
        // width * 4 bytes a row, and outlive the upload.
        let texture = unsafe {
            let texture = SDL_CreateTexture(
                self.renderer,
                SDL_PIXELFORMAT_RGBA32,
                SDL_TEXTUREACCESS_STATIC,
                mask.width as c_int,
                mask.height as c_int,
            );
            if texture.is_null() {
                return None;
            }
            SDL_UpdateTexture(
                texture,
                std::ptr::null(),
                pixels.as_ptr().cast(),
                (mask.width * 4) as c_int,
            );
            SDL_SetTextureBlendMode(texture, SDL_BLENDMODE_BLEND);
            texture
        };
        self.words.insert(key, (texture, mask.width, mask.height));
        Some((texture, mask.width, mask.height))
    }

    fn draw_label(&mut self, label: &Label) {
        let size = label.size.round().max(4.0) as u32;
        let Some((texture, w, h)) = self.words_texture(&label.text, size) else {
            return;
        };
        let (w, h) = (w as f32, h as f32);
        let left = match label.align {
            Align::Left => label.x,
            Align::Centre => label.x - w / 2.0,
            Align::Right => label.x - w,
        };
        let byte = |channel: f32| (channel.clamp(0.0, 1.0) * 255.0).round() as u8;
        let c = label.colour;
        let rect = SDL_FRect {
            x: left.round(),
            y: (label.y - h / 2.0).round(),
            w,
            h,
        };
        // SAFETY: the renderer and texture are live; the rect is a local.
        unsafe {
            SDL_SetTextureColorMod(texture, byte(c.r), byte(c.g), byte(c.b));
            SDL_SetTextureAlphaMod(texture, byte(c.a));
            SDL_RenderTexture(self.renderer, texture, std::ptr::null(), &rect);
        }
    }

    /// One pad's drawing: the dim copy where it is not yet revealed, then the
    /// swept part in its seat's colour.
    fn draw_sprite(&mut self, sprite: &Sprite) {
        let height = sprite.height.round().max(1.0) as u32;
        let Some((texture, width)) = self.texture(sprite.icon, height, sprite.picture) else {
            return;
        };
        let (w, h) = (width as f32, height as f32);
        let (left, top) = ((sprite.cx - w / 2.0).round(), (sprite.cy - h / 2.0).round());
        let byte = |channel: f32| (channel.clamp(0.0, 1.0) * 255.0).round() as u8;
        // SAFETY: the renderer and texture are live; the rect and vertices
        // are locals and scratch owned here, alive for each call.
        unsafe {
            if sprite.revealed < 1.0 {
                let under = sprite.under;
                SDL_SetTextureColorMod(texture, byte(under.r), byte(under.g), byte(under.b));
                SDL_SetTextureAlphaMod(texture, byte(under.a));
                let whole = SDL_FRect {
                    x: left,
                    y: top,
                    w,
                    h,
                };
                SDL_RenderTexture(self.renderer, texture, std::ptr::null(), &whole);
            }
            // The vertex colour does the tinting from here.
            SDL_SetTextureColorMod(texture, 255, 255, 255);
            SDL_SetTextureAlphaMod(texture, 255);
        }
        self.swept.clear();
        wedge(left, top, w, h, sprite.revealed, &mut self.swept);
        if self.swept.is_empty() {
            return;
        }
        let Colour { r, g, b, a } = sprite.colour;
        self.vertices.clear();
        self.vertices.extend(self.swept.iter().map(|&[x, y]| SDL_Vertex {
            position: SDL_FPoint { x, y },
            color: SDL_FColor { r, g, b, a },
            tex_coord: SDL_FPoint {
                x: (x - left) / w,
                y: (y - top) / h,
            },
        }));
        // SAFETY: as above; the vertex slice outlives the call.
        unsafe {
            SDL_RenderGeometry(
                self.renderer,
                texture,
                self.vertices.as_ptr(),
                self.vertices.len() as c_int,
                std::ptr::null(),
                0,
            );
        }
    }

    /// One frame: cleared to nothing, the bar, the pads' drawings, what goes
    /// over them, presented.
    pub fn draw(&mut self, drawing: &Drawing) {
        self.follow_the_compositor();
        if self.closed() || self.renderer.is_null() {
            return;
        }
        // SAFETY: the renderer is live.
        unsafe {
            SDL_SetRenderDrawColor(self.renderer, 0, 0, 0, 0);
            SDL_RenderClear(self.renderer);
        }
        self.draw_mesh(&drawing.under);
        for sprite in &drawing.sprites {
            self.draw_sprite(sprite);
        }
        self.draw_mesh(&drawing.lines);
        self.draw_mesh(&drawing.over);
        for label in &drawing.labels {
            self.draw_label(label);
        }
        // SAFETY: the renderer is live.
        unsafe { SDL_RenderPresent(self.renderer) };
        if let Some(shm) = &mut self.shm {
            shm.present();
        }
        if self.kind == Kind::X11
            && let Some(x11) = &mut self.x11
        {
            x11.keep_on_top();
        }
    }
}

impl Drop for Overlay {
    fn drop(&mut self) {
        self.layer = None;
        self.x11 = None;
        self.forget_textures();
        // SAFETY: each is SDL's, destroyed once: textures before their
        // renderer, the renderer before its window or pixels.
        unsafe {
            if !self.renderer.is_null() {
                SDL_DestroyRenderer(self.renderer);
            }
            self.shm = None;
            if !self.window.is_null() {
                SDL_DestroyWindow(self.window);
            }
            SDL_QuitSubSystem(SDL_INIT_VIDEO);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Kind, follows};

    #[test]
    fn only_a_layer_surface_on_sway_over_a_game_follows_its_window() {
        let sock = Some("/run/user/1000/sway-ipc.sock");
        assert!(follows(Kind::LayerShell, sock, Some(42)));
        // A Deck's Game Mode and cage: as they always were, sway or not.
        for kind in [Kind::Gamescope, Kind::X11] {
            assert!(!follows(kind, sock, Some(42)), "{kind}");
        }
        // KWin, Hyprland: no sway socket.
        assert!(!follows(Kind::LayerShell, None, Some(42)));
        assert!(!follows(Kind::LayerShell, Some(""), Some(42)));
        // Beside the picker: no game.
        assert!(!follows(Kind::LayerShell, sock, None));
    }

    #[test]
    fn a_streamed_gamescope_takes_its_own_display() {
        let steam = || ":0".to_owned();
        assert_eq!(
            super::gamescope_display_of(true, Some(":1".to_owned()), steam),
            ":1"
        );
        assert_eq!(
            super::gamescope_display_of(false, Some(":1".to_owned()), steam),
            ":0"
        );
        assert_eq!(super::gamescope_display_of(true, None, steam), ":0");
    }

    use super::*;

    #[test]
    fn a_visual_is_drawable_with_gl_only_where_an_fbconfig_names_it() {
        // Two configs of two (attribute, value) pairs: GLX_VISUAL_ID is 0x800B.
        let list = [0x8011, 1, 0x800B, 0x21, 0x8011, 2, 0x800B, 0x5a];
        assert!(has_glx_visual(&list, 2, 0x5a));
        assert!(
            !has_glx_visual(&list, 2, 0x2),
            "a value under another attribute is not a visual"
        );
        assert!(!has_glx_visual(&list, 2, 0x99));
        assert!(
            !has_glx_visual(&[], 0, 0x21),
            "node3's Xwayland: no configs at all"
        );
    }

    #[test]
    fn steams_display_is_read_off_its_environment() {
        assert_eq!(
            display_in(b"HOME=/home/deck\0DISPLAY=:0\0XDG_SESSION_TYPE=x11\0").as_deref(),
            Some(":0")
        );
        assert_eq!(display_in(b"HOME=/home/deck\0"), None, "no DISPLAY");
        assert_eq!(display_in(b"DISPLAY=\0"), None, "an empty one");
        assert_eq!(display_in(b"DISPLAY=:0 \x1b[2J\0"), None, "nothing odd");
    }
}
