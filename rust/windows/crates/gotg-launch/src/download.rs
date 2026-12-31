//! The game's bytes, as download.sh fetches them: every member from
//! `<files host>/games/<platform>/<id>/<name>` with the Bearer token, staged
//! under `<games>/.gotg-partial/<id>/`, resumed with `Range` + `If-Range`
//! (the member's sha256 is its ETag), verified against the catalog's sha256,
//! and only then moved into `<games>/<platform>/`. An interrupted transfer
//! can never look like an installed game.
//!
//! What Windows cannot do is a recipe: those run Nix-built tools (unrar, a
//! disc converter) that only the Linux client has, so such a game is refused
//! by name rather than half installed.

use std::fs::{self, File, OpenOptions};
use std::io::{IsTerminal, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use sha2::{Digest, Sha256};

use crate::api::{self, Api};
use crate::dump;
use crate::paths::Dirs;
use crate::render::under;
use crate::spec::{Game, Member, Spec};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Layout {
    /// One member, placed as it is named: `<games>/<platform>/<name>`.
    File(String),
    /// A tree fetched in place (a Wii U or Xbox Series dump): `<games>/<platform>/<id>/`.
    Tree,
    /// A tree that travelled as rar volumes: checked against its .sfv,
    /// unpacked once into `<games>/<platform>/<id>/`, and the volumes deleted.
    Rars,
}

fn is_extra(m: &Member) -> bool {
    m.name.starts_with("extras/")
}

/// The member that is the game itself: not files[0], since "extras/" sorts
/// before most names.
pub fn base_member(game: &Game) -> Option<&Member> {
    game.files.iter().find(|m| !is_extra(m))
}

pub fn layout(game: &Game) -> Result<Layout, String> {
    match game.handler.as_str() {
        "single_file" | "no_intro_set" => {
            let m = base_member(game).ok_or_else(|| format!("{} lists no game file", game.id))?;
            Ok(Layout::File(m.name.clone()))
        }
        "wiiu_decrypted" | "xbox_series_dump" | "ps4_tree" => Ok(Layout::Tree),
        "scene_archive" => Ok(Layout::Rars),
        other => Err(format!(
            "{} is a '{other}' source, which needs the Linux client's recipe to unpack; \
             it has no Windows install yet",
            game.id
        )),
    }
}

/// Where the game is (or will be) on disk: `{target}`.
pub fn install_path(game: &Game, games: &Path) -> Result<PathBuf, String> {
    let dir = games.join(&game.platform);
    Ok(match layout(game)? {
        Layout::File(name) => under(&dir, &name),
        Layout::Tree | Layout::Rars => dir.join(&game.id),
    })
}

/// `{target}` as a launch sees it: the installed file, or for a zipped game
/// with `unpack`, the member of its unpacked directory matching the glob
/// (the glob itself when nothing is unpacked yet, so a dry run can say).
pub fn target_path(spec: &Spec, games: &Path) -> Result<PathBuf, String> {
    let path = install_path(&spec.game, games)?;
    match unpack_dir(spec, &path) {
        None => Ok(path),
        Some((dir, glob)) => Ok(find_member(&dir, glob).unwrap_or_else(|| dir.join(glob))),
    }
}

/// The directory a zipped game unpacks into, beside where the zip would go
/// and named for it, and the glob: only with `unpack` and a `.zip` member.
fn unpack_dir<'a>(spec: &'a Spec, path: &Path) -> Option<(PathBuf, &'a str)> {
    let u = spec.windows.unpack.as_ref()?;
    let name = path.file_name()?.to_string_lossy().into_owned();
    let stem = name
        .len()
        .checked_sub(4)
        .filter(|&i| name[i..].eq_ignore_ascii_case(".zip"))?;
    Some((path.with_file_name(&name[..stem]), u.target.as_str()))
}

fn find_member(dir: &Path, glob: &str) -> Option<PathBuf> {
    let mut found: Vec<PathBuf> = fs::read_dir(dir)
        .ok()?
        .filter_map(Result::ok)
        .filter(|e| e.file_type().is_ok_and(|t| t.is_file()))
        .filter(|e| glob_match(glob, &e.file_name().to_string_lossy()))
        .map(|e| e.path())
        .collect();
    found.sort();
    found.into_iter().next()
}

