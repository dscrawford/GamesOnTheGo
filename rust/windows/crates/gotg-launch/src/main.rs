//! gotg.exe: a game played on Windows without Nix (docs/windows.md,
//! "What gotg.exe does"). This file is the sequence; the decisions are in
//! the modules beside it.

mod api;
mod cli;
mod console;
mod download;
mod dump;
mod extras;
mod fsx;
mod home;
mod ini;
mod login;
mod paths;
mod prepare;
mod rars;
mod render;
mod saves;
mod spec;
mod tools;
mod update;
mod validate;

use std::io::IsTerminal;
use std::path::{Path, PathBuf};
use std::process::Command as Process;

use cli::{Cli, Command};
use paths::Dirs;
use render::{Placeholders, quote_windows};
use spec::Spec;

pub fn log(msg: &str) {
    eprintln!("gotg: {msg}");
}

pub fn warn(msg: &str) {
    eprintln!("gotg: warning: {msg}");
}

fn version() -> String {
    format!(
        "gotg {} ({}-{})",
        env!("CARGO_PKG_VERSION"),
        std::env::consts::ARCH,
        std::env::consts::OS
    )
}

/// Where a launch's spec comes from.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Source {
    /// Filed under specs\ by a game's exe: the one an update replaces.
    Installed,
    /// A file a person named (--spec, GOTG_SPEC, spec.json beside gotg).
    File,
}

fn spec_path(cli: &Cli) -> Option<PathBuf> {
    if let Some(p) = &cli.spec {
        return Some(p.clone());
    }
    if let Some(p) = std::env::var_os("GOTG_SPEC").filter(|p| !p.is_empty()) {
        return Some(PathBuf::from(p));
    }
    let exe = std::env::current_exe().ok()?;
    Some(exe.parent().unwrap_or(Path::new(".")).join("spec.json")).filter(|p| p.is_file())
}

fn load_spec(cli: &Cli, dirs: &Dirs) -> Result<(Spec, Source), String> {
    let want = match &cli.command {
        Command::Play(o) => Some(o.clone()),
        Command::Update(o) | Command::Verify(o) => o.clone(),
        _ => None,
    };
    if let Some(output) = want {
        let path = home::spec_file(dirs, &output);
        if !path.is_file() {
            return Err(format!(
                "{output} is not installed here -- run its gotg-{output}.exe from the game's page once"
            ));
        }
        return Ok((Spec::load(&path)?, Source::Installed));
    }
    if let Some(path) = spec_path(cli) {
        return Ok((Spec::load(&path)?, Source::File));
    }
    // A game's own exe asked something else (`gotg-<game>.exe login`): its spec.
    if let Some(own) = std::env::current_exe().ok().and_then(|p| std::fs::read(p).ok())
        && let Some((_, text)) = home::split(&own)
    {
        return Ok((Spec::parse(text)?, Source::File));
    }
    match home::installed_specs(dirs).as_slice() {
        [one] => Ok((one.clone(), Source::Installed)),
        [] => {
            Err("no game here: run a game's exe from its page (gotg-<game>.exe), or give --spec PATH".into())
        }
        many => Err(format!(
            "more than one game is installed; name one: gotg play <game>\n     {}",
            many.iter()
                .map(|s| s.output.as_str())
                .collect::<Vec<_>>()
                .join("\n     ")
        )),
    }
}

/// The token this machine holds is for the server it logged into; a game from
/// another one is refused rather than handed that token.
fn check_server(spec: &Spec, api: Option<&api::Api>) -> Result<(), String> {
    let (Some(api), false) = (api, spec.server.is_empty()) else {
        return Ok(());
    };
    let want = spec.server.trim_end_matches('/');
    if want != api.url {
        return Err(format!(
            "this game is from {want}, and this computer is logged into {}.\n     To play from there: gotg login --server {want}",
            api.url
        ));
    }
    Ok(())
}

fn fullscreen_on(cli: &Cli) -> bool {
    !cli.windowed && std::env::var("GOTG_FULLSCREEN").as_deref() != Ok("0")
}

fn placeholders(
    spec: &Spec,
    dirs: &Dirs,
    tools: std::collections::BTreeMap<String, PathBuf>,
    target: PathBuf,
    on: bool,
) -> Placeholders {
    Placeholders {
        install: target.parent().map(Path::to_path_buf).unwrap_or_default(),
        target,
        state: dirs.state(&spec.windows.name),
        saves: dirs.state(spec.saves_env()),
        emulator: tools.get(&spec.windows.emulator).cloned().unwrap_or_default(),
        tools,
        fullscreen: render::fullscreen_words(spec.windows.fullscreen_flag.as_deref(), on),
    }
}

