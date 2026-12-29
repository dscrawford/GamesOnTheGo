//! A seat's inputs per control, from danstick's `bindings` (danstick#39), as
//! frame words, named the way the pad in hand names its own buttons.

use std::collections::BTreeMap;

use serde_json::{Map, Value};

use crate::consoles::CONSOLES;

/// Inputs a control shows; a third is "and more".
pub const SHOWN: usize = 2;

/// danstick's names for a pad's own controls, the order [`Input::Own`] counts in.
pub const OWN: [&str; 36] = [
    "a",
    "b",
    "x",
    "y",
    "back",
    "guide",
    "start",
    "leftstick",
    "rightstick",
    "leftshoulder",
    "rightshoulder",
    "dpup",
    "dpdown",
    "dpleft",
    "dpright",
    "misc1",
    "paddle1",
    "paddle2",
    "paddle3",
    "paddle4",
    "touchpad",
    "lefttrigger",
    "righttrigger",
    "leftstick_up",
    "leftstick_down",
    "leftstick_left",
    "leftstick_right",
    "rightstick_up",
    "rightstick_down",
    "rightstick_left",
    "rightstick_right",
    "misc2",
    "misc3",
    "misc4",
    "misc5",
    "misc6",
];

/// One input bound to a control.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Input {
    /// One of the pad's own controls, by its place in [`OWN`].
    Own(u8),
    Button(u16),
    /// An axis, and whether it is the negative half.
    Axis(u16, bool),
    /// A hat and its direction bit.
    Hat(u8, u8),
}

const OWN_TAG: u16 = 0x4000;
const BUTTON_TAG: u16 = 0x8000;
const AXIS_TAG: u16 = 0xA000;
const HAT_TAG: u16 = 0xC000;
const TAG: u16 = 0xE000;
const BODY: u16 = 0x1FFF;

impl Input {
    /// A word for the frame; 0 is no input.
    pub fn word(self) -> u16 {
        match self {
            Input::Own(at) => OWN_TAG | u16::from(at),
            Input::Button(index) => BUTTON_TAG | (index & BODY),
            Input::Axis(index, negative) => AXIS_TAG | ((index << 1) & BODY) | u16::from(negative),
            Input::Hat(index, bit) => HAT_TAG | ((u16::from(index) << 4) & BODY) | u16::from(bit & 0xF),
        }
    }

    pub fn from_word(word: u16) -> Option<Input> {
        let body = word & BODY;
        match word & TAG {
            OWN_TAG => Some(Input::Own(u8::try_from(body).ok()?))
                .filter(|i| matches!(i, Input::Own(at) if (*at as usize) < OWN.len())),
            BUTTON_TAG => Some(Input::Button(body)),
            AXIS_TAG => Some(Input::Axis(body >> 1, body & 1 == 1)),
            HAT_TAG => Some(Input::Hat((body >> 4) as u8, (body & 0xF) as u8)),
            _ => None,
        }
    }

    fn read(object: &Map<String, Value>) -> Option<Input> {
        if let Some(at) = object
            .get("own")
            .and_then(Value::as_str)
            .and_then(|own| OWN.iter().position(|c| *c == own))
        {
            return Some(Input::Own(at as u8));
        }
        // `sdl` is the spelling to trust: `b3`, `+a2`, `h0.4`.
        let sdl = object.get("sdl").and_then(Value::as_str)?;
        let number = |text: &str| text.parse::<u16>().ok().filter(|n| *n <= 0x0FFF);
        if let Some(index) = sdl.strip_prefix('b') {
            return number(index).map(Input::Button);
        }
        if let Some((index, bit)) = sdl.strip_prefix('h').and_then(|rest| rest.split_once('.')) {
            let index = number(index)
                .and_then(|n| u8::try_from(n).ok())
                .filter(|n| *n < 16)?;
            let bit = number(bit)
                .and_then(|n| u8::try_from(n).ok())
                .filter(|n| *n < 16)?;
            return Some(Input::Hat(index, bit));
        }
        let (negative, rest) = match sdl.as_bytes().first() {
            Some(b'+') => (false, &sdl[1..]),
            Some(b'-') => (true, &sdl[1..]),
            _ => return None,
        };
        rest.strip_prefix('a')
            .and_then(number)
            .map(|index| Input::Axis(index, negative))
    }

