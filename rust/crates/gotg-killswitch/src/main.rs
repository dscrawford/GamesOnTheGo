//! gotg-killswitch — hold both shoulders and Start, and the game stops.
//!
//! Emulated games have no Quit menu that a controller can reach. A Switch
//! title wants the Home button, an N64 ROM wants Alt-F4 on a keyboard that is
//! not in the room, and a game that has hung wants neither — so the way out
//! of a session on the couch was "get up and find a keyboard". This is the
//! way out: one chord, the same on every pad, that no game uses for anything.
//!
//!   both shoulders (or both triggers) + Start, held for three seconds
//!
//! It watches rather than intercepts. SDL reads controllers through evdev,
//! and several processes can read one device at once, so this sees the pad
//! without taking anything from the emulator — which is what makes it work
//! with every emulator rather than with the ones we could patch. It asks SDL
//! because the emulators ask SDL: "the left shoulder" is a per-model fact.
//!
//! It also draws the bar over the game (see `painter`), for the exit hold and
//! for a pad holding to join danstick.

use std::ffi::CStr;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use gotg_killswitch::bar::Bar;
use gotg_killswitch::bindings;
use gotg_killswitch::borrowing::Borrowing;
use gotg_killswitch::chords::{Holds, NativeHolds, Round};
use gotg_killswitch::clones;
use gotg_killswitch::configure::Filed;
use gotg_killswitch::consoles::{self, CONSOLES};
use gotg_killswitch::contain::{self, Scope};
use gotg_killswitch::driver::{MenuDriver, Opening, Step};
use gotg_killswitch::forgetting;
use gotg_killswitch::frame::{Frame, ROWS_MAX, Saying};
use gotg_killswitch::keyboard::Keyboard;
use gotg_killswitch::killswitch::Input;
use gotg_killswitch::leaving::{self, Leave};
use gotg_killswitch::listeners::Listeners;
use gotg_killswitch::loading;
use gotg_killswitch::menu::{Focused, GUEST};
use gotg_killswitch::overlay;
use gotg_killswitch::padlink::Link;
use gotg_killswitch::painter::{self, Painter, Surface};
use gotg_killswitch::pressing::Held;
use gotg_killswitch::procstat;
use gotg_killswitch::rebind::Rebind;
use gotg_killswitch::say;
use gotg_killswitch::states::Spec;
use gotg_killswitch::steam_overlay::{self, Gate, Say};
use gotg_killswitch::steam_overlay_x11::Watcher;
use gotg_killswitch::stream;
use gotg_killswitch::views;
use gotg_killswitch::{icons, paddles};
use sdl3_sys::everything::*;

const DEFAULT_HOLD_MS: u64 = 3000;
/// How long the game gets to put itself away — write its save, flush its
/// config — before it is killed outright. A hung emulator is the reason
/// somebody reached for this, so the wait is bounded.
const DEFAULT_GRACE_MS: u64 = 5000;
/// Ten times a second. The hold is three seconds, so this is finer than the
/// feature can notice — and on a handheld the cost of this loop is not the
/// work but the wakeup, every one of which keeps a core out of deeper idle.
const DEFAULT_POLL_MS: u64 = 100;
/// The longest a quiet loop waits between looks at the pads.
const POLL_MS_MAX: u64 = 1000;
/// How long the finished ring stays up before the game goes, so the last
/// thing seen is the switch firing rather than the picture vanishing.
const LINGER_MS: u64 = 400;
/// Quick enough not to be in the way, slow enough to read as arriving.
const SLIDE_SECONDS: f64 = 0.22;
/// How often a frame is worked out while something on the bar moves. The
/// painter draws only what is new, so a bar standing still costs nothing.
const FRAME_MS: u64 = 16;
/// Past halfway is "pulled". A trigger's rest is not always a clean zero, and
/// nobody holds a trigger at 40% for three seconds by accident.
const TRIGGER_ON: i16 = 16384;
/// Closing the menu, the bar goes up over this long.
const MENU_CLOSE_SECONDS: f64 = 1.0;
/// The longest the saves are waited on after the menu's Exit.
const SAVE_SECONDS: f64 = 60.0;

static STOP: AtomicBool = AtomicBool::new(false);
/// SIGUSR1: the menu's Exit, asked for from outside (`gotg stream end`).
static EXIT: AtomicBool = AtomicBool::new(false);

extern "C" fn on_signal(_: libc::c_int) {
    STOP.store(true, Ordering::Relaxed);
}

extern "C" fn on_exit_signal(_: libc::c_int) {
    EXIT.store(true, Ordering::Relaxed);
}

const USAGE: &str =
    "usage: gotg-killswitch --pid <pid> [--platform P] [--game KEY] [--attr KEY] [--hold-ms N] [--grace-ms N] [--poll-ms N]
                       [--quiet] [--no-overlay] [--overlay-only] [--relay] [--stream-seats N]
                       [--saves ENV --client PATH] [--states SPEC] [--leave FILE]
       gotg-killswitch --output    the size the overlay takes under gamescope, and why
       gotg-killswitch --apply <settings.json> <id>=<value>...
                                   carry settings out as the menu does, and read them back

Watches every controller SDL can see. When both shoulders (or both
triggers) and Start are held together for the hold time, the process
is asked to stop, and killed if it will not. Exits on its own when
that process is gone.

Both shoulders and Select, held half a second, bring the menu down for that
controller's player: the seated controllers (A rebinds one, A held
moves it to another seat), the game's controller for everybody to try
their buttons on (A starts the owner's own test, Select held half a
second ends it), for a game of its own saves played from `gotg play`
(GOTG_SESSION_DIR) a save to load (A lists them, A on one asks, A held
half a second loads it: the game starts again on it, everybody still
seated), and Exit (A held half a second) -- which stops the game
and, with --saves and --client, runs `CLIENT saves push ENV` on the way
out. B held half a second closes it. SIGUSR1 is that Exit, from outside.

--leave FILE is a picker waiting on the game: the menu offers Back to GOTG
above Exit, the stop chord means Back, and the way out taken (`back` or
`exit`) is written to FILE, held locked until the saves are pushed.

While Steam's overlay or menu is up (under gamescope; GOTG_OVERLAY_STEAM_FILE=PATH
stands in for it: the file existing is the overlay up) every seated pad is
held back from the game (danstick's `hold`) and none of the above answers --
not while the game starts or a save is loaded (no game window gives Steam
the input), and for no more than GOTG_STEAM_HOLD_SECONDS (60) at a time.

A bar comes down over the game while the hold runs, and while a
controller is holding a button to join danstick -- unless --no-overlay
says otherwise.

--overlay-only is the bar and nothing else, for beside something that
is not a game (the picker): no chord stops it and none rebinds.

--relay is a stream host's: no picture, no chord, no walk. The client
sends pads already seated and mapped; they are seated as they appear, and
SIGUSR1 is still Exit.

--stream-seats N is a stream client's, beside Moonlight: danstick's clones
turn 360 with one per seat while it runs, and go back when it ends.
";

#[derive(Debug)]
struct Options {
    pid: i32,
    hold_ms: u64,
    grace_ms: u64,
    poll_ms: u64,
    quiet: bool,
    draw: bool,
    /// The game's platform, for which controller the rebind draws and which
    /// danstick layout it walks.
    platform: String,
    /// The game's own key, for a port whose buttons are its own and not its
    /// console's: its walks are filed under `game:<key>` rather than shared
    /// with every game on the console.
    game: String,
    /// The bar alone: no exit, no rebind. Beside the picker, which has its
    /// own way out and no console to rebind for.
    overlay_only: bool,
    /// A stream host: the client's overlay is the only one (docs/stream-controllers.md).
    relay: bool,
    /// Beside Moonlight: the seats every clone is published for, as 360 pads (borrowing.rs).
    stream_seats: Option<u32>,
    /// The environment whose saves go up when the menu's Exit stops the game,
    /// and the client that pushes them.
    saves: String,
    client: String,
    /// The emulator's save states: slots and hotkeys (states.rs), for the
    /// menu to offer. None without.
    states: Option<Spec>,
    /// Where a waiting picker reads which way out was taken; empty when no
    /// picker waits.
    leave: String,
    /// The game being played, for any console: what Configure files a
    /// walk for this game alone under. Empty when unknown.
    attr: String,
}

/// Digits only. A leading minus is refused rather than wrapped: "--hold-ms
/// -1" parsed as 584 million years would be a kill switch reported as armed
/// that can never fire.
fn number(text: Option<&String>) -> Option<u64> {
    let text = text?;
    if !text.starts_with(|c: char| c.is_ascii_digit()) {
        return None;
    }
    text.parse().ok()
}

fn parse(args: &[String]) -> Result<Options, String> {
    let mut options = Options {
        pid: 0,
        hold_ms: DEFAULT_HOLD_MS,
        grace_ms: DEFAULT_GRACE_MS,
        poll_ms: DEFAULT_POLL_MS,
        quiet: false,
        draw: true,
        platform: String::new(),
        game: String::new(),
        attr: String::new(),
        overlay_only: false,
        relay: false,
        stream_seats: None,
        saves: String::new(),
        client: String::new(),
        states: None,
        leave: String::new(),
    };
    let mut target = 0u64;
    let mut args = args.iter();
    while let Some(arg) = args.next() {
        let slot = match arg.as_str() {
            "--quiet" => {
                options.quiet = true;
                continue;
            }
            "--no-overlay" => {
                options.draw = false;
                continue;
            }
            "--overlay-only" => {
                options.overlay_only = true;
                continue;
            }
            "--stream-seats" => {
                options.stream_seats = Some(
                    number(args.next())
                        .filter(|n| (1..=8).contains(n))
                        .ok_or_else(|| format!("bad argument: {arg}"))? as u32,
                );
                continue;
            }
            "--relay" => {
                options.relay = true;
                options.draw = false;
                continue;
            }
            "--saves" => {
                options.saves = args
                    .next()
                    .filter(|e| {
                        !e.is_empty()
                            && e.len() <= 200
                            && e.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b"-_.".contains(&b))
                    })
                    .ok_or_else(|| format!("bad argument: {arg}"))?
                    .clone();
                continue;
            }
            "--states" => {
                // Not fatal: one typo in an environment's save-state keys must
                // not cost the game its kill switch, only the states row.
                let text = args.next().ok_or_else(|| format!("bad argument: {arg}"))?;
                options.states = Spec::parse(text);
                if options.states.is_none() {
                    say!("save states not understood ({text}); the menu offers none");
                }
                continue;
            }
            "--leave" => {
                options.leave = args
                    .next()
                    .filter(|path| leaving::usable(path))
                    .ok_or_else(|| format!("bad argument: {arg}"))?
                    .clone();
                continue;
            }
            "--client" => {
                options.client = args
                    .next()
                    .filter(|c| c.starts_with('/') && !c.contains('\n'))
                    .ok_or_else(|| format!("bad argument: {arg}"))?
                    .clone();
                continue;
            }
            "--platform" => {
                options.platform = args
                    .next()
                    .filter(|p| {
                        !p.is_empty()
                            && p.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
                    })
                    .ok_or_else(|| format!("bad argument: {arg}"))?
                    .clone();
                continue;
            }
            "--game" | "--attr" => {
                // A name to danstick: no control characters, and short.
                let key = args
                    .next()
                    .filter(|g| {
                        !g.is_empty()
                            && g.len() <= 200
                            && !g.starts_with(['/', '.'])
                            && g.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b"-_./".contains(&b))
                    })
                    .ok_or_else(|| format!("bad argument: {arg}"))?
                    .clone();
                if arg == "--game" {
                    options.game = key;
                } else {
                    options.attr = key;
                }
                continue;
            }
            "--pid" => &mut target,
            "--hold-ms" => &mut options.hold_ms,
            "--grace-ms" => &mut options.grace_ms,
            "--poll-ms" => &mut options.poll_ms,
            _ => return Err(format!("bad argument: {arg}")),
        };
        *slot = number(args.next()).ok_or_else(|| format!("bad argument: {arg}"))?;
    }
    // Not pid 1, and not 0: a group kill of either is a signal to everything
    // this user owns rather than to one game.
    options.pid = i32::try_from(target)
        .ok()
        .filter(|&pid| pid >= 2)
        .ok_or("--pid is required, and is a process to watch")?;
    if options.poll_ms == 0 {
        options.poll_ms = DEFAULT_POLL_MS;
    }
    options.poll_ms = options.poll_ms.min(POLL_MS_MAX);
    Ok(options)
}

