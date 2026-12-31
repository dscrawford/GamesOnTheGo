//! Rebinding a controller in the middle of a game: both shoulders and Select,
//! held for three seconds, and danstick walks that pad's buttons again.
//!
//! The binding is danstick's, not the game's: the emulator reads a clone whose
//! buttons danstick decides, so remapping there changes every game at once and
//! touches no emulator's settings. danstick runs the wizard with no session --
//! it grabs only this seat's pad and holds its clone back, so the game sees
//! nothing while the buttons are walked, and everybody else keeps playing.
//!
//! This is the decision half, with no socket and no clock of its own: what
//! to ask danstick, and what the bar should show while it answers.

use serde_json::json;

use std::collections::BTreeSet;

use crate::events::{Event, Seat};
use crate::pressing::{Binding, Held};

/// How long danstick has to begin the walk before the bar gives up on it: a
/// daemon too old to know `map` with no session answers with an error, but
/// one that is not there answers nothing at all.
pub const ASK_SECONDS: f64 = 4.0;

/// How long the finished walk stays on the bar, so it reads as done rather
/// than as vanished.
pub const LINGER_SECONDS: f64 = 0.8;

#[derive(Debug, Clone, PartialEq)]
enum Phase {
    Idle,
    Asked { player: i32, since: f64 },
    Walking(View),
    Ended { view: View, until: f64 },
}

/// What the bar draws for a rebind.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct View {
    pub player: i32,
    /// danstick's control id being asked for; empty until the first step.
    pub control: String,
    /// 0-based step, and how many there are.
    pub index: i32,
    pub total: i32,
    /// 0..1 through the long hold that finishes early.
    pub finish: f64,
    /// Some once it has ended: whether danstick kept the new buttons.
    pub stored: Option<bool>,
    /// What is down on the pad, heard from danstick while it walks; None
    /// when the clone is the place to look instead.
    pub held: Option<Held>,
    /// The press joins the control as a second input (`bind` with `add`).
    pub adding: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Rebind {
    phase: Phase,
    /// What the walk has bound so far, as its last step said.
    captured: Vec<Binding>,
    held: Held,
    /// Who is seated, as the last `state` said.
    seated: Vec<Seat>,
    ports_off: Vec<i32>,
    rumble_off: Vec<i32>,
    /// One control rather than the walk: danstick counts its step as the
    /// control's place in the whole layout, and the bar shows 1 of 1.
    single: bool,
    /// The one control's press is a second input.
    adding: bool,
    /// Pads already walked unasked this session, by seat and node: one
    /// that was let go without saving is not asked again -- the chord is
    /// still there -- or the panel would come back for ever.
    offered: BTreeSet<(i32, String)>,
}

impl Default for Rebind {
    fn default() -> Self {
        Self {
            phase: Phase::Idle,
            captured: Vec::new(),
            held: Held::default(),
            seated: Vec::new(),
            ports_off: Vec::new(),
            rumble_off: Vec::new(),
            single: false,
            adding: false,
            offered: BTreeSet::new(),
        }
    }
}

impl Rebind {
    /// The chord fired on `player`'s pad: the line to send danstick, or None
    /// while another rebind is on screen -- one at a time, as the bar has
    /// room for one controller.
    pub fn start(&mut self, player: i32, layout: &str, scope: &str, now: f64) -> Option<String> {
        self.expire(now);
        if self.phase != Phase::Idle || player < 1 {
            return None;
        }
        self.begin(player, false, false, now);
        Some(json!({"cmd": "map", "player": player, "layout": layout, "scope": scope}).to_string())
    }

    /// One control of `player`'s pad walked again (`bind`): the next press
    /// replaces its binding, or with `add` joins it as a second input. The
    /// layout is named as `map` names it; a danstick that reads it files the
    /// bind where the console's walk is kept, whatever walk is in play.
    pub fn bind(
        &mut self,
        player: i32,
        control: &str,
        layout: &str,
        scope: &str,
        add: bool,
        now: f64,
    ) -> Option<String> {
        self.expire(now);
        if self.phase != Phase::Idle || player < 1 {
            return None;
        }
        self.begin(player, true, add, now);
        let mut line =
            json!({"cmd": "bind", "player": player, "control": control, "layout": layout, "scope": scope});
        if add {
            line["add"] = json!(true);
        }
        Some(line.to_string())
    }

