//! A walk opened as the daemon opens one, with the left stick still held right from the menu.
use danstick_core::capture::{Event, MappingRun};
use danstick_core::layout;
use danstick_core::sdl::AxisSpan;
use std::collections::{BTreeMap, BTreeSet};
fn main() {
    let axes: BTreeMap<u16, AxisSpan> = [(0u16, AxisSpan::new(-32768, 32767, 32767))].into_iter().collect();
    let opened: BTreeMap<u16, i32> = [(0u16, 32767)].into_iter().collect();
    let run = MappingRun::new(1, layout::get("gamecube"), (0x130..0x13f).collect(), String::new(), axes, BTreeSet::new())
        .opened_at(&opened);
    let mut run = SETTLES(run);
    let steps: [(f64, &str, Event); 5] = [
        (0.0, "stick held right", Event::abs(0, 32767)),
        (0.5, "still held right", Event::abs(0, 32767)),
        (0.55, "let go (rests at 900)", Event::abs(0, 900)),
        (1.0, "resting, drifts to 1500", Event::abs(0, 1500)),
        (1.2, "press A", Event::key(0x130, 1)),
    ];
    for (at, what, event) in steps {
        run.tick(at);
        let mut outcome = format!("{:?}", run.feed(event, at));
        if event.kind == 1 {
            outcome = format!("{:?}", run.feed(Event::key(0x130, 0), at + 0.05));
        }
        println!("{at:.2}s|{what}|{}", outcome.split(" {").next().unwrap_or(""));
        if outcome.starts_with("Recorded") {
            println!("|  -> bound|{}", outcome.split("control: ").nth(1).map(|r| r.split(',').next().unwrap_or("")).unwrap_or("").to_string()
                + " <- " + &outcome.split("binding: ").nth(1).unwrap_or("").chars().take(60).collect::<String>());
        }
    }
}
