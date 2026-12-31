//! The menu chord as the loop keeps it: each pad's timed hold, and who asked
//! for the menu across a round of samples. The last pad to ask is the one
//! that gets it. Reading a pad stays in the loop.

use std::collections::{BTreeSet, HashMap};

use crate::killswitch::{Input, Pad};

/// How long the menu chord is held before it asks for the menu.
pub const MENU_HOLD_MS: u64 = 500;

/// One pad's hold of the menu chord.
#[derive(Debug, Clone)]
pub struct Holds(Pad);

impl Default for Holds {
    fn default() -> Self {
        Self(Pad::new(MENU_HOLD_MS))
    }
}

impl Holds {
    /// The same for a pad read through SDL and a seated player read through
    /// danstick's `native`: whether the menu chord fired on this sample.
    pub fn sample(&mut self, input: Input, now: u64) -> bool {
        self.0.step(input, now)
    }
}

/// Who asked for the menu this round, and what they had down (the chord's
/// own buttons, which the menu ignores until let go).
pub type Asked = (Option<i32>, BTreeSet<String>);

/// What every pad's sample added up to in one pass of the loop.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Round {
    /// Steam has the input: its menus take the presses.
    muted: bool,
    asked: Option<Asked>,
}

impl Round {
    /// A round that hears nothing.
    pub fn muted() -> Self {
        Self {
            muted: true,
            ..Self::default()
        }
    }

    /// Fold one pad in. `asked` is only called when the chord fired, so a
    /// pad is not read for its buttons otherwise; the last to ask wins.
    pub fn add(&mut self, fired: bool, asked: impl FnOnce() -> Asked) {
        if fired && !self.muted {
            self.asked = Some(asked());
        }
    }

    pub fn take_asked(&mut self) -> Option<Asked> {
        self.asked.take()
    }
}

/// The holds of seated players read through danstick's `native`, by seat.
#[derive(Debug, Default)]
pub struct NativeHolds(HashMap<i32, Holds>);

impl NativeHolds {
    /// Forget a player who is no longer seated, so a hold does not outlive
    /// the seat it was timed for.
    pub fn retain_seated(&mut self, seated: &[i32]) {
        self.0.retain(|player, _| seated.contains(player));
    }

    pub fn of(&mut self, player: i32) -> &mut Holds {
        self.0.entry(player).or_default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const MENU: Input = Input {
        left: true,
        right: true,
        start: false,
        back: true,
        a: false,
    };

    #[test]
    fn the_menu_chord_fires_once_at_half_a_second() {
        let mut holds = Holds::default();
        assert!(!holds.sample(MENU, 0));
        assert!(holds.sample(MENU, MENU_HOLD_MS));
        assert!(!holds.sample(MENU, MENU_HOLD_MS + 50), "one shot per hold");
    }

    #[test]
    fn while_steam_has_the_input_the_menu_does_not_open() {
        let mut round = Round::muted();
        round.add(true, || panic!("not read for the menu"));
        assert_eq!(round.take_asked(), None);
    }

    #[test]
    fn the_last_pad_to_ask_for_the_menu_gets_it_and_it_is_taken_once() {
        let mut round = Round::default();
        round.add(false, || unreachable!("no menu asked"));
        round.add(true, || (Some(1), BTreeSet::from(["a".into()])));
        round.add(true, || (None, BTreeSet::new()));
        assert_eq!(round.take_asked(), Some((None, BTreeSet::new())));
        assert_eq!(round.take_asked(), None);
    }

    #[test]
    fn native_holds_follow_who_is_seated() {
        let mut native = NativeHolds::default();
        native.of(1).sample(MENU, 0);
        native.of(2).sample(MENU, 0);
        native.retain_seated(&[2]);
        assert!(
            !native.of(1).sample(MENU, MENU_HOLD_MS),
            "player one's hold began again after they left"
        );
        assert!(native.of(2).sample(MENU, MENU_HOLD_MS), "player two's carried on");
    }
}