/// Where each tool is or would be, for a dry run that fetches nothing.
fn tool_dirs(spec: &Spec, dirs: &Dirs) -> std::collections::BTreeMap<String, PathBuf> {
    tools::ids(&spec.windows.tools)
        .into_iter()
        .map(|(n, id)| (n, dirs.tools.join(id)))
        .collect()
}

struct Plan {
    exe: PathBuf,
    args: Vec<String>,
    env: Vec<(String, String)>,
    cwd: PathBuf,
}

fn plan(spec: &Spec, ph: &Placeholders, extra: &[String], first: bool) -> Plan {
    let exe = render::native(&ph.text(&spec.windows.exe));
    let args = match &spec.windows.first_run {
        Some(fr) if first => &fr.args,
        _ => &spec.windows.args,
    };
    let mut args = ph.args(args);
    args.extend(extra.iter().cloned());
    let env = spec
        .windows
        .env
        .iter()
        .map(|(k, v)| (k.clone(), ph.env_value(v)))
        .collect();
    let cwd = prepare::cwd(spec, ph);
    Plan { exe, args, env, cwd }
}

fn print_plan(p: &Plan) {
    println!("cwd: {}", p.cwd.display());
    for (k, v) in &p.env {
        println!("env: {k}={v}");
    }
    let mut line = quote_windows(&p.exe.to_string_lossy());
    for a in &p.args {
        line.push(' ');
        line.push_str(&quote_windows(a));
    }
    println!("run: {line}");
}

fn login_cmd(cli: &Cli, dirs: &Dirs) -> Result<i32, String> {
    // The game knows its server; a bare `gotg login` asks for nothing else.
    let server = load_spec(cli, dirs).ok().map(|(s, _)| s.server);
    login::run(&cli.login, server.as_deref(), &dirs.api_file)?;
    Ok(0)
}

fn saves_job<'a>(
    spec: &'a Spec,
    dirs: &'a Dirs,
    state: &'a Path,
    api: Option<&'a api::Api>,
) -> saves::SavesJob<'a> {
    saves::SavesJob {
        env: spec.saves_env(),
        state,
        saves: &spec.windows.saves,
        settings: &spec.windows.settings,
        excludes: &spec.windows.excludes,
        states: spec.windows.states.as_ref(),
        api,
        home: &dirs.saves,
        locks: &dirs.locks,
    }
}

fn updates_off(cli: &Cli) -> bool {
    cli.no_update
        || std::env::var("GOTG_NO_UPDATE").as_deref() == Ok("1")
        || std::env::var_os("GOTG_UPDATED").is_some()
}

/// A newer build put in place: the installed gotg.exe replaced when it changed,
/// and, when that is the one running, run again with the same arguments.
/// Returns its exit code when it did.
fn take_update(dirs: &Dirs, updated: &update::Updated) -> Result<Option<i32>, String> {
    let _ = update::gc(dirs);
    // Before the swap: once renamed, the running exe is gotg.exe.old.
    let me = std::env::current_exe().ok().and_then(|p| p.canonicalize().ok());
    let installed = home::installed_exe(dirs).canonicalize().ok();
    match home::install_exe(dirs, &updated.exe) {
        Ok(true) => {}
        Ok(false) => return Ok(None),
        Err(e) => {
            warn(&format!("gotg itself was not updated: {e}"));
            return Ok(None);
        }
    }
    if me.is_none() || me != installed {
        return Ok(None);
    }
    log("gotg updated itself; starting the new one");
    let args: Vec<String> = std::env::args().skip(1).collect();
    home::run_and_wait(&home::installed_exe(dirs), &args, &[("GOTG_UPDATED", "1")]).map(Some)
}

