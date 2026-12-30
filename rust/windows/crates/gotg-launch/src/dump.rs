//! What is installed, on record: `games\<platform>\.gotg\<id>.json`, beside the
//! game and never inside it, written only once the game is in place. A launch
//! that finds the record and the catalog agreeing (same files, same keys) and
//! every file its recorded size starts the game with no network and no hash:
//! a new game exe, or a new emulator, never fetches the dump again.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use crate::spec::{Game, Member};

/// A member as the catalog identifies it: its sha256, else size and mtime
/// (download.sh's If-Range validator), else its size alone.
pub fn key(m: &Member) -> String {
    match (&m.sha256, m.mtime, m.size_bytes) {
        (Some(sha), _, _) => sha.clone(),
        (None, Some(t), Some(n)) => format!("{n}-{t}"),
        (None, _, Some(n)) => n.to_string(),
        (None, _, None) => String::new(),
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Record {
    pub version: u32,
    pub id: String,
    pub platform: String,
    pub handler: String,
    /// The catalog members this install came from, by name: their keys.
    pub keys: BTreeMap<String, String>,
    /// What is on disk, relative to the install (a file, or a tree's
    /// members), with the size each must have.
    pub files: BTreeMap<String, u64>,
    /// sha256 of each file, taken as it arrived; what `verify` checks.
    #[serde(default)]
    pub hashes: BTreeMap<String, String>,
}

pub fn path(games: &Path, game: &Game) -> PathBuf {
    games
        .join(&game.platform)
        .join(".gotg")
        .join(format!("{}.json", game.id))
}

pub fn read(games: &Path, game: &Game) -> Option<Record> {
    let text = fs::read_to_string(path(games, game)).ok()?;
    serde_json::from_str::<Record>(&text)
        .ok()
        .filter(|r| r.version == 1 && r.id == game.id)
}

pub fn write(games: &Path, game: &Game, rec: &Record) -> Result<(), String> {
    let p = path(games, game);
    if let Some(dir) = p.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    let text = serde_json::to_string_pretty(rec).map_err(|e| e.to_string())?;
    crate::fsx::write_atomic(&p, text.as_bytes(), None)
}

pub fn wanted_keys(members: &[&Member]) -> BTreeMap<String, String> {
    members.iter().map(|m| (m.name.clone(), key(m))).collect()
}

/// How the record stands against the catalog and the disk.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Standing {
    /// Same members, same keys, every file there at its size: play.
    Installed,
    /// The catalog changed these members (or added them); the rest stands.
    Changed(Vec<String>),
    /// A file is missing or the wrong size: these must come again.
    Damaged(Vec<String>),
}

/// `root` is the installed file, or the directory the record's files are under.
pub fn standing(rec: &Record, wanted: &BTreeMap<String, String>, root: &Path) -> Standing {
    let tree = root.is_dir();
    let changed: Vec<String> = wanted
        .iter()
        .filter(|(n, k)| rec.keys.get(*n) != Some(*k))
        .map(|(n, _)| n.clone())
        .collect();
    if !changed.is_empty() {
        return Standing::Changed(changed);
    }
    let damaged: Vec<String> = rec
        .files
        .iter()
        .filter(|(rel, size)| {
            let p = if tree {
                crate::render::under(root, rel)
            } else {
                root.to_path_buf()
            };
            fs::metadata(&p).map(|m| m.len()).ok() != Some(**size)
        })
        .map(|(rel, _)| rel.clone())
        .collect();
    if damaged.is_empty() {
        Standing::Installed
    } else {
        Standing::Damaged(damaged)
    }
}

/// Every regular file under `dir`, relative and `/`-separated, with its size.
pub fn list_tree(dir: &Path) -> Result<BTreeMap<String, u64>, String> {
    fn walk(root: &Path, dir: &Path, out: &mut BTreeMap<String, u64>) -> Result<(), String> {
        for e in fs::read_dir(dir).map_err(|e| format!("{}: {e}", dir.display()))? {
            let e = e.map_err(|e| e.to_string())?;
            let t = e.file_type().map_err(|e| e.to_string())?;
            let p = e.path();
            if t.is_symlink() {
                return Err(format!("refusing a tree containing a link: {}", p.display()));
            } else if t.is_dir() {
                walk(root, &p, out)?;
            } else {
                let rel = p.strip_prefix(root).map_err(|e| e.to_string())?;
                let rel = rel
                    .iter()
                    .map(|s| s.to_string_lossy())
                    .collect::<Vec<_>>()
                    .join("/");
                out.insert(rel, e.metadata().map_err(|e| e.to_string())?.len());
            }
        }
        Ok(())
    }
    let mut out = BTreeMap::new();
    walk(dir, dir, &mut out)?;
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn m(name: &str, size: u64, mtime: Option<u64>, sha: Option<&str>) -> Member {
        Member {
            name: name.into(),
            size_bytes: Some(size),
            sha256: sha.map(str::to_string),
            mtime,
        }
    }

    #[test]
    fn keys_follow_download_sh() {
        assert_eq!(key(&m("a", 5, Some(9), None)), "5-9");
        assert_eq!(key(&m("a", 5, Some(9), Some(&"c".repeat(64)))), "c".repeat(64));
        assert_eq!(key(&m("a", 5, None, None)), "5");
    }

    #[test]
    fn standing_checks_keys_then_sizes() {
        let root = std::env::temp_dir().join(format!("gotg-dump-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(root.join("game")).expect("mkdir");
        fs::write(root.join("game").join("a.rpf"), b"aaaa").expect("write");
        fs::write(root.join("b.exe"), b"bb").expect("write");
        let members = [m("game/a.rpf", 4, Some(1), None), m("b.exe", 2, Some(1), None)];
        let wanted = wanted_keys(&members.iter().collect::<Vec<_>>());
        let rec = Record {
            version: 1,
            id: "world.x".into(),
            platform: "xboxseries".into(),
            handler: "xbox_series_dump".into(),
            keys: wanted.clone(),
            files: list_tree(&root).expect("list"),
            hashes: BTreeMap::new(),
        };
        assert_eq!(rec.files.get("game/a.rpf"), Some(&4));
        assert_eq!(standing(&rec, &wanted, &root), Standing::Installed);
        let moved = wanted_keys(&[&m("game/a.rpf", 4, Some(2), None), &members[1]]);
        assert_eq!(
            standing(&rec, &moved, &root),
            Standing::Changed(vec!["game/a.rpf".into()])
        );
        fs::write(root.join("b.exe"), b"b").expect("truncate");
        assert_eq!(
            standing(&rec, &wanted, &root),
            Standing::Damaged(vec!["b.exe".into()])
        );
        let _ = fs::remove_dir_all(&root);
    }
}
