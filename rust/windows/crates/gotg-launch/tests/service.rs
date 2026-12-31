//! gotg against the real GOTG service (gotg-proxy), the way a Windows machine
//! meets it: a game's own exe (gotg with the spec appended) run from a
//! Downloads folder, the shared gotg it installs, the tools it fetches into the
//! shared store, the game downloaded once, updates of the game and of gotg
//! itself, and saves between two machines. Needs GOTG_TEST_PROXY (the
//! gotg-proxy program); skipped without it, so a plain `cargo test` stays
//! offline. nix/checks/windows-launcher.nix sets it, and on Windows
//! .github/workflows/windows.yml (a .py is run with python). The emulator and
//! UnRAR are this package's examples, fake_emu and fake_unrar.
#![allow(clippy::unwrap_used)]

use std::fs;
use std::io::Write;
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Output, Stdio};
use std::time::{Duration, Instant};

use serde_json::{Value, json};

const GOTG: &str = env!("CARGO_BIN_EXE_gotg");
const GAME: &[u8] = b"N64 ROM BYTES -- the whole game, all of it, verified by sha256";
const OUTPUT: &str = "n64.usa.a_game";
const ROM: &str = "A Game (USA).z64";

const EXE: &str = std::env::consts::EXE_SUFFIX;

/// One of this package's examples, built beside the test (target/<profile>/examples).
fn example(name: &str) -> Vec<u8> {
    let me = std::env::current_exe().unwrap();
    let path = me
        .parent()
        .unwrap()
        .parent()
        .unwrap()
        .join("examples")
        .join(format!("{name}{EXE}"));
    fs::read(&path).unwrap_or_else(|e| panic!("{}: {e} (cargo test builds the examples)", path.display()))
}

/// A library file as the catalog takes it: absolute, POSIX-shaped. On
/// Windows that is the path without its drive, which the service (started
/// in `root`) reads on the same drive.
fn catalog_path(p: &Path) -> String {
    let s = p.to_string_lossy().replace('\\', "/");
    match s.split_once(':') {
        Some((drive, rest)) if cfg!(windows) && drive.len() == 1 => rest.to_string(),
        _ => s,
    }
}

/// What rars.rs runs in the unrar tool.
fn unrar_name() -> &'static str {
    if cfg!(windows) { "UnRAR.exe" } else { "unrar" }
}

struct Service {
    child: Child,
    url: String,
    root: PathBuf,
}

impl Drop for Service {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap()
        .port()
}

fn sha256_hex(b: &[u8]) -> String {
    use sha2::Digest;
    sha2::Sha256::digest(b)
        .iter()
        .map(|x| format!("{x:02x}"))
        .collect()
}

fn proxy() -> Option<String> {
    let p = std::env::var("GOTG_TEST_PROXY").ok().filter(|p| !p.is_empty());
    if p.is_none() {
        eprintln!("skipped: GOTG_TEST_PROXY is not set");
    }
    p
}

fn scratch(what: &str) -> PathBuf {
    let root = std::env::temp_dir().join(format!("gotg-launch-{what}-{}", std::process::id()));
    let _ = fs::remove_dir_all(&root);
    fs::create_dir_all(&root).unwrap();
    root
}