    fn begin(&mut self, player: i32, single: bool, adding: bool, now: f64) {
        self.adding = adding;
        self.phase = Phase::Asked { player, since: now };
        self.captured.clear();
        self.held = Held::default();
        self.single = single;
    }

    /// The command never reached danstick: over at once, as a walk nothing was
    /// kept from, rather than an empty panel waiting out `ASK_SECONDS`.
    pub fn unsent(&mut self, now: f64) {
        if let Phase::Asked { player, .. } = self.phase {
            self.end(
                View {
                    player,
                    ..View::default()
                },
                false,
                now,
            );
        }
    }

    /// Nothing can draw the walk: danstick's `cancel` (keeps nothing), so the
    /// pad it grabbed goes back to the game. None when no walk is on.
    pub fn abandon(&mut self, now: f64) -> Option<String> {
        let view = match &self.phase {
            Phase::Asked { player, .. } => View {
                player: *player,
                adding: self.adding,
                ..View::default()
            },
            Phase::Walking(view) => view.clone(),
            Phase::Idle | Phase::Ended { .. } => return None,
        };
        self.end(view, false, now);
        Some(json!({"cmd": "cancel"}).to_string())
    }

    fn player(&self) -> Option<i32> {
        match &self.phase {
            Phase::Idle => None,
            Phase::Asked { player, .. } => Some(*player),
            Phase::Walking(view) | Phase::Ended { view, .. } => Some(view.player),
        }
    }

    /// One danstick event. Only this rebind's player's, and only while one is
    /// on: somebody else's wizard at the picker is not ours to draw.
    pub fn apply(&mut self, event: &Event, now: f64) {
        if let Event::State {
            seated,
            ports_off,
            rumble_off,
            ..
        } = event
        {
            self.seated.clone_from(seated);
            self.ports_off.clone_from(ports_off);
            self.rumble_off.clone_from(rumble_off);
        }
        let Some(ours) = self.player() else { return };
        // The pad being walked went away (switched off, out of range): its
        // seat is empty. Nobody can finish a walk on it, so the panel does
        // not wait for one.
        if let (Event::State { seated, .. }, Phase::Walking(view)) = (event, &self.phase)
            && !seated.iter().any(|seat| seat.player == ours)
        {
            let view = view.clone();
            self.end(view, false, now);
            return;
        }
        if matches!(self.phase, Phase::Ended { .. }) {
            return;
        }
        let mine = |player: i32| player == ours || player == 0;
        let current = match &self.phase {
            Phase::Walking(view) => view.clone(),
            _ => View {
                player: ours,
                adding: self.adding,
                ..View::default()
            },
        };
        match event {
            Event::Mapping {
                player,
                control,
                index,
                total,
                done,
                stored,
                captured,
                ..
            } if mine(*player) => {
                if *done {
                    self.end(current, *stored, now);
                } else {
                    self.captured.clone_from(captured);
                    let (index, total) = if self.single { (0, 1) } else { (*index, *total) };
                    self.phase = Phase::Walking(View {
                        control: control.clone(),
                        index,
                        total,
                        finish: 0.0,
                        ..current
                    });
                }
            }
            Event::Input {
                player,
                kind,
                index,
                value,
            } if mine(*player) => self.held.raw(&self.captured, *kind, *index, *value),
            Event::Finish { player, frac } if mine(*player) => {
                if let Phase::Walking(view) = &mut self.phase {
                    view.finish = frac.clamp(0.0, 1.0);
                }
            }
            // A refusal while asking is this rebind's: danstick too old, or the
            // seat gone. Once walking, an error is somebody else's command --
            // and so, even while asking, is a danstick that does not know some
            // other command. The menu's `focus` is refused by a daemon without
            // it, and that refusal arrived just after the `map` a rebind from
            // the menu sends: the bar said "Nothing changed" and went up while
            // danstick walked the pad it had grabbed, every button dead until
            // the game ended.
            Event::Error { message }
                if matches!(self.phase, Phase::Asked { .. })
                    && !about_another_command(message, self.single) =>
            {
                self.end(current, false, now);
            }
            _ => {}
        }
    }

