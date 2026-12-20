//! Back buttons as a second input (danstick#9): which control each paddle also
//! presses, from the `mapping` that ends an add, so the menu says "A + R4".

use std::collections::BTreeMap;

use crate::consoles::{CONSOLES, Console};
use crate::events::Event;

/// SDL's paddles as danstick names them; a Deck's R4, L4, R5, L5.
pub const IDS: [&str; 4] = ["paddle1", "paddle2", "paddle3", "paddle4"];

/// The drawing of a pad with back buttons: config/controllers/steamdeck.yaml.
pub const DECK: &str = "steamdeck";

/// The Deck's drawing, as an index into [`CONSOLES`].
pub fn deck() -> Option<usize> {
    CONSOLES.iter().position(|console| console.name == DECK)
}

/// What the Deck calls a paddle (`R4`), from its config.
pub fn name(id: &str) -> &'static str {
    deck()
        .and_then(|at| CONSOLES[at].controls.iter().find(|control| control.id == id))
        .map_or("back button", |control| control.label)
}

/// The paddles a frame word says are second inputs for control `id`: a byte
/// per paddle, holding one more than the control it presses.
pub fn named_for(word: u32, id: usize) -> Vec<&'static str> {
    IDS.iter()
        .enumerate()
        .filter(|(at, _)| (word >> (8 * at)) & 0xFF == id as u32 + 1)
        .map(|(_, paddle)| name(paddle))
        .collect()
}

#[derive(Debug, Clone, Default)]
pub struct Paddles {
    /// The add danstick is walking: player, scope, control.
    asked: Option<(i32, String, String)>,
    /// By player and scope: each paddle, and the control it also presses.
    added: BTreeMap<(i32, String), BTreeMap<String, String>>,
}

impl Paddles {
    /// A `bind` went out; only an add can bring a paddle in.
    pub fn asked(&mut self, player: i32, scope: &str, control: &str, add: bool) {
        self.asked = add.then(|| (player, scope.to_owned(), control.to_owned()));
    }

    /// A `forget` went out: one control's inputs, or the scope's whole walk.
    pub fn forgot(&mut self, player: i32, scope: &str, control: Option<&str>) {
        let key = (player, scope.to_owned());
        match control {
            None => {
                self.added.remove(&key);
            }
            Some(control) => {
                if let Some(paddles) = self.added.get_mut(&key) {
                    paddles.retain(|_, pressed| pressed != control);
                }
            }
        }
    }

    /// The frame's word for `player` under `scope`: see [`named_for`].
    pub fn word(&self, player: i32, scope: &str, console: &Console) -> u32 {
        let Some(paddles) = self.added.get(&(player, scope.to_owned())) else {
            return 0;
        };
        IDS.iter().enumerate().fold(0, |word, (at, paddle)| {
            let control = paddles
                .get(*paddle)
                .and_then(|pressed| console.control(pressed))
                .and_then(|index| u32::try_from(index + 1).ok())
                .filter(|byte| *byte <= 0xFF)
                .unwrap_or(0);
            word | control << (8 * at)
        })
    }
}

impl crate::events::Listen for Paddles {
    fn apply(&mut self, event: &Event) {
        let Event::Mapping {
            player,
            done: true,
            stored,
            input,
            ..
        } = event
        else {
            return;
        };
        let Some((asked, scope, control)) = self.asked.take() else {
            return;
        };
        if *stored && *player == asked && IDS.contains(&input.as_str()) {
            self.added
                .entry((asked, scope))
                .or_default()
                .insert(input.clone(), control);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::events::Listen;

    fn done(player: i32, stored: bool, input: &str) -> Event {
        Event::Mapping {
            player,
            control: String::new(),
            index: 0,
            total: 0,
            done: true,
            stored,
            captured: Vec::new(),
            input: input.into(),
        }
    }

    fn series() -> &'static Console {
        CONSOLES
            .iter()
            .find(|console| console.name == "xboxseries")
            .expect("xboxseries")
    }

    #[test]
    fn the_deck_names_its_back_buttons_as_they_are_printed() {
        assert_eq!(name("paddle1"), "R4");
        assert_eq!(name("paddle2"), "L4");
        assert_eq!(name("paddle3"), "R5");
        assert_eq!(name("paddle4"), "L5");
    }

    #[test]
    fn r4_added_to_a_is_named_beside_a_and_nowhere_else() {
        let mut paddles = Paddles::default();
        paddles.asked(1, "console:xboxseries", "a", true);
        paddles.apply(&done(1, true, "paddle1"));
        let a = series().control("a").expect("a");
        let word = paddles.word(1, "console:xboxseries", series());
        assert_eq!(named_for(word, a), ["R4"]);
        assert!(named_for(word, a + 1).is_empty());
        assert_eq!(
            paddles.word(2, "console:xboxseries", series()),
            0,
            "player 2's own"
        );
        assert_eq!(
            paddles.word(1, "console:n64", series()),
            0,
            "another console's walk"
        );
    }

    #[test]
    fn only_a_stored_add_of_a_paddle_is_kept() {
        let mut paddles = Paddles::default();
        paddles.asked(1, "s", "a", true);
        paddles.apply(&done(1, false, "paddle1"));
        paddles.asked(1, "s", "a", false);
        paddles.apply(&done(1, true, "paddle1"));
        paddles.asked(1, "s", "a", true);
        paddles.apply(&done(1, true, ""));
        assert_eq!(paddles.word(1, "s", series()), 0);
    }

    #[test]
    fn a_reset_takes_the_paddle_with_its_control() {
        let mut paddles = Paddles::default();
        for (control, paddle) in [("a", "paddle1"), ("b", "paddle2")] {
            paddles.asked(1, "s", control, true);
            paddles.apply(&done(1, true, paddle));
        }
        paddles.forgot(1, "s", Some("a"));
        let b = series().control("b").expect("b");
        assert_eq!(
            paddles.word(1, "s", series()),
            (b as u32 + 1) << 8,
            "L4 is still B's"
        );
        paddles.forgot(1, "s", None);
        assert_eq!(paddles.word(1, "s", series()), 0);
    }

    #[test]
    fn a_paddle_added_again_presses_the_newer_control() {
        let mut paddles = Paddles::default();
        for control in ["a", "b"] {
            paddles.asked(1, "s", control, true);
            paddles.apply(&done(1, true, "paddle1"));
        }
        let b = series().control("b").expect("b");
        assert_eq!(named_for(paddles.word(1, "s", series()), b), ["R4"]);
    }
}
