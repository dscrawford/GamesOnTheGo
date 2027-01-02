//! The painter: this same program, run as `gotg-killswitch --paint`, drawing
//! the frames it is sent until its pipe closes. See `frame` for why it is a
//! process of its own.
//!
//! The kill switch's side never waits on it. Frames go down a non-blocking
//! pipe and a full one drops them; a painter that dies is started again after
//! a pause that grows each time; one that is told to go is reaped on later
//! ticks and killed if it has not gone by then.

use crate::say;
use std::io::{ErrorKind, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::process::ExitStatusExt;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::time::Duration;

use crate::contain;
use crate::frame::{self, Frame};
use crate::loading;
use crate::loading::{SaveLine, Session};
use crate::menu::Listed;
use crate::overlay::{self, Kind, NoOverlay, Overlay};
use crate::placement::{self, Place};
use crate::scene::{self, Drawing, Scene};
use crate::states::StateLine;
use crate::sway::{self, Sway};
use std::collections::BTreeSet;
use std::time::Instant;

/// Whether to say a painter's comings and goings even when quiet: a streamed
/// session has no screen to look at from where its log is read.
pub fn streamed() -> bool {
    std::env::var_os("GOTG_STREAM_SESSION").is_some_and(|id| !id.is_empty())
}

/// After a painter that would not start or went by itself: two seconds, then
/// four, up to half a minute. A machine with no display would otherwise start
/// one every couple of seconds for as long as somebody was joining.
const RETRY_FIRST: f64 = 2.0;
const RETRY_MOST: f64 = 30.0;

/// How long a painter gets to go after its pipe closes, before it is killed.
const GRACE_SECONDS: f64 = 0.5;

fn nonblocking(fd: &impl AsRawFd) {
    let fd = fd.as_raw_fd();
    // SAFETY: fcntl on a descriptor we own, with flags it reported.
    unsafe {
        let flags = libc::fcntl(fd, libc::F_GETFL);
        if flags >= 0 {
            libc::fcntl(fd, libc::F_SETFL, flags | libc::O_NONBLOCK);
        }
    }
}

/// What the painter writes on its stdout once its surface is up, so the
/// watcher knows a bar is being seen and not merely asked for.
pub const UP: &[u8] = b"up\n";

/// Whether anything the watcher sends is on screen.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Surface {
    /// Nothing asked for yet, or a painter still opening its window.
    Starting,
    /// The painter said its surface is up.
    Up,
    /// The last painter went without ever drawing (no GL and no software, a
    /// compositor that refused it) or died: nobody can see the bar.
    Lost,
}

/// The kill switch's handle on its painter.
#[derive(Debug, Default)]
pub struct Painter {
    child: Option<Child>,
    /// The write end of its pipe; None when told to go, or when there is none.
    pipe: Option<ChildStdin>,
    /// Its stdout, where it says `UP`; None once it has closed.
    report: Option<ChildStdout>,
    heard: Vec<u8>,
    up: bool,
    /// The last painter went before it was told to, or never started.
    lost: bool,
    /// After a failed start, not before this.
    retry_at: f64,
    /// Told to go: killed if still here at this time.
    reap_by: Option<f64>,
    /// Painters in a row that went by themselves.
    failures: u32,
    /// One died of a signal: those after it draw with SDL's software renderer.
    /// On node3 the GL renderer segfaulted on an Xwayland offering no GLX fbconfigs.
    software: bool,
    /// So an unchanged picture is not sent again: a joined seat's badge sits
    /// still for a second and a half, and the painter draws only what is new.
    last_sent: Option<[u8; frame::SIZE]>,
    /// The game whose window the bar goes over, where the compositor says where that is.
    game: Option<i32>,
}

impl Painter {
    /// Over this game's window rather than across the top (`placement`).
    pub fn over_game(&mut self, pid: i32) {
        self.game = Some(pid);
    }

    /// Whether a painter has its pipe open.
    pub fn open(&self) -> bool {
        self.pipe.is_some()
    }

    /// Whether what is sent is being seen.
    pub fn surface(&self) -> Surface {
        if self.up && self.pipe.is_some() {
            Surface::Up
        } else if self.lost {
            Surface::Lost
        } else {
            Surface::Starting
        }
    }