/// A controller's name comes off its USB descriptor and lands in a terminal
/// or a log somebody later cats: nothing device-supplied writes live escape
/// sequences into whoever is reading.
fn printable(name: &[u8]) -> String {
    name.iter()
        .map(|&c| if (0x20..0x7f).contains(&c) { c as char } else { '?' })
        .collect()
}

/// The game, pinned by when it started. A pid on its own is a slot: the game
/// exits, the kernel hands the number on, and a watcher that has sat for three
/// hours signals a stranger.
#[derive(Debug)]
struct Game {
    pid: i32,
    started: Option<u64>,
}

impl Game {
    fn same(&self) -> bool {
        match (self.started, procstat::started(self.pid)) {
            (Some(then), Some(now)) => then == now,
            // Never learned it, or cannot read it now: the pid is all there is.
            _ => true,
        }
    }

    /// The process group, when the pid leads one: what a job from a terminal
    /// is, and what catches a helper that double-forked out of the tree.
    /// Not enough on its own -- see `stop`.
    fn signal(&self, signal: libc::c_int) {
        if !self.same() {
            say!("{} is not the game any more; signalling nobody", self.pid);
            return;
        }
        // SAFETY: getpgid and kill take plain integers.
        unsafe {
            let group = libc::getpgid(self.pid);
            // Never kill(-1): "every process this user may signal", which is
            // what a group kill becomes for pid 1.
            if group == self.pid && group > 1 {
                libc::kill(-group, signal);
            } else {
                libc::kill(self.pid, signal);
            }
        }
    }

    /// Politely first: an emulator that takes SIGTERM writes its save, which
    /// is the difference between quitting a game and losing an hour of it.
    ///
    /// The whole tree under the pid, not the pid: the launch's shell became
    /// `danstick-rs exec`, which spawns the game under bwrap rather than
    /// becoming it, so the pid alone was danstick's wrapper -- and stopping
    /// that stopped the daemon and this overlay and left Paper Mario running
    /// on a Deck with nobody watching. `loading::stop_tree_unless` reads the
    /// children off /proc; the group is signalled as well for anything that
    /// forked out of the tree, where the pid leads one. A launch that put
    /// itself in a game scope is stopped by the scope (contain.rs).
    fn stop(&self, grace_ms: u64, poll_ms: u64) {
        say!("kill switch held; stopping {}", self.pid);
        if !self.same() {
            return;
        }
        let abort = || STOP.load(Ordering::Relaxed);
        let stopped = match Scope::of(self.pid) {
            Some(scope) => contain::stop_scope_unless(&scope, self.pid, grace_ms, poll_ms, &abort),
            None => {
                say!("{} is in no game scope; stopping its process tree", self.pid);
                self.signal(libc::SIGTERM);
                loading::stop_tree_unless(self.pid, grace_ms, poll_ms, &abort)
            }
        };
        match stopped {
            loading::Stopped::Gently => say!("stopped"),
            // Asked to go ourselves -- a launcher tidying up, a session
            // ending -- while the game is still writing its save: it keeps
            // its SIGTERM, and is not killed for our leaving.
            loading::Stopped::LeftToIt => say!("asked to go mid-grace; leaving {} its SIGTERM", self.pid),
            loading::Stopped::Killed => {
                say!("it did not go; killed");
                self.signal(libc::SIGKILL);
            }
        }
    }
}

/// One controller being watched.
struct Watched {
    id: SDL_JoystickID,
    pad: *mut SDL_Gamepad,
    /// The exit's hold and the menu's, timed on this pad.
    holds: Holds,
    /// The seat this pad is danstick's clone for; None for a raw pad.
    player: Option<i32>,
    /// SDL's name for it, for the log.
    name: String,
}

#[derive(Default)]
struct Pads(Vec<Watched>);

impl Pads {
    fn open(&mut self, id: SDL_JoystickID, hold_ms: u64, quiet: bool) {
        if self.0.iter().any(|watched| watched.id == id) {
            return;
        }
        // SAFETY: SDL is initialised; the id came from SDL.
        let pad = unsafe { SDL_OpenGamepad(id) };
        if pad.is_null() {
            return;
        }
        // SAFETY: the pad is open; SDL's name is null or a C string it owns.
        let name = unsafe { SDL_GetGamepadName(pad) };
        let name = if name.is_null() {
            String::new()
        } else {
            printable(unsafe { CStr::from_ptr(name) }.to_bytes())
        };
        let name = if name.is_empty() {
            "a controller".to_owned()
        } else {
            name
        };
        if !quiet {
            say!("watching {name}");
        }
        // SAFETY: SDL is initialised; the id came from SDL.
        let guid = unsafe { SDL_GetGamepadGUIDForID(id) };
        self.0.push(Watched {
            id,
            pad,
            holds: Holds::new(hold_ms),
            player: clones::player_of_guid(&guid.data),
            name,
        });
    }

    fn close(&mut self, id: SDL_JoystickID) {
        self.0.retain(|watched| {
            if watched.id == id {
                // SAFETY: opened by `open`, closed once.
                unsafe { SDL_CloseGamepad(watched.pad) };
            }
            watched.id != id
        });
    }
}

impl Drop for Pads {
    fn drop(&mut self) {
        for watched in &self.0 {
            // SAFETY: opened by `open`, closed once.
            unsafe { SDL_CloseGamepad(watched.pad) };
        }
    }
}

/// What one controller is doing. Button or axis, either counts.
///
/// # Safety
/// `pad` is an open gamepad.
unsafe fn read_pad(pad: *mut SDL_Gamepad) -> Input {
    // SAFETY: per this function's contract.
    unsafe {
        Input {
            left: SDL_GetGamepadButton(pad, SDL_GAMEPAD_BUTTON_LEFT_SHOULDER)
                || SDL_GetGamepadAxis(pad, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) >= TRIGGER_ON,
            right: SDL_GetGamepadButton(pad, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER)
                || SDL_GetGamepadAxis(pad, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) >= TRIGGER_ON,
            start: SDL_GetGamepadButton(pad, SDL_GAMEPAD_BUTTON_START),
            back: SDL_GetGamepadButton(pad, SDL_GAMEPAD_BUTTON_BACK),
            a: SDL_GetGamepadButton(pad, SDL_GAMEPAD_BUTTON_SOUTH),
        }
    }
}

