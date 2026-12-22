//! Carrying out a choice: one `Backend` per program, called only from here,
//! on a worker thread so the chord loop never waits on a display or socket.
//! The loop sends a `Job` and polls; a job past its deadline is reported as
//! failed by the poll itself, whether or not the worker ever comes back.

use crate::settings::{Read, Step};
use std::net::{Ipv4Addr, UdpSocket};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::time::{Duration, Instant};

use x11rb::connection::Connection as _;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt as _, PropMode, Window};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

/// The longest one plain step may take before the menu says it failed.
pub const STEP_DEADLINE: Duration = Duration::from_secs(2);

/// The longest a job of `steps` may take.
pub fn deadline_of(steps: &[Step]) -> Duration {
    steps.iter().map(Step::time).sum::<Duration>().max(STEP_DEADLINE)
}

/// The longest `job` may take: its steps, and a screenshot for each time
/// it looks (`run`).
fn deadline_of_job(job: &Job) -> Duration {
    let shot = match (&job.read, job.steps.as_slice()) {
        // Two looks at each place on the ring.
        (Read::KeyShot { .. }, [Step::KeysRing { length, .. }]) => SHOT_DEADLINE * 2 * *length,
        (Read::Screenshot { .. } | Read::KeyShot { .. }, _) => SHOT_DEADLINE * looks(&job.steps),
        _ => Duration::ZERO,
    };
    let title = match job.steps.as_slice() {
        [Step::KeysRing { length, .. }] => TITLE_LOOK * *length,
        _ => Duration::ZERO,
    };
    deadline_of(&job.steps) + shot + title
}

/// How long a title is watched for the speed a press asked for: melonDS
/// retitles every 30 frames, half a second at full speed.
const TITLE_LOOK: Duration = Duration::from_secs(3);

/// How many times `run` may look at what `steps` did: a ring once per place
/// on it, presses twice.
fn looks(steps: &[Step]) -> u32 {
    match steps {
        [Step::Ring { length, .. }] => *length,
        [Step::Press { .. }, ..] => 2,
        _ => 1,
    }
}

/// How long a screenshot may take to be saved.
const SHOT_DEADLINE: Duration = Duration::from_secs(5);

/// How long a screenshot is waited for before its button is pressed again.
pub(crate) const SHOT_AGAIN: Duration = Duration::from_millis(2500);

/// How long a pipe button is held, and then left up. Dolphin's hotkey thread
/// reads its devices every 5 ms (`HotkeyScheduler::Run`), but other threads
/// read the same FIFO, and a press and release taken in one go is no press.
const PRESS_HOLD: Duration = Duration::from_millis(100);

pub trait Backend {
    fn apply(&self, step: &Step, deadline: Instant) -> Result<(), String>;
    /// The raw value in effect, or `None` where it cannot be read.
    fn read(&self, read: &Read, deadline: Instant) -> Option<Vec<u32>>;
}

/// gamescope's root-window properties on one of its Xwayland servers. Every
/// server's root is watched (`steamcompmgr.cpp` handle_property_notify, per
/// ctx), so the game's own display is the one to use.
#[derive(Debug)]
pub struct Gamescope {
    conn: RustConnection,
    root: Window,
}

impl Gamescope {
    pub fn open(display: Option<&str>) -> Result<Self, String> {
        let (conn, screen) = x11rb::connect(display).map_err(|e| format!("X: {e}"))?;
        let root = conn.setup().roots[screen].root;
        Ok(Self { conn, root })
    }

    fn atom(&self, name: &str) -> Result<u32, String> {
        Ok(self
            .conn
            .intern_atom(false, name.as_bytes())
            .map_err(|e| e.to_string())?
            .reply()
            .map_err(|e| e.to_string())?
            .atom)
    }
}

impl Backend for Gamescope {
    fn apply(&self, step: &Step, _deadline: Instant) -> Result<(), String> {
        let Step::Atom { atom, values } = step else {
            return Err(format!("not gamescope's: {step:?}"));
        };
        let atom = self.atom(atom)?;
        self.conn
            .change_property32(PropMode::REPLACE, self.root, atom, AtomEnum::CARDINAL, values)
            .map_err(|e| e.to_string())?
            .check()
            .map_err(|e| e.to_string())?;
        self.conn.flush().map_err(|e| e.to_string())
    }

    fn read(&self, read: &Read, _deadline: Instant) -> Option<Vec<u32>> {
        let Read::Gamescope { atom } = read else {
            return None;
        };
        let atom = self.atom(atom).ok()?;
        let reply = self
            .conn
            .get_property(false, self.root, atom, AtomEnum::CARDINAL, 0, 16)
            .ok()?
            .reply()
            .ok()?;
        let values: Vec<u32> = reply.value32()?.collect();
        (!values.is_empty()).then_some(values)
    }
}

/// RetroArch's network commands (`network_cmd_enable`, `command.h`): one
/// datagram each, with no answer for the ones the table uses.
#[derive(Debug)]
pub struct Retroarch {
    socket: UdpSocket,
}

impl Retroarch {
    pub const PORT: u16 = 55355;