    /// Gone without being asked: wait before trying again, longer each time.
    fn lost(&mut self, now: f64) {
        self.pipe = None;
        self.report = None;
        self.up = false;
        self.lost = true;
        if self.child.is_some() {
            self.reap_by = Some(now);
        }
        let wait = (RETRY_FIRST * 2f64.powi(self.failures.min(16) as i32)).min(RETRY_MOST);
        self.retry_at = now + wait;
        self.failures += 1;
    }

    /// Start one if there is none and one is due: this binary, again.
    pub fn ensure(&mut self, now: f64) {
        let mut command = self.command();
        self.ensure_with(now, move || {
            command.stdin(Stdio::piped()).stdout(Stdio::piped()).spawn()
        });
    }

    fn command(&self) -> Command {
        let mut command = Command::new("/proc/self/exe");
        command.arg("--paint");
        match self.game {
            Some(pid) => command.env(GAME_ENV, pid.to_string()),
            None => command.env_remove(GAME_ENV),
        };
        if self.software {
            command.env("SDL_RENDER_DRIVER", "software");
        }
        command
    }

    /// `ensure`, told how to spawn: where a test stands a cheap process in
    /// for the painter, with no display involved.
    fn ensure_with(&mut self, now: f64, spawn: impl FnOnce() -> std::io::Result<Child>) {
        // One painter at a time: a new one waits until the last is reaped.
        if self.child.is_some() || now < self.retry_at {
            return;
        }
        match spawn() {
            Ok(mut child) => {
                if streamed() {
                    say!("painter {} started", child.id());
                }
                self.pipe = child.stdin.take();
                if let Some(pipe) = &self.pipe {
                    nonblocking(pipe);
                }
                self.report = child.stdout.take();
                if let Some(report) = &self.report {
                    nonblocking(report);
                }
                self.heard.clear();
                self.up = false;
                self.child = Some(child);
                self.last_sent = None;
            }
            Err(_) => self.lost(now),
        }
    }

    /// Send a frame unless it is the one last sent. Never waits.
    pub fn send(&mut self, frame: &Frame, now: f64) {
        let Some(pipe) = &mut self.pipe else { return };
        let bytes = frame.encode();
        if self.last_sent == Some(bytes) {
            return;
        }
        // Smaller than PIPE_BUF, so it goes whole or not at all. A painter
        // that has exited shows up as EPIPE (Rust ignores SIGPIPE).
        match pipe.write(&bytes) {
            Ok(n) if n == bytes.len() => self.last_sent = Some(bytes),
            Err(error) if error.kind() == ErrorKind::WouldBlock => {} // behind: this one is dropped
            _ => self.lost(now),
        }
    }

    /// Tell it to go -- close its pipe -- without waiting. `tick` reaps it.
    pub fn release(&mut self, now: f64) {
        self.pipe = None;
        self.report = None;
        self.up = false;
        if self.child.is_some() && self.reap_by.is_none() {
            self.reap_by = Some(now + GRACE_SECONDS);
        }
        // It went because it was asked to: whatever failed before is behind us.
        self.failures = 0;
    }

    /// Reap a painter that was told to go, killing it past its time. Cheap.
    pub fn tick(&mut self, now: f64) {
        self.hear(now);
        if self.pipe.is_some() {
            return;
        }
        let Some(child) = &mut self.child else { return };
        if let Ok(Some(status)) = child.try_wait() {
            if streamed() {
                say!("painter {} exited ({status})", child.id());
            }
            if status.signal().is_some() && !self.software {
                say!("painter {} crashed; the next draws in software", child.id());
                self.software = true;
            }
            self.child = None;
            self.reap_by = None;
        } else if self.reap_by.is_some_and(|by| now >= by) {
            // Stuck in a compositor call, most likely. Whatever it was waiting
            // on is not worth keeping a process for.
            let _ = child.kill();
            let _ = child.wait();
            self.child = None;
            self.reap_by = None;
        }
    }

    /// What the painter has said: its surface up, or its stdout closed, which
    /// is it gone before a send would notice.
    fn hear(&mut self, now: f64) {
        let Some(report) = &mut self.report else { return };
        let mut chunk = [0u8; 64];
        loop {
            match report.read(&mut chunk) {
                Ok(0) => {
                    self.report = None;
                    if self.pipe.is_some() {
                        if !self.up {
                            say!(
                                "the painter went without drawing: the menu takes no binding until one does"
                            );
                        }
                        self.lost(now);
                    }
                    return;
                }
                Ok(got) => {
                    self.heard.extend_from_slice(&chunk[..got]);
                    if self.heard.windows(UP.len()).any(|w| w == UP) {
                        self.up = true;
                        self.lost = false;
                        self.heard.clear();
                    }
                }
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                Err(_) => return,
            }
        }
    }

