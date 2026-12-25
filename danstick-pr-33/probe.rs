//! What a no-walk clone sends for each input of a Bluetooth Xbox-style pad (abs bits 30627).
use danstick_core::sdl::AxisSpan;
use danstick_core::standard::Faces;
use danstick_core::xbox::Translator;
use std::collections::BTreeMap;
fn main() {
    // The 8BitDo Ultimate 2 as the Deck read it (EVIOCGABS, 18:29 PST).
    let keys: Vec<u16> = vec![0x130, 0x131, 0x133, 0x134, 0x136, 0x137, 0x13a, 0x13b, 0x13c, 0x13d, 0x13e];
    let mut spans = BTreeMap::new();
    for code in [0x00u16, 0x01, 0x02, 0x05] {
        spans.insert(code, AxisSpan::new(0, 255, 127));
    }
    spans.insert(0x09, AxisSpan::new(0, 255, 0));
    spans.insert(0x0a, AxisSpan::new(0, 255, 0));
    for (code, value) in [(0x0au16, 255), (0x09, 255), (0x02, 255), (0x05, 0), (0x00, 255), (0x01, 0)] {
        let mut t = Translator::new(&keys, &spans, &BTreeMap::new(), &BTreeMap::new(), Faces::Positional);
        let out: Vec<String> = t
            .translate(3, code, value)
            .iter()
            .filter(|o| o.kind == 3)
            .map(|o| format!("{}={}", o.code, o.value))
            .collect();
        println!("{code} {value} {}", out.join(","));
    }
}
