//! A walk ending at 45 s after a combo launch: #183's Gate vs this PR's, same readings; TSV out.
use gotg_killswitch::steam_overlay::{Gate, HOLD_SECONDS, Reading, STEAM_APP, Say};

const GAME: u32 = 0x8000_1234;
fn main() {
    // Focus: game from 3 s; Steam from 45.3 s (as the walk's window goes) until the
    // menu is left alone at 120 s. The bar is down 10-45 s for the walk.
    let app_at = |t: f64| if (45.3..120.0).contains(&t) || t < 3.0 { STEAM_APP } else { GAME };
    let bar_at = |t: f64| (10.0..45.0).contains(&t);
    let t0 = 10_000.0;
    let (mut before, mut after) = (Gate::new(t0, HOLD_SECONDS), Gate::new(t0, HOLD_SECONDS));
    let mut showing = false;
    let mut t = 0.0;
    println!("t\tapp\tbar\tbefore_held\tafter_held\tafter_say");
    while t <= 130.0 {
        let reading = Reading { window: None, focused_app: Some(app_at(t)) };
        if bar_at(t) != showing {
            showing = bar_at(t);
            after.own_window(t0 + t); // #183 had no such call
        }
        before.step(reading, false, t0 + t);
        let say = after.step(reading, false, t0 + t);
        let said = match say { Say::Nothing => String::new(), s => format!("{s:?}") };
        println!("{t:.1}\t{}\t{}\t{}\t{}\t{said}", app_at(t), showing, before.held(), after.held());
        t += 0.1;
    }
}
