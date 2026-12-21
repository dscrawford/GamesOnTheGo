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
}

impl Backends {
    /// gamescope on `display`; RetroArch on `port` when it listens.
    pub fn open(display: Option<&str>, port: Option<u16>) -> Self {
        Self {
            gamescope: Gamescope::open(display),
            retroarch: port.map_or_else(|| Err("RetroArch: no command port".into()), Retroarch::open),
            state: std::env::var("GOTG_ENV_STATE").ok().filter(|s| !s.is_empty()),
            stream: crate::stream::Dir::from_env(),
        }
    }

    fn log_tail(&self, file: &str) -> Option<String> {
        use std::io::{Read as _, Seek as _, SeekFrom};
        let path = match (file.contains("{state}"), &self.state) {
            (false, _) => file.to_owned(),
            (true, Some(state)) => file.replace("{state}", state),
            (true, None) => return None,
        };
        let mut log = std::fs::File::open(path).ok()?;
        let len = log.metadata().ok()?.len();
        log.seek(SeekFrom::Start(len.saturating_sub(LOG_TAIL))).ok()?;
        let mut tail = Vec::new();
        log.read_to_end(&mut tail).ok()?;
        Some(String::from_utf8_lossy(&tail).into_owned())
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
        let deadline = now + deadline_of(&job.steps);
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
    let deadline = Instant::now() + deadline_of(&job.steps);
    for step in &job.steps {
        if let Err(why) = backend.apply(step, deadline) {
            return Outcome::Failed { id: job.id, why };
        }
    }
    let want = job.read.raw_of(&job.value);
    // Short of the poll's own deadline, so a log that never names the choice
    // still comes back as what it does say.
    let settled = deadline - Duration::from_millis(300);
    let now = loop {
        let now = backend.read(&job.read, deadline);
        // A plain read (no value) takes what is said now: nothing to wait for.
        if !job.read.settles() || job.value.is_empty() || now == want || Instant::now() >= settled {
            break now;
        }
        std::thread::sleep(Duration::from_millis(50));
    };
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
}