/// SDL's buttons by danstick's name for each: they are SDL's element names.
const STANDARD_BUTTONS: [(SDL_GamepadButton, &str); 16] = [
    (SDL_GAMEPAD_BUTTON_SOUTH, "a"),
    (SDL_GAMEPAD_BUTTON_EAST, "b"),
    (SDL_GAMEPAD_BUTTON_WEST, "x"),
    (SDL_GAMEPAD_BUTTON_NORTH, "y"),
    (SDL_GAMEPAD_BUTTON_BACK, "back"),
    (SDL_GAMEPAD_BUTTON_GUIDE, "guide"),
    (SDL_GAMEPAD_BUTTON_START, "start"),
    (SDL_GAMEPAD_BUTTON_LEFT_STICK, "leftstick"),
    (SDL_GAMEPAD_BUTTON_RIGHT_STICK, "rightstick"),
    (SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, "leftshoulder"),
    (SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER, "rightshoulder"),
    (SDL_GAMEPAD_BUTTON_DPAD_UP, "dpup"),
    (SDL_GAMEPAD_BUTTON_DPAD_DOWN, "dpdown"),
    (SDL_GAMEPAD_BUTTON_DPAD_LEFT, "dpleft"),
    (SDL_GAMEPAD_BUTTON_DPAD_RIGHT, "dpright"),
    (SDL_GAMEPAD_BUTTON_MISC1, "misc1"),
];

/// An unseated pad's node (`event9`) and drawing: by ids, then name, then family.
///
/// # Safety
/// `pad` is an open gamepad.
unsafe fn guest_pad(pad: *mut SDL_Gamepad) -> (String, u8) {
    // SAFETY: per this function's contract; SDL's strings are null or its own.
    let (path, name, vendor, product) = unsafe {
        let text = |raw: *const core::ffi::c_char| {
            if raw.is_null() {
                String::new()
            } else {
                printable(CStr::from_ptr(raw).to_bytes())
            }
        };
        (
            text(SDL_GetGamepadPath(pad)),
            text(SDL_GetGamepadName(pad)),
            SDL_GetGamepadVendor(pad),
            SDL_GetGamepadProduct(pad),
        )
    };
    let node = path.rsplit('/').next().unwrap_or_default().to_owned();
    let ids = (vendor != 0).then(|| format!("{vendor:04x}:{product:04x}"));
    let icon = match ids {
        Some(ids) => icons::icon_for(&name, Some(&ids)),
        None => icons::resolve(&node, &name),
    };
    (node, icon)
}

/// What a clone has down, in danstick's names, and where its sticks are.
///
/// # Safety
/// `pad` is an open gamepad.
unsafe fn read_held(pad: *mut SDL_Gamepad) -> Held {
    // SAFETY: per this function's contract.
    unsafe {
        let buttons: Vec<&str> = STANDARD_BUTTONS
            .iter()
            .filter(|(button, _)| SDL_GetGamepadButton(pad, *button))
            .map(|(_, name)| *name)
            .collect();
        let axis = |axis| f32::from(SDL_GetGamepadAxis(pad, axis)) / 32767.0;
        Held::standard(
            &buttons,
            [
                axis(SDL_GAMEPAD_AXIS_LEFTX),
                axis(SDL_GAMEPAD_AXIS_LEFTY),
                axis(SDL_GAMEPAD_AXIS_RIGHTX),
                axis(SDL_GAMEPAD_AXIS_RIGHTY),
                axis(SDL_GAMEPAD_AXIS_LEFT_TRIGGER),
                axis(SDL_GAMEPAD_AXIS_RIGHT_TRIGGER),
            ],
        )
    }
}

/// How long danstick was asked to make a hold take, so a fill carries on at the
/// right rate between readings.
fn pair_hold_seconds() -> f64 {
    std::env::var("DANSTICK_HOLD_SECONDS")
        .ok()
        .and_then(|text| text.parse::<f64>().ok())
        .filter(|&value| value > 0.0 && value < 60.0)
        .unwrap_or(1.5)
}

/// Seconds on SDL's monotonic clock: what the pairing and the bar are timed by.
fn seconds_now() -> f64 {
    // SAFETY: SDL_GetTicksNS is callable at any time.
    unsafe { SDL_GetTicksNS() as f64 / 1e9 }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    // The painter: this program again, drawing what it is sent.
    if args.len() == 1 && args[0] == "--paint" {
        std::process::exit(painter::paint());
    }
    // What the overlay would size itself to under gamescope, and from what:
    // for a person at a docked Deck, where nothing else says.
    if args.len() == 1 && args[0] == "--output" {
        let active = gotg_killswitch::output::active_connector();
        let lit = gotg_killswitch::output::lit_connectors();
        println!(
            "gamescope drives: {}",
            active.as_deref().unwrap_or("? (no answer)")
        );
        println!("lit connectors:   {lit:?}");
        let painted = gotg_killswitch::output::painted(active.as_deref(), &lit, (0, 0));
        println!(
            "overlay size:     {}x{} (0x0: the X screen's)",
            painted.0, painted.1
        );
        return;
    }
    // The menu's slot presses with no menu: tests/e2e drives an emulator's
    // save states through the overlay's own keyboard with it.
    if args.len() == 2 && args[0] == "--press-states" {
        std::process::exit(press_states(&args[1]));
    }
    // A setting carried out as the menu does, for checks and `gotg qa`.
    if args.first().is_some_and(|a| a == "--apply") {
        std::process::exit(apply_settings(&args[1..]));
    }
    if args.iter().any(|arg| arg == "--help" || arg == "-h") {
        print!("{USAGE}");
        return;
    }
    let options = match parse(&args) {
        Ok(options) => options,
        Err(why) => {
            say!("{why}");
            eprint!("{USAGE}");
            std::process::exit(2);
        }
    };
    std::process::exit(run(&options));
}

/// `--apply <settings.json> <id>=<value>...`: each through the worker the
/// menu uses, then its read-back. 0 only when every read-back is the choice.
fn apply_settings(args: &[String]) -> i32 {
    use gotg_killswitch::settings::{Table, plan};
    use gotg_killswitch::settings_apply::{Backends, Job, Outcome, Worker};
    use std::time::{Duration, Instant};
    let Some((path, pairs)) = args.split_first().filter(|(_, p)| !p.is_empty()) else {
        eprint!("{USAGE}");
        return 2;
    };
    let mut table = match std::fs::read_to_string(path)
        .map_err(|e| e.to_string())
        .and_then(|t| Table::parse(&t))
    {
        Ok(table) => table,
        Err(why) => {
            say!("{path}: {why}");
            return 2;
        }
    };
    // The Stream rows, as the menu has them, while `gotg stream play` runs.
    if let Some(live) = stream::Dir::from_env().and_then(|dir| dir.live()) {
        let refresh = stream::display_refresh(std::path::Path::new(
            &std::env::var_os("GOTG_SYS").unwrap_or_else(|| "/sys".into()),
        ));
        table = table.with_rows(stream::rows(&live, &stream::fps_choices(refresh)));
    }
    let display = std::env::var("DISPLAY").ok();
    let port = table.retroarch_port;
    let mut worker = Worker::spawn(move || Ok(Backends::open(display.as_deref(), port)));
    let mut failed = false;
    for pair in pairs {
        let Some((row, value)) = pair
            .split_once('=')
            .and_then(|(id, value)| Some((table.row(id)?, value)))
        else {
            say!("{pair}: not <row id>=<value>");
            return 2;
        };
        let steps = match plan(row, value) {
            Ok(steps) => steps,
            Err(why) => {
                say!("{why}");
                return 2;
            }
        };
        let job = Job {
            id: row.id.clone(),
            value: value.to_owned(),
            steps,
            read: row.read.clone(),
        };
        worker.send(job, Instant::now());
        let outcome = loop {
            if let Some(outcome) = worker.poll(Instant::now()).pop() {
                break outcome;
            }
            std::thread::sleep(Duration::from_millis(10));
        };
        let id = &row.id;
        match outcome {
            Outcome::Applied { now: Some(raw), .. } => {
                let now = row.choice_for(&raw).unwrap_or("?");
                println!("{id}={value} now={now} raw={raw:?}");
                failed |= now != value;
            }
            Outcome::Applied { now: None, .. } => println!("{id}={value} now=set"),
            Outcome::Failed { why, .. } => {
                println!("{id}={value} failed: {why}");
                failed = true;
            }
        }
    }
    i32::from(failed)
}

/// Has the client remember a choice the game took (`gotg settings set`), on
/// a thread of its own so the loop never waits on it.
fn remember_setting(scope: &gotg_killswitch::settings::Scope, id: &str, value: &str) {
    let Some(client) = std::env::var_os("GOTG_SETTINGS_CLIENT").filter(|c| !c.is_empty()) else {
        return;
    };
    let mut command = std::process::Command::new(client);
    command
        .args([
            "settings",
            "set",
            &scope.console,
            &scope.game,
            &format!("{id}={value}"),
        ])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null());
    std::thread::spawn(move || match command.status() {
        Ok(status) if status.success() => {}
        Ok(status) => say!("gotg settings set: {status}"),
        Err(why) => say!("gotg settings set: {why}"),
    });
}