    fn end(&mut self, view: View, stored: bool, now: f64) {
        self.phase = Phase::Ended {
            view: View {
                stored: Some(stored),
                ..view
            },
            until: now + LINGER_SECONDS,
        };
    }

    fn expire(&mut self, now: f64) {
        match &self.phase {
            Phase::Asked { since, .. } if now - since >= ASK_SECONDS => self.phase = Phase::Idle,
            Phase::Ended { until, .. } if now >= *until => self.phase = Phase::Idle,
            _ => {}
        }
    }

    /// A seat whose pad danstick has no buttons for, to walk now: the panel
    /// comes down for it by itself, as the picker's gate walked an unmapped
    /// pad before the game. One at a time, and never over another rebind.
    pub fn due(&mut self, now: f64) -> Option<i32> {
        self.expire(now);
        if self.phase != Phase::Idle {
            return None;
        }
        let seat = self.seated.iter().find(|seat| {
            seat.player > 0 && !seat.mapped && !self.offered.contains(&(seat.player, seat.node.clone()))
        })?;
        self.offered.insert((seat.player, seat.node.clone()));
        Some(seat.player)
    }

    /// Who is seated, as danstick's last `state` said.
    pub fn seated(&self) -> &[Seat] {
        &self.seated
    }

    /// The seats whose game port is off, as the last `state` said.
    pub fn ports_off(&self) -> &[i32] {
        &self.ports_off
    }

    /// The seats whose rumble is off, as the last `state` said.
    pub fn rumble_off(&self) -> &[i32] {
        &self.rumble_off
    }

    /// What to draw now, or None when nothing is being rebound.
    pub fn view(&mut self, now: f64) -> Option<View> {
        self.expire(now);
        match &self.phase {
            Phase::Idle => None,
            Phase::Asked { player, .. } => Some(View {
                player: *player,
                ..View::default()
            }),
            Phase::Walking(view) => Some(View {
                held: Some(self.held.clone()),
                ..view.clone()
            }),
            Phase::Ended { view, .. } => Some(view.clone()),
        }
    }
}

