//! Which of a Deck's controls reach the picker's clone, with the Deck's 3-control walk stored.
use std::collections::BTreeMap;

use danstick_core::profile::Mapping;
use danstick_core::sdl::AxisSpan;
use danstick_core::standard::Faces;
use danstick_core::xbox::{heard, Heard, Translator};

fn main() {
    let ui_reads_walk = std::env::args().nth(1).as_deref() == Some("walk");
    let mut keys: Vec<u16> = (0x130..0x13f).collect();
    keys.extend(0x220..0x228);
    let centred = AxisSpan::new(-32767, 32767, 0);
    let spans: BTreeMap<u16, AxisSpan> = [0u16, 1, 3, 4].into_iter().map(|c| (c, centred)).collect();
    let walk = Mapping::from_value(&serde_json::json!({"layout": "generic", "buttons": {
        "a": {"kind": "button", "index": 2}, "b": {"kind": "button", "index": 0},
        "x": {"kind": "button", "index": 1}}}));
    let used = if ui_reads_walk { walk } else { Mapping::default() };
    let mut t = Translator::new(&keys, &spans, &used.resolved(), &BTreeMap::new(), Faces::Xpad);
    for (code, label) in [
        (0x130, "A"), (0x131, "B"), (0x133, "X"), (0x134, "Y"), (0x136, "L1"), (0x137, "R1"),
        (0x13a, "View"), (0x13b, "Menu"), (0x220, "D-pad up"), (0x221, "D-pad down"),
        (0x222, "D-pad left"), (0x223, "D-pad right"),
    ] {
        let names: Vec<&str> = t
            .translate(1, code, 1)
            .into_iter()
            .flat_map(heard)
            .filter_map(|h| match h { Heard::Control { name, down: true } => Some(name), _ => None })
            .collect();
        t.translate(1, code, 0);
        println!("{label}\t{}", if names.is_empty() { "-".to_owned() } else { names.join(",") });
    }
    let stick = t.translate(3, 0, -32767).into_iter().flat_map(heard).any(|h| matches!(h, Heard::Stick { .. }));
    println!("Left stick\t{}", if stick { "stick" } else { "-" });
}
