//! The menu's Configure screen: one seat's controls, each beside what it is bound to.
//! Only what the game hears changes; UI controls never read a walk (CLAUDE.md).

use crate::bindings::Bound;

/// How long danstick has to answer before the list says it did not.
pub const ASK_SECONDS: f64 = 3.0;

/// Where a walk from here is filed.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Filed {
    /// What the game is played with: the console's, or a port's own.
    #[default]
    InPlay,
    /// This game only, for a console game.
    Game,
}

/// What the screen asks of the menu.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Want {
    /// The seat's inputs under `filed`, from danstick.
    List(Filed),
    Bind {
        control: usize,
        add: bool,
        filed: Filed,
    },
    Forget {
        control: usize,
        filed: Filed,
    },
    Back,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Configure {
    /// The seat being configured.
    pub player: i32,
    /// The game's controls, the console's order.
    pub controls: usize,
    pub selected: usize,
    pub filed: Filed,
    /// The toggle to this game only is offered: the overlay knows the game.
    pub per_game: bool,
    /// danstick's last answer for this seat and scope; None while asked.
    pub listing: Option<Bound>,
    y_armed: bool,
    /// When danstick was last asked for this seat's inputs.
    asked_at: Option<f64>,
    /// Asked over ASK_SECONDS ago and still unanswered: set as the menu is viewed.
    pub unanswered: bool,
}

impl Configure {
    pub fn open(player: i32, controls: usize, per_game: bool) -> (Self, Want) {
        let screen = Self {
            player,
            controls,
            selected: 0,
            filed: Filed::InPlay,
            per_game,
            listing: None,
            y_armed: false,
            asked_at: None,
            unanswered: false,
        };
        (screen, Want::List(Filed::InPlay))
    }

    /// danstick answered: kept only for this seat.
    pub fn listed(&mut self, listing: Bound) {
        if listing.player == self.player {
            self.listing = Some(listing);
        }
    }

    /// One frame's presses: what went down this frame, and whether Y is still down.
    /// danstick was asked for the list at `now`.
    pub fn asked(&mut self, now: f64) {
        self.asked_at = Some(now);
    }

    /// No answer to the last ask within ASK_SECONDS: an older danstick, or none.
    pub fn late(&self, now: f64) -> bool {
        self.listing.is_none() && self.asked_at.is_some_and(|at| now - at >= ASK_SECONDS)
    }

    pub fn press(&mut self, pressed: &[&str], y_down: bool) -> Option<Want> {
        let has = |name: &str| pressed.contains(&name);
        let last = self.controls.saturating_sub(1);
        if has("dpup") || has("leftstick_up") {
            self.selected = if self.selected == 0 {
                last
            } else {
                self.selected - 1
            };
            self.y_armed = false;
        } else if has("dpdown") || has("leftstick_down") {
            self.selected = if self.selected >= last {
                0
            } else {
                self.selected + 1
            };
            self.y_armed = false;
        }
        if (has("leftshoulder") || has("rightshoulder")) && self.per_game {
            self.filed = match self.filed {
                Filed::InPlay => Filed::Game,
                Filed::Game => Filed::InPlay,
            };
            self.listing = None;
            return Some(Want::List(self.filed));
        }
        if self.controls == 0 {
            return has("b").then_some(Want::Back);
        }
        let (control, filed) = (self.selected, self.filed);
        if has("b") {
            return Some(Want::Back);
        }
        if has("a") {
            return Some(Want::Bind {
                control,
                add: false,
                filed,
            });
        }
        if has("x") {
            self.listing = None;
            return Some(Want::Forget { control, filed });
        }
        // Y fires on letting go: its press must not land in the walk as the input.
        if has("y") {
            self.y_armed = true;
        } else if self.y_armed && !y_down {
            self.y_armed = false;
            return Some(Want::Bind {
                control,
                add: true,
                filed,
            });
        }
        None
    }

