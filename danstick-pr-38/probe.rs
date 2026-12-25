//! What a GameCube pad's bumpers do: Dolphin's Z line and the walk's shoulder prompts.
use danstick_core::{dolphin, layout};
fn main() {
    let (_, z) = dolphin::BINDINGS.iter().find(|(k, _)| *k == "Buttons/Z").expect("Z");
    println!("$ Dolphin GCPad: Buttons/Z = {z}");
    for (pad, field) in [("LB", "`Shoulder L`"), ("RB", "`Shoulder R`")] {
        println!("  {pad} -> {}", if z.contains(field) { "Z" } else { "nothing" });
    }
    println!("$ GameCube walk, shoulder prompts");
    for c in layout::get("gamecube").controls.iter().filter(|c| c.kind == "shoulder") {
        println!("  {:<20}{}", c.label, c.canonical.as_str());
    }
}