/// `*` and `?`, case-insensitively: a file-name glob, as the override's
/// `target` is.
pub fn glob_match(glob: &str, name: &str) -> bool {
    fn go(g: &[char], n: &[char]) -> bool {
        match g.split_first() {
            None => n.is_empty(),
            Some(('*', rest)) => (0..=n.len()).any(|i| go(rest, &n[i..])),
            Some(('?', rest)) => !n.is_empty() && go(rest, &n[1..]),
            Some((c, rest)) => n
                .split_first()
                .is_some_and(|(m, nr)| c.to_lowercase().eq(m.to_lowercase()) && go(rest, nr)),
        }
    }
    let g: Vec<char> = glob.chars().collect();
    let n: Vec<char> = name.chars().collect();
    go(&g, &n)
}

/// Every member of `zip_path` whose file name matches `glob`, flattened into
/// `dir` (built aside, then moved in). Names are the archive's: only the
/// last path segment is kept, and the whole is capped at `cap` bytes.
fn unzip_matching(zip_path: &Path, dir: &Path, glob: &str, cap: u64) -> Result<(), String> {
    let file = File::open(zip_path).map_err(|e| format!("{}: {e}", zip_path.display()))?;
    let mut zip =
        zip::ZipArchive::new(file).map_err(|e| format!("{}: not a zip: {e}", zip_path.display()))?;
    let part = dir.with_extension("part");
    let _ = fs::remove_dir_all(&part);
    fs::create_dir_all(&part).map_err(|e| format!("{}: {e}", part.display()))?;
    let result = (|| -> Result<usize, String> {
        let (mut count, mut total) = (0, 0u64);
        for i in 0..zip.len() {
            let mut entry = zip.by_index(i).map_err(|e| e.to_string())?;
            if !entry.is_file() {
                continue;
            }
            let raw = entry.name().map_err(|e| e.to_string())?.replace('\\', "/");
            let base = raw.rsplit('/').next().unwrap_or_default().to_string();
            if base.is_empty() || base == "." || base == ".." || !glob_match(glob, &base) {
                continue;
            }
            let out = part.join(&base);
            let mut w = File::create(&out).map_err(|e| format!("{}: {e}", out.display()))?;
            let n = std::io::copy(&mut (&mut entry).take(cap - total + 1), &mut w)
                .map_err(|e| format!("{}: {e}", out.display()))?;
            total += n;
            if total > cap {
                return Err(format!("{} inflates past {}", zip_path.display(), human(cap)));
            }
            count += 1;
        }
        Ok(count)
    })();
    match result {
        Ok(0) => {
            let _ = fs::remove_dir_all(&part);
            Err(format!("{} holds no file matching {glob}", zip_path.display()))
        }
        Ok(_) => {
            let _ = fs::remove_dir_all(dir);
            fs::rename(&part, dir).map_err(|e| format!("{} -> {}: {e}", part.display(), dir.display()))
        }
        Err(e) => {
            let _ = fs::remove_dir_all(&part);
            Err(e)
        }
    }
}

/// The members to fetch. A single-file game with updates or DLC beside it
/// gets the game alone: placing those is a recipe's job, and the game plays
/// without them (the Linux client's "legacy" install is the same file).
fn members(game: &Game) -> Vec<&Member> {
    match layout(game) {
        Ok(Layout::File(name)) => game.files.iter().filter(|m| m.name == name).collect(),
        _ => game.files.iter().collect(),
    }
}

pub fn sha256_file(path: &Path) -> Result<String, String> {
    let mut f = File::open(path).map_err(|e| format!("{}: {e}", path.display()))?;
    let mut h = Sha256::new();
    let mut buf = vec![0u8; 1 << 20];
    loop {
        let n = f.read(&mut buf).map_err(|e| format!("{}: {e}", path.display()))?;
        if n == 0 {
            break;
        }
        h.update(&buf[..n]);
    }
    Ok(h.finalize().iter().map(|b| format!("{b:02x}")).collect())
}