    /// Tell it to go and wait for it: for the way out of the program, where
    /// there is no later pass to reap on.
    pub fn close(&mut self) {
        self.release(0.0);
        let Some(mut child) = self.child.take() else {
            return;
        };
        for _ in 0..50 {
            if matches!(child.try_wait(), Ok(Some(_))) {
                return;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let _ = child.kill();
        let _ = child.wait();
    }
}

/// Read what has arrived and keep the newest whole, valid frame. False when
/// the pipe has closed: the bar is up and the painter's work is done.
fn newest(mut source: impl Read, pending: &mut Vec<u8>, latest: &mut Option<Frame>) -> bool {
    let mut chunk = [0u8; frame::SIZE * 8];
    loop {
        match source.read(&mut chunk) {
            Ok(0) => return false,
            Ok(got) => pending.extend_from_slice(&chunk[..got]),
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            Err(error) => return error.kind() == ErrorKind::WouldBlock,
        }
        // Frames arrive whole, but a read can end mid-frame when several are
        // waiting; the part-frame stays for the next read. Only the newest
        // whole one matters -- an older one is a picture of the past.
        let whole = pending.len() / frame::SIZE;
        if whole == 0 {
            continue;
        }
        let at = (whole - 1) * frame::SIZE;
        if let Ok(bytes) = <[u8; frame::SIZE]>::try_from(&pending[at..at + frame::SIZE])
            && let Some(frame) = Frame::decode(&bytes)
        {
            *latest = Some(frame);
        }
        pending.drain(..whole * frame::SIZE);
    }
}

/// The game's pid, from the kill switch to its painter.
const GAME_ENV: &str = "GOTG_OVERLAY_GAME";

/// How often the painter reads sway's tree again with no event: sway says
/// nothing when a tiled window is resized by its neighbour.
const RESCAN: Duration = Duration::from_millis(500);

/// The game's window, followed over sway's IPC: `placement`'s edge.
struct Following {
    sway: Sway,
    game: i32,
    /// The game's `gotg-game-<pid>.scope`; without one, its process tree.
    scope: Option<String>,
    scanned: Instant,
}

impl Following {
    fn start(kind: Kind) -> Option<Self> {
        let sock = std::env::var("SWAYSOCK").ok();
        let game = std::env::var(GAME_ENV).ok().and_then(|pid| pid.parse().ok());
        if !overlay::follows(kind, sock.as_deref(), game) {
            return None;
        }
        let sway = Sway::connect(sock.as_deref()?)
            .map_err(|why| say!("sway's IPC: {why}; the bar stays across the top"))
            .ok()?;
        let game = game?;
        let scope = std::fs::read_to_string(format!("/proc/{game}/cgroup"))
            .ok()
            .and_then(|file| contain::scope_path(&file).map(str::to_owned));
        Some(Self {
            sway,
            game,
            scope,
            scanned: Instant::now(),
        })
    }

    /// Where the bar goes now; across the top where sway cannot say.
    fn place(&mut self) -> Place {
        self.scanned = Instant::now();
        let tree = match self.sway.tree() {
            Ok(tree) => tree,
            Err(why) => {
                say!("sway's tree: {why}");
                return Place::Anywhere;
            }
        };
        let windows = sway::windows(&tree);
        match &self.scope {
            Some(scope) => placement::choose(&windows, |pid| {
                std::fs::read_to_string(format!("/proc/{pid}/cgroup"))
                    .is_ok_and(|file| placement::in_scope(&file, scope))
            }),
            None => {
                let tree: BTreeSet<i32> = loading::descendants(self.game, &loading::processes())
                    .into_iter()
                    .collect();
                placement::choose(&windows, |pid| tree.contains(&pid))
            }
        }
    }
}

/// The window over `place`, or across the top where that cannot be had.
fn open_over(kind: Kind, place: &Place) -> Result<Overlay, NoOverlay> {
    match Overlay::open_as(kind, place) {
        Err(why) if matches!(place, Place::Over(_)) => {
            say!("{why}; across the top instead");
            Overlay::open_as(kind, &Place::Anywhere)
        }
        opened => opened,
    }
}

fn say_place(place: &Place) {
    match place {
        Place::Over(spot) => say!(
            "over the game's window on {} at {},{} {}x{}",
            spot.output,
            spot.rect.x,
            spot.rect.y,
            spot.rect.w,
            spot.rect.h
        ),
        Place::Hidden => say!("the game's window is out of sight; so is the bar"),
        Place::Anywhere => say!("no window of the game's; the bar is across the top"),
    }
}

/// The painter's own side: open a window, draw every new frame that arrives
/// on stdin, exit when stdin closes. The process's exit status.
pub fn paint() -> i32 {
    let mut stdin = std::io::stdin();
    nonblocking(&stdin);
    let kind = overlay::choose();
    let mut following = Following::start(kind);
    let mut place = following.as_mut().map_or(Place::Anywhere, Following::place);
    let mut overlay = match open_over(kind, &place) {
        Ok(overlay) => overlay,
        Err(why) => {
            say!("{why}");
            return 1;
        }
    };
    let (width, bar, _) = overlay.size();
    // What QA reads to find the bar in a recording: the size it actually drew.
    say!(
        "overlay up ({}, {}) width={width} bar={bar:.0}{}",
        overlay.kind(),
        overlay.renderer_name(),
        overlay.where_shown()
    );
    let mut report = std::io::stdout();
    let _ = report.write_all(UP).and_then(|()| report.flush());
    if following.is_some() {
        say_place(&place);
    }

    let mut drawing = Drawing::default();
    let mut pending = Vec::with_capacity(frame::SIZE * 8);
    let session = Session::from_env();
    let mut saves: Vec<SaveLine> = Vec::new();
    let mut saves_for: Option<usize> = None;
    let mut states: Vec<StateLine> = Vec::new();
    let mut states_for: Option<usize> = None;
    let stream_dir = crate::stream::Dir::from_env();
    let (mut stream_live, mut stream_stats, mut stream_for) = (None, None, None);
    let table = crate::settings::Table::from_env();
    let mut settings = table.clone();
    let fps = crate::stream::fps_choices(crate::stream::display_refresh(std::path::Path::new(
        &std::env::var_os("GOTG_SYS").unwrap_or_else(|| "/sys".into()),
    )));
    let mut last: Option<Frame> = None;
    loop {
        // Asleep until the kill switch sends something new: it sends only
        // when the picture changed, so an unchanged bar costs no redraws.
        // Following a window, sway's events wake it too, and a rescan is due
        // every RESCAN.
        let mut waits = [
            libc::pollfd {
                fd: stdin.as_raw_fd(),
                events: libc::POLLIN,
                revents: 0,
            },
            libc::pollfd {
                fd: following.as_ref().map_or(-1, |f| f.sway.events_fd()),
                events: libc::POLLIN,
                revents: 0,
            },
        ];
        let timeout = following.as_ref().map_or(-1, |f| {
            RESCAN.saturating_sub(f.scanned.elapsed()).as_millis() as libc::c_int
        });
        // SAFETY: two pollfds, owned here, for the length of the call; a
        // negative fd is skipped.
        unsafe { libc::poll(waits.as_mut_ptr(), 2, timeout) };
        let mut moved = false;
        if let Some(f) = following.as_mut() {
            let evented = waits[1].revents != 0;
            let alive = !evented || f.sway.drain();
            let wanted = if !alive {
                say!("sway's IPC closed");
                following = None;
                Place::Anywhere
            } else if evented || f.scanned.elapsed() >= RESCAN {
                f.place()
            } else {
                place.clone()
            };
            if wanted != place {
                say_place(&wanted);
                let in_place =
                    matches!(&wanted, Place::Over(spot) if overlay.follow(spot)) || wanted == Place::Hidden;
                if !in_place {
                    // A layer surface's output is fixed when it is made.
                    drop(overlay);
                    overlay = match open_over(kind, &wanted) {
                        Ok(overlay) => overlay,
                        Err(why) => {
                            say!("{why}");
                            return 1;
                        }
                    };
                }
                place = wanted;
                moved = true;
            }
        }
        let mut latest = None;
        if waits[0].revents != 0 && !newest(&mut stdin, &mut pending, &mut latest) {
            break;
        }
        let frame = match (latest, last) {
            (Some(frame), _) => frame,
            (None, Some(frame)) if moved => frame,
            _ => continue,
        };
        last = Some(frame);
        // The saves' words, from the session the client listed them into:
        // read once a list is ready, again only when another one is.
        let browse = frame.menu.and_then(|menu| menu.saves.browse);
        refresh(
            browse.filter(|b| !b.states).map(|b| b.listed),
            &mut saves_for,
            &mut saves,
            || session.as_ref().map(Session::lines).unwrap_or_default(),
        );
        refresh(
            browse.filter(|b| b.states).map(|b| b.listed),
            &mut states_for,
            &mut states,
            || session.as_ref().map(Session::state_lines).unwrap_or_default(),
        );
        // The stream's words, read again whenever the client's files changed.
        // The Stream section's rows are built from them as the killswitch's are.
        if let Some(words) = frame.menu.map(|menu| menu.stream)
            && stream_for != Some(words.stamp)
        {
            stream_for = Some(words.stamp);
            stream_live = stream_dir.as_ref().and_then(crate::stream::Dir::live);
            stream_stats = stream_dir.as_ref().and_then(crate::stream::Dir::stats);
            settings = match &stream_live {
                Some(live) => Some(
                    table
                        .clone()
                        .unwrap_or_default()
                        .with_rows(crate::stream::rows(live, &fps)),
                ),
                None => table.clone(),
            };
        }
        let (width, bar_height, panel_height) = overlay.size();
        let scene = Scene {
            saves: &saves,
            states: &states,
            stream_live: stream_live.as_ref(),
            stream_stats: stream_stats.as_ref(),
            settings: settings.as_ref(),
            panel_height,
            rebind: frame.rebind,
            menu: frame.menu,
            saying: frame.saying,
            nobody: frame.nobody,
            width,
            bar_height,
            position: f64::from(frame.position),
            fractions: frame.hold_fraction(),
            players: frame.hold_player(),
            hold_icons: frame.hold_icon(),
            joined: frame.joined(),
            joined_icons: frame.joined_icon(),
            joined_fresh: frame.joined_fresh(),
        };
        scene::build(&scene, &mut drawing);
        if place == Place::Hidden {
            overlay.draw(&Drawing::default());
        } else {
            overlay.draw(&drawing);
        }
        if overlay.closed() {
            say!("no overlay ({}): the compositor closed it", overlay.kind());
            return 1;
        }
        // Where presenting does not wait for the panel, a frame's worth, so a
        // flood of frames cannot turn into a spin.
        if !overlay.vsync() {
            std::thread::sleep(Duration::from_millis(16));
        }
    }
    if streamed() {
        say!("overlay down");
    }
    0
}

/// A list's words, read once it is ready and again only when another one is.
fn refresh<T>(
    listed: Option<Listed>,
    read_for: &mut Option<usize>,
    lines: &mut Vec<T>,
    read: impl FnOnce() -> Vec<T>,
) {
    match listed {
        Some(Listed::Ready(count)) if *read_for != Some(count) => {
            *lines = read();
            *read_for = Some(count);
        }
        Some(Listed::Ready(_)) => {}
        _ => *read_for = None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pairing::Hold;
    use std::cell::Cell;

    fn frame(position: f64) -> Frame {
        Frame::pack(position, &[], &[])
    }

    /// A pipe with these bytes waiting and nothing more yet: it would block
    /// after them, where a slice would read as closed.
    struct Waiting(std::io::Cursor<Vec<u8>>);

    impl Read for Waiting {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            match self.0.read(buf)? {
                0 => Err(ErrorKind::WouldBlock.into()),
                got => Ok(got),
            }
        }
    }

    fn waiting(bytes: &[u8]) -> Waiting {
        Waiting(std::io::Cursor::new(bytes.to_vec()))
    }

    fn cat() -> std::io::Result<Child> {
        Command::new("cat")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
    }

    #[test]
    fn a_painter_never_started_is_harmless() {
        let mut p = Painter::default();
        p.send(&frame(0.5), 0.0);
        p.tick(0.0);
        p.release(0.0);
        p.close();
        assert!(!p.open());
    }

    #[test]
    fn one_painter_at_a_time() {
        let mut p = Painter::default();
        let spawns = Cell::new(0);
        let spawn = || {
            spawns.set(spawns.get() + 1);
            cat()
        };
        p.ensure_with(0.0, spawn);
        p.ensure_with(0.1, spawn);
        assert!(p.open());
        assert_eq!(spawns.get(), 1, "one already running is not started again");
        p.close();
    }

    #[test]
    fn a_painter_that_keeps_failing_is_asked_less_and_less_often() {
        let mut p = Painter::default();
        let waits: Vec<f64> = (0..6)
            .map(|_| {
                let before = p.retry_at;
                p.lost(before);
                p.retry_at - before
            })
            .collect();
        assert_eq!(waits, [2.0, 4.0, 8.0, 16.0, 30.0, 30.0]);
    }

    #[test]
    fn a_spawn_that_fails_waits_before_trying_again() {
        let mut p = Painter::default();
        p.ensure_with(0.0, || Err(std::io::Error::other("no display here")));
        assert!(!p.open());
        let tried = Cell::new(false);
        p.ensure_with(1.0, || {
            tried.set(true);
            cat()
        });
        assert!(!tried.get(), "not again inside the back-off");
    }

    #[test]
    fn an_unchanged_frame_is_sent_once_and_a_change_goes_through() {
        let mut p = Painter::default();
        p.ensure_with(0.0, cat);
        let mut out = p.report.take().expect("cat's stdout");
        p.send(&frame(0.5), 0.0);
        p.send(&frame(0.5), 0.1);
        p.send(&frame(0.6), 0.2);
        p.close();
        let mut bytes = Vec::new();
        out.read_to_end(&mut bytes).expect("cat's output");
        assert_eq!(
            bytes.len(),
            frame::SIZE * 2,
            "the repeat cost nothing on the wire"
        );
    }

    #[test]
    fn a_painter_that_went_by_itself_is_noticed_on_the_next_send() {
        let mut p = Painter::default();
        p.ensure_with(0.0, || Command::new("true").stdin(Stdio::piped()).spawn());
        std::thread::sleep(Duration::from_millis(100));
        for i in 0..20 {
            p.send(&frame(f64::from(i) / 20.0), 1.0);
            if !p.open() {
                break;
            }
        }
        assert!(!p.open(), "EPIPE is a painter lost, not a frame dropped");
        p.tick(1.0);
        assert!(p.child.is_none(), "and it is reaped");
    }

    fn renders_in_software(p: &Painter) -> bool {
        p.command()
            .get_envs()
            .any(|(key, value)| key == "SDL_RENDER_DRIVER" && value == Some("software".as_ref()))
    }

    /// Reap a painter that `spawn` stood in for, once it has gone by itself.
    fn lose(p: &mut Painter, spawn: impl FnOnce() -> std::io::Result<Child>) {
        p.ensure_with(0.0, spawn);
        // Noticed on a send once it has gone; a core takes its time to be written.
        for i in 0..200 {
            p.send(&frame(f64::from(i % 20) / 20.0), 1.0);
            p.tick(1.0);
            if p.child.is_none() {
                break;
            }
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(p.child.is_none(), "it is reaped");
    }

    #[test]
    fn a_painter_that_crashed_is_followed_by_one_that_draws_in_software() {
        let mut p = Painter::default();
        assert!(!renders_in_software(&p), "the GPU first");
        lose(&mut p, || {
            Command::new("sh")
                .args(["-c", "kill -SEGV $$"])
                .stdin(Stdio::piped())
                .spawn()
        });
        assert!(renders_in_software(&p));
        p.ensure_with(p.retry_at, cat);
        assert!(p.open(), "and one is started again");
    }

    #[test]
    fn a_painter_that_exited_keeps_the_gpu() {
        let mut p = Painter::default();
        lose(&mut p, || Command::new("true").stdin(Stdio::piped()).spawn());
        assert!(!renders_in_software(&p));
    }

    #[test]
    fn a_painter_that_will_not_go_is_killed_after_its_grace() {
        let mut p = Painter::default();
        p.ensure_with(0.0, || {
            Command::new("sleep").arg("30").stdin(Stdio::piped()).spawn()
        });
        p.release(0.0);
        p.tick(GRACE_SECONDS - 0.05);
        assert!(p.child.is_some(), "still inside its grace");
        p.tick(GRACE_SECONDS + 0.01);
        assert!(p.child.is_none(), "killed once it has passed");
    }

    #[test]
    fn close_does_not_hang_on_a_painter_that_will_not_go() {
        let mut p = Painter::default();
        p.ensure_with(0.0, || {
            Command::new("sleep").arg("30").stdin(Stdio::piped()).spawn()
        });
        let started = std::time::Instant::now();
        p.close();
        assert!(started.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn only_the_newest_whole_frame_is_drawn() {
        let hold = Hold {
            fraction: 0.5,
            player: 2,
            ..Hold::default()
        };
        let (old, new) = (
            Frame::pack(0.2, &[], &[]),
            Frame::pack(
                0.9,
                &[hold],
                &[crate::pairing::Shown {
                    player: 1,
                    icon: 0,
                    fresh: true,
                }],
            ),
        );
        let mut bytes = old.encode().to_vec();
        bytes.extend_from_slice(&new.encode());
        bytes.extend_from_slice(&old.encode()[..10]); // the start of one still arriving
        let (mut pending, mut latest) = (Vec::new(), None);
        assert!(newest(waiting(&bytes), &mut pending, &mut latest), "an open pipe");
        assert_eq!(
            latest,
            Some(new),
            "the older whole frame is a picture of the past"
        );
        assert_eq!(pending.len(), 10, "the part-frame waits for the rest");
    }

    #[test]
    fn a_torn_or_foreign_frame_is_not_drawn() {
        let mut bytes = frame(0.5).encode();
        bytes[0] ^= 0xff;
        let (mut pending, mut latest) = (Vec::new(), None);
        assert!(newest(waiting(&bytes), &mut pending, &mut latest));
        assert_eq!(latest, None);
    }

    fn painter(script: &str) -> impl FnOnce() -> std::io::Result<Child> + '_ {
        move || {
            Command::new("sh")
                .args(["-c", script])
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .spawn()
        }
    }

    /// Ticks until the surface is `want`, or two seconds have gone.
    fn until(p: &mut Painter, want: Surface) -> Surface {
        for _ in 0..200 {
            p.tick(1.0);
            if p.surface() == want {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        p.surface()
    }

    #[test]
    fn a_painter_is_seen_once_it_says_its_surface_is_up() {
        let mut p = Painter::default();
        assert_eq!(p.surface(), Surface::Starting);
        p.ensure_with(0.0, painter("sleep 0.1; printf 'up\\n'; cat >/dev/null"));
        assert_eq!(p.surface(), Surface::Starting, "running is not drawing");
        assert_eq!(until(&mut p, Surface::Up), Surface::Up);
        p.release(1.0);
        assert_eq!(p.surface(), Surface::Starting, "told to go is not lost");
        p.close();
    }

    #[test]
    fn a_painter_that_could_not_draw_is_lost_and_tried_again_later() {
        let mut p = Painter::default();
        p.ensure_with(0.0, painter("echo 'no overlay (layer-shell): no GL' >&2; exit 1"));
        assert_eq!(
            until(&mut p, Surface::Lost),
            Surface::Lost,
            "its stdout closing says so"
        );
        assert!(!p.open());
        let tried = Cell::new(false);
        p.ensure_with(1.0, || {
            tried.set(true);
            cat()
        });
        assert!(!tried.get(), "not again inside the back-off");
        p.ensure_with(p.retry_at, painter("printf 'up\\n'; cat >/dev/null"));
        assert_eq!(p.surface(), Surface::Lost, "lost until the next one draws");
        assert_eq!(until(&mut p, Surface::Up), Surface::Up);
        p.close();
    }

    #[test]
    fn a_painter_that_dies_after_drawing_is_lost() {
        let mut p = Painter::default();
        p.ensure_with(0.0, painter("printf 'up\\n'; read -r _"));
        assert_eq!(until(&mut p, Surface::Up), Surface::Up);
        if let Some(pipe) = &mut p.pipe {
            let _ = pipe.write_all(b"\n");
        }
        assert_eq!(until(&mut p, Surface::Lost), Surface::Lost);
        assert!(p.child.is_none(), "and it is reaped");
    }

    #[test]
    fn a_closed_pipe_ends_the_painter() {
        let (mut pending, mut latest) = (Vec::new(), None);
        assert!(!newest(std::io::empty(), &mut pending, &mut latest));
    }
}
