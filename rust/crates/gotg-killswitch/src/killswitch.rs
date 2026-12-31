//! The menu chord's decision, with no SDL and no clock of its own: both
//! shoulders and Select held for half a second. It is the only chord; the
//! game is stopped from the menu's Exit.

/// One controller, reduced to the things the chord asks about.
///
/// Left and right are "that shoulder is down" *or* "that trigger is pulled"
/// on purpose. Which one a pad reports is a property of the pad, not of the
/// player's intent: a Switch Pro reports L and R as buttons where a GameCube
/// adapter reports them as axes.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct Input {
    pub left: bool,
    pub right: bool,
    pub start: bool,
    /// Select, Back, Minus, View: the button left of centre.
    pub back: bool,
    /// The bottom face button: A on an Xbox pad, B on a Nintendo one.
    pub a: bool,
}

impl Input {
    /// Both shoulders and Select, and not Start. Two shoulders is a grip
    /// somebody could stumble into. It was A once, and A is the button every
    /// game presses most: a grip plus a jump brought the menu down mid-play.
    /// Start with Select is a grip plus a pause, not the menu.
    fn chord(self) -> bool {
        self.left && self.right && self.back && !self.start
    }
}

/// One pad's hold of the chord.
#[derive(Debug, Clone)]
pub struct Pad {
    hold_ms: u64,
    since_ms: u64,
    holding: bool,
    // One shot per hold, so a held chord fires once.
    fired: bool,
}

impl Pad {
    pub fn new(hold_ms: u64) -> Self {
        Self {
            hold_ms,
            since_ms: 0,
            holding: false,
            fired: false,
        }
    }

    /// One sample. True exactly once per hold, on the first sample at or
    /// past the hold's length.
    pub fn step(&mut self, input: Input, now_ms: u64) -> bool {
        if !input.chord() {
            // Letting go of any one of them starts the hold over.
            self.holding = false;
            self.fired = false;
            return false;
        }
        if !self.holding {
            self.holding = true;
            self.since_ms = now_ms;
            self.fired = false;
        } else if now_ms < self.since_ms {
            // A clock that went backwards would otherwise be an enormous hold.
            self.since_ms = now_ms;
        }
        if self.fired || now_ms - self.since_ms < self.hold_ms {
            return false;
        }
        self.fired = true;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NONE: Input = Input {
        left: false,
        right: false,
        start: false,
        back: false,
        a: false,
    };
    const MENU: Input = Input {
        left: true,
        right: true,
        back: true,
        ..NONE
    };

    /// Holding from t=0, sampled every `step` ms like the real loop: when it
    /// fired, if it did.
    fn fires_at(input: Input, hold_ms: u64, step: u64, until: u64) -> Option<u64> {
        let mut pad = Pad::new(hold_ms);
        (0..=until)
            .step_by(step as usize)
            .find(|&now| pad.step(input, now))
    }

    #[test]
    fn a_held_chord_fires_once_at_its_length() {
        let mut pad = Pad::new(500);
        let fired = (0..=3000).step_by(50).filter(|&now| pad.step(MENU, now)).count();
        assert_eq!(fired, 1, "a chord held for three seconds fires exactly once");
        assert_eq!(fires_at(MENU, 500, 50, 3000), Some(500), "and not before");
    }

    #[test]
    fn releasing_starts_the_hold_over_and_a_second_hold_fires_again() {
        let mut pad = Pad::new(500);
        assert!((0..400).step_by(50).all(|now| !pad.step(MENU, now)));
        assert!(!pad.step(NONE, 400), "quiet on release");
        let fired = (450..=2000).step_by(50).find(|&now| pad.step(MENU, now));
        assert_eq!(fired, Some(950), "the second hold is timed from its own start");
    }

    #[test]
    fn anything_short_of_the_chord_never_fires() {
        let partials = [
            Input { back: false, ..MENU },
            Input { left: false, ..MENU },
            Input { right: false, ..MENU },
            Input { start: true, ..MENU },
            Input {
                start: true,
                back: false,
                ..MENU
            },
        ];
        for partial in partials {
            assert_eq!(fires_at(partial, 500, 50, 30000), None, "{partial:?} fired");
        }
        assert_eq!(
            fires_at(Input { a: true, ..MENU }, 500, 50, 3000),
            Some(500),
            "A is the game's, not the chord's"
        );
    }

    #[test]
    fn a_slow_sample_fires_late_rather_than_never() {
        assert_eq!(fires_at(MENU, 500, 1100, 3000), Some(1100));
    }

    #[test]
    fn a_clock_that_goes_backwards_does_not_fire() {
        let mut pad = Pad::new(500);
        assert!(!pad.step(MENU, 10000), "the hold begins");
        assert!(!pad.step(MENU, 9000), "a clock that jumped back is not a hold");
        assert!(!pad.step(MENU, 9400), "re-timed from where it landed");
        assert!(pad.step(MENU, 9500));
    }
}
