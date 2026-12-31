//! Before a game starts: is there a newer build of it on the server? The
//! game's `win` record (`/ports/<output>/win`) names the sha256 of its current
//! exe; one that differs from the build installed is fetched beside the
//! install, its spec checked and its tools fetched, and only then put in
//! place. The game dump, the tools already here, saves and settings are never
//! touched: a new build is a new spec, and what it names that is missing.
//!
//! Unreachable, refused, or half-done: a warning, and the installed build plays.

use std::fs;

use crate::api::{self, Api};
use crate::home;
use crate::paths::Dirs;
use crate::spec::Spec;

/// A newer build, in place: its spec, and its gotg.exe without the spec.
#[derive(Debug)]
pub struct Updated {
    pub spec: Spec,
    pub exe: Vec<u8>,
}

#[derive(Debug)]
enum Remote {
    Same,
    Newer { sha256: String, size: u64 },
}

fn remote(api: &Api, output: &str, installed: Option<&str>) -> Result<Option<Remote>, String> {
    let url = format!("{}/ports/{output}/win", api.url);
    let resp = api::agent()
        .get(&url)
        .header("Authorization", api::bearer(&api.token))
        .config()
        .http_status_as_error(false)
        .timeout_global(Some(std::time::Duration::from_secs(20)))
        .build()
        .call()
        .map_err(|e| e.to_string())?;
    match resp.status().as_u16() {
        200 => {}
        // Nothing pushed for it (a game run from a file a person built): nothing to follow.
        404 => return Ok(None),
        401 | 403 => return Err("the service refused the token -- run: gotg login".into()),
        s => return Err(format!("{url} answered HTTP {s}")),
    }
    let v: serde_json::Value = resp.into_body().read_json().map_err(|e| e.to_string())?;
    let sha = v["sha256"].as_str().unwrap_or_default().to_string();
    let size = v["size"].as_u64().unwrap_or(0);
    if sha.len() != 64 || size == 0 {
        return Err(format!("{url}: no sha256 and size in its answer"));
    }
    Ok(Some(if installed == Some(sha.as_str()) {
        Remote::Same
    } else {
        Remote::Newer { sha256: sha, size }
    }))
}

/// The newer build of `spec`'s game, fetched and in place, or None.
pub fn check(spec: &Spec, dirs: &Dirs, api: Option<&Api>) -> Option<Updated> {
    if spec.output.is_empty() {
        return None;
    }
    let Some(api) = api else {
        crate::warn("not signed in, so not checking for a newer build; playing the one installed");
        return None;
    };
    match fetch(spec, dirs, api) {
        Ok(u) => u,
        Err(e) => {
            crate::warn(&format!(
                "could not update {}: {e}; playing the one installed",
                spec.title()
            ));
            None
        }
    }
}

fn fetch(spec: &Spec, dirs: &Dirs, api: &Api) -> Result<Option<Updated>, String> {
    let installed = home::installed_build(dirs, &spec.output);
    let (sha256, size) = match remote(api, &spec.output, installed.as_deref())? {
        None | Some(Remote::Same) => return Ok(None),
        Some(Remote::Newer { sha256, size }) => (sha256, size),
    };
    crate::log(&format!("a newer build of {} is out; fetching it", spec.title()));
    let staging = dirs.specs.join(".updates");
    fs::create_dir_all(&staging).map_err(|e| format!("{}: {e}", staging.display()))?;
    let file = staging.join(format!("{}-{}.exe", spec.output, &sha256[..12]));
    let url = format!("{}/ports/{}/win/file", api.url, spec.output);
    crate::download::fetch_verified(
        &api::agent(),
        &api.token,
        &url,
        &file,
        &sha256,
        size,
        &spec.output,
    )?;
    let bytes = fs::read(&file).map_err(|e| format!("{}: {e}", file.display()))?;
    let (exe, text) = home::split(&bytes).ok_or("the new build carries no spec")?;
    let new = Spec::parse(text)?;
    if new.output != spec.output {
        return Err(format!(
            "the new build is for {}, not {}",
            new.output, spec.output
        ));
    }
    // Its tools first: a build whose emulator could not be fetched is not put in place.
    crate::tools::ensure(&new.windows.tools, dirs, Some(api))?;
    let new = home::file_spec(dirs, text, &sha256)?;
    let exe = exe.to_vec();
    let _ = fs::remove_file(&file);
    crate::log(&format!("updated {}", spec.title()));
    Ok(Some(Updated { spec: new, exe }))
}

/// Tools no installed game names any more, removed. Quiet unless it did something.
pub fn gc(dirs: &Dirs) -> Result<Vec<String>, String> {
    let keep = home::installed_specs(dirs)
        .iter()
        .flat_map(|s| crate::tools::ids(&s.windows.tools).into_values())
        .collect();
    let gone = crate::tools::gc(dirs, &keep)?;
    for g in &gone {
        crate::log(&format!("removed {g}, which no installed game uses"));
    }
    Ok(gone)
}