    /// What the input is called on a pad drawn as `icon`.
    pub fn name(self, icon: Option<u8>) -> String {
        match self {
            Input::Own(at) => own_name(OWN[at as usize], icon),
            Input::Button(index) => format!("Button {index}"),
            Input::Axis(index, negative) => format!("Axis {index}{}", if negative { '-' } else { '+' }),
            Input::Hat(index, bit) => {
                let way = match bit {
                    1 => "Up",
                    2 => "Right",
                    4 => "Down",
                    8 => "Left",
                    _ => "?",
                };
                format!("Hat {index} {way}")
            }
        }
    }
}

/// The controller description whose letters a pad drawn as `icon` wears.
fn wears(icon: Option<u8>) -> &'static str {
    let name = icon
        .and_then(|icon| crate::icons::NAMES.get(icon as usize))
        .copied()
        .unwrap_or_default();
    match name {
        "playstation" => "ps4",
        "steamdeck" => "steamdeck",
        "switch" => "switch",
        "gamecube" => "gamecube",
        "xbox" | "steam" => "xboxseries",
        _ => "generic",
    }
}

/// `b` on a DualSense is "Circle": its own label, without the note after it.
pub fn own_name(id: &str, icon: Option<u8>) -> String {
    let label = |console: &str| {
        CONSOLES
            .iter()
            .find(|c| c.name == console)
            .and_then(|c| c.controls.iter().find(|control| control.id == id))
            .map(|control| control.label)
    };
    let full = label(wears(icon)).or_else(|| label("generic")).unwrap_or(id);
    full.split(" (").next().unwrap_or(full).trim().to_owned()
}

/// One seat's answer: the scope it was read under, and each control's inputs.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Bound {
    pub player: i32,
    /// The scope asked about, and the one whose walk is shown: another when
    /// the asked one has none and the clone falls back past it.
    pub asked: String,
    pub scope: String,
    /// The scope has a walk; otherwise the pad plays as its own controls.
    pub walked: bool,
    pub controls: BTreeMap<String, Vec<Input>>,
}

impl Bound {
    /// A `bindings` event, or None for anything else.
    pub fn parse(root: &Map<String, Value>) -> Option<Bound> {
        if root.get("event").and_then(Value::as_str) != Some("bindings") {
            return None;
        }
        let player = match root.get("player").and_then(Value::as_f64) {
            Some(n) if (1.0..=64.0).contains(&n) => n as i32,
            _ => return None,
        };
        let controls = root
            .get("controls")
            .and_then(Value::as_object)
            .map(|controls| {
                controls
                    .iter()
                    .take(64)
                    .map(|(control, inputs)| {
                        let inputs = inputs
                            .as_array()
                            .map(|list| {
                                list.iter()
                                    .filter_map(Value::as_object)
                                    .filter_map(Input::read)
                                    .collect()
                            })
                            .unwrap_or_default();
                        (control.clone(), inputs)
                    })
                    .collect()
            })
            .unwrap_or_default();
        Some(Bound {
            player,
            asked: root
                .get("asked")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned(),
            scope: root
                .get("scope")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned(),
            walked: root.get("walked").and_then(Value::as_bool).unwrap_or(false),
            controls,
        })
    }

    /// A control's word for the frame: the first input low, the second high,
    /// and whether there are more.
    pub fn word(&self, control: &str) -> (u32, bool) {
        let inputs = self.controls.get(control).map(Vec::as_slice).unwrap_or_default();
        let at = |n: usize| inputs.get(n).map_or(0, |input| u32::from(input.word()));
        (at(0) | (at(1) << 16), inputs.len() > SHOWN)
    }
}

/// A control's inputs as a frame word holds them, named for the pad drawn as
/// `icon`: "Circle + R1", or "--" for nothing bound.
pub fn named(word: u32, more: bool, icon: Option<u8>) -> String {
    let inputs: Vec<String> = [word as u16, (word >> 16) as u16]
        .into_iter()
        .filter_map(Input::from_word)
        .map(|input| input.name(icon))
        .collect();
    if inputs.is_empty() {
        return "--".to_owned();
    }
    let mut out = inputs.join(" + ");
    if more {
        out.push_str(" +...");
    }
    out
}

