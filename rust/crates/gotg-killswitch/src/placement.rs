//! Which window the bar goes over: the game's, by its process scope rather
//! than focus. Fed the compositor's windows (`sway`); no I/O.

/// A rectangle in the compositor's layout coordinates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

impl Rect {
    pub fn area(&self) -> i64 {
        i64::from(self.w.max(0)) * i64::from(self.h.max(0))
    }

    /// Where both are, or None where they do not meet.
    pub fn meet(&self, other: &Rect) -> Option<Rect> {
        let x = self.x.max(other.x);
        let y = self.y.max(other.y);
        let right = (self.x + self.w).min(other.x + other.w);
        let bottom = (self.y + self.h).min(other.y + other.h);
        (right > x && bottom > y).then_some(Rect {
            x,
            y,
            w: right - x,
            h: bottom - y,
        })
    }
}

/// One window, as the compositor describes it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Window {
    pub pid: i32,
    /// What the client draws, without borders or title bar.
    pub rect: Rect,
    pub output: String,
    pub output_rect: Rect,
    pub focused: bool,
    pub fullscreen: bool,
    /// On a workspace somebody can see, and not behind a tab.
    pub visible: bool,
}

/// Where on an output the bar goes: its left and top from the output's
/// corner, and the window's size there.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Spot {
    pub output: String,
    pub rect: Rect,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Place {
    /// No game window yet: across the top as before, since the bar is how a
    /// pad joins.
    Anywhere,
    /// The game's windows are all where nobody can see them.
    Hidden,
    Over(Spot),
}

/// Smaller than this is a helper (xalia, a 1x1 input window), not the game.
pub const SMALLEST: i32 = 100;

/// The game's window among those `ours` claims: fullscreen, then focused,
/// then the largest.
pub fn choose(windows: &[Window], ours: impl Fn(i32) -> bool) -> Place {
    let game: Vec<&Window> = windows
        .iter()
        .filter(|w| w.pid > 0 && w.rect.w >= SMALLEST && w.rect.h >= SMALLEST && ours(w.pid))
        .collect();
    if game.is_empty() {
        return Place::Anywhere;
    }
    let shown = game
        .iter()
        .filter(|w| w.visible)
        .filter_map(|w| Some((*w, w.rect.meet(&w.output_rect)?)));
    // max_by_key keeps the last of equals; reversed, the first in the tree wins.
    let best = shown
        .rev()
        .max_by_key(|(w, on)| (w.fullscreen, w.focused, on.area()));
    match best {
        Some((w, on)) => Place::Over(Spot {
            output: w.output.clone(),
            rect: Rect {
                x: on.x - w.output_rect.x,
                y: on.y - w.output_rect.y,
                w: on.w,
                h: on.h,
            },
        }),
        None => Place::Hidden,
    }
}

/// Whether a process is in the game's scope: its /proc/<pid>/cgroup names
/// the scope's path or one under it.
pub fn in_scope(cgroup_file: &str, scope: &str) -> bool {
    cgroup_file
        .lines()
        .filter_map(|line| line.strip_prefix("0::"))
        .any(|path| path == scope || path.strip_prefix(scope).is_some_and(|rest| rest.starts_with('/')))
}

#[cfg(test)]
mod tests {
    use super::*;

    const OUTPUT: Rect = Rect {
        x: 0,
        y: 0,
        w: 1920,
        h: 1080,
    };

    fn window(pid: i32, x: i32, y: i32, w: i32, h: i32) -> Window {
        Window {
            pid,
            rect: Rect { x, y, w, h },
            output: "DP-1".into(),
            output_rect: OUTPUT,
            visible: true,
            ..Window::default()
        }
    }

    fn over(x: i32, y: i32, w: i32, h: i32) -> Place {
        Place::Over(Spot {
            output: "DP-1".into(),
            rect: Rect { x, y, w, h },
        })
    }

    fn game(pid: i32) -> bool {
        (100..200).contains(&pid)
    }

    #[test]
    fn one_window_is_the_one() {
        assert_eq!(
            choose(&[window(100, 10, 20, 800, 600)], game),
            over(10, 20, 800, 600)
        );
    }

    #[test]
    fn no_window_of_the_games_is_anywhere() {
        assert_eq!(choose(&[], game), Place::Anywhere);
        assert_eq!(choose(&[window(7, 0, 0, 800, 600)], game), Place::Anywhere);
    }

