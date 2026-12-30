//! The shared tool store (docs/windows.md, "Tools"): emulators, runtimes and
//! helpers in `tools\<name>-<version>-<hash>\`, fetched once and shared by every
//! game whose spec names the same one. A directory is only ever renamed into
//! place complete, with its marker, so one that exists is one that is whole.

use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use serde::Deserialize;
use sha2::{Digest, Sha256};

use crate::api::{self, Api};
use crate::paths::Dirs;
use crate::validate;

/// Written last into a tool's directory: what it is, for `gc` and for a person.
pub const MARKER: &str = ".gotg-tool.json";

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Tool {
    pub name: String,
    pub version: String,
    #[serde(flatten)]
    pub source: Source,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Source {
    /// A zip the server keeps at `/ports/tools/<id>/file`, checked by its hash.
    Zip { sha256: String, size: u64 },
    /// Made once by running a program into `{out}` (vodka's get-runtimes.ps1),
    /// which may name earlier tools as `{tool:<name>}`.
    Script { exe: String, args: Vec<String> },
    /// Earlier tools side by side in one directory, linked rather than copied:
    /// for a program that looks beside itself for what another tool holds.
    View { from: Vec<String> },
}

fn sha_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

/// The `{tool:<name>}` references in a string, in order.
fn references(s: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let mut rest = s;
    while let Some(i) = rest.find("{tool:") {
        let after = &rest[i + 6..];
        match after.find('}') {
            Some(j) => {
                out.push(&after[..j]);
                rest = &after[j + 1..];
            }
            None => break,
        }
    }
    out
}

impl Tool {
    fn uses(&self) -> Vec<&str> {
        match &self.source {
            Source::Zip { .. } => Vec::new(),
            Source::Script { exe, args } => std::iter::once(exe)
                .chain(args)
                .flat_map(|a| references(a))
                .collect(),
            Source::View { from } => from.iter().map(String::as_str).collect(),
        }
    }
}

/// Names and versions sane, hashes hex, and every reference to a tool listed
/// before it: what `ids` and `ensure` rely on.
pub fn check(tools: &[Tool]) -> Result<(), String> {
    let mut seen = BTreeSet::new();
    for t in tools {
        validate::tool_word("name", &t.name)?;
        validate::tool_word("version", &t.version)?;
        if let Source::Zip { sha256, .. } = &t.source
            && !(sha256.len() == 64
                && sha256
                    .bytes()
                    .all(|c| c.is_ascii_hexdigit() && !c.is_ascii_uppercase()))
        {
            return Err(format!("tool {}: invalid sha256", t.name));
        }
        if let Source::View { from } = &t.source
            && from.is_empty()
        {
            return Err(format!("tool {}: a view of nothing", t.name));
        }
        for u in t.uses() {
            if !seen.contains(u) {
                return Err(format!("tool {} uses {u}, which is not listed before it", t.name));
            }
        }
        if !seen.insert(t.name.as_str()) {
            return Err(format!("tool {} is listed twice", t.name));
        }
    }
    Ok(())
}

/// Each tool's directory name: a zip by its own hash, anything made from
/// others by what it runs and the ids of what it uses, so a change to either
/// is a new directory and the same inputs are always the same one.
pub fn ids(tools: &[Tool]) -> BTreeMap<String, String> {
    let mut out: BTreeMap<String, String> = BTreeMap::new();
    for t in tools {
        let hash = match &t.source {
            Source::Zip { sha256, .. } => sha256.clone(),
            other => {
                let used: Vec<&str> = t
                    .uses()
                    .iter()
                    .map(|u| out.get(*u).map_or("", String::as_str))
                    .collect();
                let recipe = match other {
                    Source::Script { exe, args } => serde_json::json!({"script": [exe, args], "uses": used}),
                    _ => serde_json::json!({"view": used}),
                };
                sha_hex(recipe.to_string().as_bytes())
            }
        };
        out.insert(t.name.clone(), format!("{}-{}-{}", t.name, t.version, &hash[..8]));
    }
    out
}

pub fn is_complete(dir: &Path) -> bool {
    dir.join(MARKER).is_file()
}

/// Every tool here, fetching or making what is missing, by name: `{tool:<name>}`.
/// A tool already in the store is used as it is, with no network at all.
pub fn ensure(tools: &[Tool], dirs: &Dirs, api: Option<&Api>) -> Result<BTreeMap<String, PathBuf>, String> {
    let ids = ids(tools);
    let mut have: BTreeMap<String, PathBuf> = BTreeMap::new();
    for t in tools {
        let id = &ids[&t.name];
        let dir = dirs.tools.join(id);
        if !is_complete(&dir) {
            fs::create_dir_all(dirs.tools.join(".locks"))
                .map_err(|e| format!("{}: {e}", dirs.tools.display()))?;
            let _lock = crate::fsx::lock(
                &dirs.tools.join(".locks").join(format!("{id}.lock")),
                Duration::from_secs(3600),
                &format!("fetching {id}"),
            )?;
            if !is_complete(&dir) {
                make(t, id, &dir, dirs, api, &have)?;
            }
        }
        have.insert(t.name.clone(), dir);
    }
    Ok(have)
}

fn make(
    t: &Tool,
    id: &str,
    dir: &Path,
    dirs: &Dirs,
    api: Option<&Api>,
    have: &BTreeMap<String, PathBuf>,
) -> Result<(), String> {
    let partial = dirs.tools.join(".partial");
    let work = partial.join(id);
    let _ = fs::remove_dir_all(&work);
    fs::create_dir_all(&work).map_err(|e| format!("{}: {e}", work.display()))?;
    let made = match &t.source {
        Source::Zip { sha256, size } => {
            let api = api.ok_or_else(|| {
                format!("{id} is not on this computer yet, and fetching it needs: gotg login")
            })?;
            crate::log(&format!("fetching {id} ({})", crate::download::human(*size)));
            let zip = partial.join(format!("{id}.zip"));
            let url = format!("{}/ports/tools/{id}/file", api.url);
            crate::download::fetch_verified(&api::agent(), &api.token, &url, &zip, sha256, *size, id)?;
            let r = crate::fsx::unzip_tree(&zip, &work, 16 << 30);
            let _ = fs::remove_file(&zip);
            r
        }
        Source::Script { exe, args } => {
            crate::log(&format!("setting up {id}"));
            let render = |s: &str| render_tools(s, have).replace("{out}", &work.to_string_lossy());
            let status = Command::new(render(exe))
                .args(args.iter().map(|a| render(a)))
                .current_dir(&work)
                .status()
                .map_err(|e| format!("{id}: could not run {exe}: {e}"));
            match status {
                Ok(s) if s.success() => Ok(()),
                Ok(s) => Err(format!("{id}: {exe} exited with {}", s.code().unwrap_or(1))),
                Err(e) => Err(e),
            }
        }
        Source::View { from } => from.iter().try_for_each(|name| link_all(&have[name], &work)),
    };
    let marker = serde_json::json!({"id": id, "name": t.name, "version": t.version});
    let done = made
        .and_then(|()| crate::fsx::write_atomic(&work.join(MARKER), marker.to_string().as_bytes(), None))
        .and_then(|()| {
            fs::rename(&work, dir).map_err(|e| format!("{} -> {}: {e}", work.display(), dir.display()))
        });
    if done.is_err() {
        let _ = crate::fsx::remove_tree(&work);
    }
    done
}

/// Every entry of `from` in `to`: directories as links, files as hard links
/// (a copy where the volume cannot link). A name two tools both have is an error.
fn link_all(from: &Path, to: &Path) -> Result<(), String> {
    for e in fs::read_dir(from).map_err(|e| format!("{}: {e}", from.display()))? {
        let e = e.map_err(|e| e.to_string())?;
        let name = e.file_name();
        if name.to_string_lossy().starts_with(".gotg") {
            continue;
        }
        let (src, dst) = (e.path(), to.join(&name));
        if dst.symlink_metadata().is_ok() {
            return Err(format!(
                "{} is in two of the tools this view joins",
                name.to_string_lossy()
            ));
        }
        if src.is_dir() {
            crate::fsx::link_dir(&src, &dst)?;
        } else if fs::hard_link(&src, &dst).is_err() {
            crate::fsx::copy_file(&src, &dst)?;
        }
    }
    Ok(())
}

/// `{tool:<name>}` replaced by its directory; anything else left as it is.
pub fn render_tools(s: &str, have: &BTreeMap<String, PathBuf>) -> String {
    let mut out = s.to_string();
    for (name, dir) in have {
        out = out.replace(&format!("{{tool:{name}}}"), &dir.to_string_lossy());
    }
    out
}

/// Every tool directory no installed game's spec names, removed; the names of
/// what went. Only directories with a marker are tools: nothing else is touched.
pub fn gc(dirs: &Dirs, keep: &BTreeSet<String>) -> Result<Vec<String>, String> {
    let mut gone = Vec::new();
    let Ok(entries) = fs::read_dir(&dirs.tools) else {
        return Ok(gone);
    };
    for e in entries.filter_map(Result::ok) {
        let name = e.file_name().to_string_lossy().into_owned();
        let path = e.path();
        if name.starts_with('.') || keep.contains(&name) || !is_complete(&path) {
            continue;
        }
        crate::fsx::remove_tree(&path)?;
        gone.push(name);
    }
    gone.sort();
    Ok(gone)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn tools(v: serde_json::Value) -> Vec<Tool> {
        serde_json::from_value(v).expect("tools")
    }

    fn vodka() -> Vec<Tool> {
        tools(json!([
            {"name": "vodka", "version": "0.9.2", "kind": "zip", "sha256": "1".repeat(64), "size": 9},
            {"name": "vodka-runtimes", "version": "1", "kind": "script", "exe": "powershell.exe",
             "args": ["-File", "{tool:vodka}/scripts/get-runtimes.ps1", "-Destination", "{out}"]},
            {"name": "vodka-play", "version": "1", "kind": "view", "from": ["vodka", "vodka-runtimes"]},
        ]))
    }

    #[test]
    fn ids_follow_their_inputs() {
        let a = ids(&vodka());
        assert_eq!(a["vodka"], "vodka-0.9.2-11111111");
        assert!(a["vodka-runtimes"].starts_with("vodka-runtimes-1-"));
        // A new vodka is a new view, and the runtimes it does not change stay.
        let mut bumped = vodka();
        bumped[0] = tools(json!([{"name": "vodka", "version": "0.9.3", "kind": "zip", "sha256": "2".repeat(64), "size": 9}]))
            .remove(0);
        let b = ids(&bumped);
        assert_ne!(a["vodka"], b["vodka"]);
        assert_ne!(
            a["vodka-runtimes"], b["vodka-runtimes"],
            "the script path names the vodka it came with"
        );
        assert_ne!(a["vodka-play"], b["vodka-play"]);
        assert_eq!(ids(&vodka()), a);
    }

    #[test]
    fn order_and_names_are_checked() {
        assert!(check(&vodka()).is_ok());
        let mut v = vodka();
        v.swap(0, 1);
        assert!(check(&v).expect_err("order").contains("not listed before"));
        let dup = tools(json!([
            {"name": "a", "version": "1", "kind": "zip", "sha256": "1".repeat(64), "size": 1},
            {"name": "a", "version": "2", "kind": "zip", "sha256": "1".repeat(64), "size": 1},
        ]));
        assert!(check(&dup).is_err());
        let bad = tools(
            json!([{"name": "../a", "version": "1", "kind": "zip", "sha256": "1".repeat(64), "size": 1}]),
        );
        assert!(check(&bad).is_err());
        let upper =
            tools(json!([{"name": "a", "version": "1", "kind": "zip", "sha256": "A".repeat(64), "size": 1}]));
        assert!(check(&upper).is_err());
    }

    #[test]
    fn references_are_found() {
        assert_eq!(references("{tool:a}/x {out} {tool:b-c}"), vec!["a", "b-c"]);
        let mut have = BTreeMap::new();
        have.insert("a".to_string(), PathBuf::from("/t/a-1-x"));
        assert_eq!(render_tools("{tool:a}/b {tool:z}", &have), "/t/a-1-x/b {tool:z}");
    }
}
