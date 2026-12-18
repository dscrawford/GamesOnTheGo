//! Which way out of a game: back to the picker that started it, or out of GOTG.
//!
//! A picker that starts a game waits for it, and names a file (`--leave`) for
//! the overlay to say in. The word is written, and the file locked, before the
//! game is stopped: the picker takes the lock once the game is gone, so it
//! reads the word only after the saves are pushed. Nothing written -- the game
//! quit on its own -- is back to the picker too.

use std::fs::{File, OpenOptions};
use std::io::{self, Seek, Write};
use std::os::fd::AsRawFd;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Leave {
    /// The game stops and the picker comes back, everybody still seated.
    Back,
    /// The game stops and so does GOTG.
    Exit,
}

impl Leave {
    /// What the picker reads (gotg_ui/leaving.py).
    pub fn word(self) -> &'static str {
        match self {
            Leave::Back => "back",
            Leave::Exit => "exit",
        }
    }
}

/// What the exit chord means: back to the picker where one is waiting, and
/// out where there is none (Steam, a terminal, the per-game stream).
pub fn by_chord(picker_waiting: bool) -> Leave {
    if picker_waiting { Leave::Back } else { Leave::Exit }
}

/// A `--leave` path worth writing to: absolute, one line.
pub fn usable(path: &str) -> bool {
    path.starts_with('/') && !path.contains('\n') && path.len() <= 4096
}

/// The word written into `path` and the file held locked: dropping the
/// returned File is what lets the picker read it.
pub fn say(path: &str, leave: Leave) -> io::Result<File> {
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(false)
        .open(path)?;
    // SAFETY: flock takes an open descriptor and a flag.
    if unsafe { libc::flock(file.as_raw_fd(), libc::LOCK_EX) } != 0 {
        return Err(io::Error::last_os_error());
    }
    file.set_len(0)?;
    file.rewind()?;
    file.write_all(leave.word().as_bytes())?;
    file.flush()?;
    Ok(file)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_chord_goes_back_only_where_a_picker_waits() {
        assert_eq!(by_chord(true), Leave::Back);
        assert_eq!(by_chord(false), Leave::Exit);
    }

    #[test]
    fn the_words_are_the_pickers() {
        assert_eq!(Leave::Back.word(), "back");
        assert_eq!(Leave::Exit.word(), "exit");
    }

    #[test]
    fn only_an_absolute_one_line_path_is_written_to() {
        assert!(usable("/run/user/1000/gotg/leave-42"));
        assert!(!usable("leave"));
        assert!(!usable(""));
        assert!(!usable("/tmp/a\nb"));
    }

    #[test]
    fn the_word_replaces_what_was_there_and_is_held_until_dropped() {
        let dir = std::env::temp_dir().join(format!("gotg-leaving-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("a scratch directory");
        let path = dir.join("leave");
        std::fs::write(&path, "something longer").expect("an old word");
        let held = say(path.to_str().expect("utf-8"), Leave::Exit).expect("said");
        let other = File::open(&path).expect("open");
        // SAFETY: as above.
        let free = unsafe { libc::flock(other.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } == 0;
        assert!(!free, "locked while the overlay is still pushing");
        drop(held);
        // SAFETY: as above.
        assert_eq!(
            unsafe { libc::flock(other.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) },
            0
        );
        assert_eq!(std::fs::read_to_string(&path).expect("read"), "exit");
        std::fs::remove_dir_all(&dir).expect("tidied");
    }
}