fn run(options: &Options) -> i32 {
    let game = Game {
        pid: options.pid,
        started: procstat::started(options.pid),
    };
    if !procstat::alive(game.pid) {
        // Nothing to guard. Not an error: the game has already exited, which
        // is the outcome this exists to produce.
        return 0;
    }
    if game.started.is_none() {
        // No /proc to pin it by: a recycled pid would not be told apart.
        say!("cannot read when {} started; guarding it by pid alone", game.pid);
    }
    // SAFETY: process-wide setup before any thread exists; the handler only
    // stores to an atomic.
    unsafe {
        // A process group of its own: spawned from a non-interactive shell it
        // would share the game's, and the group kill would land on the
        // watcher mid-escalation.
        libc::setpgid(0, 0);
        libc::signal(libc::SIGTERM, on_signal as *const () as libc::sighandler_t);
        libc::signal(libc::SIGINT, on_signal as *const () as libc::sighandler_t);
        libc::signal(libc::SIGUSR1, on_exit_signal as *const () as libc::sighandler_t);
        // No window, so tell SDL that input still counts; and see what the
        // emulators see, the hidapi-only Steam Controller included.
        SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, c"1".as_ptr());
        SDL_SetHint(SDL_HINT_JOYSTICK_HIDAPI_STEAM, c"1".as_ptr());
        if !SDL_Init(SDL_INIT_GAMEPAD) {
            // A machine with no input stack at all. The game is running and
            // must stay running: no kill switch is a worse session, not a
            // failed one.
            let why = CStr::from_ptr(SDL_GetError()).to_string_lossy();
            say!("no controller support here ({why}); carrying on without it");
            return 0;
        }
    }
    // Armed, and the log says so: a launch that promised a kill switch and a
    // launch whose watcher died on the first line must not look the same.
    if options.overlay_only {
        if !options.quiet {
            say!("the bar alone, beside {}", game.pid);
        }
    } else if options.relay {
        // Said even when quiet: a stream host's log is the only place to see it.
        say!(
            "relaying for {}; the client's overlay seats and maps the pads",
            game.pid
        );
    } else if !options.quiet {
        say!(
            "watching {}; both shoulders and Start, held {}ms",
            game.pid,
            options.hold_ms
        );
    }
    let mut pads = Pads::default();
    // SAFETY: SDL is initialised; the id array is SDL's and freed once.
    unsafe {
        let mut count = 0;
        let ids = SDL_GetGamepads(&mut count);
        if !ids.is_null() {
            for i in 0..usize::try_from(count).unwrap_or(0) {
                pads.open(*ids.add(i), options.hold_ms, options.quiet);
            }
            SDL_free(ids.cast());
        }
    }
    watch(options, &game, &mut pads);
    drop(pads);
    // SAFETY: last SDL call, from the thread that initialised it.
    unsafe { SDL_Quit() };
    0
}

