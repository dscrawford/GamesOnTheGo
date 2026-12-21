//! Whether Steam's overlay or menu is up over the game, and when that holds the
//! pads back. The reading of X is `steam_overlay_x11`; how gamescope uses these
//! properties is `pick_primary_focus_and_override` in its `steamcompmgr.cpp`.

use std::collections::HashMap;
use std::fmt;

/// What one top-level window carries that matters here.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Props {
    /// `STEAM_OVERLAY` is set: this window is Steam's overlay.
    pub overlay: bool,
    /// `STEAM_INPUT_FOCUS`, a mode: 0 none, 2 the touch keyboard (the keys
    /// still go to the game), anything else the overlay has the input.
    pub input_focus: u32,
    /// `_NET_WM_WINDOW_OPACITY`; nothing drawn at zero.
    pub opacity: u32,
    pub width: u32,
    pub mapped: bool,
}

/// `STEAM_INPUT_FOCUS` while Steam's touch keyboard is up.
pub const TOUCH_KEYBOARD: u32 = 2;

/// How much of an overlay window is up.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Shown {
    /// Drawn while the game keeps the keys and pads: a notification (narrower
    /// than the screen, no input) or the touch keyboard.
    Aside,
    /// Full width and drawn, without the input.
    Drawn,
    Input,
}

impl Props {
    /// As gamescope sorts them: full width or asking for input is the
    /// overlay, anything else a notification.
    fn shown(&self, root_width: Option<u32>) -> Option<Shown> {
        if !self.mapped || !self.overlay {
            return None;
        }
        match self.input_focus {
            TOUCH_KEYBOARD => Some(Shown::Aside),
            0 if self.opacity == 0 => None,
            0 if root_width.is_some_and(|root| self.width < root) => Some(Shown::Aside),
            0 => Some(Shown::Drawn),
            _ => Some(Shown::Input),
        }
    }
}

#[derive(Debug, Default)]
pub struct Windows(HashMap<u32, Props>);

impl Windows {
    /// What `id` carries now, replacing what was known of it.
    pub fn note(&mut self, id: u32, props: Props) {
        self.0.insert(id, props);
    }

    /// `id` was resized.
    pub fn resized(&mut self, id: u32, width: u32) {
        if let Some(props) = self.0.get_mut(&id) {
            props.width = width;
        }
    }

    /// `id` was destroyed (or could no longer be read).
    pub fn gone(&mut self, id: u32) {
        self.0.remove(&id);
    }

    /// The most any mapped overlay window shows.
    pub fn shown(&self, root_width: Option<u32>) -> Option<Shown> {
        self.top(root_width).map(|(shown, _)| shown)
    }

    /// The overlay window showing the most, and what it carries.
    pub fn top(&self, root_width: Option<u32>) -> Option<(Shown, Overlay)> {
        self.0
            .iter()
            .filter_map(|(&id, w)| {
                let seen = Overlay {
                    id,
                    input_focus: w.input_focus,
                    opacity: w.opacity,
                    width: w.width,
                };
                Some((w.shown(root_width)?, seen))
            })
            .max_by_key(|&(shown, seen)| (shown, std::cmp::Reverse(seen.id)))
    }
}

/// The overlay window a reading came from, for the log.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Overlay {
    pub id: u32,
    pub input_focus: u32,
    pub opacity: u32,
    pub width: u32,
}

/// The app id gamescope gives Steam's own windows.
pub const STEAM_APP: u32 = 769;

/// One gamescope X server: its windows and, on the server Steam runs on, the
/// root's focus properties.
#[derive(Debug, Default)]
pub struct Screen {
    pub windows: Windows,
    pub root_width: Option<u32>,
    pub focused_app: Option<u32>,
    pub focused_gfx: Option<u32>,
    pub focused_window: Option<u32>,
}

impl Screen {
    pub fn reading(&self) -> Reading {
        let top = self.windows.top(self.root_width);
        Reading {
            window: top.map(|(shown, _)| shown),
            focused_app: self.focused_app,
            focused_gfx: self.focused_gfx,
            focused_window: self.focused_window,
            focus_aside: self.focused_window.is_some_and(|id| {
                self.windows.0.get(&id).and_then(|w| w.shown(self.root_width)) == Some(Shown::Aside)
            }),
            overlay: top.map(|(_, seen)| seen),
        }
    }
}