/// One bar for the whole game, however many files: bytes already on disk
/// count as done from the start, the rate counts only this run's.
pub struct Meter {
    total: u64,
    done: u64,
    moved_before: u64,
    start: Instant,
    last: Option<Instant>,
    title: String,
    mode: MeterMode,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum MeterMode {
    Terminal,
    Lines,
    Quiet,
}

pub fn human(n: u64) -> String {
    let units = ["B", "KiB", "MiB", "GiB", "TiB"];
    let mut v = n as f64;
    let mut i = 0;
    while v >= 1024.0 && i < units.len() - 1 {
        v /= 1024.0;
        i += 1;
    }
    if i == 0 {
        format!("{n} B")
    } else {
        format!("{v:.1} {}", units[i])
    }
}

impl Meter {
    pub fn new(total: u64, title: &str) -> Meter {
        let mode = if std::env::var("GOTG_PROGRESS_LINES").as_deref() == Ok("1") {
            MeterMode::Lines
        } else if std::io::stderr().is_terminal() {
            MeterMode::Terminal
        } else {
            MeterMode::Quiet
        };
        Meter {
            total,
            done: 0,
            moved_before: 0,
            start: Instant::now(),
            last: None,
            title: title.to_string(),
            mode,
        }
    }

    /// `size` bytes of the current file on disk, `moved` of them this run.
    fn tick(&mut self, size: u64, moved: u64, force: bool) {
        let now = Instant::now();
        if !force && self.last.is_some_and(|l| now - l < Duration::from_millis(500)) {
            return;
        }
        self.last = Some(now);
        let got = (self.done + size).min(if self.total > 0 { self.total } else { u64::MAX });
        let secs = (now - self.start).as_secs();
        let rate = (self.moved_before + moved).checked_div(secs).unwrap_or(0);
        match self.mode {
            MeterMode::Lines => {
                eprintln!("progress\t{got}\t{}\t{rate}\t{}", self.total, self.title);
            }
            MeterMode::Terminal => {
                let mut line = if let Some(pct) = (got * 100).checked_div(self.total) {
                    format!("{:3}%  {} of {}", pct.min(99), human(got), human(self.total))
                } else {
                    human(got)
                };
                if rate > 0 {
                    line.push_str(&format!("  {}/s", human(rate)));
                    if self.total > got {
                        let left = (self.total - got) / rate;
                        line.push_str(&format!("  eta {}m{:02}s", left / 60, left % 60));
                    }
                }
                eprint!("\r\x1b[K  {line}");
            }
            MeterMode::Quiet => {}
        }
    }

    fn finished(&mut self, size: u64, moved: u64) {
        self.done += size;
        self.moved_before += moved;
    }

    pub fn end(&self) {
        if self.mode == MeterMode::Terminal {
            eprint!("\r\x1b[K");
        }
    }
}

enum Outcome {
    Done,
    /// Keep the partial and try again (a reset, a timeout, a 5xx).
    Retry(String),
    /// The server will not resume these bytes; they must go.
    Restart(String),
}

/// One request for one file, resuming whatever is on disk. `hasher` follows
/// the bytes while the file is written from its first byte in this process;
/// a resume leaves it None, and the file is hashed whole afterwards.
fn fetch_once(
    agent: &ureq::Agent,
    token: &str,
    url: &str,
    out: &Path,
    validator: Option<&str>,
    hasher: &mut Option<Sha256>,
    meter: &mut Meter,
) -> Outcome {
    let have = fs::metadata(out).map(|m| m.len()).unwrap_or(0);
    let mut req = agent
        .get(url)
        .header("Authorization", api::bearer(token))
        .config()
        // A stalled connection is a reset like any other: resumed, not waited on.
        .timeout_per_read(Some(Duration::from_secs(120)))
        .build();
    if have > 0 {
        *hasher = None;
        req = req.header("Range", format!("bytes={have}-"));
        if let Some(v) = validator {
            req = req.header("If-Range", format!("\"{v}\""));
        }
    }
    let resp = match req.call() {
        Ok(r) => r,
        Err(e) => return Outcome::Retry(e.to_string()),
    };
    let status = resp.status().as_u16();
    let append = match status {
        206 => {
            let start = resp
                .headers()
                .get("content-range")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.strip_prefix("bytes "))
                .and_then(|v| v.split('-').next())
                .and_then(|v| v.parse::<u64>().ok());
            if start != Some(have) {
                return Outcome::Restart(format!("the server resumed {url} at the wrong offset"));
            }
            true
        }
        200 => {
            *hasher = Some(Sha256::new());
            false
        }
        // Past the end: what is here is the whole file or nothing; the size
        // and the hash say which.
        416 => return Outcome::Done,
        401 => return Outcome::Retry("the service refused the token -- run: gotg login".into()),
        _ => return Outcome::Retry(format!("{url} answered HTTP {status}")),
    };
    let file = OpenOptions::new()
        .create(true)
        .write(true)
        .append(append)
        .truncate(!append)
        .open(out);
    let mut file = match file {
        Ok(f) => f,
        Err(e) => return Outcome::Restart(format!("{}: {e}", out.display())),
    };
    let mut size = if append { have } else { 0 };
    let mut moved = 0u64;
    let mut body = resp.into_body().into_reader();
    let mut buf = vec![0u8; 1 << 16];
    loop {
        match body.read(&mut buf) {
            Ok(0) => break,
            Ok(n) => {
                if let Err(e) = file.write_all(&buf[..n]) {
                    *hasher = None;
                    return Outcome::Retry(format!("{}: {e}", out.display()));
                }
                if let Some(h) = hasher.as_mut() {
                    h.update(&buf[..n]);
                }
                size += n as u64;
                moved += n as u64;
                meter.tick(size, moved, false);
            }
            Err(e) => {
                let _ = file.flush();
                *hasher = None;
                meter.finished(0, moved);
                return Outcome::Retry(e.to_string());
            }
        }
    }
    if let Err(e) = file.sync_all() {
        *hasher = None;
        return Outcome::Retry(format!("{}: {e}", out.display()));
    }
    meter.finished(0, moved);
    Outcome::Done
}