fn watch(options: &Options, game: &Game, pads: &mut Pads) {
    // Who is joining, from danstick's own socket: one more client beside the
    // picker. What it asks is that danstick go on listening for a hold
    // (`seating`), and a rebind when somebody wants one.
    let mut listeners = Listeners::new(pair_hold_seconds());
    if options.relay {
        listeners.seating = listeners
            .seating
            .clone()
            .arriving(&gotg_killswitch::seating::STREAMED_PADS);
    }
    let borrowing = options
        .stream_seats
        .map(|seats| Borrowing::new(seats, &std::env::var("DANSTICK_PAD_IDENTITY").unwrap_or_default()));
    let mut link = Link::new(std::env::var("GOTG_OVERLAY_DANSTICK_SOCKET").ok().as_deref());
    let mut sent_seats = SentSeats::new(std::env::var("GOTG_STREAM_SEATS_FILE").ok());
    let mut ordering = gotg_killswitch::ordering::Ordering::default();
    let mut bar = Bar::new(SLIDE_SECONDS);
    let mut painter = Painter::default();
    // Asked once: without a window there is no walking a pad's buttons, and a
    // walk holds the pad back from the game until it ends.
    let walkable = !options.draw
        || overlay::drawable().map_or_else(
            |why| {
                say!("{why}; no walk will hold a pad back here, an unmapped one plays as danstick maps it");
                false
            },
            |_| true,
        );
    // The overlay's own controls, per seated player, and each player's two
    // holds timed on them -- the exit's and the menu's.
    let mut native_holds = NativeHolds::default();
    // The pad a guest menu is open on, while one is.
    let mut guest_id: Option<SDL_JoystickID> = None;
    // Loading a save from the menu: this play's session, the client listing
    // the saves into it, and -- once one is picked -- the game being started
    // again on it, the bar saying so until the wrapper has. See loading.rs.
    let console_index = consoles::for_platform(&options.platform);
    let console = &CONSOLES[console_index];
    let scope = console.scope_for(&options.game);
    // Configure files "this game only" under the game, for any console's game.
    let per_game = options.game.is_empty() && !options.attr.is_empty();
    let scope_filed = |filed: Filed| match filed {
        Filed::Game if per_game => console.scope_for(&options.attr),
        _ => scope.clone(),
    };
    // What danstick is told is played: the game too, so a walk for it alone is the one heard.
    let played = if options.game.is_empty() {
        &options.attr
    } else {
        &options.game
    };
    // No /dev/uinput for this user: the menu then has no states row.
    let keyboard = options
        .states
        .as_ref()
        .filter(|_| !options.overlay_only)
        .and_then(|spec| match Keyboard::create(&spec.codes()) {
            Ok(keyboard) => Some(Arc::new(keyboard)),
            Err(error) => {
                say!("no keyboard for save states ({error}); the menu offers none");
                None
            }
        });
    let session = loading::Session::from_env();
    if let Some(why) = no_states_row(options, keyboard.is_some(), session.is_some()) {
        eprintln!("gotg-killswitch: the menu has no save states: {why}");
    }
    let settings_table = gotg_killswitch::settings::Table::from_env().filter(|_| options.draw);
    let retroarch_port = settings_table.as_ref().and_then(|t| t.retroarch_port);
    let settings_scope = gotg_killswitch::settings::Scope::from_env();
    let settings_resolved = match (&settings_table, &settings_scope) {
        (Some(table), Some(scope)) => {
            gotg_killswitch::settings::resolve(table, &gotg_killswitch::settings::read_store(), scope)
        }
        _ => Default::default(),
    };
    let mut menu = MenuDriver::new(session)
        .with_targets(views::targets(console))
        .with_configure(console.controls.len(), per_game)
        .with_states(keyboard.is_some())
        .with_back(!options.leave.is_empty())
        .with_refresh(stream::display_refresh(std::path::Path::new(
            &std::env::var_os("GOTG_SYS").unwrap_or_else(|| "/sys".into()),
        )))
        .with_settings(
            settings_table,
            gotg_killswitch::settings::Session {
                gamescope: std::env::var_os("GAMESCOPE_WAYLAND_DISPLAY").is_some(),
                retroarch: retroarch_port.is_some(),
                // While there is a stream: the menu driver's to say.
                stream: false,
                pipe: std::env::var_os("GOTG_ENV_STATE").is_some(),
                keys: std::env::var_os("DISPLAY").is_some(),
            },
            settings_resolved,
        );
    // The menu's settings are carried out here, off the loop (settings_apply).
    let mut settings_worker = {
        let display = std::env::var("DISPLAY").ok();
        gotg_killswitch::settings_apply::Worker::spawn(move || {
            Ok(gotg_killswitch::settings_apply::Backends::open(
                display.as_deref(),
                retroarch_port,
            ))
        })
    };
    for job in menu.setting_restores() {
        settings_worker.send(job, std::time::Instant::now());
    }
    // The stream this machine plays, when `gotg stream play` runs (stream.rs).
    // Not beside the picker: the overlay beside Moonlight balances it, and two would both step.
    let stream_dir = stream::Dir::from_env().filter(|_| !options.overlay_only);
    let mut stream_stamp = 0;
    // The word for a waiting picker, held locked to the end of this function.
    let mut _said: Option<std::fs::File> = None;
    let mut seat_icons: std::collections::HashMap<String, u8> = std::collections::HashMap::new();
    let mut next_alive_ms = 0;
    // Steam's overlay over the game: nothing is watched beside the picker,
    // whose pads Steam's overlay is not in the way of.
    let mut steam = if options.overlay_only || options.relay {
        None
    } else {
        Watcher::from_env()
    };
    let hold_seconds = steam_overlay::hold_seconds(std::env::var("GOTG_STEAM_HOLD_SECONDS").ok().as_deref());
    let mut steam_gate = Gate::new(seconds_now(), hold_seconds);
    let mut steam_up = false;
    let mut bar_showing = false;
    let mut join_said: Option<String> = None;
    while !STOP.load(Ordering::Relaxed) {
        // SAFETY: SDL is initialised; the event is plain data SDL fills.
        unsafe {
            let mut event: SDL_Event = std::mem::zeroed();
            while SDL_PollEvent(&mut event) {
                let kind = SDL_EventType(event.r#type);
                if kind == SDL_EVENT_GAMEPAD_ADDED {
                    pads.open(event.gdevice.which, options.hold_ms, options.quiet);
                } else if kind == SDL_EVENT_GAMEPAD_REMOVED {
                    pads.close(event.gdevice.which);
                }
            }
        }
        // SAFETY: as above.
        let now = unsafe { SDL_GetTicks() };
        let clock = seconds_now();
        // Linked whether or not anything is drawn: somebody joining is not
        // a picture, and without the overlay nothing else keeps seating open.
        let was_linked = link.fd().is_some();
        link.tick(clock);
        // Beside a game, on each new connection: what is being played, so
        // danstick drives every clone from this console's walk. Leased to this
        // connection, so it is sent again whenever the connection is new.
        if !was_linked && link.fd().is_some() && !options.overlay_only && !options.platform.is_empty() {
            link.send(&console.playing(played));
        }
        if !was_linked
            && link.fd().is_some()
            && let Some(borrowing) = borrowing.as_ref()
        {
            for line in borrowing.on_connect() {
                link.send(&line);
            }
        }
        // And the watch on every seated pad's own controls, for the chords --
        // leased to this connection too.
        if link.fd().is_some()
            && !options.overlay_only
            && !options.relay
            && let Some(line) = listeners.native.wanted()
        {
            link.send(&line);
        }
        listeners.pump(&mut link, clock);
        if let Some(line) = link.take_state()
            && borrowing.is_some()
        {
            sent_seats.write(&line);
        }
        listeners.settle(link.fd().is_some(), |line| link.send(line));
        // The host's seats follow the client's, whatever order Sunshine's pads arrived in.
        if options.relay
            && link.fd().is_some()
            && let Some(line) = ordering.due(listeners.rebind.seated())
        {
            say!("moving a pad to its client's seat: {line}");
            link.send(&line);
        }
        if let Some(watcher) = steam.as_mut() {
            let reading = watcher.read();
            let word = steam_gate.step(reading, menu.reloading(), clock);
            match word {
                Say::Hold(why, steady) => {
                    steam_up = true;
                    listeners.hold.want(true);
                    if !options.quiet {
                        say!(
                            "steam overlay up ({why} for {:.0} ms; {reading}); {} pad(s) held back",
                            steady * 1000.0,
                            listeners.rebind.seated().len()
                        );
                    }
                    forget_holds(&mut native_holds, pads, options.hold_ms, now);
                    if let Some(Step::Close { owner }) = menu.dismiss(&options.client, &options.saves, clock)
                    {
                        close_menu(owner, &mut link, &listeners.focused, &mut bar, clock);
                    }
                }
                Say::Release | Say::Capped(_) => {
                    steam_up = false;
                    forget_holds(&mut native_holds, pads, options.hold_ms, now);
                    listeners.hold.want(false);
                    if let Say::Capped(held) = word {
                        say!("steam overlay still up after {held:.0}s ({reading}); letting the pads through");
                    } else if !options.quiet {
                        say!("steam overlay down ({reading})");
                    }
                }
                Say::Ignored(why, because) => {
                    if !options.quiet {
                        say!("steam overlay up ignored ({why}; {reading}): {because}");
                    }
                }
                Say::Nothing => {}
            }
        }
        // Not taken (WouldBlock): asked again next pass, or a release is lost and the pads stay held.
        if link.fd().is_some()
            && let Some(line) = listeners.hold.wanted()
            && link.send(&line)
        {
            listeners.hold.delivered();
        }
        if listeners.hold.take_refused() {
            say!("danstick cannot hold every seat; Steam's overlay presses reach the game");
        }
        if listeners.forgetting.take_refused() {
            say!("danstick cannot forget a binding; the menu's reset needs a newer one");
            menu.refused_reset(clock);
        }
        // A pad that went away takes its seat with it, in the picker too.
        while let Some(line) = listeners.departures.wanted() {
            if !options.quiet {
                say!("a controller went away; {line}");
            }
            link.send(&line);
        }
        // Not walked unseen: it would be cancelled at once, and its seat not offered again.
        if painter.surface() != Surface::Lost
            && let Some(player) = listeners
                .rebind
                .due(clock)
                .filter(|_| options.draw && !options.overlay_only && walkable)
        {
            if !options.quiet {
                say!("player {player}'s pad has no buttons yet; walking them");
            }
            ask_for_rebind(
                Some(player),
                console,
                &scope,
                &mut listeners.rebind,
                &mut link,
                clock,
                options.quiet,
            );
        }
        // Steam's menus take the presses during a hold, but the kill switch must still work.
        let mut round = if steam_up {
            Round::exit_only()
        } else {
            Round::default()
        };
        let mut asked_on = None;
        for watched in &mut pads.0 {
            // SAFETY: every watched pad is open.
            let input = unsafe { read_pad(watched.pad) };
            if options.overlay_only || options.relay {
                continue;
            }
            // A seated pad's chords are its own controls, which danstick says
            // (`native`); its clone carries the game's walk and is not read
            // for them. A pad nobody seated is not held, and SDL reads it.
            if listeners.native.active() && watched.player.is_some() {
                continue;
            }
            let sample = watched.holds.sample(input, now);
            announce(&sample, options, &watched.name, input);
            let (pad, player, id) = (watched.pad, watched.player, watched.id);
            round.add(sample, || {
                asked_on = Some(id);
                // SAFETY: every watched pad is open.
                (player, unsafe { read_held(pad) }.controls)
            });
        }
        if listeners.native.active() && !options.overlay_only && !options.relay {
            let seated: Vec<i32> = listeners.rebind.seated().iter().map(|seat| seat.player).collect();
            native_holds.retain_seated(&seated);
            for player in seated {
                let input = listeners.native.input(player);
                let sample = native_holds.of(player, options.hold_ms).sample(input, now);
                announce(&sample, options, &format!("player {player}"), input);
                round.add(sample, || (Some(player), listeners.native.held(player)));
            }
        }
        let fire = round.fire();
        let exit_progress = round.exit_progress();
        if let Some((who, down)) = round.take_asked()
            && options.draw
            && !menu.is_open()
            && listeners.rebind.view(clock).is_none()
        {
            let rows = || views::seat_rows(&listeners.rebind, &listeners.seating, &mut seat_icons);
            // A pad danstick has not seated: the menu is its, drawn as itself.
            let guest = asked_on
                .filter(|_| who.is_none())
                .and_then(|id| pads.0.iter().find(|w| w.id == id && w.player.is_none()));
            let opening = match guest {
                Some(watched) => {
                    guest_id = Some(watched.id);
                    // SAFETY: every watched pad is open.
                    let (node, icon) = unsafe { guest_pad(watched.pad) };
                    menu.open_guest(icon, &node, &down, rows, &options.client, &options.saves)
                }
                None => menu.open(who, &down, rows, &options.client, &options.saves),
            };
            match opening {
                Opening::Opened(GUEST) => {
                    listeners.focused.clear();
                    if !options.quiet || painter::streamed() {
                        say!("menu down for a pad with no seat: both shoulders and Select held");
                    }
                }
                Opening::Opened(owner) => {
                    for job in menu.setting_reads() {
                        settings_worker.send(job, std::time::Instant::now());
                    }
                    listeners.focused.clear();
                    send_focus(&mut link, &listeners.focused, owner, true);
                    if !options.quiet || painter::streamed() {
                        say!("menu down for player {owner}: both shoulders and Select held");
                    }
                }
                Opening::Unseated if !options.quiet || painter::streamed() => {
                    say!("menu held on a pad danstick has not seated; nothing to show");
                }
                Opening::Unseated => {}
            }
        }
        if let Some(listing) = link.take_bindings() {
            menu.bindings_listed(listing);
        }
        // A walk asked from Configure is over: the screen comes back where it was.
        if let Some(owner) = menu
            .resuming()
            .filter(|_| !menu.is_open() && listeners.rebind.view(clock).is_none())
        {
            let mut down = listeners.focused.of(owner);
            if let Some(watched) = pads.0.iter().find(|w| w.player == Some(owner)) {
                // SAFETY: every watched pad is open.
                down.extend(unsafe { read_held(watched.pad) }.controls);
            }
            let rows = || views::seat_rows(&listeners.rebind, &listeners.seating, &mut seat_icons);
            if let Some(Step::ListBindings { player, filed }) =
                menu.resume(rows, &down, &options.client, &options.saves, clock)
            {
                listeners.focused.clear();
                send_focus(&mut link, &listeners.focused, owner, true);
                link.send(&bindings::ask(player, &scope_filed(filed)));
            }
        }
        for outcome in settings_worker.poll(std::time::Instant::now()) {
            if let gotg_killswitch::settings_apply::Outcome::Failed { id, why } = &outcome {
                say!("{id}: {why}");
            }
            if let (Some((id, value)), Some(scope)) = (menu.setting_done(&outcome, clock), &settings_scope) {
                remember_setting(scope, &id, &value);
            }
        }
        let step = menu.drive(
            || views::seat_rows(&listeners.rebind, &listeners.seating, &mut seat_icons),
            |owner| match owner {
                // Gone, or seated since: either way not the pad in hand any more.
                GUEST => !pads
                    .0
                    .iter()
                    .any(|w| Some(w.id) == guest_id && w.player.is_none()),
                _ => listeners.departures.gone(owner),
            },
            |owner| {
                if owner == GUEST {
                    let guest = pads.0.iter().find(|w| Some(w.id) == guest_id);
                    // SAFETY: every watched pad is open.
                    return guest
                        .map(|w| unsafe { read_held(w.pad) }.controls)
                        .unwrap_or_default();
                }
                let mut down = listeners.focused.of(owner);
                if let Some(watched) = pads.0.iter().find(|w| w.player == Some(owner)) {
                    // SAFETY: every watched pad is open.
                    down.extend(unsafe { read_held(watched.pad) }.controls);
                }
                down
            },
            &options.client,
            &options.saves,
            painter.surface(),
            clock,
        );
        if let Some(Step::Close { owner }) = step {
            if painter.surface() == Surface::Lost {
                say!("menu up for player {owner}: nothing can draw it");
            } else if !options.quiet || painter::streamed() {
                say!("menu up for player {owner}");
            }
        }
        match step {
            Some(Step::Close { owner }) => close_menu(owner, &mut link, &listeners.focused, &mut bar, clock),
            Some(Step::Seat { owner, node }) => {
                if !link.send(&serde_json::json!({"cmd": "seat_pad", "node": node}).to_string()) {
                    say!("danstick is not listening; cannot seat the pad at {node}");
                } else if !options.quiet || painter::streamed() {
                    say!("seating the pad at {node} from its menu");
                }
                close_menu(owner, &mut link, &listeners.focused, &mut bar, clock);
            }
            Some(Step::Setting(job)) => settings_worker.send(job, std::time::Instant::now()),
            Some(Step::Exit { owner }) => send_focus(&mut link, &listeners.focused, owner, false),
            Some(Step::Rebind { owner, player }) => {
                send_focus(&mut link, &listeners.focused, owner, false);
                ask_for_rebind(
                    Some(player),
                    console,
                    &scope,
                    &mut listeners.rebind,
                    &mut link,
                    clock,
                    options.quiet,
                );
            }
            Some(Step::Bind {
                owner,
                player,
                control,
                add,
                filed,
            }) => {
                send_focus(&mut link, &listeners.focused, owner, false);
                let scope = scope_filed(filed);
                let asked = console.controls.get(control).and_then(|control| {
                    listeners.paddles.asked(player, &scope, control.id, add);
                    listeners
                        .rebind
                        .bind(player, control.id, console.layout, &scope, add, clock)
                        .map(|line| (control.id, line))
                });
                match asked {
                    Some((id, line)) if link.send(&line) => {
                        if !options.quiet {
                            say!("binding player {player}'s {id} (add: {add})");
                        }
                    }
                    Some(_) => {
                        say!("danstick is not listening; cannot bind player {player}");
                        listeners.rebind.unsent(clock);
                    }
                    // No such control, or a walk already on screen: the menu
                    // has gone, so the bar goes up as a close would take it.
                    None => bar.want_over(false, clock, MENU_CLOSE_SECONDS),
                }
            }
            Some(Step::Forget {
                player,
                control,
                filed,
            }) => {
                let scope = scope_filed(filed);
                let listed =
                    filed != Filed::InPlay || menu.view(clock).is_some_and(|v| v.configure.is_some());
                let control = control.and_then(|at| console.controls.get(at)).map(|c| c.id);
                listeners.paddles.forgot(player, &scope, control);
                if link.send(&forgetting::line(player, &scope, control)) {
                    listeners.forgetting.sent();
                }
                // Asked after the forget, so danstick answers with it done.
                if listed {
                    link.send(&bindings::ask(player, &scope));
                }
            }
            Some(Step::Send(line)) => {
                link.send(&line);
            }
            Some(Step::ListBindings { player, filed }) => {
                if !link.send(&bindings::ask(player, &scope_filed(filed))) {
                    say!("danstick is not listening; cannot list player {player}'s inputs");
                }
            }
            Some(Step::Load { owner, line }) => {
                send_focus(&mut link, &listeners.focused, owner, false);
                let started = load_save(options, menu.session(), line.as_ref(), clock);
                if !menu.reload_started(started) {
                    bar.want_over(false, clock, MENU_CLOSE_SECONDS);
                }
            }
            Some(Step::Defaults { owner }) => {
                send_focus(&mut link, &listeners.focused, owner, false);
                let started = put_defaults_back(options, menu.session(), clock);
                if !menu.reload_started(started) {
                    bar.want_over(false, clock, MENU_CLOSE_SECONDS);
                }
            }
            Some(Step::State { save, line, .. }) => {
                press_state(options, keyboard.clone(), save, line.as_ref());
                bar.want_over(false, clock, MENU_CLOSE_SECONDS);
            }
            None => {}
        }
        if let Some(owner) = menu.release_due(
            |owner| {
                let mut down = listeners.focused.of(owner);
                if let Some(watched) = pads.0.iter().find(|w| w.player == Some(owner)) {
                    // SAFETY: every watched pad is open.
                    down.extend(unsafe { read_held(watched.pad) }.controls);
                }
                down
            },
            clock,
        ) {
            send_focus(&mut link, &listeners.focused, owner, false);
        }
        menu.poll_listing(clock);
        menu.poll_reload(clock, procstat::alive);
        if let Some(dir) = stream_dir.as_ref().filter(|_| menu.stream_due(clock)) {
            stream_stamp = dir.stamp();
            if let Some(step) = menu.stream_seen(dir.live(), dir.stats(), clock) {
                say!("auto-balance: the stream goes to {}", step.preset.label());
                if let Err(error) = dir.apply(step, false) {
                    say!("could not change the stream: {error}");
                }
            }
        }

        // Down while there is something to show, up when not. The painter
        // exists only while the bar is anywhere on screen, so a session
        // nobody joins or leaves never has one -- and a machine with no
        // display is one whose painter exits at once and is asked again less
        // and less often.
        if painter.surface() == Surface::Lost
            && let Some(line) = listeners.rebind.abandon(clock)
        {
            say!("walk cancelled: nothing can draw it");
            link.send(&line);
        }
        let rebinding = listeners.rebind.view(clock);
        // A Deck in the hand is drawn beside the game's pad while a button is added.
        let in_hand = rebinding.as_ref().filter(|view| view.adding).and_then(|view| {
            let rows = views::seat_rows(&listeners.rebind, &listeners.seating, &mut seat_icons);
            let icon = rows.get(usize::try_from(view.player - 1).ok()?)?.icon?;
            (icons::NAMES.get(usize::from(icon)) == Some(&paddles::DECK))
                .then(paddles::deck)
                .flatten()
        });
        // Said once per hold, so a log shows what brought the bar down.
        let holding = listeners.pairing.holding(clock);
        if holding.is_some() && holding != join_said {
            say!("holding to join: {}", holding.as_deref().unwrap_or_default());
        }
        join_said = holding;
        let joining = listeners.pairing.showing(clock);
        bar.want(
            options.draw
                && (exit_progress > 0.0
                    || joining
                    || listeners.pairing.nobody(clock)
                    || rebinding.is_some()
                    || menu.wants_bar(clock)),
            clock,
        );
        let showing = !bar.gone(clock);
        if showing != bar_showing {
            bar_showing = showing;
            steam_gate.own_window(clock);
        }
        let mut moving = false;
        if showing {
            let holds = listeners.pairing.now(clock);
            let joined = listeners.pairing.line(clock);
            // A rebind panel shows what is pressed, so it is redrawn at the
            // frame rate for as long as it is down.
            moving = bar.moving(clock)
                || !holds.is_empty()
                || exit_progress > 0.0
                || rebinding.is_some()
                || menu.is_open();
            let frame = Frame::pack(bar.position(clock), exit_progress, &holds, &joined)
                .with_nobody(listeners.pairing.nobody(clock))
                .with_menu(menu.view(clock).map(|view| {
                    // Everybody can try their buttons on the game's controller,
                    // from the moment it comes down: each seat's clone as the
                    // game reads it, and the owner -- held back from the game
                    // while the menu is theirs -- as danstick says they press.
                    // The owner's presses also drive the menu until they start
                    // a test; they show either way.
                    let held: [Held; ROWS_MAX] = std::array::from_fn(|at| {
                        let player = at as i32 + 1;
                        if player == view.owner {
                            listeners.focused.held(player)
                        } else {
                            pads.0
                                .iter()
                                .find(|watched| watched.player == Some(player))
                                // SAFETY: every watched pad is open.
                                .map(|watched| unsafe { read_held(watched.pad) })
                                .unwrap_or_default()
                        }
                    });
                    let paddles = listeners.paddles.word(view.owner, &scope, console);
                    views::menu_frame(
                        &view,
                        console_index,
                        console,
                        &held,
                        listeners.forgetting.can(),
                        paddles,
                        gotg_killswitch::frame::StreamWords {
                            suggested: menu.suggested(),
                            stamp: stream_stamp,
                        },
                    )
                }))
                .with_saying(menu.saying(clock))
                .with_rebind(rebinding.map(|view| {
                    // danstick's word while it walks; the seat's clone after.
                    let held = view.held.clone().unwrap_or_else(|| {
                        pads.0
                            .iter()
                            .find(|watched| watched.player == Some(view.player))
                            // SAFETY: every watched pad is open.
                            .map(|watched| unsafe { read_held(watched.pad) })
                            .unwrap_or_default()
                    });
                    views::rebinding(&view, &held, console, console_index, in_hand)
                }));
            painter.ensure(clock);
            painter.send(&frame, clock);
        } else if painter.open() {
            painter.release(clock);
        }
        painter.tick(clock);

        if fire {
            // Let the closed ring be seen: a picture that vanished with the
            // game would leave nothing to have understood.
            if showing {
                std::thread::sleep(Duration::from_millis(LINGER_MS));
            }
            _said = say_leaving(options, leaving::by_chord(!options.leave.is_empty()));
            game.stop(options.grace_ms, options.poll_ms);
            push_saves(options, &mut painter, &bar);
            break;
        }
        if menu.exiting() || EXIT.load(Ordering::Relaxed) {
            // The menu's Back or Exit: the game asked to go (its own saves
            // written in the grace it gets), then this machine's saves sent
            // up, with the bar saying so until they are. SIGUSR1 is a stream
            // ending, so Exit.
            _said = say_leaving(options, menu.leaving().unwrap_or(Leave::Exit));
            game.stop(options.grace_ms, options.poll_ms);
            push_saves(options, &mut painter, &bar);
            break;
        }
        // Is the game still there? At the idle rate, not the frame rate.
        if now >= next_alive_ms {
            next_alive_ms = now + options.poll_ms;
            if !procstat::alive(game.pid) {
                break;
            }
        }
        if moving {
            std::thread::sleep(Duration::from_millis(FRAME_MS));
        } else if let Some(fd) = link.fd() {
            // A join has to show the moment danstick says so: sleep on its
            // socket rather than for a fixed tenth of a second.
            let mut wait = libc::pollfd {
                fd,
                events: libc::POLLIN,
                revents: 0,
            };
            // SAFETY: one pollfd, owned here, for the length of the call.
            unsafe { libc::poll(&mut wait, 1, options.poll_ms as libc::c_int) };
        } else {
            std::thread::sleep(Duration::from_millis(options.poll_ms));
        }
    }
    if let Some(borrowing) = borrowing.as_ref()
        && link.fd().is_some()
    {
        link.send(&borrowing.give_back());
    }
    painter.close();
}

/// The seated clones, written for `gotg stream play`, which shows Moonlight them alone.
struct SentSeats {
    path: Option<std::path::PathBuf>,
    last: Option<String>,
}

impl SentSeats {
    fn new(path: Option<String>) -> Self {
        Self {
            path: path.filter(|path| !path.is_empty()).map(Into::into),
            last: None,
        }
    }

    fn write(&mut self, state: &[u8]) {
        let Some(path) = self.path.as_ref() else {
            return;
        };
        let sys = std::env::var_os("GOTG_SYS").unwrap_or_else(|| "/sys".into());
        let published = |seat| gotg_killswitch::sending::published_clone(sys.as_ref(), seat);
        let Some(sent) = gotg_killswitch::sending::sending(state, published) else {
            return;
        };
        let text = gotg_killswitch::sending::to_json(&sent);
        if self.last.as_deref() == Some(text.as_str()) {
            return;
        }
        // Whole or not at all: the client reads it four times a second.
        let partial = path.with_extension("new");
        match std::fs::write(&partial, format!("{text}\n")).and_then(|()| std::fs::rename(&partial, path)) {
            Ok(()) => {
                let seats: Vec<String> = sent.iter().map(|s| format!("{} ({})", s.seat, s.pad)).collect();
                say!(
                    "seats on the air: {}",
                    if seats.is_empty() {
                        "none".to_owned()
                    } else {
                        seats.join(", ")
                    }
                );
                self.last = Some(text);
            }
            Err(error) => say!("could not write {}: {error}", path.display()),
        }
    }
}

/// One line when an exit hold starts, so the log of a session that ended
/// this way says why.
fn announce(sample: &gotg_killswitch::chords::Sample, options: &Options, pad: &str, input: Input) {
    if options.quiet {
        return;
    }
    if sample.started {
        say!("kill switch held; {}ms to go ({pad})", options.hold_ms);
    }
    if let Some(held) = sample.let_go {
        say!("kill switch let go after {held}ms ({pad}; {})", chord_left(input));
    }
}

/// What broke an exit hold: the chord's buttons no longer down, or Select pressed with them.
fn chord_left(input: Input) -> String {
    let mut gone: Vec<&str> = [
        (input.left, "left shoulder"),
        (input.right, "right shoulder"),
        (input.start, "Start"),
    ]
    .into_iter()
    .filter(|(down, _)| !down)
    .map(|(_, name)| name)
    .collect();
    if input.back {
        gone.push("Select down");
    }
    format!("up: {}", gone.join(", "))
}

/// The menu is closed: let go of its owner's pad and bring the bar up.
fn close_menu(owner: i32, link: &mut Link, focused: &Focused, bar: &mut Bar, clock: f64) {
    send_focus(link, focused, owner, false);
    bar.want_over(false, clock, MENU_CLOSE_SECONDS);
}

/// A chord half held when Steam's overlay came up or went must not fire
/// off the time it was held before: every hold starts over.
fn forget_holds(native_holds: &mut NativeHolds, pads: &mut Pads, hold_ms: u64, now: u64) {
    for (player, holds) in native_holds.iter() {
        if let Some(held) = holds.exit_held_ms(now) {
            say!("kill switch hold dropped after {held}ms (player {player}): Steam's overlay moved");
        }
    }
    *native_holds = NativeHolds::default();
    for watched in &mut pads.0 {
        if let Some(held) = watched.holds.exit_held_ms(now) {
            say!(
                "kill switch hold dropped after {held}ms ({}): Steam's overlay moved",
                watched.name
            );
        }
        watched.holds = Holds::new(hold_ms);
    }
}

/// `focus`, unless danstick has said it does not know it.
fn send_focus(link: &mut Link, focused: &Focused, player: i32, open: bool) {
    // A guest's pad is not danstick's to hold.
    if !focused.refused && player != GUEST {
        link.send(&focus_line(player, open));
    }
}

/// danstick's `focus`: hold `player`'s pad back from the game while the menu
/// has it, and report its controls -- or let go of it.
fn focus_line(player: i32, open: bool) -> String {
    serde_json::json!({"cmd": "focus", "player": player, "open": open}).to_string()
}

/// A save picked from the menu: named in the session, and the game -- the
/// game alone -- stopped on a thread of its own, so the loop keeps the bar
/// and the chord while it goes. The wrapper does the rest. Some((when, the
/// game that was)) while that happens; None when there was nothing to do it
/// with.
fn load_save(
    options: &Options,
    session: Option<&loading::Session>,
    line: Option<&loading::SaveLine>,
    now: f64,
) -> Option<(f64, i32)> {
    let (session, line) = (session?, line?);
    let game = session.game_pid()?;
    if let Err(error) = session.request(&line.id) {
        say!("could not ask for {}: {error}", line.id);
        return None;
    }
    if !options.quiet {
        say!("loading {} ({}); stopping {game}", line.id, line.when);
    }
    let (grace_ms, poll_ms) = (options.grace_ms, options.poll_ms);
    std::thread::spawn(move || loading::stop_tree(game, grace_ms, poll_ms));
    Some((now, game))
}

fn put_defaults_back(options: &Options, session: Option<&loading::Session>, now: f64) -> Option<(f64, i32)> {
    let session = session?;
    let game = session.game_pid()?;
    if let Err(error) = session.request_defaults() {
        say!("could not ask for the controls back: {error}");
        return None;
    }
    if !options.quiet {
        say!("putting the game's controls back to GOTG's; stopping {game}");
    }
    let (grace_ms, poll_ms) = (options.grace_ms, options.poll_ms);
    std::thread::spawn(move || loading::stop_tree(game, grace_ms, poll_ms));
    Some((now, game))
}

/// A slot picked from the menu: the emulator's own hotkey, pressed on the
/// overlay's keyboard -- on a thread, since a press is held for a frame and
/// the chord's loop must not wait on it.
fn press_state(
    options: &Options,
    keyboard: Option<Arc<Keyboard>>,
    save: bool,
    line: Option<&gotg_killswitch::states::StateLine>,
) {
    let (Some(spec), Some(keyboard), Some(line)) = (options.states.as_ref(), keyboard, line) else {
        return;
    };
    let presses = spec.presses(save, line.slot);
    if presses.is_empty() {
        return;
    }
    if !options.quiet {
        let what = if save {
            "saving a state into"
        } else {
            "loading the state in"
        };
        say!("{what} slot {}", line.slot);
    }
    std::thread::spawn(move || {
        if let Err(error) = keyboard.press_each(&presses) {
            say!("could not press the emulator's hotkey: {error}");
        }
    });
}

/// `--press-states SPEC`: the overlay keyboard for SPEC, then `save N` or
/// `load N` per line of stdin, each answered once pressed.
fn press_states(text: &str) -> i32 {
    use std::io::BufRead;
    let Some(spec) = Spec::parse(text) else {
        say!("save states not understood ({text})");
        return 2;
    };
    let keyboard = match Keyboard::create(&spec.codes()) {
        Ok(keyboard) => keyboard,
        Err(error) => {
            say!("no keyboard for save states ({error})");
            return 1;
        }
    };
    println!("ready");
    for line in std::io::stdin().lock().lines().map_while(Result::ok) {
        let (save, slot) = match line.split_once(' ') {
            Some(("save", n)) => (true, n),
            Some(("load", n)) => (false, n),
            _ => {
                println!("? {line}");
                continue;
            }
        };
        let Some(slot) = slot.parse().ok().filter(|n| (1..=spec.slots).contains(n)) else {
            println!("? {line}");
            continue;
        };
        match keyboard.press_each(&spec.presses(save, slot)) {
            Ok(()) => println!("pressed {line}"),
            Err(error) => {
                say!("could not press the emulator's hotkey: {error}");
                return 1;
            }
        }
    }
    0
}

/// Why the menu has no states row for an environment that has states: the
/// row is otherwise just missing, and which guard hid it is the question.
fn no_states_row(options: &Options, keyboard: bool, session: bool) -> Option<&'static str> {
    options.states.as_ref()?;
    if options.overlay_only {
        return Some("a draw-only overlay (--overlay-only)");
    }
    if !keyboard {
        return Some("no keyboard to press the emulator's hotkeys with");
    }
    if options.client.is_empty() || options.saves.is_empty() {
        return Some("no --client or --saves to list the slots with");
    }
    if !session {
        return Some("no play session (GOTG_SESSION_DIR unset or not a directory)");
    }
    None
}

