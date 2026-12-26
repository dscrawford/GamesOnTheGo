//! Each console's controller, as the picker's config/controllers describes it:
//! which danstick layout its buttons are walked in, its drawing, and where on
//! the drawing each button is. The rebind shows the drawing over the game
//! and rings the button danstick is asking for.
//!
//! Read at build time from the same files the picker reads, so the two draw
//! the same controller and ring the same place.

use resvg::tiny_skia::{Pixmap, Transform};
use resvg::usvg::{Options, Tree};

/// One control danstick walks, and where it sits on the drawing (0..1 of the
/// drawing's width and height), if the drawing shows it at all -- an N64's
/// Z is underneath the pad, and bound all the same.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Control {
    pub id: &'static str,
    pub label: &'static str,
    pub anchor: Option<(f32, f32)>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Console {
    pub name: &'static str,
    /// What the console is called: config's `label`.
    pub label: &'static str,
    pub platforms: &'static [&'static str],
    pub layout: &'static str,
    /// Into [`ARTWORK`].
    pub artwork: usize,
    /// The drawing's width over its height.
    pub aspect: f32,
    /// Each stick's gate, left then right: `octagon`, `circle`, or `buttons`
    /// for a group bound as a stick that is four buttons in the hand (an
    /// N64's C buttons), which is drawn as four labels rather than a ring.
    pub gates: [&'static str; 2],
    pub controls: &'static [Control],
    /// A control the game also hears as another (`also:`): an N64's Z is
    /// either trigger, but its walk has one.
    pub also: &'static [(&'static str, &'static str)],
}

include!(concat!(env!("OUT_DIR"), "/consoles.rs"));

/// The console a game on `platform` is played with; the generic pad for a
/// platform nobody has described, as the picker falls back.
pub fn for_platform(platform: &str) -> usize {
    CONSOLES
        .iter()
        .position(|console| console.platforms.contains(&platform))
        .or_else(|| CONSOLES.iter().position(|console| console.name == "generic"))
        .unwrap_or(0)
}

impl Console {
    /// danstick's scope for "every game on this console": where a walk for it
    /// is stored.
    pub fn scope(&self) -> String {
        format!("console:{}", self.layout)
    }

    /// The line that tells danstick this console is being played, so every
    /// clone is driven by its walk rather than the default's. Leased: it lasts
    /// as long as the connection that sent it -- the overlay's, which lasts as
    /// long as the game -- and danstick puts back what it found when that goes.
    pub fn playing(&self, game: &str) -> String {
        let mut line = serde_json::json!({"cmd": "scope", "console": self.layout, "lease": true});
        if !game.is_empty() {
            line["game"] = serde_json::Value::from(game);
        }
        line.to_string()
    }

    /// Where this game's walks are filed: under the game when it has a key
    /// of its own (a port read as the generic pad, whose buttons are its
    /// own), else under the console, shared by every game on it.
    pub fn scope_for(&self, game: &str) -> String {
        if game.is_empty() {
            self.scope()
        } else {
            format!("game:{game}")
        }
    }

    /// What `held` has down, as bits of this console's controls: [`Held::bits`]
    /// with each `also:` control lighting the one it is heard as.
    pub fn pressed(&self, held: &crate::pressing::Held) -> u64 {
        let mut held = held.clone();
        for (from, to) in self.also {
            if held.controls.contains(*from) {
                held.controls.insert((*to).to_owned());
            }
        }
        held.bits(self.controls.iter().map(|control| control.id))
    }

    /// The control danstick is asking for, by its id.
    pub fn control(&self, id: &str) -> Option<usize> {
        self.controls.iter().position(|control| control.id == id)
    }
}