fn start(proxy: &str, root: &Path) -> Service {
    let library = root.join("library");
    let files = root.join("files");
    let state = root.join("service-state");
    for d in [&library, &files, &state] {
        fs::create_dir_all(d).unwrap();
    }
    for _ in 0..3 {
        let port = free_port();
        let url = format!("http://127.0.0.1:{port}");
        let log = fs::File::create(root.join("service.log")).unwrap();
        let mut cmd = if proxy.ends_with(".py") {
            let mut c = Command::new(std::env::var("PYTHON").unwrap_or_else(|_| "python".into()));
            c.arg(proxy);
            c
        } else {
            Command::new(proxy)
        };
        let child = cmd
            .env("PYTHONUNBUFFERED", "1")
            // On Windows, a drive-relative catalog path (catalog_path) resolves on this one's drive.
            .current_dir(root)
            .env("PORT", port.to_string())
            .env("GOTG_PROXY_TOKEN", "test-token")
            .env("GOTG_SAVES_DIR", root.join("service-saves"))
            .env("GOTG_FILES_DIR", &files)
            .env("GOTG_LIBRARY_ROOTS", &library)
            .env("GOTG_CATALOG_DB", state.join("catalog.db"))
            .env("GOTG_INDEX_TOKEN", "index-token")
            .env("GOTG_ART_DIR", root.join("service-art"))
            .env("GOTG_LOGS_DIR", root.join("service-logs"))
            .env("GOTG_PORTS_DIR", root.join("service-ports"))
            .env("GOTG_ADMIN_TOKEN", "admin-token")
            .env("GOTG_LIBRARY_TOKEN", "library-token")
            .env("GOTG_TOKENS_DB", state.join("tokens.db"))
            .stdout(log.try_clone().unwrap())
            .stderr(log)
            .spawn()
            .unwrap();
        let mut svc = Service {
            child,
            url,
            root: root.to_path_buf(),
        };
        let deadline = Instant::now() + Duration::from_secs(20);
        while Instant::now() < deadline {
            if svc.child.try_wait().unwrap().is_some() {
                break;
            }
            if ureq::get(format!("{}/healthz", svc.url)).call().is_ok() {
                return svc;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        let _ = svc.child.kill();
        let _ = svc.child.wait();
        // Keep the directory for the next try: forget it without dropping.
        std::mem::forget(svc);
    }
    panic!(
        "the gotg service did not start: {}",
        fs::read_to_string(root.join("service.log")).unwrap_or_default()
    );
}

/// The indexer's half: files in the library, a row through the index token.
/// Each is `(name, bytes)`; `hashed` says whether the catalog has their sha256
/// (a big dump has only size and mtime). The catalog row, as a spec carries it.
fn publish(
    svc: &Service,
    platform: &str,
    id: &str,
    handler: &str,
    files: &[(&str, &[u8])],
    hashed: bool,
) -> Value {
    let dir = svc.root.join("library").join(platform).join(id);
    let mut rows = Vec::new();
    let mut spec_rows = Vec::new();
    for (name, bytes) in files {
        let path = dir.join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, bytes).unwrap();
        let mtime = 1_700_000_000u64;
        fs::File::options()
            .write(true)
            .open(&path)
            .unwrap()
            .set_modified(std::time::UNIX_EPOCH + Duration::from_secs(mtime))
            .unwrap();
        let mut row =
            json!({"name": name, "path": catalog_path(&path), "size_bytes": bytes.len(), "mtime": mtime});
        let mut spec_row = json!({"name": name, "size_bytes": bytes.len(), "mtime": mtime});
        if hashed {
            row["sha256"] = json!(sha256_hex(bytes));
            spec_row["sha256"] = json!(sha256_hex(bytes));
        }
        rows.push(row);
        spec_rows.push(spec_row);
    }
    let resp = ureq::put(format!("{}/catalog/{platform}/{id}", svc.url))
        .header("Authorization", "Bearer index-token")
        .config()
        .http_status_as_error(false)
        .build()
        .send_json(json!({"handler": handler, "title": "A Game", "files": rows}))
        .unwrap();
    let status = resp.status().as_u16();
    assert_eq!(
        status,
        200,
        "catalog PUT: {}",
        resp.into_body().read_to_string().unwrap_or_default()
    );
    json!({"id": id, "platform": platform, "handler": handler, "title": "A Game", "files": spec_rows})
}

/// A zip tool as bundle.nix makes one: `(name, mode, bytes)` files.
fn tool_zip(files: &[(&str, u32, &[u8])]) -> Vec<u8> {
    let mut w = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
    for (name, mode, bytes) in files {
        w.start_file(
            *name,
            zip::write::SimpleFileOptions::default().unix_permissions(*mode),
        )
        .unwrap();
        w.write_all(bytes).unwrap();
    }
    w.finish().unwrap().into_inner()
}

struct Tool {
    entry: Value,
    id: String,
    bytes: Vec<u8>,
}

fn zip_tool(name: &str, version: &str, files: &[(&str, u32, &[u8])]) -> Tool {
    let bytes = tool_zip(files);
    let sha = sha256_hex(&bytes);
    Tool {
        entry: json!({"name": name, "version": version, "kind": "zip", "sha256": sha, "size": bytes.len()}),
        id: format!("{name}-{version}-{}", &sha[..8]),
        bytes,
    }
}

fn emulator(version: &str) -> Tool {
    let marker = format!("emu {version}\n");
    zip_tool(
        "emu",
        version,
        &[
            ("emu.exe", 0o755, &example("fake_emu")),
            ("version.txt", 0o644, marker.as_bytes()),
        ],
    )
}

fn push(url: &str, body: &[u8]) -> u16 {
    match ureq::put(url)
        .header("Authorization", "Bearer test-token")
        .send(body)
    {
        Ok(r) => r.status().as_u16(),
        Err(ureq::Error::StatusCode(s)) => s,
        Err(e) => panic!("{url}: {e}"),
    }
}

fn push_tool(svc: &Service, tool: &Tool) {
    assert_eq!(
        push(&format!("{}/ports/tools/{}", svc.url, tool.id), &tool.bytes),
        200
    );
}

fn spec(svc: &Service, output: &str, game: &Value, tools: &[&Tool], windows: Value) -> Value {
    let mut w = json!({
        "version": 2, "name": "env-n64", "exe": "{emulator}/emu.exe", "emulator": "emu",
        "tools": tools.iter().map(|t| t.entry.clone()).collect::<Vec<_>>(),
        "args": ["{fullscreen}", "--setting", "Paths/Saves={state}/saves/", "{target}"],
        "fullscreen_flag": "--fullscreen",
        "env": {"EMU_STATE": "{state}"},
        "config_files": {"Ares/settings.bml": "seeded\n"},
        "actions": [{"ini": {"file": "{state}/User/Dolphin.ini", "section": "Core", "key": "SIMDisplay", "value": "False"}}],
        "saves": ["saves/**"], "settings": ["Ares/settings.bml"], "excludes": [], "states": null,
        "saves_dirs": ["saves"], "saves_of": null, "firmware": null
    });
    for (k, v) in windows.as_object().unwrap() {
        w[k] = v.clone();
    }
    json!({
        "version": 1, "server": svc.url, "files_urls": [svc.url],
        "attr": "env-n64", "variant": "", "output": output, "game": game, "windows": w
    })
}

/// gotg with a spec after it: a game's exe, as bundle.nix writes it.
fn game_exe(launcher: &[u8], spec: &Value) -> Vec<u8> {
    let text = spec.to_string().into_bytes();
    let mut out = launcher.to_vec();
    out.extend_from_slice(&text);
    out.extend_from_slice(&(text.len() as u64).to_le_bytes());
    out.extend_from_slice(b"GOTGSPEC");
    out
}

fn launcher() -> Vec<u8> {
    fs::read(GOTG).unwrap()
}

/// A build on the server, as `gotg port push --windows` leaves it.
fn push_build(svc: &Service, output: &str, exe: &[u8]) {
    assert_eq!(push(&format!("{}/ports/{output}/win", svc.url), exe), 200);
}

/// One computer: its own %APPDATA% and %LOCALAPPDATA%.
struct Machine {
    home: PathBuf,
}

impl Machine {
    fn new(root: &Path, name: &str) -> Machine {
        let home = root.join(name);
        fs::create_dir_all(&home).unwrap();
        Machine { home }
    }

    fn local(&self) -> PathBuf {
        self.home.join("local")
    }

    fn bin(&self) -> PathBuf {
        self.local().join("bin").join(format!("gotg{EXE}"))
    }

    fn bin_aside(&self, suffix: &str) -> PathBuf {
        self.local().join("bin").join(format!("gotg{EXE}{suffix}"))
    }

    fn state(&self) -> PathBuf {
        self.local().join("env").join("env-n64")
    }

    fn tools(&self) -> Vec<String> {
        let mut v: Vec<String> = fs::read_dir(self.local().join("tools"))
            .map(|d| {
                d.filter_map(Result::ok)
                    .map(|e| e.file_name().to_string_lossy().into_owned())
                    .filter(|n| !n.starts_with('.'))
                    .collect()
            })
            .unwrap_or_default();
        v.sort();
        v
    }

    fn args(&self) -> String {
        fs::read_to_string(self.home.join("args")).unwrap_or_default()
    }

    fn runs(&self) -> usize {
        fs::read_to_string(self.home.join("args.runs"))
            .unwrap_or_default()
            .lines()
            .count()
    }

    /// A game's exe saved into this machine's Downloads (a name with a space
    /// and parentheses, as a browser's second download of a file is).
    fn download(&self, output: &str, bytes: &[u8]) -> PathBuf {
        let dir = self.home.join("Downloads (1)");
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join(format!("gotg-{output}.exe"));
        fs::write(&path, bytes).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o755)).unwrap();
        }
        path
    }

    fn run(&self, exe: &Path, args: &[&str], stdin: Option<&str>, env: &[(&str, &str)]) -> Output {
        let mut cmd = Command::new(exe);
        cmd.args(args).env_clear();
        // What a Windows process cannot start without (sockets and TLS need SystemRoot).
        for k in [
            "PATH",
            "SystemRoot",
            "windir",
            "TEMP",
            "TMP",
            "PATHEXT",
            "ComSpec",
        ] {
            if let Some(v) = std::env::var_os(k) {
                cmd.env(k, v);
            }
        }
        cmd.env("HOME", &self.home)
            .env("GOTG_CONFIG_DIR", self.home.join("config"))
            .env("GOTG_LOCAL_DIR", self.local())
            .env("GOTG_TEST_ARGS", self.home.join("args"))
            .envs(env.iter().copied())
            // Somewhere that is not the exe's folder: a double-click's cwd is anything.
            .current_dir(&self.home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let mut child = spawn(&mut cmd);
        let mut input = child.stdin.take().unwrap();
        if let Some(s) = stdin {
            input.write_all(s.as_bytes()).unwrap();
        }
        drop(input);
        child.wait_with_output().unwrap()
    }

    fn gotg(&self, args: &[&str]) -> Output {
        self.run(&self.bin(), args, None, &[])
    }

    fn login(&self, exe: &Path) {
        let out = self.run(exe, &["login", "--token"], Some("test-token\n"), &[]);
        assert!(out.status.success(), "{}", text(&out.stderr));
    }
}