/// What one file must be once fetched.
pub struct Want<'a> {
    /// Under each host: `/games/<platform>/<id>/<name>` or `/ports/tools/<id>/file`.
    pub path: String,
    pub validator: Option<&'a str>,
    pub size: Option<u64>,
    pub sha256: Option<&'a str>,
    pub label: &'a str,
}

/// Fetch `want` into `out`, resuming a partial, until it is its size and (when
/// the catalog has one) its hash. Returns the file's sha256: followed while
/// downloading, or read back whole after a resume.
pub fn fetch_member(
    agent: &ureq::Agent,
    token: &str,
    hosts: &[String],
    out: &Path,
    want: &Want,
    meter: &mut Meter,
) -> Result<String, String> {
    if let Some(dir) = out.parent() {
        fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    }
    let mut host = api::pick_host(agent, token, hosts);
    for attempt in 1..=3 {
        let url = format!("{host}{}", want.path);
        let mut hasher = None;
        let mut outcome = fetch_once(agent, token, &url, out, want.validator, &mut hasher, meter);
        // curl's own --retry 3 inside an attempt, for the transient kind.
        for _ in 0..3 {
            if !matches!(outcome, Outcome::Retry(_)) {
                break;
            }
            std::thread::sleep(Duration::from_secs(2));
            outcome = fetch_once(agent, token, &url, out, want.validator, &mut hasher, meter);
        }
        let problem = match outcome {
            Outcome::Done => match check_fetched(out, want, hasher) {
                Ok(sha) => return Ok(sha),
                Err(e) => e,
            },
            Outcome::Restart(e) => {
                let _ = fs::remove_file(out);
                e
            }
            Outcome::Retry(e) => e,
        };
        meter.end();
        crate::warn(&problem);
        // The byte host can move between reads (a VPN-fronted host
        // changes port on reconnect): asked again before the next try.
        host = api::pick_host(agent, token, hosts);
        if attempt < 3 {
            crate::warn(&format!(
                "download interrupted -- retrying (attempt {} of 3)",
                attempt + 1
            ));
        }
    }
    Err(format!(
        "download failed for {} (the partial is kept at {}; run again to resume)",
        want.label,
        out.display()
    ))
}