/// What every watched server says at once.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Reading {
    pub window: Option<Shown>,
    /// `GAMESCOPE_FOCUSED_APP`: the app of the window with the input, which
    /// is Steam whenever its overlay asks for any (a QAM, the touch keyboard).
    pub focused_app: Option<u32>,
    /// `GAMESCOPE_FOCUSED_APP_GFX`: the app on screen, Steam's own after the
    /// Steam button.
    pub focused_gfx: Option<u32>,
    /// Only for the log.
    pub focused_window: Option<u32>,
    /// The focused window is a notification of Steam's: gamescope keeps
    /// Steam focused through a toast when it already was.
    pub focus_aside: bool,
    /// Only for the log: the window `window` was read from.
    pub overlay: Option<Overlay>,
}

impl Reading {
    pub fn with(self, other: Reading) -> Reading {
        let (window, overlay) = if other.window > self.window {
            (other.window, other.overlay)
        } else {
            (self.window, self.overlay)
        };
        Reading {
            window,
            focused_app: self.focused_app.or(other.focused_app),
            focused_gfx: self.focused_gfx.or(other.focused_gfx),
            focused_window: self.focused_window.or(other.focused_window),
            focus_aside: self.focus_aside || other.focus_aside,
            overlay,
        }
    }

    /// The app on screen, not counting Steam focused on a toast of its own. A
    /// gamescope without `_GFX` says only the app with the input, which a
    /// touch keyboard makes Steam's.
    fn shown_app(&self) -> Option<u32> {
        let touch = self.overlay.is_some_and(|o| o.input_focus == TOUCH_KEYBOARD);
        match self.focused_gfx {
            Some(STEAM_APP) if self.focus_aside => None,
            Some(gfx) => Some(gfx),
            None => self
                .focused_app
                .filter(|&app| !((touch || self.focus_aside) && app == STEAM_APP)),
        }
    }

    /// Some app other than Steam is on screen: the game, in a game's session.
    pub fn game_has_input(&self) -> bool {
        self.shown_app().is_some_and(|app| app != 0 && app != STEAM_APP)
    }

    /// Why this is Steam over the game, if it is; a toast over the game is not.
    pub fn why(&self) -> Option<Why> {
        match (self.window, self.shown_app()) {
            (Some(Shown::Input), _) => Some(Why::Window),
            (_, Some(STEAM_APP)) => Some(Why::Steam),
            (Some(Shown::Drawn), _) if !self.game_has_input() => Some(Why::Drawn),
            _ => None,
        }
    }
}

impl fmt::Display for Reading {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let app = |app: Option<u32>| app.map_or_else(|| "none".to_owned(), |app| app.to_string());
        write!(
            f,
            "focused app {} gfx {}",
            app(self.focused_app),
            app(self.focused_gfx)
        )?;
        if let Some(window) = self.focused_window {
            write!(f, " window {window:#x}")?;
        }
        match self.overlay {
            Some(o) => write!(
                f,
                "; overlay {:#x} STEAM_INPUT_FOCUS {} opacity {:#x} width {}",
                o.id, o.input_focus, o.opacity, o.width
            ),
            None => f.write_str("; no overlay window shown"),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Why {
    /// An overlay window has the input.
    Window,
    /// The Steam button: Steam's own window has the input.
    Steam,
    /// An overlay window is drawn and no game has the input.
    Drawn,
}

impl fmt::Display for Why {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Why::Window => "its window has the input",
            Why::Steam => "Steam has the input",
            Why::Drawn => "its window is drawn and no game has the input",
        })
    }
}

/// The X displays worth a look: the game's own first, then one per socket in
/// `/tmp/.X11-unix` (`X0` is `:0`). With several Xwaylands the game is on
/// `STEAM_GAME_DISPLAY_0` while Steam and its overlay are on gamescope's first.
pub fn displays<'a>(own: Option<&str>, sockets: impl IntoIterator<Item = &'a str>) -> Vec<String> {
    let number = |name: &str| {
        let n = name.strip_prefix(':')?.split('.').next()?;
        (!n.is_empty() && n.bytes().all(|b| b.is_ascii_digit())).then(|| n.to_owned())
    };
    let mut found: Vec<String> = own
        .filter(|d| !d.is_empty())
        .map(str::to_owned)
        .into_iter()
        .collect();
    let own_number = own.and_then(number);
    let mut others: Vec<String> = sockets
        .into_iter()
        .filter_map(|s| s.strip_prefix('X'))
        .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        .filter(|n| own_number.as_deref() != Some(*n))
        .map(|n| format!(":{n}"))
        .collect();
    others.sort();
    others.dedup();
    found.extend(others);
    found
}