fn text(b: &[u8]) -> String {
    String::from_utf8_lossy(b).into_owned()
}

/// stderr, after asserting the game ran and exited with its own 7.
fn played(out: &Output) -> String {
    let err = text(&out.stderr);
    assert_eq!(out.status.code(), Some(7), "{err}");
    err
}

/// No game file and no tool came over the network (a build's spec may).
fn fetched_nothing(err: &str) -> bool {
    !err.lines().any(|l| l.contains("gotg: fetching "))
}

/// An inode (on Windows, a creation time) and an mtime: what "untouched" means here.
fn stamp(p: &Path) -> (u128, std::time::SystemTime) {
    let m = fs::symlink_metadata(p).unwrap_or_else(|e| panic!("{}: {e}", p.display()));
    #[cfg(unix)]
    let id = u128::from(std::os::unix::fs::MetadataExt::ino(&m));
    #[cfg(not(unix))]
    let id = m
        .created()
        .unwrap()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    (id, m.modified().unwrap())
}

fn rom_game(svc: &Service) -> Value {
    publish(svc, "n64", "usa.a_game", "single_file", &[(ROM, GAME)], true)
}

#[test]
fn a_games_exe_from_downloads_installs_gotg_and_plays() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("play");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    fs::create_dir_all(svc.root.join("files").join("n64")).unwrap();
    fs::write(svc.root.join("files").join("n64").join("prod.keys"), "KEYS").unwrap();
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let spec = spec(
        &svc,
        OUTPUT,
        &game,
        &[&emu],
        json!({"keys": {"into": "keys", "files": ["prod.keys"]}}),
    );
    let exe_bytes = game_exe(&launcher(), &spec);
    push_build(&svc, OUTPUT, &exe_bytes);
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &exe_bytes);

    // Not logged in: said plainly, nothing started.
    let out = m.run(&exe, &[], None, &[]);
    assert_eq!(out.status.code(), Some(1), "{}", text(&out.stderr));
    assert!(text(&out.stderr).contains("gotg login"), "{}", text(&out.stderr));
    assert_eq!(m.runs(), 0);

    // A wrong token is refused before anything is written; the game's server is the default.
    let out = m.run(&exe, &["login", "--token"], Some("not-the-token\n"), &[]);
    assert_eq!(out.status.code(), Some(1), "{}", text(&out.stderr));
    assert!(
        text(&out.stderr).contains("did not accept"),
        "{}",
        text(&out.stderr)
    );
    assert!(!m.home.join("config").join("api.json").exists());
    m.login(&exe);
    let api: Value =
        serde_json::from_str(&fs::read_to_string(m.home.join("config").join("api.json")).unwrap()).unwrap();
    assert_eq!(api["url"], svc.url.as_str());

    // A partial from an earlier run, the right first bytes: resumed.
    let partial = m.local().join("games").join(".gotg-partial").join("usa.a_game");
    fs::create_dir_all(&partial).unwrap();
    fs::write(partial.join(ROM), &GAME[..10]).unwrap();

    let err = played(&m.run(&exe, &["--windowed", "--", "--extra"], None, &[]));
    assert!(err.contains(&format!("fetching {}", emu.id)), "{err}");
    // The shared gotg, installed from the download, ran the game.
    assert_eq!(fs::read(m.bin()).unwrap(), launcher());
    assert!(m.local().join("specs").join(format!("{OUTPUT}.json")).is_file());
    assert_eq!(
        fs::read_to_string(m.local().join("specs").join(format!("{OUTPUT}.build"))).unwrap(),
        sha256_hex(&exe_bytes)
    );
    let target = m.local().join("games").join("n64").join(ROM);
    assert_eq!(fs::read(&target).unwrap(), GAME);
    assert!(!partial.exists(), "staging is removed once installed");
    let state = m.state();
    assert_eq!(
        m.args(),
        format!(
            "--setting\nPaths/Saves={}/saves/\n{}\n--extra\n",
            state.display(),
            target.display()
        )
    );
    let tool = m.local().join("tools").join(&emu.id);
    assert_eq!(
        fs::read_to_string(m.home.join("args.exe")).unwrap(),
        tool.join("emu.exe").display().to_string()
    );
    assert!(tool.join(".gotg-tool.json").is_file());
    assert_eq!(
        fs::read_to_string(m.home.join("args.env")).unwrap(),
        state.display().to_string()
    );
    assert_eq!(
        fs::read_to_string(m.home.join("args.cwd")).unwrap().trim(),
        state.display().to_string()
    );
    assert_eq!(
        fs::read_to_string(state.join("Ares").join("settings.bml")).unwrap(),
        "seeded\n"
    );
    assert_eq!(
        fs::read_to_string(state.join("User").join("Dolphin.ini")).unwrap(),
        "[Core]\nSIMDisplay = False\n"
    );
    assert_eq!(
        fs::read_to_string(state.join("keys").join("prod.keys")).unwrap(),
        "KEYS"
    );

    // The same exe again, from another folder: nothing fetched, the game plays.
    let elsewhere = m.home.join("Desktop").join("gotg.exe");
    fs::create_dir_all(elsewhere.parent().unwrap()).unwrap();
    fs::copy(&exe, &elsewhere).unwrap();
    let game_stamp = stamp(&target);
    let err = played(&m.run(&elsewhere, &[], None, &[]));
    assert!(fetched_nothing(&err), "{err}");
    assert!(m.args().starts_with("--fullscreen\n"));
    assert_eq!(stamp(&target), game_stamp);

    // `gotg play <game>` is the same launch.
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(fetched_nothing(&err), "{err}");
    let out = m.gotg(&["--dry-run"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(
        text(&out.stdout).contains(&format!("run: {}", tool.join("emu.exe").display())),
        "{}",
        text(&out.stdout)
    );

    // Offline: a warning, and the installed build plays.
    drop(svc);
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains("playing the one installed"), "{err}");
    assert_eq!(stamp(&target), game_stamp);
    let _ = fs::remove_dir_all(&root);
}