/// The size first, which costs nothing; then the hash, which a resume had to
/// read back. A wrong one deletes the file, the reset the next attempt needs;
/// a short one is kept to resume.
fn check_fetched(out: &Path, want: &Want, hasher: Option<Sha256>) -> Result<String, String> {
    let name = out.file_name().unwrap_or_default().to_string_lossy().into_owned();
    let got = fs::metadata(out).map(|m| m.len()).unwrap_or(0);
    if let Some(size) = want.size
        && got != size
    {
        if got > size {
            let _ = fs::remove_file(out);
            return Err(format!(
                "{name} is {got} bytes, not the catalog's {size} -- deleted the download"
            ));
        }
        return Err(format!("{name} stopped at {got} of {size} bytes"));
    }
    let sha = match hasher {
        Some(h) => h.finalize().iter().map(|b| format!("{b:02x}")).collect(),
        None => sha256_file(out)?,
    };
    if let Some(expected) = want.sha256
        && sha != expected
    {
        let _ = fs::remove_file(out);
        return Err(format!(
            "checksum mismatch for {name} -- deleted the download.\n     expected {expected}\n     got      {sha}"
        ));
    }
    Ok(sha)
}

/// A file the service itself serves (a tool), fetched with resume and checked
/// against its hash and size.
pub fn fetch_verified(
    agent: &ureq::Agent,
    token: &str,
    url: &str,
    out: &Path,
    sha256: &str,
    size: u64,
    label: &str,
) -> Result<(), String> {
    let (host, path) = match url.find("/ports/") {
        Some(i) => (url[..i].to_string(), url[i..].to_string()),
        None => return Err(format!("not a service URL: {url}")),
    };
    let mut meter = Meter::new(size, label);
    let want = Want {
        path,
        validator: Some(sha256),
        size: Some(size),
        sha256: Some(sha256),
        label,
    };
    let r = fetch_member(agent, token, &[host], out, &want, &mut meter).map(|_| ());
    meter.end();
    r
}

/// How `ensure` treats the hash of what is already installed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Check {
    /// Sizes only: what every launch does.
    Sizes,
    /// Every file read back against its hash (`gotg verify`).
    Hashes,
}

/// What the record is checked against on disk: the installed file, or the
/// directory its files are under (a tree, or a zip's unpacked members).
fn record_root(spec: &Spec, dest: &Path) -> PathBuf {
    match unpack_dir(spec, dest) {
        Some((dir, _)) => dir,
        None => dest.to_path_buf(),
    }
}

/// Files whose bytes are not what the record (or the catalog) says, read back
/// one by one; their names relative to the record's root.
fn hash_mismatches(game: &Game, rec: &dump::Record, root: &Path) -> Result<Vec<String>, String> {
    let mut bad = Vec::new();
    for rel in rec.files.keys() {
        let expected = game
            .files
            .iter()
            .find(|m| &m.name == rel)
            .and_then(|m| m.sha256.as_deref())
            .or(rec.hashes.get(rel).map(String::as_str));
        let Some(expected) = expected else { continue };
        let p = if root.is_dir() {
            under(root, rel)
        } else {
            root.to_path_buf()
        };
        crate::log(&format!("checking {rel}"));
        if sha256_file(&p)? != expected {
            bad.push(rel.clone());
        }
    }
    Ok(bad)
}