/// An `unknown command` about anything but the one asked: not a refusal of
/// this rebind.
fn about_another_command(message: &str, single: bool) -> bool {
    let asked = if single { "\"bind\"" } else { "\"map\"" };
    message.starts_with("unknown command") && !message.contains(asked)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn step(player: i32, control: &str, index: i32, total: i32) -> Event {
        Event::Mapping {
            player,
            control: control.into(),
            index,
            total,
            done: false,
            stored: false,
            captured: Vec::new(),
            input: String::new(),
        }
    }

    fn done(player: i32, stored: bool) -> Event {
        Event::Mapping {
            player,
            control: String::new(),
            index: 0,
            total: 0,
            done: true,
            stored,
            captured: Vec::new(),
            input: String::new(),
        }
    }

    #[test]
    fn the_chord_asks_danstick_to_walk_that_seats_buttons() {
        let mut rebind = Rebind::default();
        let line = rebind.start(2, "n64", "console:n64", 10.0).expect("a command");
        let sent: serde_json::Value = serde_json::from_str(&line).expect("json");
        assert_eq!(
            sent,
            json!({"cmd": "map", "player": 2, "layout": "n64", "scope": "console:n64"})
        );
        assert_eq!(
            rebind.view(10.1).map(|v| v.player),
            Some(2),
            "the bar comes down at once"
        );
    }

    #[test]
    fn a_walk_nobody_can_see_is_cancelled_and_keeps_nothing() {
        let mut rebind = Rebind::default();
        assert_eq!(rebind.abandon(0.0), None, "no walk, nothing to cancel");
        rebind.start(1, "xboxseries", "console:xboxseries", 0.0);
        rebind.apply(&step(1, "dpright", 3, 21), 0.2);
        let line = rebind.abandon(0.3).expect("a cancel");
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&line).expect("json"),
            json!({"cmd": "cancel"})
        );
        assert_eq!(rebind.view(0.3).and_then(|v| v.stored), Some(false));
        assert_eq!(rebind.abandon(0.4), None, "said once");
        rebind.apply(&done(1, false), 0.5);
        assert_eq!(rebind.view(LINGER_SECONDS + 0.4), None, "and over");
        assert!(rebind.start(1, "xboxseries", "console:xboxseries", 2.0).is_some());
    }

    #[test]
    fn a_bind_asked_for_but_not_yet_begun_is_cancelled_too() {
        let mut rebind = Rebind::default();
        rebind.bind(1, "dpright", "xboxseries", "console:xboxseries", false, 0.0);
        assert!(rebind.abandon(0.1).is_some());
        assert_eq!(rebind.view(0.1).and_then(|v| v.stored), Some(false));
    }

    #[test]
    fn a_single_bind_asks_danstick_for_that_control_in_the_scope_given() {
        let mut rebind = Rebind::default();
        let line = rebind
            .bind(2, "righttrigger", "n64", "console:n64", false, 10.0)
            .expect("a command");
        let sent: serde_json::Value = serde_json::from_str(&line).expect("json");
        assert_eq!(
            sent,
            json!({"cmd": "bind", "player": 2, "control": "righttrigger", "layout": "n64", "scope": "console:n64"})
        );
        assert_eq!(rebind.view(10.1).map(|v| v.player), Some(2));
        assert!(
            rebind.start(3, "n64", "console:n64", 10.2).is_none(),
            "one at a time, a bind included"
        );
    }

    #[test]
    fn a_bind_with_add_asks_for_a_second_input() {
        let mut rebind = Rebind::default();
        let line = rebind
            .bind(1, "a", "generic", "game:env-n64-dk64", true, 0.0)
            .expect("a command");
        let sent: serde_json::Value = serde_json::from_str(&line).expect("json");
        assert_eq!(sent["add"], json!(true));
        assert_eq!(sent["scope"], json!("game:env-n64-dk64"));
    }

    #[test]
    fn a_single_bind_is_drawn_as_one_step_whatever_danstick_counts() {
        // danstick walks the whole layout and keeps one step of it, so the
        // step arrives numbered where the control sits in the layout.
        let mut rebind = Rebind::default();
        rebind.bind(1, "x", "n64", "console:n64", false, 0.0);
        rebind.apply(&step(1, "x", 9, 26), 0.2);
        let view = rebind.view(0.2).expect("walking");
        assert_eq!((view.control.as_str(), view.index, view.total), ("x", 0, 1));
        rebind.apply(&done(1, true), 1.0);
        assert_eq!(rebind.view(1.1).and_then(|v| v.stored), Some(true));
        // And the next walk counts as danstick does again.
        rebind.start(1, "n64", "console:n64", 5.0);
        rebind.apply(&step(1, "a", 0, 14), 5.2);
        assert_eq!(rebind.view(5.2).map(|v| v.total), Some(14));
    }

    #[test]
    fn an_old_daemon_refusing_bind_ends_the_panel_at_once() {
        let mut rebind = Rebind::default();
        rebind.bind(1, "x", "n64", "console:n64", false, 0.0);
        rebind.apply(
            &Event::Error {
                message: "unknown command \"bind\"".into(),
            },
            0.1,
        );
        assert_eq!(rebind.view(0.2).and_then(|v| v.stored), Some(false));
    }

    #[test]
    fn a_refused_forget_does_not_end_a_bind_being_asked_for() {
        let mut rebind = Rebind::default();
        rebind.bind(1, "x", "n64", "console:n64", false, 0.0);
        rebind.apply(
            &Event::Error {
                message: "unknown command \"forget\"".into(),
            },
            0.1,
        );
        assert_eq!(rebind.view(0.2).and_then(|v| v.stored), None, "still asking");
    }

    #[test]
    fn each_step_names_the_control_and_the_walk_ends_on_done() {
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.apply(&step(1, "a", 0, 14), 0.2);
        let view = rebind.view(0.2).expect("walking");
        assert_eq!((view.control.as_str(), view.index, view.total), ("a", 0, 14));
        rebind.apply(&step(1, "b", 1, 14), 1.0);
        assert_eq!(rebind.view(1.0).map(|v| v.control), Some("b".into()));
        rebind.apply(&done(1, true), 5.0);
        assert_eq!(
            rebind.view(5.1).and_then(|v| v.stored),
            Some(true),
            "said, briefly"
        );
        assert_eq!(
            rebind.view(5.0 + LINGER_SECONDS),
            None,
            "and then the bar goes up"
        );
    }

    #[test]
    fn the_long_hold_that_finishes_early_is_drawn_as_it_fills() {
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.apply(&step(1, "dpup", 4, 14), 0.5);
        rebind.apply(&Event::Finish { player: 1, frac: 0.6 }, 1.0);
        assert_eq!(rebind.view(1.0).map(|v| v.finish), Some(0.6));
        rebind.apply(&step(1, "dpdown", 5, 14), 1.5);
        assert_eq!(
            rebind.view(1.5).map(|v| v.finish),
            Some(0.0),
            "a new step starts empty"
        );
    }

    #[test]
    fn the_last_step_of_a_whole_walk_is_not_its_end() {
        // danstick's step after the last press names no control; what says
        // whether the walk was kept comes after it.
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.apply(&step(1, "start", 13, 14), 0.2);
        rebind.apply(&step(1, "", 14, 14), 0.3);
        assert_eq!(rebind.view(0.3).and_then(|v| v.stored), None, "not ended yet");
        rebind.apply(&done(1, true), 0.3);
        assert_eq!(rebind.view(0.4).and_then(|v| v.stored), Some(true));
    }

    #[test]
    fn somebody_elses_wizard_is_not_this_ones() {
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.apply(&step(3, "a", 0, 14), 0.2);
        rebind.apply(&done(3, true), 0.3);
        let view = rebind.view(0.4).expect("still ours");
        assert_eq!((view.control.as_str(), view.stored), ("", None));
        let mut idle = Rebind::default();
        idle.apply(&step(1, "a", 0, 14), 0.0);
        assert_eq!(idle.view(0.0), None, "no rebind, nothing drawn");
    }

    #[test]
    fn one_rebind_at_a_time() {
        let mut rebind = Rebind::default();
        assert!(rebind.start(1, "n64", "console:n64", 0.0).is_some());
        assert!(rebind.start(2, "n64", "console:n64", 1.0).is_none());
        rebind.apply(&done(1, false), 2.0);
        assert!(
            rebind
                .start(2, "n64", "console:n64", 2.0 + LINGER_SECONDS)
                .is_some(),
            "free again once the last one has gone up"
        );
    }

    #[test]
    fn a_danstick_that_never_answers_or_refuses_does_not_hold_the_bar_down() {
        let mut silent = Rebind::default();
        silent.start(1, "n64", "console:n64", 0.0);
        assert!(silent.view(ASK_SECONDS - 0.1).is_some());
        assert_eq!(silent.view(ASK_SECONDS), None);
        let mut refused = Rebind::default();
        refused.start(1, "n64", "console:n64", 0.0);
        refused.apply(
            &Event::Error {
                message: "unknown command \"map\"".into(),
            },
            0.3,
        );
        assert_eq!(refused.view(0.4).and_then(|v| v.stored), Some(false));
        assert_eq!(refused.view(0.3 + LINGER_SECONDS), None);
    }

    #[test]
    fn a_command_that_never_left_ends_the_rebind_at_once() {
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.unsent(0.0);
        assert_eq!(rebind.view(0.1).and_then(|v| v.stored), Some(false));
        assert_eq!(rebind.view(LINGER_SECONDS), None);
    }

    #[test]
    fn while_it_walks_a_press_is_named_by_what_the_walk_has_bound() {
        use crate::pressing::{Kind, spelled};
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        let mut first = step(1, "b", 1, 14);
        if let Event::Mapping { captured, .. } = &mut first {
            captured.extend(spelled("a", "b0"));
        }
        rebind.apply(&first, 0.1);
        let press = |value| Event::Input {
            player: 1,
            kind: Kind::Button,
            index: 0,
            value,
        };
        rebind.apply(&press(1.0), 0.2);
        let lit = rebind
            .view(0.2)
            .and_then(|v| v.held)
            .expect("heard while walking");
        assert!(lit.controls.contains("a"), "A, just bound, lights");
        rebind.apply(&press(0.0), 0.3);
        assert!(
            rebind
                .view(0.3)
                .and_then(|v| v.held)
                .is_some_and(|h| h.controls.is_empty())
        );
        let mut other = press(1.0);
        if let Event::Input { player, .. } = &mut other {
            *player = 2;
        }
        rebind.apply(&other, 0.4);
        assert!(
            rebind
                .view(0.4)
                .and_then(|v| v.held)
                .is_some_and(|h| h.controls.is_empty()),
            "another seat's thumb is not this one's"
        );
        rebind.apply(&done(1, true), 1.0);
        assert_eq!(
            rebind.view(1.1).map(|v| v.held),
            Some(None),
            "ended: the clone says"
        );
    }

    #[test]
    fn a_pad_danstick_cannot_play_is_walked_unasked_once_and_one_at_a_time() {
        let seat = |player: i32, node: &str, mapped: bool| Seat {
            node: node.into(),
            name: String::new(),
            player,
            mapped,
        };
        let mut rebind = Rebind::default();
        assert_eq!(rebind.due(0.0), None, "nobody seated");
        rebind.apply(
            &Event::State {
                seated: vec![seat(1, "e1", true), seat(2, "e2", false), seat(3, "e3", false)],
                listening: Some(true),
                status: "idle".into(),
                slots: 4,
                ports_off: vec![],
                rumble_off: vec![],
            },
            0.0,
        );
        assert_eq!(rebind.due(0.0), Some(2));
        rebind.start(2, "n64", "console:n64", 0.0);
        assert_eq!(rebind.due(0.1), None, "not over a walk already on screen");
        rebind.apply(&done(2, false), 1.0);
        assert_eq!(
            rebind.due(1.0 + LINGER_SECONDS),
            Some(3),
            "the next, once it has gone up"
        );
        rebind.start(3, "n64", "console:n64", 2.0);
        rebind.apply(&done(3, false), 3.0);
        assert_eq!(
            rebind.due(3.0 + LINGER_SECONDS),
            None,
            "a pad let go without saving is not asked again"
        );
        rebind.apply(
            &Event::State {
                seated: vec![seat(2, "e7", false)],
                listening: Some(true),
                status: "idle".into(),
                slots: 4,
                ports_off: vec![],
                rumble_off: vec![],
            },
            5.0,
        );
        assert_eq!(rebind.due(5.0), Some(2), "a different pad in that seat is");
    }

    #[test]
    fn another_commands_refusal_does_not_end_a_rebind_being_asked_for() {
        let mut rebind = Rebind::default();
        rebind.start(1, "n64", "console:n64", 0.0);
        rebind.apply(
            &Event::Error {
                message: "unknown command \"focus\"".into(),
            },
            0.1,
        );
        assert_eq!(rebind.view(0.2).and_then(|v| v.stored), None, "still asking");
        rebind.apply(&step(1, "a", 0, 14), 0.3);
        assert_eq!(
            rebind.view(0.3).map(|v| v.control),
            Some("a".into()),
            "and the walk is drawn"
        );
        let mut too_old = Rebind::default();
        too_old.start(1, "n64", "console:n64", 0.0);
        too_old.apply(
            &Event::Error {
                message: "unknown command \"map\"".into(),
            },
            0.1,
        );
        assert_eq!(
            too_old.view(0.2).and_then(|v| v.stored),
            Some(false),
            "map itself refused is"
        );
    }

    #[test]
    fn a_walk_whose_pad_went_away_ends_rather_than_waiting() {
        let seat = |player: i32| Seat {
            node: format!("e{player}"),
            name: String::new(),
            player,
            mapped: true,
        };
        let state = |seated: Vec<Seat>| Event::State {
            seated,
            listening: Some(true),
            status: "idle".into(),
            slots: 4,
            ports_off: vec![],
            rumble_off: vec![],
        };
        let mut rebind = Rebind::default();
        rebind.start(2, "n64", "console:n64", 0.0);
        rebind.apply(&step(2, "a", 0, 14), 0.1);
        rebind.apply(&state(vec![seat(1), seat(2)]), 0.2);
        assert_eq!(rebind.view(0.2).and_then(|v| v.stored), None, "still walking");
        rebind.apply(&state(vec![seat(1)]), 0.3);
        assert_eq!(
            rebind.view(0.3).and_then(|v| v.stored),
            Some(false),
            "seat two emptied: over"
        );
    }

    #[test]
    fn a_seat_that_is_not_one_asks_nothing() {
        assert!(Rebind::default().start(0, "n64", "console:n64", 0.0).is_none());
    }
}