/// The longest the pads are held back with no word that Steam has gone.
pub const HOLD_SECONDS: f64 = 60.0;

/// GOTG_STEAM_HOLD_SECONDS, when it is a positive number of seconds.
pub fn hold_seconds(env: Option<&str>) -> f64 {
    env.and_then(|text| text.trim().parse::<f64>().ok())
        .filter(|s| s.is_finite() && *s > 0.0)
        .unwrap_or(HOLD_SECONDS)
}

/// The longest a start or a restart waits for the game to have the input.
pub const SETTLE_SECONDS: f64 = 30.0;
/// How long after our own window comes or goes on Steam's X server a
/// change of focus is put down to it.
pub const OWN_WINDOW_SECONDS: f64 = 2.0;

#[derive(Debug, Clone, Copy, PartialEq)]
enum Starting {
    /// A save is being loaded: the game is being stopped and started again.
    Reloading,
    /// The game is (re)starting since then and has not had the input yet.
    /// Over with no word of focus at all (the e2e's file): nothing to wait on.
    Since(f64),
}

/// How long Steam must keep the input before the pads are held back. A toast
/// can take it for a moment; the Steam button's menu and QAM stay open.
pub const STEADY_SECONDS: f64 = 0.5;

/// What the loop is to do and say.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Say {
    Nothing,
    /// Up and steady this long: hold.
    Hold(Why, f64),
    Release,
    /// Held this long with Steam still up: let go anyway.
    Capped(f64),
    /// Up, but not the Steam button.
    Ignored(Why, Because),
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Because {
    /// The game is not there yet.
    Starting,
    /// The overlay's own window has just come or gone.
    OwnWindow,
    /// Gone again after this many seconds, too soon to be a menu.
    Brief(f64),
}

impl fmt::Display for Because {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Because::Starting => f.write_str("the game is (re)starting"),
            Because::OwnWindow => f.write_str("the overlay's own window just came or went"),
            Because::Brief(up) => write!(f, "gone after {:.0} ms, a toast or a flick", up * 1000.0),
        }
    }
}

/// Turns readings into holds. A game (re)starting has no window, so gamescope
/// gives Steam the input: that is not the Steam button.
#[derive(Debug)]
pub struct Gate {
    hold_seconds: f64,
    starting: Option<Starting>,
    was_up: bool,
    /// Up since then and not yet held: waiting to see that it stays.
    pending: Option<(f64, Why)>,
    held: Option<f64>,
    own_window_at: Option<f64>,
}

impl Gate {
    pub fn new(now: f64, hold_seconds: f64) -> Self {
        Self {
            hold_seconds,
            starting: Some(Starting::Since(now)),
            was_up: false,
            pending: None,
            held: None,
            own_window_at: None,
        }
    }

    pub fn held(&self) -> bool {
        self.held.is_some()
    }

    /// The bar's window came or went: under gamescope it is on Steam's X
    /// server, and focus there can move with it.
    pub fn own_window(&mut self, now: f64) {
        self.own_window_at = Some(now);
    }

    pub fn step(&mut self, reading: Reading, reloading: bool, now: f64) -> Say {
        self.starting = match (reloading, self.starting) {
            (true, _) => Some(Starting::Reloading),
            (false, Some(Starting::Reloading)) => Some(Starting::Since(now)),
            (false, Some(Starting::Since(since)))
                if reading.focused_app.is_none()
                    || reading.game_has_input()
                    || now - since > SETTLE_SECONDS =>
            {
                None
            }
            (false, starting) => starting,
        };
        let why = reading.why();
        // Each edge once: what was up when a start ended is not a new opening.
        let rising = why.is_some() && !self.was_up;
        self.was_up = why.is_some();
        if let Some(since) = self.held {
            return match why {
                None => {
                    self.held = None;
                    Say::Release
                }
                Some(_) if now - since >= self.hold_seconds => {
                    self.held = None;
                    Say::Capped(now - since)
                }
                Some(_) => Say::Nothing,
            };
        }
        match (why, self.pending) {
            (None, Some((since, why))) => {
                self.pending = None;
                Say::Ignored(why, Because::Brief(now - since))
            }
            // A save began loading while it was being waited on.
            (Some(_), Some(_)) if self.starting.is_some() => {
                self.pending = None;
                Say::Nothing
            }
            (Some(why), _) if rising && self.starting.is_some() => Say::Ignored(why, Because::Starting),
            (Some(why), pending) if rising || pending.is_some() => {
                let since = pending.map_or(now, |(since, _)| since);
                // Steam's overlay taking the input is Steam's doing whatever ours does.
                let ours = self
                    .own_window_at
                    .is_some_and(|at| (since - at).abs() <= OWN_WINDOW_SECONDS);
                if why != Why::Window && ours {
                    self.pending = None;
                    return Say::Ignored(why, Because::OwnWindow);
                }
                self.steady(why, since, now)
            }
            _ => Say::Nothing,
        }
    }