/// The line asking danstick for a seat's inputs under `scope`.
pub fn ask(player: i32, scope: &str) -> String {
    serde_json::json!({"cmd": "bindings", "player": player, "scope": scope}).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn listing(event: Value) -> Option<Bound> {
        Bound::parse(event.as_object()?)
    }

    fn icon(name: &str) -> Option<u8> {
        crate::icons::NAMES
            .iter()
            .position(|n| *n == name)
            .map(|at| at as u8)
    }

    #[test]
    fn every_input_survives_the_frame() {
        for input in [
            Input::Own(0),
            Input::Own((OWN.len() - 1) as u8),
            Input::Button(0),
            Input::Button(4095),
            Input::Axis(0, true),
            Input::Axis(7, false),
            Input::Hat(0, 1),
            Input::Hat(3, 8),
        ] {
            assert_eq!(Input::from_word(input.word()), Some(input), "{input:?}");
        }
        assert_eq!(Input::from_word(0), None, "no input");
        assert_eq!(Input::from_word(OWN_TAG | 200), None, "no such own control");
    }

    #[test]
    fn a_bindings_event_is_read_with_each_controls_inputs_in_order() {
        let read = listing(json!({
            "event": "bindings", "player": 2, "asked": "game:x", "scope": "console:gamecube", "walked": true,
            "controls": {
                "a": [{"kind": "button", "own": "b", "sdl": "b1"}],
                "leftshoulder": [{"kind": "button", "own": "leftshoulder", "sdl": "b4"},
                                 {"kind": "button", "own": null, "sdl": "b9"}],
                "leftstick_left": [{"kind": "axis", "own": null, "sdl": "-a0"}],
                "dpup": [{"kind": "hat", "sdl": "h0.1"}]
            }
        }))
        .expect("a listing");
        assert_eq!(
            (read.player, read.scope.as_str(), read.walked),
            (2, "console:gamecube", true)
        );
        assert_eq!(read.asked, "game:x", "fell back to the console's");
        assert_eq!(read.controls["a"], vec![Input::Own(1)]);
        assert_eq!(
            read.controls["leftshoulder"],
            vec![Input::Own(9), Input::Button(9)]
        );
        assert_eq!(read.controls["leftstick_left"], vec![Input::Axis(0, true)]);
        assert_eq!(read.controls["dpup"], vec![Input::Hat(0, 1)]);
    }

    #[test]
    fn anything_but_a_bindings_event_for_a_seat_is_not_a_listing() {
        assert_eq!(listing(json!({"event": "state"})), None);
        assert_eq!(listing(json!({"event": "bindings", "player": 0})), None);
        assert_eq!(listing(json!({"event": "bindings"})), None);
        let junk = listing(json!({"event": "bindings", "player": 1, "controls": {"a": [{"sdl": "q"}, 3]}}))
            .expect("a listing");
        assert_eq!(junk.controls["a"], vec![], "an input nobody can read is left out");
    }

    #[test]
    fn an_input_is_named_by_the_pad_in_hand() {
        assert_eq!(own_name("b", icon("playstation")), "Circle");
        assert_eq!(own_name("a", icon("xbox")), "A");
        assert_eq!(own_name("paddle1", icon("steamdeck")), "R4");
        assert_eq!(
            own_name("leftshoulder", None),
            "Left shoulder",
            "the generic pad's words"
        );
        assert_eq!(Input::Button(9).name(None), "Button 9");
        assert_eq!(Input::Axis(2, false).name(None), "Axis 2+");
        assert_eq!(Input::Hat(0, 4).name(None), "Hat 0 Down");
    }

    #[test]
    fn a_frame_word_names_two_inputs_and_says_there_are_more() {
        let mut read = Bound::default();
        read.controls
            .insert("z".into(), vec![Input::Own(9), Input::Own(10), Input::Button(12)]);
        read.controls.insert("a".into(), vec![Input::Own(1)]);
        let (word, more) = read.word("z");
        assert_eq!(named(word, more, icon("playstation")), "L1 + R1 +...");
        let (word, more) = read.word("a");
        assert_eq!(named(word, more, icon("playstation")), "Circle");
        let (word, more) = read.word("start");
        assert_eq!(named(word, more, None), "--", "nothing bound");
    }

    #[test]
    fn the_ask_names_the_seat_and_the_scope() {
        let line: Value = serde_json::from_str(&ask(3, "game:env-n64-dk64")).expect("json");
        assert_eq!(
            line,
            json!({"cmd": "bindings", "player": 3, "scope": "game:env-n64-dk64"})
        );
    }
}