/// Which way out, for the picker waiting on the game; written before the game
/// is stopped, or the picker could look before it is there.
fn say_leaving(options: &Options, leave: Leave) -> Option<std::fs::File> {
    if !options.quiet {
        say!("leaving: {}", leave.word());
    }
    if options.leave.is_empty() {
        return None;
    }
    match leaving::say(&options.leave, leave) {
        Ok(file) => Some(file),
        Err(error) => {
            say!("could not tell the picker {}: {error}", leave.word());
            None
        }
    }
}

/// After the menu's Back or Exit, or the chord: `CLIENT saves push ENV`, waited on (up to a minute)
/// with the bar down saying so. Nothing to push with, nothing is waited on.
fn push_saves(options: &Options, painter: &mut Painter, bar: &Bar) {
    if options.saves.is_empty() || options.client.is_empty() {
        return;
    }
    if !options.quiet {
        say!("pushing the saves for {}", options.saves);
    }
    let child = std::process::Command::new(&options.client)
        .args(["saves", "push", &options.saves])
        .stdin(std::process::Stdio::null())
        .spawn();
    let mut child = match child {
        Ok(child) => child,
        Err(error) => {
            say!("could not push the saves: {error}");
            return;
        }
    };
    let started = seconds_now();
    loop {
        let clock = seconds_now();
        if options.draw {
            let frame = Frame::pack(bar.position(clock), 0.0, &[], &[]).with_saying(Saying::Saving);
            painter.ensure(clock);
            painter.send(&frame, clock);
            painter.tick(clock);
        }
        match child.try_wait() {
            Ok(Some(status)) => {
                if !status.success() {
                    say!("the saves push said {status}");
                }
                break;
            }
            Ok(None) if clock - started < SAVE_SECONDS => std::thread::sleep(Duration::from_millis(FRAME_MS)),
            _ => {
                say!("the saves push took too long; leaving it to finish on its own");
                break;
            }
        }
    }
}