    fn steady(&mut self, why: Why, since: f64, now: f64) -> Say {
        if now - since >= STEADY_SECONDS {
            self.pending = None;
            self.held = Some(now);
            Say::Hold(why, now - since)
        } else {
            self.pending = Some((since, why));
            Say::Nothing
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SHOWN: Props = Props {
        overlay: true,
        input_focus: 1,
        opacity: 0,
        width: 1280,
        mapped: true,
    };
    // A Deck's panel, as gamescope's root.
    const ROOT: Option<u32> = Some(1280);
    const GAME: u32 = 0x8000_1234;
    // Monotonic clocks count from boot: never start a test at zero.
    const T: f64 = 10_000.0;

    fn focused(app: u32) -> Reading {
        Reading {
            window: None,
            focused_app: Some(app),
            ..Reading::default()
        }
    }

    fn steam() -> Reading {
        focused(STEAM_APP)
    }

    /// Steps once on `reading` at `at` (nothing yet) and again once it has been steady.
    fn holds(gate: &mut Gate, reading: Reading, at: f64) -> Say {
        assert_eq!(gate.step(reading, false, at), Say::Nothing, "not at once");
        gate.step(reading, false, at + STEADY_SECONDS)
    }

    /// A gate whose game has started and has the input.
    fn playing() -> Gate {
        let mut gate = Gate::new(T, HOLD_SECONDS);
        assert_eq!(gate.step(focused(GAME), false, T + 1.0), Say::Nothing);
        gate
    }

    #[test]
    fn the_overlay_window_mapped_with_input_focus_takes_the_input() {
        let mut windows = Windows::default();
        assert_eq!(windows.shown(ROOT), None, "no windows, no overlay");
        windows.note(7, SHOWN);
        assert_eq!(windows.shown(ROOT), Some(Shown::Input));
    }

    #[test]
    fn opacity_alone_is_drawn_and_nothing_drawn_or_taken_is_nothing() {
        let mut windows = Windows::default();
        let drawn = Props {
            input_focus: 0,
            opacity: 0xffff_ffff,
            ..SHOWN
        };
        windows.note(7, drawn);
        assert_eq!(windows.shown(ROOT), Some(Shown::Drawn));
        windows.note(
            7,
            Props {
                input_focus: 0,
                ..SHOWN
            },
        );
        assert_eq!(
            windows.shown(ROOT),
            None,
            "mapped but invisible and without the input"
        );
        windows.note(7, drawn);
        windows.note(8, SHOWN);
        assert_eq!(
            windows.shown(ROOT),
            Some(Shown::Input),
            "the most any window shows"
        );
    }

    #[test]
    fn an_unmapped_overlay_is_down() {
        let mut windows = Windows::default();
        windows.note(
            7,
            Props {
                mapped: false,
                ..SHOWN
            },
        );
        assert_eq!(windows.shown(ROOT), None);
    }

    #[test]
    fn destroying_the_window_brings_it_down() {
        let mut windows = Windows::default();
        windows.note(7, SHOWN);
        windows.gone(7);
        assert_eq!(windows.shown(ROOT), None);
        windows.gone(7);
    }

    #[test]
    fn it_stays_up_until_every_overlay_window_is_down() {
        let mut windows = Windows::default();
        windows.note(7, SHOWN);
        windows.note(9, SHOWN);
        windows.gone(7);
        assert!(windows.shown(ROOT).is_some(), "the other is still there");
        windows.note(
            9,
            Props {
                input_focus: 0,
                ..SHOWN
            },
        );
        assert_eq!(windows.shown(ROOT), None);
    }

    #[test]
    fn a_window_that_is_not_the_overlay_is_nothing_whatever_it_has() {
        let mut windows = Windows::default();
        windows.note(
            3,
            Props {
                overlay: false,
                opacity: 0xffff_ffff,
                ..SHOWN
            },
        );
        assert_eq!(windows.shown(ROOT), None);
    }

    #[test]
    fn steams_menu_with_the_input_is_steam_with_no_overlay_window() {
        assert_eq!(Reading::default().why(), None, "nothing focused is not up");
        assert_eq!(steam().why(), Some(Why::Steam));
        assert_eq!(focused(GAME).why(), None, "the game has the input again");
    }

    #[test]
    fn an_overlay_window_with_the_input_is_up_whichever_app_is_focused() {
        let mut screen = Screen {
            focused_app: Some(GAME),
            ..Screen::default()
        };
        screen.windows.note(7, SHOWN);
        assert_eq!(screen.reading().why(), Some(Why::Window));
    }

    #[test]
    fn a_drawn_window_is_nothing_while_the_game_has_the_input() {
        let toast = |app| Reading {
            window: Some(Shown::Drawn),
            focused_app: app,
            ..Reading::default()
        };
        assert_eq!(toast(Some(GAME)).why(), None, "a toast over the game");
        assert_eq!(toast(Some(STEAM_APP)).why(), Some(Why::Steam));
        assert_eq!(toast(None).why(), Some(Why::Drawn), "no word of focus: as before");
    }

    #[test]
    fn readings_of_several_servers_add_up() {
        let game_display = Reading {
            window: Some(Shown::Drawn),
            focused_app: None,
            ..Reading::default()
        };
        let steams = focused(STEAM_APP);
        assert_eq!(
            game_display.with(steams),
            Reading {
                window: Some(Shown::Drawn),
                focused_app: Some(STEAM_APP),
                ..Reading::default()
            }
        );
    }

    #[test]
    fn the_steam_button_holds_and_letting_go_releases() {
        let mut gate = playing();
        assert_eq!(
            holds(&mut gate, steam(), T + 2.0),
            Say::Hold(Why::Steam, STEADY_SECONDS)
        );
        assert!(gate.held());
        assert_eq!(gate.step(steam(), false, T + 3.0), Say::Nothing, "said once");
        assert_eq!(gate.step(focused(GAME), false, T + 4.0), Say::Release);
        assert!(!gate.held());
        assert_eq!(gate.step(focused(GAME), false, T + 5.0), Say::Nothing);
    }

    #[test]
    fn loading_a_save_is_not_the_steam_button() {
        // Seen on a Deck: the game stopped, gamescope gave Steam the input,
        // and every pad was held back.
        let mut gate = playing();
        assert_eq!(gate.step(focused(GAME), true, T + 2.0), Say::Nothing);
        assert_eq!(
            gate.step(steam(), true, T + 2.5),
            Say::Ignored(Why::Steam, Because::Starting)
        );
        assert_eq!(gate.step(steam(), true, T + 3.0), Say::Nothing, "said once");
        // The wrapper has started the game again; it is still booting.
        assert_eq!(gate.step(steam(), false, T + 9.0), Say::Nothing);
        assert_eq!(gate.step(steam(), false, T + 20.0), Say::Nothing);
        assert_eq!(gate.step(focused(GAME), false, T + 21.0), Say::Nothing);
        assert!(!gate.held());
        assert_eq!(
            holds(&mut gate, steam(), T + 30.0),
            Say::Hold(Why::Steam, STEADY_SECONDS),
            "the Steam button after the game is back holds again"
        );
    }

    #[test]
    fn a_game_starting_is_not_the_steam_button_either() {
        let mut gate = Gate::new(T, HOLD_SECONDS);
        assert_eq!(
            gate.step(steam(), false, T),
            Say::Ignored(Why::Steam, Because::Starting)
        );
        assert_eq!(gate.step(focused(GAME), false, T + 5.0), Say::Nothing);
        assert_eq!(
            holds(&mut gate, steam(), T + 6.0),
            Say::Hold(Why::Steam, STEADY_SECONDS)
        );
    }

    #[test]
    fn a_game_that_never_takes_the_input_is_waited_for_a_while_only() {
        let mut gate = playing();
        gate.step(focused(GAME), true, T + 2.0);
        gate.step(steam(), false, T + 3.0);
        assert_eq!(
            gate.step(steam(), false, T + 3.0 + SETTLE_SECONDS + 1.0),
            Say::Nothing
        );
        assert!(!gate.held(), "what was up when the wait ended is no new opening");
        // Readings with no focus at all (the e2e's file) end it with the load.
        let mut gate = Gate::new(T, HOLD_SECONDS);
        gate.step(Reading::default(), true, T + 1.0);
        gate.step(Reading::default(), false, T + 2.0);
        let window = Reading {
            window: Some(Shown::Input),
            focused_app: None,
            ..Reading::default()
        };
        assert_eq!(
            holds(&mut gate, window, T + 3.0),
            Say::Hold(Why::Window, STEADY_SECONDS)
        );
    }

    #[test]
    fn a_hold_with_no_word_of_steam_going_is_let_go() {
        let mut gate = playing();
        assert_eq!(
            holds(&mut gate, steam(), T + 2.0 - STEADY_SECONDS),
            Say::Hold(Why::Steam, STEADY_SECONDS)
        );
        assert_eq!(
            gate.step(steam(), false, T + 2.0 + HOLD_SECONDS - 0.1),
            Say::Nothing
        );
        assert_eq!(
            gate.step(steam(), false, T + 2.0 + HOLD_SECONDS),
            Say::Capped(HOLD_SECONDS)
        );
        assert!(!gate.held());
        assert_eq!(
            gate.step(steam(), false, T + 200.0),
            Say::Nothing,
            "not held again while up"
        );
        assert_eq!(
            gate.step(focused(GAME), false, T + 201.0),
            Say::Nothing,
            "nothing to release"
        );
        assert_eq!(
            holds(&mut gate, steam(), T + 202.0),
            Say::Hold(Why::Steam, STEADY_SECONDS),
            "a new opening holds"
        );
    }

    #[test]
    fn a_walk_ending_after_the_start_is_not_the_steam_button() {
        // Seen on a Deck: player 3's buttons walked at a combo launch, then
        // "steam overlay up; 3 pad(s) held back" and a menu deaf to everyone.
        let mut gate = playing();
        let walked = T + 45.0;
        gate.own_window(walked);
        assert_eq!(
            gate.step(steam(), false, walked + 0.5),
            Say::Ignored(Why::Steam, Because::OwnWindow)
        );
        assert_eq!(
            gate.step(steam(), false, walked + 10.0),
            Say::Nothing,
            "still no hold"
        );
        assert!(!gate.held());
        assert_eq!(gate.step(focused(GAME), false, walked + 11.0), Say::Nothing);
        assert_eq!(
            holds(&mut gate, steam(), walked + 20.0),
            Say::Hold(Why::Steam, STEADY_SECONDS),
            "the Steam button later still holds"
        );
    }

    #[test]
    fn steams_own_overlay_taking_the_input_holds_even_beside_our_window() {
        let mut gate = playing();
        gate.own_window(T + 5.0);
        let taken = Reading {
            window: Some(Shown::Input),
            focused_app: Some(STEAM_APP),
            ..Reading::default()
        };
        assert_eq!(
            holds(&mut gate, taken, T + 5.5),
            Say::Hold(Why::Window, STEADY_SECONDS)
        );
    }

    #[test]
    fn a_toast_over_the_game_holds_nobody() {
        let mut gate = playing();
        let toast = Reading {
            window: Some(Shown::Drawn),
            focused_app: Some(GAME),
            ..Reading::default()
        };
        assert_eq!(gate.step(toast, false, T + 2.0), Say::Nothing);
        let quick_access = Reading {
            window: Some(Shown::Input),
            focused_app: Some(GAME),
            ..Reading::default()
        };
        assert_eq!(
            holds(&mut gate, quick_access, T + 3.0),
            Say::Hold(Why::Window, STEADY_SECONDS)
        );
    }

    #[test]
    fn a_notification_drawn_without_focus_moving_holds_nobody() {
        let mut gate = playing();
        let toast = Reading {
            window: Some(Shown::Drawn),
            focused_app: Some(GAME),
            ..Reading::default()
        };
        for tenth in 0..60 {
            let at = T + 2.0 + f64::from(tenth) / 10.0;
            assert_eq!(gate.step(toast, false, at), Say::Nothing, "{at}");
        }
        assert_eq!(gate.step(focused(GAME), false, T + 9.0), Say::Nothing);
        assert!(!gate.held());
    }

    #[test]
    fn focus_flicking_to_steam_with_a_notification_holds_nobody() {
        // Seen on a Deck 25 s into Mario Party 3 with nobody near the Steam
        // button: "steam overlay up (its window has the input; focused app
        // 769); 1 pad(s) held back".
        let mut gate = Gate::new(T, HOLD_SECONDS);
        assert_eq!(
            gate.step(steam(), false, T + 0.5),
            Say::Ignored(Why::Steam, Because::Starting)
        );
        assert_eq!(gate.step(focused(GAME), false, T + 3.0), Say::Nothing);
        let toast = Reading {
            window: Some(Shown::Input),
            focused_app: Some(STEAM_APP),
            ..Reading::default()
        };
        let at = T + 25.0;
        assert_eq!(gate.step(toast, false, at), Say::Nothing);
        assert_eq!(gate.step(toast, false, at + 0.3), Say::Nothing);
        match gate.step(focused(GAME), false, at + 0.4) {
            Say::Ignored(Why::Window, Because::Brief(up)) => assert!((up - 0.4).abs() < 1e-6, "{up}"),
            other => panic!("{other:?}"),
        }
        assert!(!gate.held());
        assert_eq!(gate.step(focused(GAME), false, at + 1.0), Say::Nothing);
        assert_eq!(
            holds(&mut gate, steam(), T + 40.0),
            Say::Hold(Why::Steam, STEADY_SECONDS),
            "the Steam button still holds"
        );
    }

    #[test]
    fn steam_taking_the_input_holds_once_it_has_kept_it() {
        let mut gate = playing();
        let at = T + 10.0;
        assert_eq!(gate.step(steam(), false, at), Say::Nothing);
        assert_eq!(
            gate.step(steam(), false, at + STEADY_SECONDS - 0.01),
            Say::Nothing
        );
        assert!(!gate.held());
        // The reason it holds with is the latest: Steam's overlay took the input.
        let taken = Reading {
            window: Some(Shown::Input),
            focused_app: Some(STEAM_APP),
            ..Reading::default()
        };
        assert_eq!(
            gate.step(taken, false, at + STEADY_SECONDS),
            Say::Hold(Why::Window, STEADY_SECONDS)
        );
    }

    #[test]
    fn a_save_loading_while_steam_is_waited_on_holds_nobody() {
        let mut gate = playing();
        assert_eq!(gate.step(steam(), false, T + 5.0), Say::Nothing);
        assert_eq!(gate.step(steam(), true, T + 5.2), Say::Nothing);
        assert_eq!(gate.step(steam(), true, T + 9.0), Say::Nothing);
        assert!(!gate.held());
    }

    #[test]
    fn our_window_coming_while_steam_is_waited_on_is_ours() {
        let mut gate = playing();
        assert_eq!(gate.step(steam(), false, T + 5.0), Say::Nothing);
        gate.own_window(T + 5.2);
        assert_eq!(
            gate.step(steam(), false, T + 5.0 + STEADY_SECONDS),
            Say::Ignored(Why::Steam, Because::OwnWindow)
        );
        assert_eq!(gate.step(steam(), false, T + 9.0), Say::Nothing);
        assert!(!gate.held());
    }

    #[test]
    fn a_reading_says_what_it_was_read_from() {
        let mut screen = Screen {
            root_width: ROOT,
            focused_app: Some(STEAM_APP),
            focused_gfx: Some(GAME),
            focused_window: Some(0x0060_0003),
            ..Screen::default()
        };
        assert_eq!(
            screen.reading().to_string(),
            "focused app 769 gfx 2147488308 window 0x600003; no overlay window shown"
        );
        screen.windows.note(
            0x0040_0007,
            Props {
                opacity: 0xffff_ffff,
                input_focus: 2,
                width: 400,
                ..SHOWN
            },
        );
        assert_eq!(
            screen.reading().to_string(),
            "focused app 769 gfx 2147488308 window 0x600003; \
             overlay 0x400007 STEAM_INPUT_FOCUS 2 opacity 0xffffffff width 400"
        );
        assert_eq!(
            Reading::default().to_string(),
            "focused app none gfx none; no overlay window shown"
        );
    }

    /// Steam's server as gamescope leaves it, `overlay` its one overlay window.
    fn steams(app: u32, gfx: Option<u32>, overlay: Option<Props>) -> Screen {
        let mut screen = Screen {
            root_width: ROOT,
            focused_app: Some(app),
            focused_gfx: gfx,
            ..Screen::default()
        };
        if let Some(props) = overlay {
            screen.windows.note(OVERLAY, props);
        }
        screen
    }
    const OVERLAY: u32 = 0x0040_0007;
    const TOAST: Props = Props {
        input_focus: 0,
        opacity: 0xffff_ffff,
        width: 400,
        ..SHOWN
    };

    #[test]
    fn a_notification_is_narrower_than_the_screen_and_holds_nobody() {
        let screen = steams(GAME, Some(GAME), Some(TOAST));
        assert_eq!(screen.reading().window, Some(Shown::Aside));
        assert_eq!(screen.reading().why(), None);
        // Nobody else focused: still a toast, not the overlay drawn.
        let screen = steams(0, None, Some(TOAST));
        assert_eq!(screen.reading().why(), None);
    }

    #[test]
    fn the_touch_keyboard_leaves_the_keys_with_the_game() {
        let keyboard = Props {
            input_focus: TOUCH_KEYBOARD,
            opacity: 0xffff_ffff,
            ..SHOWN
        };
        // gamescope names Steam as the app with the input for it.
        assert_eq!(
            steams(STEAM_APP, Some(GAME), Some(keyboard)).reading().why(),
            None
        );
        assert_eq!(
            steams(STEAM_APP, None, Some(keyboard)).reading().why(),
            None,
            "a gamescope without _GFX"
        );
    }

    #[test]
    fn the_quick_access_menu_and_the_steam_button_hold() {
        let quick_access = Props {
            input_focus: 1,
            opacity: 0xffff_ffff,
            ..SHOWN
        };
        assert_eq!(
            steams(STEAM_APP, Some(GAME), Some(quick_access)).reading().why(),
            Some(Why::Window)
        );
        assert_eq!(
            steams(STEAM_APP, Some(STEAM_APP), None).reading().why(),
            Some(Why::Steam),
            "Steam's own window on screen"
        );
        assert_eq!(steams(STEAM_APP, None, None).reading().why(), Some(Why::Steam));
    }

    #[test]
    fn steam_kept_focused_on_its_own_toast_is_not_the_steam_button() {
        let mut screen = steams(STEAM_APP, Some(STEAM_APP), Some(TOAST));
        screen.focused_window = Some(OVERLAY);
        assert!(screen.reading().focus_aside);
        assert_eq!(screen.reading().why(), None);
        screen.focused_window = Some(0x0060_0003);
        assert_eq!(
            screen.reading().why(),
            Some(Why::Steam),
            "another window of Steam's"
        );
    }

    #[test]
    fn a_notification_for_seconds_holds_nobody() {
        let mut gate = playing();
        let toast = steams(GAME, Some(GAME), Some(TOAST)).reading();
        let touchable = steams(
            STEAM_APP,
            Some(GAME),
            Some(Props {
                input_focus: TOUCH_KEYBOARD,
                ..TOAST
            }),
        )
        .reading();
        for tenth in 0..50 {
            let at = T + 2.0 + f64::from(tenth) / 10.0;
            let reading = if tenth % 2 == 0 { toast } else { touchable };
            assert_eq!(gate.step(reading, false, at), Say::Nothing, "{at}");
        }
        assert!(!gate.held());
    }

    #[test]
    fn the_hold_limit_is_settable_and_nonsense_is_the_default() {
        assert_eq!(hold_seconds(None), HOLD_SECONDS);
        assert_eq!(hold_seconds(Some("120")), 120.0);
        assert_eq!(hold_seconds(Some(" 7.5 ")), 7.5);
        for nonsense in ["", "0", "-3", "never", "inf", "NaN"] {
            assert_eq!(hold_seconds(Some(nonsense)), HOLD_SECONDS, "{nonsense}");
        }
    }

    #[test]
    fn the_games_display_comes_first_and_steams_is_found_beside_it() {
        assert_eq!(displays(Some(":1"), ["X0", "X1"]), [":1", ":0"]);
        assert_eq!(displays(Some(":1.0"), ["X1", "X0"]), [":1.0", ":0"]);
        assert_eq!(displays(None, ["X2", "X0", "junk", "X"]), [":0", ":2"]);
        assert_eq!(
            displays(Some(":0"), ["X0"]),
            [":0"],
            "one Xwayland, one connection"
        );
    }
}