    /// Rows `top..top + shown` of the list, keeping the selected one in view.
    pub fn window(&self, shown: usize) -> (usize, usize) {
        let shown = shown.max(1).min(self.controls.max(1));
        let top = self
            .selected
            .saturating_sub(shown / 2)
            .min(self.controls.saturating_sub(shown));
        (top, shown)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn screen(per_game: bool) -> Configure {
        Configure::open(2, 5, per_game).0
    }

    #[test]
    fn it_opens_on_the_first_control_asking_for_the_seats_inputs_as_played() {
        let (open, ask) = Configure::open(3, 21, true);
        assert_eq!((open.player, open.selected, open.filed), (3, 0, Filed::InPlay));
        assert_eq!(ask, Want::List(Filed::InPlay));
        assert_eq!(open.listing, None, "nothing shown until danstick says");
    }

    #[test]
    fn up_and_down_walk_the_list_round_its_ends() {
        let mut open = screen(false);
        assert_eq!(open.press(&["dpup"], false), None);
        assert_eq!(open.selected, 4, "up from the top is the bottom");
        open.press(&["dpdown"], false);
        assert_eq!(open.selected, 0);
        open.press(&["leftstick_down"], false);
        assert_eq!(open.selected, 1);
    }

    #[test]
    fn a_walks_the_control_x_resets_it_and_b_goes_back() {
        let mut open = screen(false);
        open.press(&["dpdown"], false);
        assert_eq!(
            open.press(&["a"], true),
            Some(Want::Bind {
                control: 1,
                add: false,
                filed: Filed::InPlay
            })
        );
        assert_eq!(
            open.press(&["x"], false),
            Some(Want::Forget {
                control: 1,
                filed: Filed::InPlay
            })
        );
        assert_eq!(open.press(&["b"], false), Some(Want::Back));
    }

    #[test]
    fn y_adds_an_input_once_it_is_let_go() {
        let mut open = screen(false);
        assert_eq!(open.press(&["y"], true), None, "not while it is down");
        assert_eq!(open.press(&[], true), None);
        assert_eq!(
            open.press(&[], false),
            Some(Want::Bind {
                control: 0,
                add: true,
                filed: Filed::InPlay
            })
        );
        assert_eq!(open.press(&[], false), None, "once");
    }

    #[test]
    fn moving_off_a_control_drops_the_y_that_was_for_it() {
        let mut open = screen(false);
        open.press(&["y"], true);
        open.press(&["dpdown"], true);
        assert_eq!(open.press(&[], false), None);
    }

    #[test]
    fn a_shoulder_switches_to_this_game_only_and_back_when_the_game_is_known() {
        let mut open = screen(true);
        open.listing = Some(Bound::default());
        assert_eq!(
            open.press(&["rightshoulder"], false),
            Some(Want::List(Filed::Game))
        );
        assert_eq!(open.listing, None, "the other scope's inputs are asked for");
        assert_eq!(
            open.press(&["a"], false),
            Some(Want::Bind {
                control: 0,
                add: false,
                filed: Filed::Game
            })
        );
        assert_eq!(
            open.press(&["leftshoulder"], false),
            Some(Want::List(Filed::InPlay))
        );

        let mut port = screen(false);
        assert_eq!(
            port.press(&["rightshoulder"], false),
            None,
            "nothing to switch to"
        );
        assert_eq!(port.filed, Filed::InPlay);
    }

    #[test]
    fn an_answer_for_another_seat_is_not_shown() {
        let mut open = screen(false);
        open.listed(Bound {
            player: 1,
            ..Bound::default()
        });
        assert_eq!(open.listing, None);
        open.listed(Bound {
            player: 2,
            ..Bound::default()
        });
        assert!(open.listing.is_some());
    }

    #[test]
    fn an_ask_nobody_answers_is_late_after_a_few_seconds_and_an_answer_ends_it() {
        let mut open = screen(false);
        open.asked(10_000.0);
        assert!(!open.late(10_002.0));
        assert!(open.late(10_000.0 + ASK_SECONDS));
        open.listed(Bound {
            player: 2,
            ..Bound::default()
        });
        assert!(!open.late(10_010.0), "answered");
    }

    #[test]
    fn the_window_keeps_the_cursor_in_view() {
        let mut open = Configure::open(1, 30, false).0;
        assert_eq!(open.window(10), (0, 10));
        open.selected = 15;
        assert_eq!(open.window(10), (10, 10));
        open.selected = 29;
        assert_eq!(open.window(10), (20, 10));
        let short = Configure::open(1, 4, false).0;
        assert_eq!(short.window(10), (0, 4));
    }
}