/// The game installed, downloading only what is missing. Returns `{target}`.
///
/// The record beside the game (dump.rs) decides: the same catalog members
/// with every file at its size is installed, with no network and no hash. A
/// member the catalog changed, or a file gone or cut short, is fetched again
/// and nothing else. A partial in the staging directory is resumed.
pub fn ensure(spec: &Spec, dirs: &Dirs, api: Option<&Api>, check: Check) -> Result<PathBuf, String> {
    let game = &spec.game;
    let lay = layout(game)?;
    let dest = install_path(game, &dirs.games)?;
    let wanted_members = members(game);
    let wanted = dump::wanted_keys(&wanted_members);
    let root = record_root(spec, &dest);

    let mut refetch: Option<Vec<String>> = None;
    match dump::read(&dirs.games, game) {
        Some(rec) => match dump::standing(&rec, &wanted, &root) {
            dump::Standing::Installed if check == Check::Sizes => return target_path(spec, &dirs.games),
            dump::Standing::Installed => {
                let bad = hash_mismatches(game, &rec, &root)?;
                if bad.is_empty() {
                    crate::log("every file matches its hash");
                    return target_path(spec, &dirs.games);
                }
                crate::warn(&format!(
                    "{} file(s) do not match their hash: {}",
                    bad.len(),
                    bad.join(", ")
                ));
                for rel in &bad {
                    let p = if root.is_dir() {
                        under(&root, rel)
                    } else {
                        root.clone()
                    };
                    let _ = fs::remove_file(p);
                }
                refetch = Some(bad);
            }
            dump::Standing::Changed(names) => {
                crate::log(&format!(
                    "the catalog changed {} file(s) of {}; fetching those",
                    names.len(),
                    spec.title()
                ));
                refetch = Some(names);
            }
            dump::Standing::Damaged(names) => {
                crate::warn(&format!(
                    "{} file(s) of {} are missing or cut short; fetching those",
                    names.len(),
                    spec.title()
                ));
                refetch = Some(names);
            }
        },
        // Installed before there were records: adopted if every file is there at its size.
        None if adopt(spec, dirs, &lay, &dest, &wanted_members)? => return target_path(spec, &dirs.games),
        None => {}
    }
    // Only a tree's members can come one at a time; a file is one member, and
    // a rar set's volumes were deleted once it was unpacked.
    let only: Option<Vec<String>> = match (&lay, refetch) {
        (Layout::Tree, Some(names)) if dest.is_dir() => Some(names),
        _ => None,
    };

    let api = api.ok_or("not logged in -- run: gotg login")?;
    let _lock = crate::fsx::lock(
        &dirs.locks.join(format!("{}.lock", game.id)),
        Duration::from_secs(3600),
        &format!("downloading {}", game.id),
    )?;
    let fetch: Vec<&Member> = wanted_members
        .iter()
        .copied()
        .filter(|m| only.as_ref().is_none_or(|o| o.contains(&m.name)))
        .collect();
    if game.files.iter().any(is_extra) && matches!(lay, Layout::File(_)) {
        crate::warn(&format!(
            "{} has updates or DLC beside it; on Windows only the game itself is installed",
            spec.title()
        ));
    }
    let total: u64 = fetch.iter().filter_map(|m| m.size_bytes).sum();
    crate::log(&format!(
        "fetching {} ({}, {} file(s))",
        spec.title(),
        human(total),
        fetch.len()
    ));

    let staged = dirs.partial.join(&game.id);
    fs::create_dir_all(&staged).map_err(|e| format!("{}: {e}", staged.display()))?;
    let agent = api::agent();
    let hosts = api::files_hosts(
        &spec.files_urls,
        &api.url,
        std::env::var("GOTG_FILES_URL").ok().as_deref(),
    );
    let mut meter = Meter::new(total, spec.title());
    // Bytes already staged by a run that stopped count from the start.
    let ahead: Vec<u64> = fetch
        .iter()
        .map(|m| {
            fs::metadata(under(&staged, &m.name))
                .map(|x| x.len())
                .unwrap_or(0)
        })
        .collect();
    meter.done = ahead.iter().sum();
    let mut hashes = std::collections::BTreeMap::new();
    for (i, m) in fetch.iter().enumerate() {
        meter.done -= ahead[i];
        if fetch.len() > 1 {
            meter.title = format!("{} -- file {} of {}", spec.title(), i + 1, fetch.len());
        }
        let validator = dump::key(m);
        let want = Want {
            path: format!(
                "/games/{}/{}/{}",
                game.platform,
                api::uri_segment(&game.id),
                api::uri_path(&m.name)
            ),
            validator: (!validator.is_empty()).then_some(validator.as_str()),
            size: m.size_bytes,
            sha256: m.sha256.as_deref(),
            label: &game.id,
        };
        let out = under(&staged, &m.name);
        let sha = fetch_member(&agent, &api.token, &hosts, &out, &want, &mut meter)?;
        hashes.insert(m.name.clone(), sha);
        let size = fs::metadata(&out).map(|x| x.len()).unwrap_or(0);
        meter.tick(size, 0, true);
        meter.finished(size, 0);
    }
    meter.end();

    let platform_dir = dirs.games.join(&game.platform);
    fs::create_dir_all(&platform_dir).map_err(|e| format!("{}: {e}", platform_dir.display()))?;
    let mut rec = dump::Record {
        version: 1,
        id: game.id.clone(),
        platform: game.platform.clone(),
        handler: game.handler.clone(),
        keys: wanted.clone(),
        files: Default::default(),
        hashes: Default::default(),
    };
    match &lay {
        Layout::File(name) => {
            let from = under(&staged, name);
            if let Some((dir, glob)) = unpack_dir(spec, &dest) {
                // A ROM a port reads bare, from the zip it is distributed in.
                unzip_matching(&from, &dir, glob, 8 << 30)?;
                rec.files = dump::list_tree(&dir)?;
            } else {
                fs::rename(&from, &dest)
                    .map_err(|e| format!("{} -> {}: {e}", from.display(), dest.display()))?;
                rec.files.insert(
                    name.clone(),
                    fs::metadata(&dest).map_err(|e| e.to_string())?.len(),
                );
                rec.hashes = hashes;
            }
            let _ = fs::remove_dir_all(&staged);
        }
        Layout::Tree => {
            if let Some(prev) = dump::read(&dirs.games, game).filter(|_| only.is_some()) {
                rec.hashes = prev.hashes;
            }
            if only.is_some() {
                for m in &fetch {
                    let (from, to) = (under(&staged, &m.name), under(&dest, &m.name));
                    if let Some(p) = to.parent() {
                        fs::create_dir_all(p).map_err(|e| format!("{}: {e}", p.display()))?;
                    }
                    fs::rename(&from, &to)
                        .map_err(|e| format!("{} -> {}: {e}", from.display(), to.display()))?;
                }
                let _ = fs::remove_dir_all(&staged);
            } else {
                let _ = fs::remove_dir_all(&dest);
                fs::rename(&staged, &dest)
                    .map_err(|e| format!("{} -> {}: {e}", staged.display(), dest.display()))?;
            }
            rec.hashes.extend(hashes);
            rec.files = wanted_members
                .iter()
                .map(|m| {
                    let size = fs::metadata(under(&dest, &m.name))
                        .map(|x| x.len())
                        .unwrap_or(u64::MAX);
                    (m.name.clone(), size)
                })
                .collect();
        }
        Layout::Rars => {
            crate::rars::place(spec, dirs, &staged, &dest)?;
            rec.files = dump::list_tree(&dest)?;
            let _ = fs::remove_dir_all(&staged);
        }
    }
    dump::write(&dirs.games, game, &rec)?;
    let target = target_path(spec, &dirs.games)?;
    crate::log(&format!("installed {}", target.display()));
    Ok(target)
}