#[test]
fn a_poisoned_partial_is_replaced() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("poison");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let exe_bytes = game_exe(&launcher(), &spec(&svc, OUTPUT, &game, &[&emu], json!({})));
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &exe_bytes);
    m.login(&exe);

    // Wrong bytes resumed into a file that hashes wrong: deleted, fetched again.
    let partial = m.local().join("games").join(".gotg-partial").join("usa.a_game");
    fs::create_dir_all(&partial).unwrap();
    fs::write(partial.join(ROM), b"XXXXXXXXXX").unwrap();
    let err = played(&m.run(&exe, &[], None, &[]));
    assert!(err.contains("checksum mismatch"), "{err}");
    assert_eq!(
        fs::read(m.local().join("games").join("n64").join(ROM)).unwrap(),
        GAME
    );
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// A new build of the game: its new command line and seed, nothing else.
/// The dump, the tool already here, saves and the player's settings stay as
/// they are, to the inode -- including when the exe of the new build is the
/// one downloaded and run.
#[test]
fn an_update_replaces_the_build_and_keeps_the_dump_tools_and_saves() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("update");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let v1 = game_exe(&launcher(), &spec(&svc, OUTPUT, &game, &[&emu], json!({})));
    push_build(&svc, OUTPUT, &v1);
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &v1);
    m.login(&exe);
    played(&m.run(&exe, &[], None, &[("GOTG_TEST_SAVE", "one")]));

    let state = m.state();
    let target = m.local().join("games").join("n64").join(ROM);
    let tool = m.local().join("tools").join(&emu.id);
    let settings = state.join("Ares").join("settings.bml");
    fs::write(&settings, "the player's own\n").unwrap();
    let save = state.join("saves").join("game.srm");
    let kept = [&target, &tool, &tool.join("emu.exe"), &save, &settings].map(|p| (p.to_path_buf(), stamp(p)));

    let v2_spec = spec(
        &svc,
        OUTPUT,
        &game,
        &[&emu],
        json!({
            "args": ["--v2", "{target}"],
            "config_files": {"Ares/settings.bml": "seeded by v2\n", "Ares/new.bml": "new in v2\n"},
        }),
    );
    let v2 = game_exe(&launcher(), &v2_spec);

    // Off by a flag or GOTG_NO_UPDATE=1: the installed build plays, nothing asked.
    push_build(&svc, OUTPUT, &v2);
    played(&m.run(&m.bin(), &["play", OUTPUT, "--no-update"], None, &[]));
    assert!(!m.args().starts_with("--v2"));
    played(&m.run(&m.bin(), &["play", OUTPUT], None, &[("GOTG_NO_UPDATE", "1")]));
    assert!(!m.args().starts_with("--v2"));
    assert_eq!(
        fs::read_to_string(m.local().join("specs").join(format!("{OUTPUT}.build"))).unwrap(),
        sha256_hex(&v1)
    );

    // The next launch takes it.
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains("a newer build of A Game is out"), "{err}");
    assert!(
        fetched_nothing(&err),
        "nothing of the game or its tools is fetched again: {err}"
    );
    assert_eq!(m.args(), format!("--v2\n{}\n", target.display()));
    assert_eq!(
        fs::read_to_string(m.local().join("specs").join(format!("{OUTPUT}.build"))).unwrap(),
        sha256_hex(&v2)
    );
    for (p, s) in &kept {
        assert_eq!(stamp(p), *s, "{} was touched by the update", p.display());
    }
    assert_eq!(fs::read_to_string(&settings).unwrap(), "the player's own\n");
    assert_eq!(
        fs::read_to_string(state.join("Ares").join("new.bml")).unwrap(),
        "new in v2\n"
    );
    assert_eq!(fs::read_to_string(&save).unwrap(), "one");
    assert_eq!(m.tools(), vec![emu.id.clone()]);

    // New bundle, same dump: the new build's exe, downloaded and run, fetches nothing.
    let v3 = game_exe(
        &launcher(),
        &spec(
            &svc,
            OUTPUT,
            &game,
            &[&emu],
            json!({"args": ["--v3", "{target}"]}),
        ),
    );
    push_build(&svc, OUTPUT, &v3);
    let err = played(&m.run(&m.download(OUTPUT, &v3), &[], None, &[]));
    assert!(fetched_nothing(&err), "{err}");
    assert!(m.args().starts_with("--v3\n"), "{}", m.args());
    for (p, s) in &kept {
        assert_eq!(stamp(p), *s, "{} was touched by a new download", p.display());
    }

    // An old download run after the update leaves the newer build in place.
    played(&m.run(&exe, &[], None, &[]));
    assert!(m.args().starts_with("--v3\n"), "{}", m.args());

    // `gotg update` takes a build without playing it.
    let v4 = game_exe(
        &launcher(),
        &spec(
            &svc,
            OUTPUT,
            &game,
            &[&emu],
            json!({"args": ["--v4", "{target}"]}),
        ),
    );
    push_build(&svc, OUTPUT, &v4);
    let runs = m.runs();
    let out = m.gotg(&["update"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(m.runs(), runs);
    played(&m.gotg(&["play", OUTPUT, "--no-update"]));
    assert!(m.args().starts_with("--v4\n"), "{}", m.args());

    // A refused token is a warning, and the installed build plays.
    fs::write(
        m.home.join("config").join("api.json"),
        json!({"url": svc.url, "token": "revoked"}).to_string(),
    )
    .unwrap();
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains("playing the one installed"), "{err}");
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// A build whose gotg differs: the installed one is renamed aside, the new
/// one put in its place and run with the same arguments; the old one goes at
/// the next start. One that does not answer --version is never put in place.
#[test]
fn gotg_updates_itself_and_starts_again() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("self");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let s = spec(&svc, OUTPUT, &game, &[&emu], json!({}));
    let v1 = game_exe(&launcher(), &s);
    push_build(&svc, OUTPUT, &v1);
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &v1);
    m.login(&exe);
    played(&m.run(&exe, &[], None, &[]));

    // A broken gotg in a build: the game still plays, on the old gotg.
    let broken = game_exe(
        b"not a program\n",
        &spec(&svc, OUTPUT, &game, &[&emu], json!({"args": ["--b", "{target}"]})),
    );
    push_build(&svc, OUTPUT, &broken);
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains("gotg itself was not updated"), "{err}");
    assert_eq!(fs::read(m.bin()).unwrap(), launcher());
    assert!(
        m.args().starts_with("--b\n"),
        "the build's spec is still taken: {}",
        m.args()
    );

    // A newer gotg (the same program, its bytes changed): swapped and re-run.
    let mut newer = launcher();
    newer.extend_from_slice(b"\0a newer build of gotg\0");
    let v2 = game_exe(
        &newer,
        &spec(
            &svc,
            OUTPUT,
            &game,
            &[&emu],
            json!({"args": ["--v2", "{target}"]}),
        ),
    );
    push_build(&svc, OUTPUT, &v2);
    let runs = m.runs();
    let err = played(&m.gotg(&["play", OUTPUT, "--windowed"]));
    assert!(err.contains("gotg updated itself; starting the new one"), "{err}");
    assert_eq!(fs::read(m.bin()).unwrap(), newer);
    assert_eq!(m.runs(), runs + 1, "the game ran once, from the new gotg");
    assert!(m.args().starts_with("--v2\n"), "{}", m.args());
    // The new one, started over the old, already tidied it away (Linux lets it).
    played(&m.gotg(&["play", OUTPUT]));
    assert!(!m.bin_aside(".old").exists());
    assert!(!m.bin_aside(".new").exists());
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// A build whose tool is not on the server yet: nothing of it is put in
/// place, the installed build plays, and the next launch finishes it.
#[test]
fn an_interrupted_update_leaves_the_old_build_working() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("interrupted");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let v1 = game_exe(&launcher(), &spec(&svc, OUTPUT, &game, &[&emu], json!({})));
    push_build(&svc, OUTPUT, &v1);
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &v1);
    m.login(&exe);
    played(&m.run(&exe, &[], None, &[]));
    let spec_file = m.local().join("specs").join(format!("{OUTPUT}.json"));
    let before = fs::read(&spec_file).unwrap();

    let emu2 = emulator("2");
    let v2 = game_exe(
        &launcher(),
        &spec(
            &svc,
            OUTPUT,
            &game,
            &[&emu2],
            json!({"args": ["--v2", "{target}"]}),
        ),
    );
    push_build(&svc, OUTPUT, &v2);
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains("could not update A Game"), "{err}");
    assert_eq!(fs::read(&spec_file).unwrap(), before);
    assert!(!m.args().starts_with("--v2"));
    assert_eq!(
        m.tools(),
        vec![emu.id.clone()],
        "no half-made tool is left in the store"
    );

    push_tool(&svc, &emu2);
    let err = played(&m.gotg(&["play", OUTPUT]));
    assert!(err.contains(&format!("fetching {}", emu2.id)), "{err}");
    assert!(m.args().starts_with("--v2\n"));
    assert_eq!(
        fs::read_to_string(m.home.join("args.exe")).unwrap(),
        m.local()
            .join("tools")
            .join(&emu2.id)
            .join("emu.exe")
            .display()
            .to_string()
    );
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// Two games on one emulator fetch it once; a bump adds a directory beside
/// the old one, which stays while a game still names it; gc takes only what
/// no installed game names.
#[test]
fn games_share_tools_and_gc_removes_only_the_unreferenced() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("share");
    let svc = start(&proxy, &root);
    let a_game = rom_game(&svc);
    let b_game = publish(
        &svc,
        "n64",
        "usa.b_game",
        "single_file",
        &[("B Game (USA).z64", b"B ROM")],
        true,
    );
    let (a, b) = (OUTPUT, "n64.usa.b_game");
    let emu1 = emulator("1");
    push_tool(&svc, &emu1);
    let a1 = game_exe(&launcher(), &spec(&svc, a, &a_game, &[&emu1], json!({})));
    let b1 = game_exe(
        &launcher(),
        &spec(&svc, b, &b_game, &[&emu1], json!({"name": "env-n64-b"})),
    );
    push_build(&svc, a, &a1);
    push_build(&svc, b, &b1);
    let m = Machine::new(&root, "pc");
    let a_exe = m.download(a, &a1);
    m.login(&a_exe);
    let err = played(&m.run(&a_exe, &[], None, &[]));
    assert!(err.contains(&format!("fetching {}", emu1.id)), "{err}");
    let err = played(&m.run(&m.download(b, &b1), &[], None, &[]));
    assert!(
        !err.contains(&format!("fetching {}", emu1.id)),
        "the second game fetched the emulator again: {err}"
    );
    assert_eq!(m.tools(), vec![emu1.id.clone()]);
    let tool1 = m.local().join("tools").join(&emu1.id);
    let tool1_stamp = stamp(&tool1.join("emu.exe"));

    // Not a tool (no marker): gc never touches it.
    let stray = m.local().join("tools").join("mine");
    fs::create_dir_all(&stray).unwrap();

    // b moves to emu 2: one more directory; a still names 1, so it stays.
    let emu2 = emulator("2");
    push_tool(&svc, &emu2);
    push_build(
        &svc,
        b,
        &game_exe(
            &launcher(),
            &spec(&svc, b, &b_game, &[&emu2], json!({"name": "env-n64-b"})),
        ),
    );
    played(&m.gotg(&["play", b]));
    assert_eq!(m.tools(), vec![emu1.id.clone(), emu2.id.clone(), "mine".into()]);
    assert_eq!(stamp(&tool1.join("emu.exe")), tool1_stamp);
    let out = m.gotg(&["gc"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(m.tools(), vec![emu1.id.clone(), emu2.id.clone(), "mine".into()]);

    // a moves too: the quiet pass after the update takes 1, and only 1.
    push_build(
        &svc,
        a,
        &game_exe(&launcher(), &spec(&svc, a, &a_game, &[&emu2], json!({}))),
    );
    let err = played(&m.gotg(&["play", a]));
    assert!(err.contains(&format!("removed {}", emu1.id)), "{err}");
    assert_eq!(m.tools(), vec![emu2.id.clone(), "mine".into()]);
    assert!(stray.is_dir());

    // A tool directory left by something since uninstalled: `gotg gc` takes it.
    let orphan = m.local().join("tools").join("old-1-00000000");
    fs::create_dir_all(&orphan).unwrap();
    fs::write(orphan.join(".gotg-tool.json"), "{}").unwrap();
    let out = m.gotg(&["gc"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(!orphan.exists());
    assert_eq!(m.tools(), vec![emu2.id.clone(), "mine".into()]);
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// GTA VI's handler: a tree of files with sizes and mtimes and no hashes.
/// Installed once; a launch after that reads sizes only; a file cut short is
/// fetched again and nothing else; `verify` finds a changed byte.
#[test]
fn an_xbox_series_dump_tree_is_fetched_once() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("tree");
    let svc = start(&proxy, &root);
    let big = vec![b'x'; 300_000];
    let files: [(&str, &[u8]); 4] = [
        ("game/game_scarlett_master.exe", b"MZ the game"),
        ("game/anim.rpf", b""),
        ("game/x64/audio.rpf", &big),
        ("appxmanifest.xml", b"<Package/>"),
    ];
    let game = publish(
        &svc,
        "xboxseries",
        "world.a_game",
        "xbox_series_dump",
        &files,
        false,
    );
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let output = "xboxseries.world.a_game";
    let s = spec(
        &svc,
        output,
        &game,
        &[&emu],
        json!({
            "name": "env-xboxseries", "args": ["run", "{target}/game/game_scarlett_master.exe"],
        }),
    );
    let m = Machine::new(&root, "pc");
    let exe = m.download(output, &game_exe(&launcher(), &s));
    m.login(&exe);
    let err = played(&m.run(&exe, &[], None, &[]));
    assert!(err.contains("fetching A Game"), "{err}");
    let dest = m.local().join("games").join("xboxseries").join("world.a_game");
    for (name, bytes) in &files {
        assert_eq!(fs::read(dest.join(name)).unwrap(), *bytes, "{name}");
    }
    assert_eq!(
        m.args(),
        format!("run\n{}/game/game_scarlett_master.exe\n", dest.display())
    );
    let stamps: Vec<_> = files.iter().map(|(n, _)| stamp(&dest.join(n))).collect();

    let err = played(&m.gotg(&["play", output]));
    assert!(fetched_nothing(&err), "{err}");

    // Cut short: that file, and no other, comes again.
    fs::write(dest.join("game/x64/audio.rpf"), &big[..1000]).unwrap();
    let err = played(&m.gotg(&["play", output]));
    assert!(
        err.contains("1 file(s) of A Game are missing or cut short"),
        "{err}"
    );
    assert_eq!(fs::read(dest.join("game/x64/audio.rpf")).unwrap(), big);
    for (i, (n, _)) in files.iter().enumerate() {
        if *n != "game/x64/audio.rpf" {
            assert_eq!(stamp(&dest.join(n)), stamps[i], "{n} was fetched again");
        }
    }

    // A byte changed, the size the same: only verify, which hashes, sees it.
    fs::write(dest.join("appxmanifest.xml"), b"<Packagf/>").unwrap();
    played(&m.gotg(&["play", output]));
    let out = m.gotg(&["verify", output]);
    let err = text(&out.stderr);
    assert!(out.status.success(), "{err}");
    assert!(err.contains("do not match their hash: appxmanifest.xml"), "{err}");
    assert_eq!(fs::read(dest.join("appxmanifest.xml")).unwrap(), b"<Package/>");
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// A dump that travels as rar volumes: the .sfv checked, unpacked once with
/// the spec's unrar tool, the tree kept and the volumes gone.
#[test]
fn rar_volumes_are_checked_unpacked_once_and_kept() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("rars");
    let svc = start(&proxy, &root);
    // The volumes: a zip of the release folder cut in two, which the fake unrar joins.
    let data = vec![b'd'; 5000];
    let set = tool_zip(&[
        ("A.Game-GRP/game/game_scarlett_master.exe", 0o644, b"MZ the game"),
        ("A.Game-GRP/game/data.rpf", 0o644, &data),
        // More than game/ at the top, as a dump has: the one folder the set holds is gone into, no further.
        ("A.Game-GRP/appxmanifest.xml", 0o644, b"<Package/>"),
    ]);
    let (p1, p2) = set.split_at(set.len() / 2);
    let crc = |b: &[u8]| format!("{:08x}", crc32fast::hash(b));
    let sfv = format!(
        "; made by the test\na.game-grp.part1.rar {}\na.game-grp.part2.rar {}\n",
        crc(p1),
        crc(p2)
    );
    let files: [(&str, &[u8]); 3] = [
        ("a.game-grp.part1.rar", p1),
        ("a.game-grp.part2.rar", p2),
        ("a.game-grp.sfv", sfv.as_bytes()),
    ];
    let game = publish(&svc, "xboxseries", "world.a_game", "scene_archive", &files, false);
    let unrar_log = root.join("unrar.log");
    let unrar = zip_tool("unrar", "7.1", &[(unrar_name(), 0o755, &example("fake_unrar"))]);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    push_tool(&svc, &unrar);
    let output = "xboxseries.world.a_game";
    let s = spec(
        &svc,
        output,
        &game,
        &[&emu, &unrar],
        json!({
            "name": "env-xboxseries", "args": ["run", "{target}/game/game_scarlett_master.exe"],
        }),
    );
    let m = Machine::new(&root, "pc");
    let exe = m.download(output, &game_exe(&launcher(), &s));
    m.login(&exe);
    let log_env = [("GOTG_TEST_UNRAR_LOG", unrar_log.to_str().unwrap())];
    let err = played(&m.run(&exe, &[], None, &log_env));
    assert!(err.contains("sfv ok"), "{err}");
    let dest = m.local().join("games").join("xboxseries").join("world.a_game");
    assert_eq!(
        fs::read(dest.join("game").join("game_scarlett_master.exe")).unwrap(),
        b"MZ the game"
    );
    assert_eq!(fs::read(dest.join("game").join("data.rpf")).unwrap().len(), 5000);
    assert!(!dest.join("a.game-grp.part1.rar").exists());
    assert_eq!(fs::read_to_string(&unrar_log).unwrap().lines().count(), 1);

    let err = played(&m.run(&m.bin(), &["play", output], None, &log_env));
    assert!(fetched_nothing(&err) && !err.contains("unpacking"), "{err}");
    assert_eq!(
        fs::read_to_string(&unrar_log).unwrap().lines().count(),
        1,
        "unpacked once"
    );
    assert!(
        m.local()
            .join("games")
            .join(".gotg-partial")
            .read_dir()
            .map_or(true, |mut d| d.next().is_none())
    );
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

#[test]
fn a_rar_set_that_fails_its_sfv_is_not_placed() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("badsfv");
    let svc = start(&proxy, &root);
    let files: [(&str, &[u8]); 2] = [("a.rar", b"volume"), ("a.sfv", b"a.rar 00000000\n")];
    let game = publish(&svc, "xboxseries", "world.a_game", "scene_archive", &files, false);
    let unrar = zip_tool("unrar", "7.1", &[(unrar_name(), 0o755, &example("fake_unrar"))]);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    push_tool(&svc, &unrar);
    let output = "xboxseries.world.a_game";
    let s = spec(
        &svc,
        output,
        &game,
        &[&emu, &unrar],
        json!({"name": "env-xboxseries", "args": ["{target}"]}),
    );
    let m = Machine::new(&root, "pc");
    let exe = m.download(output, &game_exe(&launcher(), &s));
    m.login(&exe);
    let out = m.run(&exe, &[], None, &[]);
    let err = text(&out.stderr);
    assert_eq!(out.status.code(), Some(1), "{err}");
    assert!(err.contains("sfv verification failed"), "{err}");
    assert!(
        !m.local()
            .join("games")
            .join("xboxseries")
            .join("world.a_game")
            .exists()
    );
    assert_eq!(m.runs(), 0);
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// Two machines on one service: a launch pushes after the game, the other's
/// launch pulls before it, a conflict stops a launch until `saves keep`, and
/// an unreachable service is played through.
#[test]
fn saves_follow_the_player_between_machines() {
    let Some(proxy) = proxy() else { return };
    let root = scratch("saves");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let exe_bytes = game_exe(&launcher(), &spec(&svc, OUTPUT, &game, &[&emu], json!({})));
    let a = Machine::new(&root, "pc-a");
    let b = Machine::new(&root, "pc-b");
    let (a_exe, b_exe) = (a.download(OUTPUT, &exe_bytes), b.download(OUTPUT, &exe_bytes));
    a.login(&a_exe);
    b.login(&b_exe);
    let save = |m: &Machine| m.state().join("saves").join("game.srm");

    let err = played(&a.run(
        &a_exe,
        &[],
        None,
        &[("GOTG_TEST_SAVE", "one"), ("GOTG_DEVICE_NAME", "pc-a")],
    ));
    assert!(err.contains("env-n64: pushed saves, generation 1"), "{err}");

    // The other machine has it before its game starts.
    let err = played(&b.run(&b_exe, &[], None, &[]));
    assert!(err.contains("pulled saves, generation 1"), "{err}");
    assert_eq!(fs::read_to_string(save(&b)).unwrap(), "one");

    // Both move on: a's game pushes 2, b's own work since 1 is a conflict,
    // and b's launch stops before its game.
    let err = played(&a.run(&a.bin(), &["play", OUTPUT], None, &[("GOTG_TEST_SAVE", "two")]));
    assert!(err.contains("generation 2"), "{err}");
    fs::write(save(&b), "b's own").unwrap();
    let runs = b.runs();
    let out = b.gotg(&["play", OUTPUT]);
    let err = text(&out.stderr);
    assert_eq!(out.status.code(), Some(1), "{err}");
    assert!(
        err.contains("gotg saves keep here") && err.contains("gotg saves keep remote"),
        "{err}"
    );
    assert_eq!(b.runs(), runs, "the game started over a conflict");
    assert_eq!(fs::read_to_string(save(&b)).unwrap(), "b's own");

    // Settled for this machine's: pushed over the head, which stays listed.
    let out = b.gotg(&["saves", "keep", "here"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(
        text(&out.stdout).contains("generation 3"),
        "{}",
        text(&out.stdout)
    );
    let out = b.gotg(&["saves", "list"]);
    let list = text(&out.stdout);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(
        list.contains("remote:3 (here)") && list.contains("remote:2"),
        "{list}"
    );
    assert!(list.contains("pc-a"), "the device is the name a gave: {list}");

    // a takes the service's; then a restore of generation 2 puts "two" back.
    let out = a.gotg(&["saves", "keep", "remote"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(fs::read_to_string(save(&a)).unwrap(), "b's own");
    let out = a.gotg(&["saves", "restore", "remote:2"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert_eq!(fs::read_to_string(save(&a)).unwrap(), "two");
    let out = a.gotg(&["saves", "push"]);
    assert!(
        text(&out.stdout).contains("pushed generation 4"),
        "{}",
        text(&out.stdout)
    );
    let out = a.gotg(&["saves", "pull"]);
    assert!(out.status.success(), "{}", text(&out.stderr));
    assert!(a.gotg(&["saves", "frob"]).status.code() == Some(1));

    // The service gone: the game is played anyway, with a warning, and the
    // push after it is a warning too.
    drop(svc);
    let err = played(&a.run(
        &a.bin(),
        &["play", OUTPUT],
        None,
        &[("GOTG_TEST_SAVE", "offline")],
    ));
    assert!(err.contains("saves not synced"), "{err}");
    assert!(err.contains("saves were not pushed"), "{err}");
    let _ = fs::remove_dir_all(&root);
}

/// Ctrl+Break (what a console's Ctrl+C becomes for a process group of its
/// own) while the game runs: it ends the game, not gotg, which goes on to
/// push the save the game wrote.
#[cfg(windows)]
#[test]
fn a_console_break_ends_the_game_and_gotg_pushes_its_saves() {
    use std::os::windows::process::CommandExt;
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GenerateConsoleCtrlEvent(event: u32, group: u32) -> i32;
        fn AllocConsole() -> i32;
    }
    const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
    const CTRL_BREAK_EVENT: u32 = 1;

    let Some(proxy) = proxy() else { return };
    let root = scratch("break");
    let svc = start(&proxy, &root);
    let game = rom_game(&svc);
    let emu = emulator("1");
    push_tool(&svc, &emu);
    let exe_bytes = game_exe(&launcher(), &spec(&svc, OUTPUT, &game, &[&emu], json!({})));
    let m = Machine::new(&root, "pc");
    let exe = m.download(OUTPUT, &exe_bytes);
    m.login(&exe);
    played(&m.run(&exe, &[], None, &[]));

    // A console to send the break in; a CI runner's process may have none.
    // SAFETY: no arguments; failing means one is already attached.
    unsafe { AllocConsole() };
    let hold = root.join("never");
    let mut cmd = Command::new(m.bin());
    cmd.args(["play", OUTPUT, "--no-update"]).env_clear();
    for k in [
        "PATH",
        "SystemRoot",
        "windir",
        "TEMP",
        "TMP",
        "PATHEXT",
        "ComSpec",
    ] {
        if let Some(v) = std::env::var_os(k) {
            cmd.env(k, v);
        }
    }
    let child = cmd
        .env("GOTG_CONFIG_DIR", m.home.join("config"))
        .env("GOTG_LOCAL_DIR", m.local())
        .env("GOTG_TEST_ARGS", m.home.join("args"))
        .env("GOTG_TEST_SAVE", "before the break")
        .env("GOTG_TEST_HOLD", &hold)
        .creation_flags(CREATE_NEW_PROCESS_GROUP)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    let ready = m.home.join("args.ready");
    let deadline = Instant::now() + Duration::from_secs(60);
    while !ready.exists() && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(50));
    }
    assert!(ready.exists(), "the game never started");
    // SAFETY: plain values; the group is the child's own.
    assert_ne!(
        unsafe { GenerateConsoleCtrlEvent(CTRL_BREAK_EVENT, child.id()) },
        0
    );
    let out = child.wait_with_output().unwrap();
    let err = text(&out.stderr);
    assert_ne!(out.status.code(), Some(7), "the game was not stopped: {err}");
    assert!(
        err.contains("pushed saves"),
        "gotg did not outlive the break: {err}"
    );
    drop(svc);
    let _ = fs::remove_dir_all(&root);
}

/// Another test thread's fork can briefly hold a just-written exe open for
/// writing (ETXTBSY on Linux); that passes once the fork execs.
fn spawn(cmd: &mut Command) -> Child {
    let mut tries = 0;
    loop {
        match cmd.spawn() {
            Err(e) if e.kind() == std::io::ErrorKind::ExecutableFileBusy && tries < 50 => {
                tries += 1;
                std::thread::sleep(Duration::from_millis(20));
            }
            r => return r.unwrap(),
        }
    }
}
