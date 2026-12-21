//! One Deck evening's readings through the old edge detector and the new Gate; TSV out.
use gotg_killswitch::steam_overlay::{Gate, HOLD_SECONDS, Reading, STEAM_APP, Say};

const GAME: u32 = 0x8000_1234;
fn main() {
    // (from, focused app, reloading): a load at 10 s, the game's window back at 40 s,
    // the Steam button 60-70 s.
    let script = [(0.0, GAME, false), (10.0, GAME, true), (10.5, STEAM_APP, true),
                  (12.0, STEAM_APP, false), (40.0, GAME, false), (60.0, STEAM_APP, false), (70.0, GAME, false)];
    let t0 = 10_000.0;
    let mut gate = Gate::new(t0, HOLD_SECONDS);
    let mut was = false;
    let mut t = 0.0;
    println!("t\tapp\treloading\tbefore_held\tafter_held\tafter_say");
    while t <= 80.0 {
        let &(_, app, reloading) = script.iter().rev().find(|s| s.0 <= t).unwrap();
        let reading = Reading { window: None, focused_app: Some(app) };
        let up = app == STEAM_APP; // the old Screen::up
        was = up || (was && up);
        let say = gate.step(reading, reloading, t0 + t);
        let said = match say { Say::Nothing => String::new(), s => format!("{s:?}") };
        println!("{t:.1}\t{app}\t{reloading}\t{}\t{}\t{said}", was, gate.held());
        t += 0.5;
    }
}