fn launch(cli: &Cli, dirs: &Dirs) -> Result<i32, String> {
    let (mut spec, source) = load_spec(cli, dirs)?;
    let mut api = api::load(&dirs.api_file)?;
    check_server(&spec, api.as_ref())?;
    let on = fullscreen_on(cli);

    if cli.dry_run {
        let target = download::target_path(&spec, &dirs.games)?;
        let ph = placeholders(&spec, dirs, tool_dirs(&spec, dirs), target, on);
        let first = prepare::first_run_plan(&spec, &ph);
        if spec.windows.first_run.is_some() {
            println!("first run: {}", if first.first { "yes" } else { "no" });
        }
        print_plan(&plan(&spec, &ph, &cli.extra, first.first));
        return Ok(0);
    }

    let installed = dump::read(&dirs.games, &spec.game).is_some();
    if !installed && api.is_none() && std::io::stdin().is_terminal() {
        log("this computer is not signed in yet; signing in first (gotg login)");
        let server = (!spec.server.is_empty()).then_some(spec.server.as_str());
        login::run(&cli.login, server, &dirs.api_file)?;
        api = api::load(&dirs.api_file)?;
        check_server(&spec, api.as_ref())?;
    }
    if source == Source::Installed
        && !updates_off(cli)
        && let Some(updated) = update::check(&spec, dirs, api.as_ref())
    {
        if let Some(code) = take_update(dirs, &updated)? {
            return Ok(code);
        }
        spec = updated.spec;
    }
    let tools = tools::ensure(&spec.windows.tools, dirs, api.as_ref())?;
    let target = download::ensure(&spec, dirs, api.as_ref(), download::Check::Sizes)?;
    let ph = placeholders(&spec, dirs, tools, target, on);

    extras::ensure_keys(&spec, &ph.state, api.as_ref());
    extras::ensure_firmware(&spec, dirs, &ph.state, api.as_ref());

    let sync = saves::backend();
    std::fs::create_dir_all(&ph.state).map_err(|e| format!("{}: {e}", ph.state.display()))?;
    std::fs::create_dir_all(&ph.saves).map_err(|e| format!("{}: {e}", ph.saves.display()))?;
    let job = saves_job(&spec, dirs, &ph.saves, api.as_ref());
    sync.before(&job)?;
    prepare::run(&spec, &ph)?;
    let first = prepare::first_run_plan(&spec, &ph);
    prepare::first_run_apply(&first)?;

    let p = plan(&spec, &ph, &cli.extra, first.first);
    if !p.exe.is_file() {
        return Err(format!(
            "{} is not in its tool -- run: gotg verify",
            p.exe.display()
        ));
    }
    log(&format!("starting {}", spec.title()));
    // Ctrl+C and the console's close button are the game's while it runs;
    // gotg.exe stays to push its saves.
    let shield = console::Shield::up();
    let status = Process::new(&p.exe)
        .args(&p.args)
        .envs(p.env.iter().map(|(k, v)| (k, v)))
        .current_dir(&p.cwd)
        .status()
        .map_err(|e| format!("could not start {}: {e}", p.exe.display()))?;
    let code = status.code().unwrap_or(1);
    if code != 0 {
        warn(&format!(
            "{} exited with {code}",
            p.exe.file_name().unwrap_or_default().to_string_lossy()
        ));
    }
    if let Err(e) = sync.after(&job) {
        warn(&format!("saves were not pushed: {e}"));
    }
    drop(shield);
    Ok(code)
}

fn update_cmd(cli: &Cli, dirs: &Dirs) -> Result<i32, String> {
    let api = api::load(&dirs.api_file)?;
    let specs = match &cli.command {
        Command::Update(Some(_)) => vec![load_spec(cli, dirs)?.0],
        _ => home::installed_specs(dirs),
    };
    for spec in &specs {
        if let Some(updated) = update::check(spec, dirs, api.as_ref())
            && let Some(code) = take_update(dirs, &updated)?
        {
            return Ok(code);
        }
        tools::ensure(&spec.windows.tools, dirs, api.as_ref())?;
    }
    update::gc(dirs)?;
    Ok(0)
}

fn verify_cmd(cli: &Cli, dirs: &Dirs) -> Result<i32, String> {
    let (spec, _) = load_spec(cli, dirs)?;
    let api = api::load(&dirs.api_file)?;
    download::ensure(&spec, dirs, api.as_ref(), download::Check::Hashes)?;
    Ok(0)
}

fn saves_cmd(cli: &Cli, dirs: &Dirs, args: &[String]) -> Result<i32, String> {
    let (spec, _) = load_spec(cli, dirs)?;
    let api = api::load(&dirs.api_file)?;
    check_server(&spec, api.as_ref())?;
    let state = dirs.state(spec.saves_env());
    saves::backend().command(&saves_job(&spec, dirs, &state, api.as_ref()), args)
}

/// Run as a game's exe (a spec appended to it): file the spec, install or
/// refresh the shared gotg.exe, and hand the launch to it.
fn seed(cli: &Cli, dirs: &Dirs, own: &[u8], text: &str) -> Result<i32, String> {
    let sha: String = sha2::Digest::finalize(<sha2::Sha256 as sha2::Digest>::new_with_prefix(own))
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let parsed = Spec::parse(text)?;
    // An older download run after an update leaves the newer build in place.
    if home::installed_build(dirs, &parsed.output).is_none()
        || !home::spec_file(dirs, &parsed.output).is_file()
    {
        home::file_spec(dirs, text, &sha)?;
    }
    let (exe, _) = home::split(own).ok_or("no spec in this exe")?;
    let installed = home::installed_exe(dirs);
    let newer = match home::version_of(&installed) {
        None => true,
        Some(have) => version_key(&have) < version_key(&version()),
    };
    if newer && let Err(e) = home::install_exe(dirs, exe) {
        warn(&format!(
            "could not install gotg in {}: {e}; playing from here",
            dirs.bin.display()
        ));
        let cli = Cli {
            command: Command::Play(parsed.output.clone()),
            ..cli.clone()
        };
        return launch(&cli, dirs);
    }
    let mut args = vec!["play".to_string(), parsed.output.clone()];
    args.extend(std::env::args().skip(1).filter(|a| a != "play" && a != "launch"));
    home::run_and_wait(&installed, &args, &[])
}