    pub fn open(port: u16) -> Result<Self, String> {
        let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).map_err(|e| format!("udp: {e}"))?;
        socket
            .connect((Ipv4Addr::LOCALHOST, port))
            .map_err(|e| format!("udp {port}: {e}"))?;
        Ok(Self { socket })
    }
}

impl Backend for Retroarch {
    fn apply(&self, step: &Step, _deadline: Instant) -> Result<(), String> {
        let Step::Command(command) = step else {
            return Err(format!("not RetroArch's: {step:?}"));
        };
        self.socket
            .send(command.as_bytes())
            .map(|_| ())
            .map_err(|e| format!("RetroArch: {e}"))
    }

    fn read(&self, _: &Read, _: Instant) -> Option<Vec<u32>> {
        None
    }
}

/// Every backend this session has, each step sent to its own; one that could
/// not be opened fails only its own rows.
#[derive(Debug)]
pub struct Backends {
    pub gamescope: Result<Gamescope, String>,
    pub retroarch: Result<Retroarch, String>,
    /// `{state}` in a log read: the launch's `GOTG_ENV_STATE`.
    pub state: Option<String>,
    /// The stream this machine plays, where `gotg stream play` runs.
    pub stream: Option<crate::stream::Dir>,
    /// Hotkeys on `display`, through XTEST.
    pub keys: Result<crate::settings_keys::Keys, String>,
}

impl Backends {
    /// gamescope on `display`; RetroArch on `port` when it listens.
    pub fn open(display: Option<&str>, port: Option<u16>) -> Self {
        Self {
            gamescope: Gamescope::open(display),
            retroarch: port.map_or_else(|| Err("RetroArch: no command port".into()), Retroarch::open),
            state: std::env::var("GOTG_ENV_STATE").ok().filter(|s| !s.is_empty()),
            stream: crate::stream::Dir::from_env(),
            keys: crate::settings_keys::Keys::open(display),
        }
    }

    /// `file` with `{state}` filled in, where this launch has a state directory.
    fn path(&self, file: &str) -> Option<String> {
        match (file.contains("{state}"), &self.state) {
            (false, _) => Some(file.to_owned()),
            (true, Some(state)) => Some(file.replace("{state}", state)),
            (true, None) => None,
        }
    }

    fn log_tail(&self, file: &str) -> Option<String> {
        use std::io::{Read as _, Seek as _, SeekFrom};
        let mut log = std::fs::File::open(self.path(file)?).ok()?;
        let len = log.metadata().ok()?.len();
        log.seek(SeekFrom::Start(len.saturating_sub(LOG_TAIL))).ok()?;
        let mut tail = Vec::new();
        log.read_to_end(&mut tail).ok()?;
        Some(String::from_utf8_lossy(&tail).into_owned())
    }

    /// Dolphin's FIFO, once it reads it: it opens every file in its Pipes
    /// directory as it starts, and a write before that has no reader.
    fn fifo(&self, fifo: &str, deadline: Instant) -> Result<std::fs::File, String> {
        use std::os::unix::fs::OpenOptionsExt as _;
        let path = self.path(fifo).ok_or("no state directory")?;
        loop {
            match std::fs::OpenOptions::new()
                .write(true)
                .custom_flags(libc::O_NONBLOCK)
                .open(&path)
            {
                Ok(file) => return Ok(file),
                Err(e) if e.raw_os_error() == Some(libc::ENXIO) && Instant::now() < deadline => {
                    std::thread::sleep(Duration::from_millis(200));
                }
                Err(e) => return Err(format!("{path}: {e}")),
            }
        }
    }

    fn press(&self, fifo: &str, buttons: &[String], deadline: Instant) -> Result<(), String> {
        use std::io::Write as _;
        let mut pipe = self.fifo(fifo, deadline)?;
        for button in buttons {
            for (word, hold) in [("PRESS", PRESS_HOLD), ("RELEASE", PRESS_HOLD)] {
                pipe.write_all(format!("{word} {button}\n").as_bytes())
                    .map_err(|e| format!("{fifo}: {e}"))?;
                std::thread::sleep(hold);
            }
        }
        Ok(())
    }