    #[test]
    fn a_window_outside_the_scope_never_wins_even_focused() {
        let mut browser = window(7, 0, 0, 1920, 1080);
        browser.focused = true;
        browser.fullscreen = true;
        let windows = [browser, window(150, 100, 100, 640, 480)];
        assert_eq!(choose(&windows, game), over(100, 100, 640, 480));
    }

    #[test]
    fn the_bar_moves_to_the_game_when_the_launcher_closes() {
        let mut launcher = window(100, 600, 300, 700, 500);
        launcher.focused = true;
        let started = window(101, 0, 0, 1280, 720);
        assert_eq!(
            choose(&[launcher.clone(), started.clone()], game),
            over(600, 300, 700, 500)
        );
        assert_eq!(choose(&[started], game), over(0, 0, 1280, 720));
    }

    #[test]
    fn a_launcher_left_open_loses_to_the_fullscreen_game() {
        let mut launcher = window(100, 600, 300, 700, 500);
        launcher.focused = true;
        let mut playing = window(101, 0, 0, 1920, 1080);
        playing.fullscreen = true;
        assert_eq!(choose(&[launcher, playing], game), over(0, 0, 1920, 1080));
    }

    #[test]
    fn helpers_too_small_to_play_in_are_ignored() {
        let mut xalia = window(100, 0, 0, 1, 1);
        xalia.focused = true;
        let mut strip = window(101, 0, 0, 1920, 40);
        strip.fullscreen = true;
        assert_eq!(choose(&[xalia.clone(), strip], game), Place::Anywhere);
        assert_eq!(
            choose(&[xalia, window(102, 50, 50, 800, 600)], game),
            over(50, 50, 800, 600)
        );
    }

    #[test]
    fn of_several_the_focused_then_the_largest_wins() {
        let small = window(100, 0, 0, 400, 300);
        let large = window(101, 500, 0, 1000, 800);
        assert_eq!(
            choose(&[small.clone(), large.clone()], game),
            over(500, 0, 1000, 800)
        );
        let mut focused = small;
        focused.focused = true;
        assert_eq!(choose(&[focused, large], game), over(0, 0, 400, 300));
    }

    #[test]
    fn equals_go_to_the_first() {
        let windows = [window(100, 0, 0, 800, 600), window(101, 900, 0, 800, 600)];
        assert_eq!(choose(&windows, game), over(0, 0, 800, 600));
    }

    #[test]
    fn on_another_workspace_it_is_hidden() {
        let mut away = window(100, 0, 0, 800, 600);
        away.visible = false;
        assert_eq!(choose(&[away], game), Place::Hidden);
    }

    #[test]
    fn the_spot_is_from_the_outputs_corner_and_kept_on_it() {
        let mut right = window(100, 2000, 100, 800, 600);
        right.output = "HDMI-A-1".into();
        right.output_rect = Rect {
            x: 1920,
            y: 0,
            w: 2560,
            h: 1440,
        };
        let spot = |place| match place {
            Place::Over(spot) => spot,
            other => panic!("{other:?}"),
        };
        assert_eq!(
            spot(choose(&[right.clone()], game)),
            Spot {
                output: "HDMI-A-1".into(),
                rect: Rect {
                    x: 80,
                    y: 100,
                    w: 800,
                    h: 600
                }
            }
        );
        // Half off the left edge: only what is on the output.
        right.rect.x = 1620;
        assert_eq!(
            spot(choose(&[right], game)).rect,
            Rect {
                x: 0,
                y: 100,
                w: 500,
                h: 600
            }
        );
    }

    #[test]
    fn a_process_is_in_the_scope_or_under_it_and_nowhere_else() {
        let scope = "/user.slice/user@1000.service/app.slice/gotg-game-42.scope";
        assert!(in_scope(&format!("0::{scope}\n"), scope));
        assert!(in_scope(&format!("0::{scope}/wine\n"), scope));
        assert!(!in_scope(&format!("0::{scope}x\n"), scope));
        assert!(!in_scope(
            "0::/user.slice/user@1000.service/app.slice/app-steam.scope\n",
            scope
        ));
        assert!(!in_scope(&format!("1:name=systemd:{scope}\n"), scope));
    }
}