/// `gotg 0.3.0 (...)` as numbers, for "is this one newer".
fn version_key(v: &str) -> Vec<u64> {
    v.split_whitespace()
        .nth(1)
        .unwrap_or_default()
        .split('.')
        .map(|n| n.parse().unwrap_or(0))
        .collect()
}

fn run(cli: &Cli) -> Result<i32, String> {
    match &cli.command {
        Command::Version => {
            println!("{}", version());
            Ok(0)
        }
        Command::Help => {
            println!("{}\n\n{}", version(), cli::USAGE);
            Ok(0)
        }
        Command::Login => login_cmd(cli, &Dirs::from_process()?),
        Command::Saves(args) => saves_cmd(cli, &Dirs::from_process()?, args),
        Command::Update(_) => update_cmd(cli, &Dirs::from_process()?),
        Command::Verify(_) => verify_cmd(cli, &Dirs::from_process()?),
        Command::Gc => {
            update::gc(&Dirs::from_process()?)?;
            Ok(0)
        }
        Command::Launch | Command::Play(_) => {
            let dirs = Dirs::from_process()?;
            home::tidy(&dirs);
            // A game's own exe, run as one: unless a spec was named some other way.
            if cli.command == Command::Launch
                && cli.spec.is_none()
                && std::env::var_os("GOTG_SPEC").is_none()
                && let Some(own) = std::env::current_exe().ok().and_then(|p| std::fs::read(p).ok())
                && let Some((_, text)) = home::split(&own)
            {
                let text = text.to_string();
                return seed(cli, &dirs, &own, &text);
            }
            launch(cli, &dirs)
        }
    }
}

/// A double-clicked gotg.exe has a console of its own that closes with it:
/// an error must wait to be read.
#[cfg(windows)]
fn pause_if_alone() {
    #[link(name = "kernel32")]
    unsafe extern "system" {
        fn GetConsoleProcessList(list: *mut u32, count: u32) -> u32;
    }
    let mut ids = [0u32; 4];
    // SAFETY: the buffer is valid for the length passed.
    let n = unsafe { GetConsoleProcessList(ids.as_mut_ptr(), ids.len() as u32) };
    if n == 1 {
        eprint!("Press Enter to close this window.");
        let _ = std::io::stdin().read_line(&mut String::new());
    }
}

#[cfg(not(windows))]
fn pause_if_alone() {}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match cli::parse(&args).and_then(|c| run(&c)) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("gotg: error: {e}");
            pause_if_alone();
            1
        }
    };
    std::process::exit(code);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::spec::tests::sample;

    #[test]
    fn server_mismatch_is_refused() {
        let spec = Spec::parse(&sample().to_string()).expect("spec");
        let other = api::Api {
            url: "https://other".into(),
            token: "t".into(),
            name: None,
        };
        assert!(
            check_server(&spec, Some(&other))
                .expect_err("should fail")
                .contains("gotg login --server https://gotg.example")
        );
        let same = api::Api {
            url: "https://gotg.example".into(),
            token: "t".into(),
            name: None,
        };
        assert!(check_server(&spec, Some(&same)).is_ok());
        assert!(check_server(&spec, None).is_ok());
    }

    #[test]
    fn plan_appends_extra_and_renders_env() {
        let mut v = sample();
        v["windows"]["env"] = serde_json::json!({"FS": "{fullscreen}", "HOME_DIR": "{state}"});
        let spec = Spec::parse(&v.to_string()).expect("spec");
        let dirs = Dirs::from_env(&|k| match k {
            "HOME" | "APPDATA" | "LOCALAPPDATA" => Some("/h".into()),
            _ => None,
        })
        .expect("dirs");
        let target = download::target_path(&spec, &dirs.games).expect("target");
        let ph = placeholders(&spec, &dirs, tool_dirs(&spec, &dirs), target, false);
        let p = plan(&spec, &ph, &["--extra".to_string()], false);
        assert_eq!(
            p.exe,
            dirs.tools
                .join(format!("ares-148-{}", "ab".repeat(4)))
                .join("ares.exe")
        );
        assert_eq!(p.args.first().map(String::as_str), Some("--setting"));
        assert_eq!(p.args.last().map(String::as_str), Some("--extra"));
        assert!(p.env.contains(&("FS".to_string(), String::new())));
        assert_eq!(p.cwd, ph.state);
    }
}
