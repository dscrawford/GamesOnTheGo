//! One exe per game, one gotg.exe per computer (docs/windows.md, "One file").
//!
//! A game's download is gotg.exe with the game's spec appended (`trailer`).
//! Run from anywhere (Downloads included), it files the spec under
//! `specs\<output>.json`, installs or refreshes the shared `bin\gotg.exe`, and
//! hands over to it: `bin\gotg.exe play <output>`. That one copy is the one
//! that updates itself and the games, so a download is never run twice.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::paths::Dirs;
use crate::spec::Spec;

const MAGIC: &[u8; 8] = b"GOTGSPEC";

#[cfg(test)]
/// `exe` with `spec` after it, the way bundle.nix writes a game's exe:
/// the spec's bytes, their length (u64, little-endian), the magic.
pub fn append(exe: &[u8], spec: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(exe.len() + spec.len() + 16);
    out.extend_from_slice(exe);
    out.extend_from_slice(spec);
    out.extend_from_slice(&(spec.len() as u64).to_le_bytes());
    out.extend_from_slice(MAGIC);
    out
}

/// The exe without its spec, and the spec; None for a gotg.exe with none.
pub fn split(bytes: &[u8]) -> Option<(&[u8], &str)> {
    let n = bytes.len();
    if n < 16 || &bytes[n - 8..] != MAGIC {
        return None;
    }
    let len = u64::from_le_bytes(bytes[n - 16..n - 8].try_into().ok()?) as usize;
    let start = (n - 16).checked_sub(len)?;
    let spec = std::str::from_utf8(&bytes[start..n - 16]).ok()?;
    Some((&bytes[..start], spec))
}

pub fn spec_file(dirs: &Dirs, output: &str) -> PathBuf {
    dirs.specs.join(format!("{output}.json"))
}

/// The sha256 of the game exe a spec arrived in: what the server's win.json
/// is compared with to know whether there is a newer one.
pub fn build_file(dirs: &Dirs, output: &str) -> PathBuf {
    dirs.specs.join(format!("{output}.build"))
}

pub fn installed_exe(dirs: &Dirs) -> PathBuf {
    dirs.bin.join(if cfg!(windows) { "gotg.exe" } else { "gotg" })
}

/// A game exe's spec, filed, with the build it came in.
pub fn file_spec(dirs: &Dirs, spec_text: &str, build_sha: &str) -> Result<Spec, String> {
    let spec = Spec::parse(spec_text)?;
    fs::create_dir_all(&dirs.specs).map_err(|e| format!("{}: {e}", dirs.specs.display()))?;
    crate::fsx::write_atomic(&spec_file(dirs, &spec.output), spec_text.as_bytes(), None)?;
    crate::fsx::write_atomic(&build_file(dirs, &spec.output), build_sha.as_bytes(), None)?;
    Ok(spec)
}

pub fn installed_build(dirs: &Dirs, output: &str) -> Option<String> {
    fs::read_to_string(build_file(dirs, output))
        .ok()
        .map(|s| s.trim().to_string())
}

/// Every installed game's spec.
pub fn installed_specs(dirs: &Dirs) -> Vec<Spec> {
    let Ok(entries) = fs::read_dir(&dirs.specs) else {
        return Vec::new();
    };
    let mut out: Vec<Spec> = entries
        .filter_map(Result::ok)
        .filter(|e| e.path().extension().is_some_and(|x| x == "json"))
        .filter_map(|e| Spec::load(&e.path()).ok())
        .collect();
    out.sort_by(|a, b| a.output.cmp(&b.output));
    out
}

/// What `exe --version` says, if it runs and says it is gotg.
pub fn version_of(exe: &Path) -> Option<String> {
    let out = Command::new(exe).arg("--version").output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout).trim().to_string();
    (out.status.success() && text.starts_with("gotg ")).then_some(text)
}

fn sibling(p: &Path, suffix: &str) -> PathBuf {
    let mut s = p.as_os_str().to_os_string();
    s.push(suffix);
    PathBuf::from(s)
}

/// Whatever an earlier self-update left: `gotg.exe.old` can only go once the
/// process that was it has exited, which is any start after that one.
pub fn tidy(dirs: &Dirs) {
    let _ = fs::remove_file(sibling(&installed_exe(dirs), ".old"));
    let _ = fs::remove_file(sibling(&installed_exe(dirs), ".new"));
}

/// `bytes` as the installed gotg.exe. Windows will not overwrite a running
/// exe but will rename one, so the current one becomes `.old`, the new one
/// takes its name, and only a new one that answers `--version` stays: else
/// the old one is put back. Returns whether it changed.
pub fn install_exe(dirs: &Dirs, bytes: &[u8]) -> Result<bool, String> {
    let exe = installed_exe(dirs);
    if fs::read(&exe).is_ok_and(|have| have == bytes) {
        return Ok(false);
    }
    fs::create_dir_all(&dirs.bin).map_err(|e| format!("{}: {e}", dirs.bin.display()))?;
    let (new, old) = (sibling(&exe, ".new"), sibling(&exe, ".old"));
    crate::fsx::write_atomic(&new, bytes, Some(0o755))?;
    if version_of(&new).is_none() {
        let _ = fs::remove_file(&new);
        return Err(format!("the new gotg.exe did not run (kept {})", exe.display()));
    }
    let _ = fs::remove_file(&old);
    let had = exe.exists();
    if had {
        fs::rename(&exe, &old).map_err(|e| format!("{} -> {}: {e}", exe.display(), old.display()))?;
    }
    if let Err(e) = fs::rename(&new, &exe) {
        if had {
            let _ = fs::rename(&old, &exe);
        }
        return Err(format!("{} -> {}: {e}", new.display(), exe.display()));
    }
    if version_of(&exe).is_none() {
        let _ = fs::remove_file(&exe);
        if had {
            let _ = fs::rename(&old, &exe);
        }
        return Err("the new gotg.exe did not run where it was put; kept the old one".into());
    }
    Ok(true)
}

/// Start `exe` with `args` and wait: what a hand-over or a re-exec is on a
/// system with no exec.
pub fn run_and_wait(exe: &Path, args: &[String], env: &[(&str, &str)]) -> Result<i32, String> {
    // The one handed over to owns the game; this one only waits for it.
    let _shield = crate::console::Shield::up();
    let status = Command::new(exe)
        .args(args)
        .envs(env.iter().copied())
        .status()
        .map_err(|e| format!("could not start {}: {e}", exe.display()))?;
    Ok(status.code().unwrap_or(1))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_trailer_round_trips_and_a_plain_exe_has_none() {
        let exe = b"MZ\x90\x00 the program".to_vec();
        let both = append(&exe, br#"{"version":1}"#);
        assert_eq!(split(&both), Some((exe.as_slice(), r#"{"version":1}"#)));
        assert_eq!(split(&exe), None);
        let mut cut = both.clone();
        cut[both.len() - 16] = 0xff;
        assert_eq!(split(&cut), None, "a length past the start is no trailer");
    }
}