/// The rebind chord fired on a pad: ask danstick to walk that seat's buttons.
fn ask_for_rebind(
    player: Option<i32>,
    console: &consoles::Console,
    scope: &str,
    rebind: &mut Rebind,
    link: &mut Link,
    clock: f64,
    quiet: bool,
) {
    let Some(player) = player else {
        // A raw pad: danstick has published no clone for it, so there is no
        // seat of danstick's to rebind. Seat it first, then rebind it.
        if !quiet {
            say!("rebind held on a pad danstick has not seated; nothing to rebind");
        }
        return;
    };
    let Some(line) = rebind.start(player, console.layout, scope, clock) else {
        return;
    };
    if link.send(&line) {
        if !quiet {
            say!("rebinding player {player} ({} layout)", console.layout);
        }
    } else {
        say!("danstick is not listening; cannot rebind player {player}");
        rebind.unsent(clock);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(list: &[&str]) -> Vec<String> {
        list.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn a_pid_is_required_and_is_not_one_or_zero() {
        assert!(parse(&args(&[])).is_err());
        assert!(
            parse(&args(&["--pid", "1"])).is_err(),
            "a group kill of pid 1 is everything"
        );
        assert!(parse(&args(&["--pid", "0"])).is_err());
        assert_eq!(parse(&args(&["--pid", "42"])).map(|o| o.pid).ok(), Some(42));
    }

    #[test]
    fn a_negative_or_odd_number_is_refused_not_wrapped() {
        assert!(parse(&args(&["--pid", "42", "--hold-ms", "-1"])).is_err());
        assert!(parse(&args(&["--pid", "42", "--hold-ms", "+5"])).is_err());
        assert!(
            parse(&args(&["--pid", "42", "--hold-ms"])).is_err(),
            "a flag with no value"
        );
        assert!(parse(&args(&["--pid", "99999999999"])).is_err(), "past any pid");
    }

    #[test]
    fn a_missing_states_row_says_which_guard_hid_it() {
        let full = [
            "--pid",
            "7",
            "--states",
            "slots=1;save=F5;load=F7",
            "--client",
            "/c",
            "--saves",
            "env-n64",
        ];
        let why = |list: &[&str], keyboard: bool, session: bool| {
            parse(&args(list))
                .ok()
                .and_then(|o| no_states_row(&o, keyboard, session))
        };
        let says = |why: Option<&str>, word: &str| why.is_some_and(|w| w.contains(word));
        assert!(parse(&args(&full)).is_ok());
        assert_eq!(why(&full, true, true), None);
        assert!(says(why(&full, false, true), "keyboard"));
        assert!(says(why(&full, true, false), "GOTG_SESSION_DIR"));
        assert!(says(why(&full[..6], true, true), "--client"));
        assert!(says(
            why(&[&full[..], &["--overlay-only"]].concat(), true, true),
            "--overlay-only"
        ));
        assert_eq!(
            why(&["--pid", "7"], false, false),
            None,
            "nothing to offer, nothing to say"
        );
    }

    #[test]
    fn the_poll_is_kept_between_useful_bounds() {
        let poll = |ms: &str| {
            parse(&args(&["--pid", "42", "--poll-ms", ms]))
                .map(|o| o.poll_ms)
                .ok()
        };
        assert_eq!(poll("0"), Some(DEFAULT_POLL_MS));
        assert_eq!(poll("60000"), Some(POLL_MS_MAX));
    }

    #[test]
    fn flags_are_read() {
        let options = parse(&args(&[
            "--quiet",
            "--no-overlay",
            "--pid",
            "7",
            "--grace-ms",
            "10",
        ]));
        assert!(options.is_ok_and(|o| o.quiet && !o.draw && o.grace_ms == 10 && !o.overlay_only));
        assert!(parse(&args(&["--pid", "7", "--overlay-only"])).is_ok_and(|o| o.overlay_only && o.draw));
        assert!(
            parse(&args(&["--pid", "7", "--relay"])).is_ok_and(|o| o.relay && !o.draw && !o.overlay_only),
            "a relay draws nothing"
        );
        assert!(parse(&args(&["--pid", "7", "--bogus"])).is_err());
    }

    #[test]
    fn a_device_name_cannot_write_escapes() {
        assert_eq!(printable(b"Pad\x1b[2J\xff"), "Pad?[2J?");
    }

    #[test]
    fn the_platform_is_read_and_nothing_odd_gets_through() {
        let platform = |p: &str| parse(&args(&["--pid", "7", "--platform", p])).map(|o| o.platform);
        assert_eq!(platform("n64").as_deref(), Ok("n64"));
        assert!(platform("../etc").is_err());
        assert!(platform("").is_err());
        assert_eq!(
            parse(&args(&["--pid", "7"])).map(|o| o.platform).as_deref(),
            Ok("")
        );
    }

    #[test]
    fn a_game_key_is_read_and_one_with_a_space_a_newline_or_nothing_is_refused() {
        let game = |g: &str| parse(&args(&["--pid", "7", "--game", g])).map(|o| o.game);
        assert_eq!(
            game("env-n64-usa_donkey_kong_64").as_deref(),
            Ok("env-n64-usa_donkey_kong_64")
        );
        assert!(game("").is_err());
        assert!(game("a b").is_err());
        assert!(game("a\nb").is_err());
        assert!(game("../etc").is_err());
        assert!(game("/etc").is_err());
        assert_eq!(parse(&args(&["--pid", "7"])).map(|o| o.game).as_deref(), Ok(""));
    }

    #[test]
    fn any_games_key_is_read_as_attr_and_kept_apart_from_a_ports_game() {
        let parsed = parse(&args(&["--pid", "7", "--attr", "env-gb-usa.tetris"])).expect("parsed");
        assert_eq!(
            (parsed.attr.as_str(), parsed.game.as_str()),
            ("env-gb-usa.tetris", "")
        );
        assert!(parse(&args(&["--pid", "7", "--attr", "a b"])).is_err());
    }

    #[test]
    fn a_waiting_pickers_leave_file_is_read_and_a_relative_one_refused() {
        let parsed = parse(&args(&["--pid", "7", "--leave", "/run/user/1000/gotg/leave-9"]));
        assert!(parsed.is_ok_and(|o| o.leave == "/run/user/1000/gotg/leave-9"));
        assert!(parse(&args(&["--pid", "7"])).is_ok_and(|o| o.leave.is_empty()));
        assert!(parse(&args(&["--pid", "7", "--leave", "leave"])).is_err());
        assert!(parse(&args(&["--pid", "7", "--leave"])).is_err());
    }

    #[test]
    fn the_saves_to_push_and_the_client_are_read_and_nothing_odd_gets_through() {
        let parsed = parse(&args(&[
            "--pid",
            "7",
            "--saves",
            "env-n64-usa_donkey_kong_64",
            "--client",
            "/nix/store/x-gotg/share/gotg/bin/gotg",
        ]));
        assert!(parsed.is_ok_and(|o| o.saves == "env-n64-usa_donkey_kong_64" && o.client.ends_with("/gotg")));
        assert!(parse(&args(&["--pid", "7", "--saves", "env;rm -rf"])).is_err());
        let states = parse(&args(&[
            "--pid",
            "7",
            "--states",
            "slots=8;save=LEFTSHIFT+F{slot};load=F{slot}",
        ]));
        assert!(states.is_ok_and(|o| o.states.is_some_and(|s| s.slots == 8)));
        // A spec that cannot be pressed costs the states row, never the kill switch.
        for bad in ["", "slots=8;save=rm -rf;load=F1", "slots=1;save=F13;load=F7"] {
            assert!(
                parse(&args(&["--pid", "7", "--states", bad])).is_ok_and(|o| o.states.is_none()),
                "{bad:?}"
            );
        }
        assert!(
            parse(&args(&["--pid", "7", "--states"])).is_err(),
            "a flag with no value"
        );
        assert!(
            parse(&args(&["--pid", "7", "--client", "gotg"])).is_err(),
            "a path, not a name"
        );
    }

    #[test]
    fn pid_two_is_the_smallest_accepted() {
        assert_eq!(parse(&args(&["--pid", "2"])).map(|o| o.pid).ok(), Some(2));
    }
}
