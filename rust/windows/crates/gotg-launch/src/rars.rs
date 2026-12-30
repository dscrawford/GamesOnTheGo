//! A game that travelled as rar volumes, placed the way xboxseries.nix's
//! recipe does on Linux (verifySfv, unrarTree, placeTree): the .sfv checked,
//! the set unpacked once with the `unrar` tool, the tree moved into place.

use std::fs;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::Command;

use crate::paths::Dirs;
use crate::spec::Spec;

fn crc32_file(path: &Path) -> Result<u32, String> {
    let mut f = fs::File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut h = crc32fast::Hasher::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf).map_err(|e| format!("{}: {e}", path.display()))?;
        if n == 0 {
            return Ok(h.finalize());
        }
        h.update(&buf[..n]);
    }
}

/// `name crc` lines, `;` comments: every file the .sfv names, checked.
pub fn verify_sfv(dir: &Path) -> Result<(), String> {
    let Some(sfv) = files(dir)?.into_iter().find(|p| ext(p) == "sfv") else {
        return Ok(());
    };
    let text = fs::read_to_string(&sfv).map_err(|e| format!("{}: {e}", sfv.display()))?;
    for line in text
        .lines()
        .map(str::trim)
        .filter(|l| !l.is_empty() && !l.starts_with(';'))
    {
        let (name, crc) = line
            .rsplit_once(char::is_whitespace)
            .ok_or_else(|| format!("sfv: {line:?}"))?;
        let name = name.trim();
        crate::validate::filename(name)?;
        let want = u32::from_str_radix(crc, 16).map_err(|_| format!("sfv: bad crc in {line:?}"))?;
        let got = crc32_file(&dir.join(name))?;
        if got != want {
            return Err(format!(
                "sfv verification failed: {name} is {got:08x}, the .sfv says {want:08x}"
            ));
        }
    }
    crate::log("sfv ok");
    Ok(())
}

fn ext(p: &Path) -> String {
    p.extension()
        .map(|e| e.to_string_lossy().to_ascii_lowercase())
        .unwrap_or_default()
}

fn files(dir: &Path) -> Result<Vec<PathBuf>, String> {
    let mut out: Vec<PathBuf> = fs::read_dir(dir)
        .map_err(|e| format!("{}: {e}", dir.display()))?
        .filter_map(Result::ok)
        .filter(|e| e.file_type().is_ok_and(|t| t.is_file()))
        .map(|e| e.path())
        .collect();
    out.sort();
    Ok(out)
}

/// The set's first volume: `.part1.rar` (any zero padding) when the volumes
/// are numbered that way, else the only `.rar` (old-style `.r00` sets).
pub fn first_volume(dir: &Path) -> Result<PathBuf, String> {
    let rars: Vec<PathBuf> = files(dir)?.into_iter().filter(|p| ext(p) == "rar").collect();
    let numbered: Vec<&PathBuf> = rars
        .iter()
        .filter(|p| {
            let n = p
                .file_name()
                .unwrap_or_default()
                .to_string_lossy()
                .to_ascii_lowercase();
            n.rsplit_once(".part")
                .and_then(|(_, r)| r.strip_suffix(".rar"))
                .is_some_and(|d| {
                    !d.is_empty() && d.bytes().all(|b| b.is_ascii_digit()) && d.trim_start_matches('0') == "1"
                })
        })
        .collect();
    match (numbered.as_slice(), rars.as_slice()) {
        ([one], _) => Ok((*one).clone()),
        ([], [one]) => Ok(one.clone()),
        _ => Err(format!(
            "want one rar set in {}, found {} .rar files",
            dir.display(),
            rars.len()
        )),
    }
}

/// Packed from its own folder, the set holds that folder and the game is in it.
fn descend(mut dir: PathBuf) -> Result<PathBuf, String> {
    loop {
        let top: Vec<fs::DirEntry> = fs::read_dir(&dir)
            .map_err(|e| e.to_string())?
            .filter_map(Result::ok)
            .collect();
        match top.as_slice() {
            [one] if one.file_type().is_ok_and(|t| t.is_dir()) => dir = one.path(),
            _ => return Ok(dir),
        }
    }
}

/// The staged volumes, checked and unpacked into `dest`. The volumes stay
/// staged until the tree is in place, so a run that stops here resumes from
/// them and never downloads them again.
pub fn place(spec: &Spec, dirs: &Dirs, staged: &Path, dest: &Path) -> Result<(), String> {
    let unrar = spec
        .windows
        .tools
        .iter()
        .find(|t| t.name == "unrar")
        .ok_or_else(|| {
            format!(
                "{} is rar volumes, and this game's spec names no unrar tool",
                spec.title()
            )
        })?;
    let have = crate::tools::ensure(std::slice::from_ref(unrar), dirs, None)?;
    let exe = have["unrar"].join(if cfg!(windows) { "UnRAR.exe" } else { "unrar" });
    verify_sfv(staged)?;
    let first = first_volume(staged)?;
    let out = staged.join(".unrar.part");
    let _ = fs::remove_dir_all(&out);
    fs::create_dir_all(&out).map_err(|e| format!("{}: {e}", out.display()))?;
    crate::log(&format!(
        "unpacking {}",
        first.file_name().unwrap_or_default().to_string_lossy()
    ));
    let mut dir_arg = out.clone().into_os_string();
    dir_arg.push(std::path::MAIN_SEPARATOR_STR);
    // -ol-: links are not made; -p-: no password prompt; the catalog hash covers the volumes.
    let status = Command::new(&exe)
        .args(["x", "-idq", "-o+", "-p-", "-ol-"])
        .arg(&first)
        .arg(&dir_arg)
        .stdin(std::process::Stdio::null())
        .status()
        .map_err(|e| format!("could not run {}: {e}", exe.display()))?;
    if !status.success() {
        let _ = fs::remove_dir_all(&out);
        return Err(format!("unrar failed on {}", first.display()));
    }
    let tree = descend(out.clone())?;
    // list_tree refuses a link anywhere in it, as placeTree does.
    crate::dump::list_tree(&tree)?;
    let _ = fs::remove_dir_all(dest);
    fs::rename(&tree, dest).map_err(|e| format!("{} -> {}: {e}", tree.display(), dest.display()))?;
    let _ = fs::remove_dir_all(&out);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn scratch(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("gotg-rars-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&d);
        fs::create_dir_all(&d).expect("mkdir");
        d
    }

    #[test]
    fn the_first_volume_is_found() {
        let d = scratch("first");
        for n in ["g.part02.rar", "g.part01.rar", "g.part10.rar", "g.sfv"] {
            fs::write(d.join(n), b"x").expect("write");
        }
        assert_eq!(first_volume(&d).expect("first"), d.join("g.part01.rar"));
        let old = scratch("old");
        for n in ["g.rar", "g.r00", "g.r01"] {
            fs::write(old.join(n), b"x").expect("write");
        }
        assert_eq!(first_volume(&old).expect("first"), old.join("g.rar"));
        fs::write(old.join("h.rar"), b"x").expect("write");
        assert!(first_volume(&old).is_err());
    }

    #[test]
    fn sfv_catches_a_bad_volume() {
        let d = scratch("sfv");
        fs::write(d.join("a.rar"), b"hello").expect("write");
        fs::write(d.join("g.sfv"), "; made by test\na.rar 3610a686\n").expect("sfv");
        assert!(verify_sfv(&d).is_ok());
        fs::write(d.join("a.rar"), b"hellp").expect("write");
        assert!(verify_sfv(&d).expect_err("bad").contains("a.rar"));
    }
}
