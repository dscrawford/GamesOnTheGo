//! Whether Steam's overlay or its menu is up over the game, from what
//! gamescope says of the windows and of which app has the input. The reading of X is `steam_overlay_x11`; what the properties
//! add up to, and when that changes, is here and tested with no display.

use std::collections::HashMap;

/// What one top-level window carries that matters here.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Props {
    /// `STEAM_OVERLAY` is set: this window is Steam's overlay.
    pub overlay: bool,
    /// `STEAM_INPUT_FOCUS` is set: the overlay has taken input.
    pub input_focus: bool,
    /// `_NET_WM_WINDOW_OPACITY`; nothing drawn at zero.
    pub opacity: u32,
    pub mapped: bool,
}

#[derive(Debug, Default)]
pub struct Windows(HashMap<u32, Props>);

impl Windows {
    /// What `id` carries now, replacing what was known of it.
    pub fn note(&mut self, id: u32, props: Props) {
        self.0.insert(id, props);
    }

    /// `id` was destroyed (or could no longer be read).
    pub fn gone(&mut self, id: u32) {
        self.0.remove(&id);
    }

    /// Some mapped overlay window is drawn or has the input.
    pub fn up(&self) -> bool {
        self.0
            .values()
            .any(|w| w.mapped && w.overlay && (w.input_focus || w.opacity != 0))
    }
}

/// The app id gamescope gives Steam's own windows.
pub const STEAM_APP: u32 = 769;

/// One gamescope X server: its windows and, on the server Steam runs on, the
/// root's `GAMESCOPE_FOCUSED_APP`.
#[derive(Debug, Default)]
pub struct Screen {
    pub windows: Windows,
    pub focused_app: Option<u32>,
}

impl Screen {
    /// The overlay is up, or the Steam button has put Steam's menu over the
    /// game -- Steam's base window taking the input, which is no overlay.
    pub fn up(&self) -> bool {
        self.windows.up() || self.focused_app == Some(STEAM_APP)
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

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Transition {
    Up,
    Down,
    None,
}

/// Turns the level `up()` into one edge each way.
#[derive(Debug, Default)]
pub struct Seen {
    was: bool,
}

impl Seen {
    pub fn edge(&mut self, up: bool) -> Transition {
        let was = std::mem::replace(&mut self.was, up);
        match (was, up) {
            (false, true) => Transition::Up,
            (true, false) => Transition::Down,
            _ => Transition::None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SHOWN: Props = Props {
        overlay: true,
        input_focus: true,
        opacity: 0,
        mapped: true,
    };

    #[test]
    fn the_overlay_window_mapped_with_input_focus_is_up() {
        let mut windows = Windows::default();
        assert!(!windows.up(), "no windows, no overlay");
        windows.note(7, SHOWN);
        assert!(windows.up());
    }

    #[test]
    fn opacity_alone_is_up_and_nothing_drawn_or_taken_is_not() {
        let mut windows = Windows::default();
        windows.note(
            7,
            Props {
                input_focus: false,
                opacity: 0xffff_ffff,
                ..SHOWN
            },
        );
        assert!(windows.up());
        windows.note(
            7,
            Props {
                input_focus: false,
                ..SHOWN
            },
        );
        assert!(!windows.up(), "mapped but invisible and without the input");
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
        assert!(!windows.up());
    }

    #[test]
    fn destroying_the_window_brings_it_down() {
        let mut windows = Windows::default();
        windows.note(7, SHOWN);
        windows.gone(7);
        assert!(!windows.up());
        windows.gone(7);
    }

    #[test]
    fn it_stays_up_until_every_overlay_window_is_down() {
        let mut windows = Windows::default();
        windows.note(7, SHOWN);
        windows.note(9, SHOWN);
        windows.gone(7);
        assert!(windows.up(), "the other is still there");
        windows.note(
            9,
            Props {
                input_focus: false,
                ..SHOWN
            },
        );
        assert!(!windows.up());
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
        assert!(!windows.up());
    }

    #[test]
    fn steams_menu_with_the_input_is_up_with_no_overlay_window() {
        let mut screen = Screen::default();
        assert!(!screen.up(), "nothing focused is not up");
        screen.focused_app = Some(STEAM_APP);
        assert!(screen.up());
        screen.focused_app = Some(0x8000_1234);
        assert!(!screen.up(), "the game has the input again");
    }

    #[test]
    fn the_overlay_window_is_up_whichever_app_has_the_input() {
        let mut screen = Screen {
            focused_app: Some(0x8000_1234),
            ..Screen::default()
        };
        screen.windows.note(7, SHOWN);
        assert!(screen.up());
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

    #[test]
    fn each_edge_is_said_once() {
        let mut seen = Seen::default();
        assert_eq!(seen.edge(false), Transition::None, "starts down");
        assert_eq!(seen.edge(true), Transition::Up);
        assert_eq!(seen.edge(true), Transition::None);
        assert_eq!(seen.edge(false), Transition::Down);
        assert_eq!(seen.edge(false), Transition::None);
    }
}
