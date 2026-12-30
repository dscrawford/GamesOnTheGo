//! Frames for a painter on stdout: the bar down, an exit hold filling, two seats.
use gotg_killswitch::frame::Frame;
use gotg_killswitch::pairing::Shown;
use std::io::Write;
fn main() {
    let joined = [Shown { player: 1, icon: 0, fresh: false }, Shown { player: 2, icon: 1, fresh: false }];
    let mut out = std::io::stdout();
    for i in 0..400 {
        let exit = (f64::from(i) / 200.0).min(0.6);
        let _ = out.write_all(&Frame::pack(1.0, exit, &[], &joined).encode());
        let _ = out.flush();
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
}