/// A game an older gotg.exe placed, with no record: kept, and recorded, when
/// every member is there at the catalog's size. Nothing is hashed.
fn adopt(spec: &Spec, dirs: &Dirs, lay: &Layout, dest: &Path, wanted: &[&Member]) -> Result<bool, String> {
    let game = &spec.game;
    let root = record_root(spec, dest);
    let files: std::collections::BTreeMap<String, u64> = match lay {
        Layout::Tree => {
            let mut files = std::collections::BTreeMap::new();
            for m in wanted {
                let got = fs::metadata(under(dest, &m.name)).map(|x| x.len());
                match (got, m.size_bytes) {
                    (Ok(n), Some(s)) if n == s => {}
                    (Ok(_), None) => {}
                    _ => return Ok(false),
                }
                files.insert(
                    m.name.clone(),
                    fs::metadata(under(dest, &m.name))
                        .map_err(|e| e.to_string())?
                        .len(),
                );
            }
            files
        }
        Layout::File(name) if root == *dest => {
            match (fs::metadata(dest), wanted.first().and_then(|m| m.size_bytes)) {
                (Ok(md), Some(s)) if md.is_file() && md.len() == s => [(name.clone(), s)].into(),
                _ => return Ok(false),
            }
        }
        // An unpacked zip or an unrared tree: what is there is all there is to go on.
        _ if root.is_dir() && crate::fsx::populated(&root) => dump::list_tree(&root)?,
        _ => return Ok(false),
    };
    crate::log(&format!("keeping {} as it is installed", spec.title()));
    let rec = dump::Record {
        version: 1,
        id: game.id.clone(),
        platform: game.platform.clone(),
        handler: game.handler.clone(),
        keys: dump::wanted_keys(wanted),
        files,
        hashes: Default::default(),
    };
    dump::write(&dirs.games, game, &rec)?;
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spec::tests::sample;

    fn game(handler: &str, files: &[&str]) -> Game {
        let mut v = sample();
        v["game"]["handler"] = handler.into();
        v["game"]["files"] = files
            .iter()
            .map(|n| serde_json::json!({"name": n, "size_bytes": 1}))
            .collect();
        Spec::parse(&v.to_string()).expect("spec").game
    }

    #[test]
    fn layouts_follow_download_sh() {
        let g = game("single_file", &["extras/upd/u.nsp", "Game (USA).z64"]);
        assert_eq!(layout(&g), Ok(Layout::File("Game (USA).z64".into())));
        assert_eq!(members(&g).len(), 1);
        assert_eq!(
            install_path(&g, Path::new("/g")).expect("path"),
            Path::new("/g").join("n64").join("Game (USA).z64")
        );
        let t = game("wiiu_decrypted", &["code/a.rpx", "meta/meta.xml"]);
        assert_eq!(
            install_path(&t, Path::new("/g")).expect("path"),
            Path::new("/g").join("n64").join("usa.donkey_kong_64")
        );
        assert_eq!(members(&t).len(), 2);
        assert_eq!(layout(&game("scene_archive", &["a.rar"])), Ok(Layout::Rars));
        assert_eq!(
            layout(&game("xbox_series_dump", &["game/a.rpf"])),
            Ok(Layout::Tree)
        );
        let r = game("single_archive", &["a.7z"]);
        assert!(layout(&r).expect_err("should fail").contains("recipe"));
    }

    #[test]
    fn globs() {
        assert!(glob_match("*.z64", "Zelda (USA).Z64"));
        assert!(glob_match("a?c", "abc"));
        assert!(!glob_match("*.z64", "readme.txt"));
        assert!(!glob_match("*.z64", "x.z64.bak"));
    }

    #[test]
    fn a_zipped_rom_is_unpacked_to_its_member() {
        let root = std::env::temp_dir().join(format!("gotg-unpack-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).expect("mkdir");
        let zp = root.join("Zelda (USA).zip");
        let mut w = zip::ZipWriter::new(File::create(&zp).expect("create"));
        let o = zip::write::SimpleFileOptions::default();
        w.start_file("inner/Zelda (USA).z64", o).expect("start");
        w.write_all(b"rom").expect("write");
        w.start_file("readme.txt", o).expect("start");
        w.write_all(b"no").expect("write");
        w.finish().expect("finish");
        let dir = root.join("Zelda (USA)");
        unzip_matching(&zp, &dir, "*.z64", 1 << 20).expect("unzip");
        assert_eq!(fs::read(dir.join("Zelda (USA).z64")).expect("read"), b"rom");
        assert!(!dir.join("readme.txt").exists());
        assert_eq!(find_member(&dir, "*.z64"), Some(dir.join("Zelda (USA).z64")));
        assert!(unzip_matching(&zp, &root.join("none"), "*.n64", 1 << 20).is_err());
        assert!(unzip_matching(&zp, &root.join("big"), "*.z64", 1).is_err());
        assert!(!root.join("none").exists() && !root.join("big").exists());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn target_follows_unpack() {
        let mut v = sample();
        v["game"]["files"] = serde_json::json!([{"name": "Zelda (USA).zip", "size_bytes": 1}]);
        let plain = Spec::parse(&v.to_string()).expect("spec");
        let g = Path::new("/g");
        assert_eq!(
            target_path(&plain, g).expect("t"),
            g.join("n64").join("Zelda (USA).zip")
        );
        v["windows"]["unpack"] = serde_json::json!({"target": "*.z64"});
        let unpacked = Spec::parse(&v.to_string()).expect("spec");
        assert_eq!(
            target_path(&unpacked, g).expect("t"),
            g.join("n64").join("Zelda (USA)").join("*.z64")
        );
        v["game"]["files"] = serde_json::json!([{"name": "Smash (USA).z64", "size_bytes": 1}]);
        let bare = Spec::parse(&v.to_string()).expect("spec");
        assert_eq!(
            target_path(&bare, g).expect("t"),
            g.join("n64").join("Smash (USA).z64")
        );
    }

    #[test]
    fn sizes() {
        assert_eq!(human(512), "512 B");
        assert_eq!(human(1536), "1.5 KiB");
    }
}