/// A console's drawing `height` pixels tall, in its own colours: row-major
/// RGBA with straight alpha, and its width. Not a silhouette: somebody
/// looking for the button they are asked to press needs the pad itself.
pub fn picture(console: usize, height: u32) -> Option<(u32, Vec<u8>)> {
    let console = CONSOLES.get(console)?;
    let svg = ARTWORK.get(console.artwork)?;
    let tree = Tree::from_data(svg, &Options::default()).ok()?;
    let size = tree.size();
    let scale = height as f32 / size.height();
    let width = (size.width() * scale).round().max(1.0) as u32;
    let mut pixmap = Pixmap::new(width, height.max(1))?;
    resvg::render(&tree, Transform::from_scale(scale, scale), &mut pixmap.as_mut());
    // tiny-skia's pixels are premultiplied; the painter's texture is not.
    let pixels = pixmap
        .pixels()
        .iter()
        .flat_map(|px| {
            let straight = px.demultiply();
            [
                straight.red(),
                straight.green(),
                straight.blue(),
                straight.alpha(),
            ]
        })
        .collect();
    Some((width, pixels))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn named(name: &str) -> &'static Console {
        CONSOLES
            .iter()
            .find(|console| console.name == name)
            .unwrap_or_else(|| panic!("no {name}"))
    }

    #[test]
    fn a_platform_finds_its_console_and_an_unknown_one_the_generic_pad() {
        assert_eq!(CONSOLES[for_platform("n64")].name, "n64");
        assert_eq!(CONSOLES[for_platform("gamecube")].name, "gamecube");
        assert_eq!(CONSOLES[for_platform("no-such-platform")].name, "generic");
    }

    #[test]
    fn what_is_being_played_is_leased_for_the_consoles_layout() {
        let sent: serde_json::Value = serde_json::from_str(&named("n64").playing("")).expect("json");
        assert_eq!(
            sent,
            serde_json::json!({"cmd": "scope", "console": "n64", "lease": true})
        );
    }

    #[test]
    fn what_is_being_played_names_the_game_when_there_is_one() {
        // Without it danstick drives the clone from the console's walk and a
        // bind filed under the game is stored and never heard.
        let sent: serde_json::Value =
            serde_json::from_str(&named("generic").playing("env-n64-dk64")).expect("json");
        assert_eq!(
            sent,
            serde_json::json!({"cmd": "scope", "console": "generic", "game": "env-n64-dk64", "lease": true})
        );
    }

    #[test]
    fn the_scope_is_the_one_a_walk_is_stored_under() {
        assert_eq!(named("n64").scope(), "console:n64");
        assert_eq!(named("n64").scope_for(""), "console:n64");
    }

    #[test]
    fn a_port_files_its_walk_under_its_game_not_its_console() {
        assert_eq!(named("generic").scope_for("env-n64-dk64"), "game:env-n64-dk64");
    }

    #[test]
    fn either_trigger_lights_an_n64_z_and_the_walk_still_has_one() {
        let n64 = named("n64");
        let z = n64.control("lefttrigger").expect("Z");
        assert_eq!(n64.control("righttrigger"), None, "an N64 walk asks for Z once");
        let rt = crate::pressing::Held::standard(&[], [0.0, 0.0, 0.0, 0.0, 0.0, 0.9]);
        assert_eq!(n64.pressed(&rt), 1 << z);
        let lb = crate::pressing::Held::standard(&["leftshoulder"], [0.0; 6]);
        let l = n64.control("leftshoulder").expect("L");
        assert_eq!(n64.pressed(&lb), 1 << l);
        assert!(named("generic").also.is_empty());
    }

    #[test]
    fn a_pads_x_lights_an_n64_b_as_every_n64_path_hears_it() {
        let n64 = named("n64");
        let b = n64.control("b").expect("B");
        assert_eq!(n64.control("x"), None, "an N64 walk asks for B once");
        let x = crate::pressing::Held::standard(&["x"], [0.0; 6]);
        assert_eq!(n64.pressed(&x), 1 << b);
    }

    #[test]
    fn a_button_the_drawing_names_by_the_consoles_letters_is_still_found() {
        // danstick says `dpup`; the N64 drawing's circle is `Up`.
        let n64 = named("n64");
        let up = n64.control("dpup").map(|at| n64.controls[at]);
        assert!(up.is_some_and(|c| c.anchor.is_some()), "{up:?}");
        let a = n64.control("a").map(|at| n64.controls[at]);
        let (u, v) = a.and_then(|c| c.anchor).expect("A is on the drawing");
        assert!((0.0..=1.0).contains(&u) && (0.0..=1.0).contains(&v));
    }

    #[test]
    fn a_button_the_drawing_cannot_show_is_walked_all_the_same() {
        // danstick's NES layout has triggers an NES pad never had: walked,
        // and nowhere on the drawing.
        let nes = named("nes");
        let trigger = nes.control("lefttrigger").map(|at| nes.controls[at]);
        assert_eq!(trigger.map(|c| c.anchor), Some(None));
        // An N64's Z is underneath too, and drawn on the grip it is pressed from.
        let n64 = named("n64");
        let z = n64.control("lefttrigger").map(|at| n64.controls[at]);
        assert!(z.is_some_and(|c| c.anchor.is_some()));
    }

    #[test]
    fn the_generic_pads_triggers_are_drawn_on_its_back() {
        let generic = named("generic");
        for trigger in ["lefttrigger", "righttrigger"] {
            let control = generic.control(trigger).map(|at| generic.controls[at]);
            assert!(
                control.is_some_and(|c| c.anchor.is_some()),
                "{trigger}: {control:?}"
            );
        }
    }

    #[test]
    fn the_generic_pads_sticks_are_walked_and_drawn() {
        // A PC port's walk: danstick's generic layout ends with both sticks.
        let generic = named("generic");
        for side in ["left", "right"] {
            for way in ["up", "down", "left", "right"] {
                let half = format!("{side}stick_{way}");
                let control = generic.control(&half).map(|at| generic.controls[at]);
                assert!(control.is_some_and(|c| c.anchor.is_some()), "{half}: {control:?}");
            }
        }
    }

    #[test]
    fn a_stick_on_the_drawing_is_walked_every_way() {
        // The PS2 drawing had both sticks while its layout walked neither.
        for console in CONSOLES {
            let svg = String::from_utf8_lossy(ARTWORK[console.artwork]);
            for side in ["left", "right"] {
                let ways = ["up", "down", "left", "right"].map(|way| format!("{side}stick_{way}"));
                let drawn = ways.iter().any(|id| svg.contains(&format!("id=\"anchor-{id}\"")));
                let walked = ways.iter().filter(|id| console.control(id).is_some()).count();
                if drawn || walked > 0 {
                    assert_eq!(
                        walked, 4,
                        "{}: {side} stick walks {walked} of 4 ways",
                        console.name
                    );
                }
            }
        }
    }

    #[test]
    fn the_ps2_pad_walks_and_draws_both_sticks_and_their_presses() {
        let ps2 = named("ps2");
        assert_eq!(CONSOLES[for_platform("ps2")].name, "ps2");
        assert_eq!(ps2.controls.len(), 24);
        assert!(
            ps2.controls.iter().all(|c| c.anchor.is_some()),
            "{:?}",
            ps2.controls
        );
        assert!(ps2.control("leftstick").is_some() && ps2.control("rightstick").is_some());
    }

    #[test]
    fn the_xbox_series_pad_walks_and_draws_every_control_it_has() {
        let series = named("xboxseries");
        assert_eq!(CONSOLES[for_platform("xboxseries")].name, "xboxseries");
        assert_eq!(series.layout, "xboxseries");
        assert_eq!(series.controls.len(), 26);
        for id in ["guide", "misc1", "leftstick", "rightstick"] {
            let control = series.control(id).map(|at| series.controls[at]);
            assert!(control.is_some_and(|c| c.anchor.is_some()), "{id}: {control:?}");
        }
        assert!(series.controls.iter().all(|c| c.anchor.is_some()));
    }

    #[test]
    fn every_ps4_control_is_on_the_dualsense() {
        assert_eq!(CONSOLES[for_platform("ps4")].name, "ps4");
        let ps4 = named("ps4");
        assert_eq!(ps4.layout, "ps4");
        assert_eq!(ps4.controls.len(), 27);
        for control in ps4.controls {
            assert!(control.anchor.is_some(), "{control:?}");
        }
    }

    fn at(console: &Console, id: &str) -> Option<(f32, f32)> {
        console.control(id).and_then(|i| console.controls[i].anchor)
    }

    #[test]
    fn every_face_button_is_drawn_where_danstick_says_it_sits() {
        // The generic drawing once put `a` on the right-hand button. Pads
        // without a diamond name buttons by their own letters, not position.
        let not_a_diamond = ["gamecube", "n64", "genesis", "arcade"];
        for console in CONSOLES.iter().filter(|c| !not_a_diamond.contains(&c.layout)) {
            let (Some(a), Some(b), Some(x), Some(y)) = (
                at(console, "a"),
                at(console, "b"),
                at(console, "x"),
                at(console, "y"),
            ) else {
                continue;
            };
            assert!(a.1 > y.1, "{}: a {a:?} is not below y {y:?}", console.name);
            assert!(b.0 > x.0, "{}: b {b:?} is not right of x {x:?}", console.name);
        }
    }

    #[test]
    fn the_generic_pad_and_everything_drawn_on_it_shows_every_control() {
        let generic = named("generic").artwork;
        for console in CONSOLES.iter().filter(|c| c.artwork == generic) {
            for control in console.controls {
                assert!(control.anchor.is_some(), "{}: {control:?}", console.name);
            }
        }
    }

    #[test]
    fn the_genesis_pad_has_six_buttons_and_mode() {
        let genesis = named("genesis");
        for control in genesis.controls {
            assert!(control.anchor.is_some(), "{control:?}");
        }
        // X Y Z is the upper row, over A B C.
        let (upper, lower) = (at(genesis, "leftshoulder"), at(genesis, "x"));
        assert!(
            upper.zip(lower).is_some_and(|(u, l)| u.1 < l.1),
            "{upper:?} {lower:?}"
        );
    }

    #[test]
    fn every_consoles_drawing_fills_its_canvas() {
        // The layout fits a drawing's canvas, so a canvas with empty margins
        // (the ES-DE PS2 pad filled half its height) draws a smaller pad.
        for (at, console) in CONSOLES.iter().enumerate() {
            let (width, pixels) = picture(at, 100).expect("renders");
            let on = |x: u32, y: u32| pixels[((y * width + x) * 4 + 3) as usize] > 8;
            // From the first inked line to the last: a pair of Joy-Cons has a gap.
            let span = |v: Vec<u32>| v.last().map_or(0, |last| last + 1 - v[0]) as f32;
            let rows = span((0..100).filter(|&y| (0..width).any(|x| on(x, y))).collect()) / 100.0;
            let cols = span((0..width).filter(|&x| (0..100).any(|y| on(x, y))).collect()) / width as f32;
            assert!(
                rows > 0.88 && cols > 0.88,
                "{}: the pad fills {cols:.2} x {rows:.2} of its canvas",
                console.name
            );
        }
    }

    #[test]
    fn every_consoles_drawing_renders_in_colour() {
        for (at, console) in CONSOLES.iter().enumerate() {
            let (width, pixels) =
                picture(at, 60).unwrap_or_else(|| panic!("{} did not render", console.name));
            assert_eq!(pixels.len(), (width * 60 * 4) as usize, "{}", console.name);
            assert!(
                (width as f32 / 60.0 - console.aspect).abs() < 0.1,
                "{}: {width} wide is not its aspect {}",
                console.name,
                console.aspect
            );
            assert!(
                pixels
                    .as_chunks::<4>()
                    .0
                    .iter()
                    .any(|px| px[3] > 200 && px[..3] != [255, 255, 255]),
                "{} drew nothing but white",
                console.name
            );
        }
    }
}
