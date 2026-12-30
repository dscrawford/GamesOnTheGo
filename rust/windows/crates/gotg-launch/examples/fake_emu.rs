//! The emulator tests/service.rs starts, on any OS: records its argv, its
//! own path, EMU_STATE and its cwd under GOTG_TEST_ARGS, writes a save when
//! GOTG_TEST_SAVE says, waits while GOTG_TEST_HOLD names a missing file
//! (saying `<args>.ready` first), and exits 7.
#![allow(clippy::unwrap_used)]

use std::fs;
use std::io::Write;
use std::path::PathBuf;
use std::time::{Duration, Instant};

fn main() {
    let out = PathBuf::from(std::env::var_os("GOTG_TEST_ARGS").unwrap());
    let with = |ext: &str| {
        let mut p = out.clone().into_os_string();
        p.push(ext);
        PathBuf::from(p)
    };
    let mut args = std::env::args();
    let me = args.next().unwrap_or_default();
    let lines: String = args.map(|a| format!("{a}\n")).collect();
    fs::write(&out, lines).unwrap();
    fs::write(with(".exe"), me).unwrap();
    let state = std::env::var("EMU_STATE").unwrap_or_default();
    fs::write(with(".env"), &state).unwrap();
    fs::write(
        with(".cwd"),
        format!("{}\n", std::env::current_dir().unwrap().display()),
    )
    .unwrap();
    let mut runs = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(with(".runs"))
        .unwrap();
    writeln!(runs, "run").unwrap();
    if let Ok(save) = std::env::var("GOTG_TEST_SAVE")
        && !save.is_empty()
    {
        fs::write(PathBuf::from(&state).join("saves").join("game.srm"), save).unwrap();
    }
    if let Some(hold) = std::env::var_os("GOTG_TEST_HOLD") {
        fs::write(with(".ready"), "").unwrap();
        let start = Instant::now();
        while !PathBuf::from(&hold).exists() && start.elapsed() < Duration::from_secs(60) {
            std::thread::sleep(Duration::from_millis(50));
        }
    }
    std::process::exit(7);
}