    /// Presses the screenshot button and measures the picture it saves
    /// under `dir` (a directory per game), which is then removed.
    fn screenshot(&self, read: &Read, deadline: Instant) -> Option<u32> {
        let Read::Screenshot {
            fifo,
            button,
            dir,
            measure,
            ..
        } = read
        else {
            return None;
        };
        let dir = self.path(dir)?;
        let before = pictures(&dir);
        let mut pressed = Instant::now();
        self.press(fifo, std::slice::from_ref(button), deadline).ok()?;
        while Instant::now() < deadline {
            if pressed.elapsed() > SHOT_AGAIN {
                pressed = Instant::now();
                self.press(fifo, std::slice::from_ref(button), deadline).ok()?;
            }
            if let Some(new) = pictures(&dir).into_iter().find(|p| !before.contains(p))
                && let Some((w, h)) = png_size(&new)
            {
                std::fs::remove_file(&new).ok();
                return Some(measure.of(w, h));
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        None
    }
}

/// The PNGs in `dir` and a level down (Dolphin's `ScreenShots/<game id>/`).
pub(crate) fn pictures(dir: &str) -> Vec<std::path::PathBuf> {
    let Ok(games) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    games
        .flatten()
        .flat_map(|g| match std::fs::read_dir(g.path()) {
            Ok(inside) => inside.flatten().map(|f| f.path()).collect(),
            Err(_) => vec![g.path()],
        })
        .filter(|p| p.extension().is_some_and(|e| e == "png"))
        .collect()
}

/// Width and height from a PNG's header, once that much of it is written.
pub(crate) fn png_size(path: &std::path::Path) -> Option<(u32, u32)> {
    use std::io::Read as _;
    let mut head = [0u8; 24];
    std::fs::File::open(path).ok()?.read_exact(&mut head).ok()?;
    (head[..8] == *b"\x89PNG\r\n\x1a\n" && head[12..16] == *b"IHDR").then(|| {
        (
            u32::from_be_bytes([head[16], head[17], head[18], head[19]]),
            u32::from_be_bytes([head[20], head[21], head[22], head[23]]),
        )
    })
}

impl Backends {
    /// For the tests: no display, no RetroArch, only a state directory.
    #[cfg(test)]
    fn bare(state: &str) -> Self {
        Self {
            gamescope: Err("none".into()),
            retroarch: Err("none".into()),
            state: Some(state.to_owned()),
            stream: None,
            keys: Err("none".into()),
        }
    }
}

/// How much of a log's end a read looks through.
const LOG_TAIL: u64 = 256 * 1024;

impl Backend for Backends {
    fn apply(&self, step: &Step, deadline: Instant) -> Result<(), String> {
        match step {
            Step::Atom { .. } => self
                .gamescope
                .as_ref()
                .map_err(Clone::clone)?
                .apply(step, deadline),
            Step::Command(_) => self
                .retroarch
                .as_ref()
                .map_err(Clone::clone)?
                .apply(step, deadline),
            Step::Stream { field, value } => {
                use crate::stream::Choice;
                let dir = self.stream.as_ref().ok_or("no stream directory")?;
                let live = dir.live().ok_or("no stream is playing")?;
                // A pick not yet taken is the one to change, so two quick picks both count.
                let pick = dir.pending().unwrap_or_else(|| Choice::of(&live));
                dir.apply(pick.with(*field, value)?, true)
                    .map_err(|e| format!("stream: {e}"))
            }
            Step::Press { fifo, buttons } => self.press(fifo, buttons, deadline),
            // Only that Dolphin reads its FIFO: `run` steps the ring.
            Step::Ring { fifo, .. } => self.fifo(fifo, deadline).map(drop),
            Step::Keys { class, chord, times } => {
                let keys = self.keys.as_ref().map_err(Clone::clone)?;
                keys.focused(class, deadline)?;
                keys.wake()?;
                (0..*times).try_for_each(|_| keys.press(chord))
            }
            Step::KeysKept {
                class,
                chord,
                order,
                value,
                at,
            } => {
                use crate::settings_keys::{presses, stored_at};
                let file = std::path::PathBuf::from(self.path(at).ok_or("no state directory")?);
                let to = order.iter().position(|o| o == value).ok_or("not on the ring")?;
                let times = presses(stored_at(&file, order), to, order.len());
                self.apply(
                    &Step::Keys {
                        class: class.clone(),
                        chord: chord.clone(),
                        times: u32::try_from(times).map_err(|e| e.to_string())?,
                    },
                    deadline,
                )?;
                self.apply(
                    &Step::Keep {
                        value: value.clone(),
                        at: at.clone(),
                    },
                    deadline,
                )
            }
            Step::Keep { value, at } => {
                let file = std::path::PathBuf::from(self.path(at).ok_or("no state directory")?);
                if let Some(dir) = file.parent() {
                    std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
                }
                let part = file.with_extension("part");
                std::fs::write(&part, value)
                    .and_then(|()| std::fs::rename(&part, &file))
                    .map_err(|e| format!("{}: {e}", file.display()))
            }
            // Only that the window has the focus: `run` steps the ring.
            Step::KeysRing { class, chord, .. } => self.apply(
                &Step::Keys {
                    class: class.clone(),
                    chord: chord.clone(),
                    times: 0,
                },
                deadline,
            ),
        }
    }

    fn read(&self, read: &Read, deadline: Instant) -> Option<Vec<u32>> {
        match read {
            Read::Gamescope { .. } => self.gamescope.as_ref().ok()?.read(read, deadline),
            Read::Log { file, .. } => read.from_log(&self.log_tail(file)?),
            Read::Stream { field, values } => {
                let dir = self.stream.as_ref()?;
                let said = crate::stream::read_back(&dir.live()?, &dir.stats()?, *field)?;
                let at = values.iter().position(|v| *v == said)?;
                Some(vec![u32::try_from(at).ok()?])
            }
            Read::Screenshot { .. } => self.screenshot(read, deadline).map(|n| vec![n]),
            Read::KeyShot {
                class,
                key,
                dir,
                config,
                ..
            } => {
                let keys = self.keys.as_ref().ok()?;
                keys.focused(class, deadline).ok()?;
                keys.wake().ok()?;
                let shot = crate::settings_switch::Shot {
                    dir: &self.path(dir)?,
                    config: &self.path(config)?,
                };
                shot.take(|| keys.press(std::slice::from_ref(key)), deadline)
                    .map(|n| vec![n])
            }
            Read::Speed { class, .. } => self.keys.as_ref().ok()?.speed(class).map(|n| vec![n]),
            Read::Stored => None,
        }
    }
}

/// One choice to carry out: its row, its value and the steps it plans to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Job {
    pub id: String,
    pub value: String,
    pub steps: Vec<Step>,
    pub read: Read,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Outcome {
    /// Done; `now` is the read-back, where the backend has one.
    Applied {
        id: String,
        value: String,
        now: Option<Vec<u32>>,
    },
    Failed {
        id: String,
        why: String,
    },
}

/// The chord loop's end of the worker.
#[derive(Debug)]
pub struct Worker {
    jobs: Sender<(u64, Job)>,
    done: Receiver<(u64, Outcome)>,
    pending: Vec<(u64, String, Instant)>,
    next: u64,
}

impl Worker {
    /// `open` makes the backend on the worker thread, so a display that does
    /// not answer stalls only the worker.
    pub fn spawn<B, F>(open: F) -> Self
    where
        B: Backend,
        F: FnOnce() -> Result<B, String> + Send + 'static,
    {
        let (jobs, inbox) = channel::<(u64, Job)>();
        let (outbox, done) = channel();
        std::thread::spawn(move || {
            let backend = open();
            for (n, job) in inbox {
                let outcome = match &backend {
                    Err(why) => Outcome::Failed {
                        id: job.id,
                        why: why.clone(),
                    },
                    Ok(backend) => run(backend, job),
                };
                if outbox.send((n, outcome)).is_err() {
                    return;
                }
            }
        });
        Self {
            jobs,
            done,
            pending: Vec::new(),
            next: 0,
        }
    }

    pub fn send(&mut self, job: Job, now: Instant) {
        let deadline = now + deadline_of_job(&job);
        self.next += 1;
        self.pending.push((self.next, job.id.clone(), deadline));
        if self.jobs.send((self.next, job)).is_err() {
            // The worker is gone: the poll reports it at the deadline.
        }
    }

    pub fn busy(&self) -> bool {
        !self.pending.is_empty()
    }

    /// What has finished, or run out of time, by `now`. Never blocks.
    pub fn poll(&mut self, now: Instant) -> Vec<Outcome> {
        let mut out = Vec::new();
        while let Ok((n, outcome)) = self.done.try_recv() {
            if let Some(at) = self.pending.iter().position(|(p, ..)| *p == n) {
                self.pending.remove(at);
                out.push(outcome);
            }
        }
        self.pending.retain(|(_, id, deadline)| {
            let late = now >= *deadline;
            if late {
                out.push(Outcome::Failed {
                    id: id.clone(),
                    why: "no answer".into(),
                });
            }
            !late
        });
        out
    }
}

fn run<B: Backend>(backend: &B, job: Job) -> Outcome {
    let deadline = Instant::now() + deadline_of_job(&job);
    for step in &job.steps {
        if let Err(why) = backend.apply(step, deadline) {
            return Outcome::Failed { id: job.id, why };
        }
    }
    let want = job.read.raw_of(&job.value);
    // Short of the poll's own deadline, so a log that never names the choice
    // still comes back as what it does say.
    let settled = deadline - Duration::from_millis(300);
    let settle = |until: Instant| loop {
        let now = backend.read(&job.read, until);
        // A plain read (no value) takes what is said now: nothing to wait for.
        if !job.read.settles() || job.value.is_empty() || now == want || Instant::now() >= until {
            break now;
        }
        std::thread::sleep(Duration::from_millis(50));
    };
    // Twice at most: the first screenshot can be of the frame before.
    let look = || {
        let once = || backend.read(&job.read, settled.min(Instant::now() + SHOT_DEADLINE));
        Some(once()).filter(|now| *now == want).unwrap_or_else(once)
    };
    let mut now = match job.steps.as_slice() {
        _ if looks(&job.steps) > 1 || matches!(job.read, Read::KeyShot { .. }) => look(),
        // The title says nothing until the game has run 30 frames.
        [Step::KeysRing { .. }] if matches!(job.read, Read::Speed { .. }) => {
            while backend.read(&job.read, settled).is_none() && Instant::now() < settled {
                std::thread::sleep(Duration::from_millis(200));
            }
            settle(settled.min(Instant::now() + TITLE_LOOK))
        }
        // A log has nothing to say of a ring not yet pressed.
        [Step::KeysRing { .. }] => settle(settled.min(Instant::now() + TITLE_LOOK)),
        _ => settle(settled),
    };
    if !job.value.is_empty() && now != want {
        match job.steps.as_slice() {
            // Pressed until it is seen, once round at most.
            [Step::Ring { fifo, button, length }] => {
                let press = Step::Press {
                    fifo: fifo.clone(),
                    buttons: vec![button.clone()],
                };
                for _ in 1..*length {
                    if let Err(why) = backend.apply(&press, deadline) {
                        return Outcome::Failed { id: job.id, why };
                    }
                    now = look();
                    if now == want {
                        break;
                    }
                }
            }
            [Step::KeysRing { class, chord, length }] => {
                let press = Step::Keys {
                    class: class.clone(),
                    chord: chord.clone(),
                    times: 1,
                };
                for _ in 1..*length {
                    if let Err(why) = backend.apply(&press, deadline) {
                        return Outcome::Failed { id: job.id, why };
                    }
                    now = if matches!(job.read, Read::KeyShot { .. }) {
                        look()
                    } else {
                        settle(settled.min(Instant::now() + TITLE_LOOK))
                    };
                    if now == want {
                        break;
                    }
                }
            }
            // A press a busy Dolphin missed: they land on the choice from
            // anywhere, so they are made again.
            steps @ [Step::Press { .. }, ..] => {
                for step in steps {
                    if let Err(why) = backend.apply(step, deadline) {
                        return Outcome::Failed { id: job.id, why };
                    }
                }
                now = settle(settled);
            }
            _ => {}
        }
    }
    Outcome::Applied {
        now,
        id: job.id,
        value: job.value,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{Arc, Mutex};

    #[derive(Debug, Default, Clone)]
    struct Fake {
        set: Arc<Mutex<Vec<Step>>>,
        stall: Option<Duration>,
    }

    impl Backend for Fake {
        fn apply(&self, step: &Step, _: Instant) -> Result<(), String> {
            if let Some(stall) = self.stall {
                std::thread::sleep(stall);
            }
            let Step::Atom { values, .. } = step else {
                return Err("not an atom".into());
            };
            if values.is_empty() {
                return Err("nothing to set".into());
            }
            self.set.lock().map_err(|e| e.to_string())?.push(step.clone());
            Ok(())
        }
        fn read(&self, _: &Read, _: Instant) -> Option<Vec<u32>> {
            let set = self.set.lock().ok()?;
            let Step::Atom { values, .. } = set.last()? else {
                return None;
            };
            Some(values.clone())
        }
    }

    #[test]
    fn a_log_read_waits_for_the_line_naming_the_choice() {
        let dir = std::env::temp_dir().join(format!("gotg-log-read-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        let log = dir.join("ra.log");
        std::fs::write(&log, "Applying shader: \"/s/nearest.slangp\"\n").expect("log");
        let listener = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let port = listener.local_addr().expect("addr").port();
        let backends = Backends {
            gamescope: Err("X: no display".into()),
            retroarch: Retroarch::open(port),
            state: Some(dir.display().to_string()),
            stream: None,
            keys: Err("none".into()),
        };
        let writer = {
            let log = log.clone();
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(300));
                let mut text = std::fs::read_to_string(&log).expect("read");
                text.push_str("Applying shader: \"/s/bilinear.slangp\"\n");
                std::fs::write(&log, text).expect("append");
            })
        };
        let names = vec![
            ("nearest".to_owned(), "/nearest.slangp".to_owned()),
            ("bilinear".to_owned(), "/bilinear.slangp".to_owned()),
        ];
        let read = Read::Log {
            file: "{state}/ra.log".into(),
            after: "Applying shader:".into(),
            names,
        };
        let job = Job {
            id: "video.shader".into(),
            value: "bilinear".into(),
            steps: vec![Step::Command("SET_SHADER /s/bilinear.slangp".into())],
            read,
        };
        let out = run(&backends, job);
        writer.join().expect("writer");
        let _ = std::fs::remove_dir_all(&dir);
        assert_eq!(
            out,
            Outcome::Applied {
                id: "video.shader".into(),
                value: "bilinear".into(),
                now: Some(vec![1]),
            }
        );
    }

    #[test]
    fn retroarch_gets_one_datagram_and_gamescope_steps_fail_without_a_display() {
        let listener = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let port = listener.local_addr().expect("addr").port();
        let backends = Backends {
            gamescope: Err("X: no display".into()),
            retroarch: Retroarch::open(port),
            state: None,
            stream: None,
            keys: Err("none".into()),
        };
        let soon = Instant::now() + STEP_DEADLINE;
        backends
            .apply(&Step::Command("SET_SHADER /s/smooth.slangp".into()), soon)
            .expect("sent");
        let mut buf = [0; 64];
        listener.set_read_timeout(Some(STEP_DEADLINE)).expect("timeout");
        let n = listener.recv(&mut buf).expect("datagram");
        assert_eq!(&buf[..n], b"SET_SHADER /s/smooth.slangp");
        let atom = Step::Atom {
            atom: "GAMESCOPE_FPS_LIMIT".into(),
            values: vec![30],
        };
        assert_eq!(backends.apply(&atom, soon), Err("X: no display".into()));
    }

    fn job(values: Vec<u32>) -> Job {
        Job {
            id: "video.scaler".into(),
            value: "stretch".into(),
            steps: vec![Step::Atom {
                atom: "GAMESCOPE_NEW_SCALING_SCALER".into(),
                values,
            }],
            read: Read::Gamescope {
                atom: "GAMESCOPE_NEW_SCALING_SCALER".into(),
            },
        }
    }

    fn settle(worker: &mut Worker) -> Vec<Outcome> {
        let start = Instant::now();
        loop {
            let out = worker.poll(Instant::now());
            if !out.is_empty() || start.elapsed() > Duration::from_secs(5) {
                return out;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    #[test]
    fn an_apply_comes_back_with_its_read_back() {
        let fake = Fake::default();
        let shared = fake.clone();
        let mut worker = Worker::spawn(move || Ok(fake));
        worker.send(job(vec![4]), Instant::now());
        assert!(worker.busy());
        assert_eq!(
            settle(&mut worker),
            vec![Outcome::Applied {
                id: "video.scaler".into(),
                value: "stretch".into(),
                now: Some(vec![4])
            }]
        );
        assert!(!worker.busy());
        assert_eq!(shared.set.lock().map(|s| s.len()).ok(), Some(1));
    }

    #[test]
    fn a_backend_error_and_a_missing_backend_both_fail_the_row() {
        let mut worker = Worker::spawn(|| Ok(Fake::default()));
        worker.send(job(vec![]), Instant::now());
        assert!(matches!(&settle(&mut worker)[..], [Outcome::Failed { why, .. }] if why == "nothing to set"));
        let mut gone = Worker::spawn(|| Err::<Fake, _>("X: no display".to_owned()));
        gone.send(job(vec![4]), Instant::now());
        assert!(matches!(&settle(&mut gone)[..], [Outcome::Failed { why, .. }] if why == "X: no display"));
    }

    #[test]
    fn a_stalled_backend_fails_at_the_deadline_and_its_late_answer_is_dropped() {
        let fake = Fake {
            stall: Some(Duration::from_millis(300)),
            ..Fake::default()
        };
        let mut worker = Worker::spawn(move || Ok(fake));
        let sent = Instant::now();
        worker.send(job(vec![4]), sent);
        assert!(worker.poll(sent).is_empty());
        let out = worker.poll(sent + STEP_DEADLINE);
        assert!(matches!(&out[..], [Outcome::Failed { why, .. }] if why == "no answer"));
        std::thread::sleep(Duration::from_millis(400));
        assert!(worker.poll(Instant::now()).is_empty(), "the late answer");
    }

    /// A stream directory as `gotg stream play` keeps it, with this process
    /// as the client: Moonlight at `said`, the client at `asked`.
    fn stream_dir(name: &str, asked: &str, said: &str) -> (std::path::PathBuf, Backends) {
        let dir = std::env::temp_dir().join(format!("gotg-stream-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("dir");
        std::fs::write(
            dir.join("stream.json"),
            format!(
                r#"{{"pid": {}, "preset": "balanced", {asked}, "reconnecting": false,
                    "presets": {{"low": {{"resolution": "1280x720"}}, "balanced": {{"resolution": "1920x1080"}},
                                 "sharp": {{"resolution": "2560x1440"}}, "auto": {{"resolution": "1920x1080"}}}}}}"#,
                std::process::id()
            ),
        )
        .expect("stream.json");
        std::fs::write(dir.join("stats.json"), said).expect("stats.json");
        let backends = Backends {
            gamescope: Err("X: no display".into()),
            retroarch: Err("no port".into()),
            state: None,
            stream: Some(crate::stream::Dir::at(&dir)),
            keys: Err("none".into()),
        };
        (dir, backends)
    }

    #[test]
    fn a_stream_pick_keeps_the_others_and_a_second_builds_on_the_first() {
        use crate::settings::StreamField;
        let (dir, backends) = stream_dir(
            "apply",
            r#""resolution": "1920x1080", "fps": 60, "bitrate": 20000, "pick_fps": 30, "pick_bitrate": 0"#,
            "{}",
        );
        let soon = Instant::now() + STEP_DEADLINE;
        let pick = |field, value: &str| Step::Stream {
            field,
            value: value.into(),
        };
        backends
            .apply(&pick(StreamField::Preset, "low"), soon)
            .expect("handed over");
        let handed = || -> serde_json::Value {
            serde_json::from_str(&std::fs::read_to_string(dir.join("apply.json")).expect("apply.json"))
                .expect("json")
        };
        assert_eq!(
            handed(),
            serde_json::json!({"preset": "low", "fps": 30, "bitrate": 0, "save": true})
        );
        backends
            .apply(&pick(StreamField::Bitrate, "5000"), soon)
            .expect("handed over");
        assert_eq!(
            handed(),
            serde_json::json!({"preset": "low", "fps": 30, "bitrate": 5000, "save": true}),
            "the first pick, not yet taken, kept"
        );
        assert!(backends.apply(&pick(StreamField::Fps, "fast"), soon).is_err());
        std::fs::remove_dir_all(dir).ok();
    }

    #[test]
    fn a_stream_read_is_what_moonlight_says_against_what_was_asked() {
        use crate::settings::{Read, StreamField};
        let read = |field, values: &[&str]| Read::Stream {
            field,
            values: values.iter().map(|v| (*v).to_owned()).collect(),
        };
        let asked =
            r#""resolution": "1920x1080", "fps": 30, "bitrate": 5000, "pick_fps": 30, "pick_bitrate": 5000"#;
        let soon = Instant::now() + STEP_DEADLINE;
        let (dir, backends) = stream_dir(
            "read",
            asked,
            r#"{"resolution": "1920x1080", "fps": 30, "bitrate": 5000}"#,
        );
        let presets = read(StreamField::Preset, &["low", "balanced", "sharp", "auto"]);
        assert_eq!(backends.read(&presets, soon), Some(vec![1]));
        assert_eq!(
            backends.read(&read(StreamField::Fps, &["0", "30", "60"]), soon),
            Some(vec![1])
        );
        assert_eq!(
            backends.read(&read(StreamField::Bitrate, &["0", "5000"]), soon),
            Some(vec![1])
        );
        let started = Instant::now();
        let menu_opened = Job {
            id: "stream.fps".into(),
            value: String::new(),
            steps: Vec::new(),
            read: read(StreamField::Fps, &["0", "30", "60"]),
        };
        assert!(matches!(
            run(&backends, menu_opened),
            Outcome::Applied { now: Some(_), .. }
        ));
        assert!(
            started.elapsed() < Duration::from_secs(1),
            "a read alone is not waited on"
        );
        std::fs::remove_dir_all(dir).ok();
        let (dir, backends) = stream_dir(
            "other",
            asked,
            r#"{"resolution": "1280x720", "fps": 60, "bitrate": 20000}"#,
        );
        assert_eq!(
            backends.read(&presets, soon),
            None,
            "Moonlight streams another size"
        );
        assert_eq!(backends.read(&read(StreamField::Fps, &["0", "30"]), soon), None);
        assert_eq!(
            backends.read(&read(StreamField::Bitrate, &["0", "5000"]), soon),
            None
        );
        std::fs::remove_dir_all(dir).ok();
    }

    /// A FIFO under a fresh state directory, and a thread standing in for
    /// Dolphin: it reads `lines` presses and releases and, on `Y`, saves a
    /// picture of `size`. Like Dolphin it keeps the FIFO open between writers.
    fn dolphin(name: &str, size: (u32, u32), lines: usize) -> (String, std::thread::JoinHandle<Vec<String>>) {
        use std::io::BufRead as _;
        let state = std::env::temp_dir().join(format!("gotg-pipe-{name}-{}", std::process::id()));
        std::fs::remove_dir_all(&state).ok();
        std::fs::create_dir_all(state.join("shots/GAME01")).expect("dirs");
        let fifo = state.join("gotg");
        let c = std::ffi::CString::new(fifo.to_string_lossy().as_bytes()).expect("path");
        assert_eq!(unsafe { libc::mkfifo(c.as_ptr(), 0o600) }, 0);
        let shots = state.join("shots/GAME01");
        let reader = std::thread::spawn(move || {
            let mut said = Vec::new();
            let pipe = std::fs::OpenOptions::new()
                .read(true)
                .write(true)
                .open(&fifo)
                .expect("open");
            let lines = std::io::BufReader::new(pipe)
                .lines()
                .map_while(Result::ok)
                .take(lines);
            for (n, line) in lines.enumerate() {
                if line == "PRESS Y" {
                    let mut png = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR".to_vec();
                    png.extend(size.0.to_be_bytes());
                    png.extend(size.1.to_be_bytes());
                    std::fs::write(shots.join(format!("GAME01-{n}.png")), png).expect("png");
                }
                said.push(line);
            }
            said
        });
        (state.to_string_lossy().into_owned(), reader)
    }

    #[test]
    fn a_launch_choice_is_kept_for_the_launch() {
        let state = std::env::temp_dir().join(format!("gotg-keep-{}", std::process::id()));
        let backends = Backends::bare(&state.to_string_lossy());
        let soon = Instant::now() + Duration::from_secs(5);
        for value in ["off", "on"] {
            let keep = Step::Keep {
                value: value.into(),
                at: "{state}/settings/video.docked".into(),
            };
            backends.apply(&keep, soon).expect("kept");
            let file = state.join("settings/video.docked");
            assert_eq!(std::fs::read_to_string(file).expect("read"), value);
        }
        std::fs::remove_dir_all(state).ok();
    }

    #[test]
    fn presses_reach_the_fifo_in_order() {
        let (state, reader) = dolphin("press", (640, 480), 4);
        let backends = Backends::bare(&state);
        let soon = Instant::now() + Duration::from_secs(5);
        let press = Step::Press {
            fifo: "{state}/gotg".into(),
            buttons: vec!["X".into(), "B".into()],
        };
        backends.apply(&press, soon).expect("press");
        drop(backends);
        let pressed: Vec<String> = reader
            .join()
            .expect("reader")
            .into_iter()
            .filter_map(|l| l.strip_prefix("PRESS ").map(str::to_owned))
            .collect();
        assert_eq!(pressed, ["X", "B"]);
        std::fs::remove_dir_all(state).ok();
    }

    #[test]
    fn a_screenshot_is_taken_measured_and_cleared_away() {
        let (state, reader) = dolphin("shot", (1280, 1054), 2);
        let backends = Backends::bare(&state);
        let read = Read::Screenshot {
            fifo: "{state}/gotg".into(),
            button: "Y".into(),
            dir: "{state}/shots".into(),
            measure: crate::settings::Measure::Scale,
            values: vec![("1".into(), 1), ("2".into(), 2)],
        };
        let soon = Instant::now() + Duration::from_secs(5);
        assert_eq!(backends.read(&read, soon), Some(vec![2]));
        assert!(
            pictures(&format!("{state}/shots")).is_empty(),
            "removed once read"
        );
        drop(backends);
        reader.join().expect("reader");
        std::fs::remove_dir_all(state).ok();
    }

    #[test]
    fn no_dolphin_reading_fails_the_press_at_its_deadline() {
        let state = std::env::temp_dir().join(format!("gotg-pipe-none-{}", std::process::id()));
        std::fs::create_dir_all(&state).expect("dir");
        let fifo = state.join("gotg");
        let c = std::ffi::CString::new(fifo.to_string_lossy().as_bytes()).expect("path");
        assert_eq!(unsafe { libc::mkfifo(c.as_ptr(), 0o600) }, 0);
        let backends = Backends::bare(&state.to_string_lossy());
        let press = Step::Press {
            fifo: "{state}/gotg".into(),
            buttons: vec!["A".into()],
        };
        let started = Instant::now();
        assert!(
            backends
                .apply(&press, started + Duration::from_millis(500))
                .is_err()
        );
        assert!(started.elapsed() < Duration::from_secs(2));
        std::fs::remove_dir_all(state).ok();
    }

    /// Dolphin's aspect ring as the worker sees it: a press steps it, and a
    /// screenshot says only wide (16:9, place 1) or not. `miss` presses are
    /// lost first, as a busy Dolphin loses them.
    #[derive(Debug, Default)]
    struct Ring {
        at: Mutex<u32>,
        miss: Mutex<u32>,
        presses: Mutex<u32>,
    }

    impl Backend for Ring {
        fn apply(&self, step: &Step, _: Instant) -> Result<(), String> {
            let Step::Press { buttons, .. } = step else {
                return Ok(());
            };
            for _ in buttons {
                *self.presses.lock().map_err(|e| e.to_string())? += 1;
                let mut miss = self.miss.lock().map_err(|e| e.to_string())?;
                if *miss > 0 {
                    *miss -= 1;
                    continue;
                }
                let mut at = self.at.lock().map_err(|e| e.to_string())?;
                *at = (*at + 1) % 4;
            }
            Ok(())
        }
        fn read(&self, _: &Read, _: Instant) -> Option<Vec<u32>> {
            Some(vec![u32::from(*self.at.lock().ok()? == 1)])
        }
    }

    fn shape_job(value: &str, steps: Vec<Step>) -> Job {
        Job {
            id: "video.aspect".into(),
            value: value.into(),
            steps,
            read: Read::Screenshot {
                fifo: "f".into(),
                button: "Y".into(),
                dir: "d".into(),
                measure: crate::settings::Measure::Shape,
                values: vec![("4:3".into(), 0), ("16:9".into(), 1)],
            },
        }
    }

    #[test]
    fn a_ring_is_pressed_until_it_reads_as_the_choice() {
        let ring = || {
            vec![Step::Ring {
                fifo: "f".into(),
                button: "A".into(),
                length: 4,
            }]
        };
        let fake = Ring {
            at: Mutex::new(2),
            ..Default::default()
        };
        let done = run(&fake, shape_job("16:9", ring()));
        assert!(
            matches!(done, Outcome::Applied { now: Some(ref n), .. } if *n == [1]),
            "{done:?}"
        );
        assert_eq!(*fake.presses.lock().expect("lock"), 3, "4:3, Stretch, Auto, 16:9");
        let done = run(&fake, shape_job("16:9", ring()));
        assert!(matches!(done, Outcome::Applied { now: Some(ref n), .. } if *n == [1]));
        assert_eq!(*fake.presses.lock().expect("lock"), 3, "already there");
        *fake.miss.lock().expect("lock") = 1;
        let done = run(&fake, shape_job("4:3", ring()));
        assert!(matches!(done, Outcome::Applied { now: Some(ref n), .. } if *n == [0]));
        assert_eq!(*fake.presses.lock().expect("lock"), 5, "one lost, one taken");
    }

    #[test]
    fn presses_a_busy_dolphin_missed_are_made_again() {
        let fake = Ring {
            at: Mutex::new(0),
            miss: Mutex::new(1),
            ..Default::default()
        };
        let press = vec![Step::Press {
            fifo: "f".into(),
            buttons: vec!["A".into()],
        }];
        let done = run(&fake, shape_job("16:9", press));
        assert!(
            matches!(done, Outcome::Applied { now: Some(ref n), .. } if *n == [1]),
            "{done:?}"
        );
        assert_eq!(*fake.presses.lock().expect("lock"), 2);
    }
}
