//! The menu as the loop drives it: whether one is open, whose, what its
//! actions turn into, and the state around it that lives and dies with it --
//! the Exit that is waiting for the saves to go up, the client listing saves
//! into the session, the game being started again on a picked one. What is
//! here decides and returns a `Step` for the loop to carry out (a line on
//! danstick's socket, the bar going up, a process started), so the decisions
//! are tested with no socket and no SDL.
//!
//! The menu itself (`menu::Menu`) is the model of the screen; this is the
//! model of the loop's dealings with it.

use std::collections::BTreeSet;

use crate::bindings::Bound;
use crate::configure::{Configure, Filed};
use crate::frame::Saying;
use crate::hover::Target;
use crate::leaving::Leave;
use crate::loading::{self, Listing, SaveLine, Session};
use crate::menu::{Action, Menu, Row, View};
use crate::painter::Surface;
use crate::settings::{self, Layer, Read, Session as Backends, StreamField, Table};
use crate::settings_apply::{Job, Outcome};
use crate::settings_menu::Settings;
use crate::states::{self, StateLine};
use crate::stream::{self, Advice, Balancer, Choice, Live, Preset, Stats};
use std::collections::BTreeMap;

/// The longest the bar says a save is loading: the wrapper pushes, restores
/// and starts the game again, and a game slow to start is not waited on.
pub const RELOAD_SECONDS: f64 = 120.0;

/// What the loop is to do about an action of the menu.
#[derive(Debug, Clone, PartialEq)]
pub enum Step {
    /// Let go of `owner`'s pad, and bring the bar up over the close time.
    Close { owner: i32 },
    /// Let go of `owner`'s pad; the game is to be stopped and its saves sent.
    Exit { owner: i32 },
    /// Let go of `owner`'s pad and walk `player`'s buttons.
    Rebind { owner: i32, player: i32 },
    /// Let go of `owner`'s pad and walk one control of `player`'s again.
    Bind {
        owner: i32,
        player: i32,
        control: usize,
        add: bool,
        filed: Filed,
    },
    /// Drop `player`'s binding for a control, or their whole walk. The menu
    /// stays down.
    Forget {
        player: i32,
        control: Option<usize>,
        filed: Filed,
    },
    /// Ask danstick what `player`'s pad has bound, under `filed`; the menu stays down.
    ListBindings { player: i32, filed: Filed },
    /// A line for danstick. Seat changes are leased to this connection:
    /// whatever a port switched off comes back on if the overlay goes.
    Send(String),
    /// Let go of `owner`'s pad and start the game again on this save (None:
    /// the list had no such place, and the bar comes up).
    Load { owner: i32, line: Option<SaveLine> },
    /// Let go of `owner`'s pad and start the game again with the port's own
    /// mapping put back to GOTG's.
    Defaults { owner: i32 },
    /// Press the emulator's hotkey that saves into, or loads from, this slot
    /// (None: the list had no such place). The A or Y that asked would land
    /// in the game, so `owner`'s pad is let go of by `release_due` instead.
    State {
        owner: i32,
        save: bool,
        line: Option<StateLine>,
    },
    /// The menu closed with the pad at `node` asking danstick for a seat.
    Seat { owner: i32, node: String },
    /// Hand the settings worker this; the menu stays down.
    Setting(Job),
}

/// The client's files are looked at this often.
pub const STREAM_POLL_SECONDS: f64 = 1.0;
/// The bar says the stream was stepped down, or struggles, for this long.
pub const STREAM_SAYING_SECONDS: f64 = 5.0;

/// The longest a pad is held back after a state for its owner to let go.
pub const RELEASE_SECONDS: f64 = 2.0;

/// What asking for the menu came to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Opening {
    /// Down for this player.
    Opened(i32),
    /// Asked on a pad danstick has not seated, and nothing is known of it to draw.
    Unseated,
}

#[derive(Debug, Default)]
pub struct MenuDriver {
    menu: Option<Menu>,
    /// Back or Exit has been taken: which.
    leaving: Option<Leave>,
    /// A picker is waiting on the game, so Back to GOTG is offered.
    offer_back: bool,
    /// This play's session, if `gotg play` made one. See loading.rs.
    session: Option<Session>,
    /// The client listing the saves into the session.
    listing: Option<Listing>,
    save_lines: Vec<SaveLine>,
    states_listing: Option<Listing>,
    state_lines: Vec<StateLine>,
    offer_states: bool,
    /// Whose pad is held back after a state, and since when.
    releasing: Option<(i32, f64)>,
    /// The game being started again on a save: since when, and the process
    /// it was. The bar says so until the wrapper has.
    reloading: Option<(f64, i32)>,
    /// The controls the game's controller is drawn with, for the cursor.
    targets: Vec<Target>,
    /// The stream this machine plays, while its client runs (stream.rs).
    stream: Option<Live>,
    stream_stats: Option<Stats>,
    stream_polled: Option<f64>,
    /// The display's refresh, for the fps it can show.
    refresh: Option<u32>,
    balancer: Balancer,
    /// Auto-balance's last word: a suggestion for the menu, and what the bar
    /// says of it until when.
    suggested: Option<Preset>,
    stream_saying: Option<(Saying, f64)>,
    /// The settings table, what this session can carry out, and the values
    /// the menu opens on: the last applied or read back, else remembered.
    /// The Stream rows are added to it while there is a stream (`table`).
    settings: Option<(Table, Backends)>,
    setting_values: BTreeMap<String, (String, Layer)>,
    /// Rows the menu asked for and the worker has not answered: what to remember.
    setting_asked: BTreeSet<String>,
    /// The game's control count and whether the game is known, for Configure.
    configure: (usize, bool),
    /// Configure as a walk from it left it, and whose menu it was: brought back after.
    resume: Option<(i32, Configure)>,
}

impl MenuDriver {
    pub fn new(session: Option<Session>) -> Self {
        Self {
            session,
            ..Self::default()
        }
    }

    pub fn with_targets(mut self, targets: Vec<Target>) -> Self {
        self.targets = targets;
        self
    }

    pub fn with_configure(mut self, controls: usize, per_game: bool) -> Self {
        self.configure = (controls, per_game);
        self
    }

    /// danstick said what a seat has bound: for the open Configure screen.
    pub fn bindings_listed(&mut self, listing: Bound) {
        if let Some(open) = self.menu.as_mut() {
            open.bindings_listed(listing);
        }
    }

    /// A walk from Configure is over: its menu comes back down on the same
    /// screen, and the loop asks for the seat's inputs again. None if none waits.
    pub fn resume(
        &mut self,
        rows: impl FnOnce() -> Vec<Row>,
        down: &BTreeSet<String>,
        client: &str,
        saves: &str,
        now: f64,
    ) -> Option<Step> {
        let (owner, mut screen) = self.resume.take()?;
        screen.listing = None;
        screen.asked(now);
        let (player, filed) = (screen.player, screen.filed);
        let opened = Menu::open(owner, rows(), down).with_screen(screen);
        self.dress(opened, client, saves);
        Some(Step::ListBindings { player, filed })
    }

    /// Whose menu waits to come back after a walk.
    pub fn resuming(&self) -> Option<i32> {
        self.resume.as_ref().map(|(owner, _)| *owner)
    }

    pub fn with_refresh(mut self, refresh: Option<u32>) -> Self {
        self.refresh = refresh;
        self
    }

    pub fn with_states(mut self, offer: bool) -> Self {
        self.offer_states = offer;
        self
    }

    /// The table, what this session can carry out, and each row's value as
    /// remembered (`settings::resolve`).
    pub fn with_settings(
        mut self,
        table: Option<Table>,
        backends: Backends,
        resolved: BTreeMap<String, (String, Layer)>,
    ) -> Self {
        self.settings = Some((table.unwrap_or_default(), backends));
        self.setting_values = resolved;
        self
    }

    /// The table with the Stream section while this machine streams, and
    /// what this session can carry out.
    fn table(&self) -> Option<(Table, Backends)> {
        let (table, backends) = self.settings.clone().unwrap_or_default();
        let Some(live) = &self.stream else {
            return Some((table, backends));
        };
        let rows = stream::rows(live, &stream::fps_choices(self.refresh));
        Some((
            table.with_rows(rows),
            Backends {
                stream: true,
                ..backends
            },
        ))
    }

    /// Auto-balance's suggestion, for the Stream section.
    pub fn suggested(&self) -> Option<Preset> {
        self.suggested.filter(|_| self.stream.is_some())
    }

    /// The remembered values that are not the defaults, carried out as the
    /// game starts so it plays as it was left.
    pub fn setting_restores(&self) -> Vec<Job> {
        let Some((table, backends)) = &self.settings else {
            return Vec::new();
        };
        table
            .rows
            .iter()
            .filter(|row| backends.has(row.needs()))
            .filter_map(|row| {
                let (value, layer) = self.setting_values.get(&row.id)?;
                (*layer != Layer::Default).then_some(())?;
                Some(Job {
                    id: row.id.clone(),
                    value: value.clone(),
                    steps: settings::plan(row, value).ok()?,
                    read: row.read.clone(),
                })
            })
            .collect()
    }

    /// Reads of every row that has one, for the loop to send as the menu
    /// opens: what the program does now, rather than what was last said.
    pub fn setting_reads(&self) -> Vec<Job> {
        let Some((table, backends)) = &self.table() else {
            return Vec::new();
        };
        table
            .rows
            .iter()
            .filter(|row| row.read != Read::Stored && backends.has(row.needs()))
            .map(|row| Job {
                id: row.id.clone(),
                value: String::new(),
                steps: Vec::new(),
                read: row.read.clone(),
            })
            .collect()
    }

    /// What the worker said of a job: the open menu's line and the value
    /// the next menu opens on. A choice the menu made and the program took
    /// is returned, for the loop to have the client remember it.
    pub fn setting_done(&mut self, outcome: &Outcome, now: f64) -> Option<(String, String)> {
        let (table, _) = self.table()?;
        match outcome {
            Outcome::Applied { id, value, now: raw } => {
                let row = table.row(id)?;
                let read = raw.as_deref().and_then(|raw| row.choice_for(raw));
                let taken = read.or(Some(value.as_str()).filter(|v| !v.is_empty()));
                if let Some(effect) = taken {
                    let layer = self.setting_values.get(id).map_or(Layer::Game, |(_, l)| *l);
                    self.setting_values.insert(id.clone(), (effect.to_owned(), layer));
                }
                if let Some(open) = self.menu.as_mut() {
                    open.setting_applied(id, value, read);
                }
                // Only a choice from the menu, and only once the program took
                // it; the stream client keeps its own (client-settings.json).
                (self.setting_asked.remove(id)
                    && taken == Some(value.as_str())
                    && row.needs() != Some(settings::Backend::Stream))
                .then(|| (id.clone(), value.clone()))
            }
            Outcome::Failed { id, .. } => {
                self.setting_asked.remove(id);
                if let Some(open) = self.menu.as_mut() {
                    open.setting_failed(id, now);
                }
                None
            }
        }
    }

    pub fn with_back(mut self, offer: bool) -> Self {
        self.offer_back = offer;
        self
    }

    pub fn is_open(&self) -> bool {
        self.menu.is_some()
    }

    /// danstick does not know `forget`: the open menu says so for a while.
    pub fn refused_reset(&mut self, now: f64) {
        if let Some(open) = self.menu.as_mut() {
            open.refused_reset(now);
        }
    }

    pub fn session(&self) -> Option<&Session> {
        self.session.as_ref()
    }

    /// The menu as the bar draws it.
    pub fn view(&self, now: f64) -> Option<View> {
        self.menu.as_ref().map(|open| open.view(now))
    }

    /// Whether the menu's Back or Exit has been taken.
    pub fn exiting(&self) -> bool {
        self.leaving.is_some()
    }

    /// Which of them.
    pub fn leaving(&self) -> Option<Leave> {
        self.leaving
    }

    /// Whether a save is being loaded.
    pub fn reloading(&self) -> bool {
        self.reloading.is_some()
    }

    /// Whether the menu has a reason to keep the bar down.
    pub fn wants_bar(&self, now: f64) -> bool {
        self.is_open() || self.reloading() || self.exiting() || self.stream_saying(now).is_some()
    }

    /// What the bar says in words, Exit before a load, both before the stream.
    pub fn saying(&self, now: f64) -> Saying {
        if self.exiting() {
            Saying::Saving
        } else if self.reloading() {
            Saying::Loading
        } else {
            self.stream_saying(now).unwrap_or(Saying::Nothing)
        }
    }

    fn stream_saying(&self, now: f64) -> Option<Saying> {
        self.stream_saying
            .filter(|&(_, until)| now < until && !self.is_open())
            .map(|(saying, _)| saying)
    }

    /// The stream this machine plays, if any.
    pub fn stream(&self) -> Option<&Live> {
        self.stream.as_ref()
    }

    /// What the client's files say now (`live`, `stats`), as the loop read
    /// them: a Stream row while there is a stream, and auto-balance's word.
    /// An automatic step is returned for the loop to hand the client.
    pub fn stream_seen(&mut self, live: Option<Live>, stats: Option<Stats>, now: f64) -> Option<Choice> {
        self.stream_polled = Some(now);
        self.stream = live;
        self.stream_stats = stats;
        let (Some(live), Some(stats)) = (&self.stream, &self.stream_stats) else {
            self.suggested = None;
            return None;
        };
        let advice = self.balancer.feed(live, stats, now)?;
        match advice {
            Advice::Suggest(preset) => {
                self.suggested = Some(preset);
                self.stream_saying = Some((Saying::StreamSlow(preset), now + STREAM_SAYING_SECONDS));
                None
            }
            Advice::Step(preset) => {
                self.stream_saying = Some((Saying::StreamStepped(preset), now + STREAM_SAYING_SECONDS));
                // The picked cap stays: a step changes the size, not the link's budget.
                Some(Choice {
                    preset,
                    fps: live.pick_fps,
                    bitrate: live.pick_bitrate,
                })
            }
            Advice::Raise(preset) => Some(Choice {
                preset,
                fps: live.pick_fps,
                bitrate: live.pick_bitrate,
            }),
        }
    }

    /// Whether the client's files are due a look.
    pub fn stream_due(&self, now: f64) -> bool {
        self.stream_polled
            .is_none_or(|at| now - at >= STREAM_POLL_SECONDS)
    }

    /// Only where the game can be started again: a session, a wrapper that
    /// said which process is the game, a game of its own saves, and a client
    /// to ask.
    fn can_load(&self, client: &str, saves: &str) -> bool {
        !client.is_empty()
            && loading::dedicated(saves)
            && self.session.as_ref().and_then(Session::game_pid).is_some()
    }

    fn can_state(&self, client: &str, saves: &str) -> bool {
        self.offer_states && !client.is_empty() && !saves.is_empty() && self.session.is_some()
    }

    /// `who` held the menu chord with `down` pressed. `rows` is asked for
    /// only when there is a seat to open for.
    pub fn open(
        &mut self,
        who: Option<i32>,
        down: &BTreeSet<String>,
        rows: impl FnOnce() -> Vec<Row>,
        client: &str,
        saves: &str,
    ) -> Opening {
        let Some(owner) = who else {
            return Opening::Unseated;
        };
        let opened = Menu::open(owner, rows(), down);
        self.dress(opened, client, saves);
        Opening::Opened(owner)
    }

    /// A pad that holds no seat (`icon` its drawing, at `node`) held the menu
    /// chord: the menu is its, drawn in the free seat A gives it.
    pub fn open_guest(
        &mut self,
        icon: u8,
        node: &str,
        down: &BTreeSet<String>,
        rows: impl FnOnce() -> Vec<Row>,
        client: &str,
        saves: &str,
    ) -> Opening {
        let opened = Menu::open_guest(rows(), icon, node, down);
        self.dress(opened, client, saves);
        Opening::Opened(crate::menu::GUEST)
    }

    /// The rows this game offers, added to a menu about to open.
    fn dress(&mut self, opened: Menu, client: &str, saves: &str) {
        let mut opened = opened
            .with_targets(self.targets.clone())
            .with_configure(self.configure.0, self.configure.1);
        if self.can_load(client, saves) {
            opened = opened.with_saves();
        }
        if self.can_state(client, saves) {
            opened = opened.with_states();
        }
        if self
            .session
            .as_ref()
            .is_some_and(|s| s.offers_defaults() && s.game_pid().is_some())
        {
            opened = opened.with_defaults();
        }
        if let Some((table, backends)) = self.table() {
            let mut values = self.setting_values.clone();
            if let Some(live) = &self.stream {
                let pick = Choice::of(live);
                for (id, field) in [
                    (stream::PRESET_ID, StreamField::Preset),
                    (stream::FPS_ID, StreamField::Fps),
                    (stream::BITRATE_ID, StreamField::Bitrate),
                ] {
                    values.insert(id.to_owned(), (pick.value(field), Layer::Machine));
                }
            }
            opened = opened.with_settings(Settings::new(&table, backends, &values));
        }
        if self.offer_back {
            opened = opened.with_back();
        }
        self.menu = Some(opened);
    }

    /// One frame of the open menu, driven by its owner alone: `down` is what
    /// that player has down, from danstick's word while it holds them
    /// (`focus`) and the clone's through SDL besides -- which is all there is
    /// from a danstick that cannot hold them, and nothing once one does.
    /// `surface` is the painter's: unseen, the menu hears only B; lost, it
    /// closes, so the pad it held back goes back to the game.
    #[allow(clippy::too_many_arguments)]
    pub fn drive(
        &mut self,
        rows: impl FnOnce() -> Vec<Row>,
        owner_gone: impl FnOnce(i32) -> bool,
        down: impl FnOnce(i32) -> BTreeSet<String>,
        client: &str,
        saves: &str,
        surface: Surface,
        now: f64,
    ) -> Option<Step> {
        let open = self.menu.as_mut()?;
        if surface == Surface::Lost {
            return self.dismiss(client, saves, now);
        }
        open.seen(surface == Surface::Up);
        open.seats(rows());
        let owner = open.owner;
        if owner_gone(owner) {
            open.pad_gone(owner);
        }
        let action = open.tick(&down(owner), now)?;
        self.apply(action, owner, client, saves, now)
    }

    /// Close the menu from outside, as its owner's B would: Steam's overlay
    /// has the pads, so nothing here should still be listening to them.
    pub fn dismiss(&mut self, client: &str, saves: &str, now: f64) -> Option<Step> {
        let owner = self.menu.as_ref()?.owner;
        self.apply(Action::Close, owner, client, saves, now)
    }

    /// What an action of the menu does to the state here, and what is left
    /// for the loop.
    pub fn apply(&mut self, action: Action, owner: i32, client: &str, saves: &str, now: f64) -> Option<Step> {
        match action {
            Action::Close => {
                self.menu = None;
                Some(Step::Close { owner })
            }
            Action::Exit | Action::Back => {
                self.menu = None;
                self.leaving = Some(if action == Action::Back {
                    Leave::Back
                } else {
                    Leave::Exit
                });
                Some(Step::Exit { owner })
            }
            Action::Rebind(player) => {
                self.menu = None;
                Some(Step::Rebind { owner, player })
            }
            Action::Bind { player, control, add } => {
                self.menu = None;
                Some(Step::Bind {
                    owner,
                    player,
                    control,
                    add,
                    filed: Filed::InPlay,
                })
            }
            Action::ConfigureBind {
                player,
                control,
                add,
                filed,
            } => {
                self.resume = self
                    .menu
                    .take()
                    .and_then(|open| open.screen().cloned())
                    .map(|screen| (owner, screen));
                Some(Step::Bind {
                    owner,
                    player,
                    control,
                    add,
                    filed,
                })
            }
            Action::Forget { player, control } => Some(Step::Forget {
                player,
                control,
                filed: Filed::InPlay,
            }),
            Action::ConfigureForget {
                player,
                control,
                filed,
            } => Some(Step::Forget {
                player,
                control: Some(control),
                filed,
            }),
            Action::ListBindings { player, filed } => Some(Step::ListBindings { player, filed }),
            Action::Remove(player) => Some(Step::Send(
                serde_json::json!({"cmd": "unseat", "player": player}).to_string(),
            )),
            Action::Seat { node } => {
                self.menu = None;
                Some(Step::Seat { owner, node })
            }
            Action::Move { player, to } => Some(Step::Send(
                serde_json::json!({"cmd": "move", "player": player, "to": to}).to_string(),
            )),
            Action::Port { player, open } => Some(Step::Send(
                serde_json::json!({"cmd": "port", "player": player, "open": open}).to_string(),
            )),
            Action::Rumble { player, on } => Some(Step::Send(
                serde_json::json!({"cmd": "rumble", "player": player, "on": on}).to_string(),
            )),
            Action::ListSaves => {
                // One listing at a time: a second would truncate the file
                // under the first.
                if let (Some(session), None) = (&self.session, &self.listing) {
                    self.listing = Some(Listing::start(client, saves, session, now));
                }
                None
            }
            Action::Load(at) => {
                self.menu = None;
                self.listing = None;
                Some(Step::Load {
                    owner,
                    line: self.save_lines.get(at).cloned(),
                })
            }
            Action::Defaults => {
                self.menu = None;
                self.listing = None;
                Some(Step::Defaults { owner })
            }
            Action::ListStates => {
                if let (Some(session), None) = (&self.session, &self.states_listing) {
                    self.states_listing = Some(Listing::start_states(client, saves, session, now));
                }
                None
            }
            Action::Setting { id, value } => {
                let (table, _) = self.table()?;
                let row = table.row(&id)?;
                let read = row.read.clone();
                match settings::plan(row, &value) {
                    Ok(steps) => {
                        self.setting_asked.insert(id.clone());
                        Some(Step::Setting(Job {
                            id,
                            value,
                            steps,
                            read,
                        }))
                    }
                    Err(why) => {
                        crate::say!("{why}");
                        if let Some(open) = self.menu.as_mut() {
                            open.setting_failed(&id, now);
                        }
                        None
                    }
                }
            }
            Action::State { at, save } => {
                self.menu = None;
                self.states_listing = None;
                self.releasing = Some((owner, now));
                Some(Step::State {
                    owner,
                    save,
                    line: self.state_lines.get(at).cloned(),
                })
            }
        }
    }

    /// Whose pad to let go of, once its owner's A and Y are up or the wait
    /// is over.
    pub fn release_due(&mut self, down: impl FnOnce(i32) -> BTreeSet<String>, now: f64) -> Option<i32> {
        let (owner, since) = self.releasing?;
        let held = down(owner);
        if now - since < RELEASE_SECONDS && (held.contains("a") || held.contains("y")) {
            return None;
        }
        self.releasing = None;
        Some(owner)
    }

    /// What `load_save` came to: the game being stopped (since when, which
    /// process), or None when there was nothing to do it with. True when it
    /// is on its way.
    pub fn reload_started(&mut self, started: Option<(f64, i32)>) -> bool {
        self.reloading = started;
        started.is_some()
    }

    /// The client's listings, once they have said.
    pub fn poll_listing(&mut self, now: f64) {
        let Some(session) = self.session.as_ref() else {
            return;
        };
        if let Some(managed) = finished(&mut self.listing, now) {
            self.save_lines = session.lines();
            let count = self.save_lines.len();
            if let Some(open) = self.menu.as_mut() {
                open.saves_listed(managed.then_some(count));
            }
        }
        if let Some(managed) = finished(&mut self.states_listing, now) {
            self.state_lines = session.state_lines();
            let listed = (self.state_lines.len(), states::present_bits(&self.state_lines));
            if let Some(open) = self.menu.as_mut() {
                open.states_listed(managed.then_some(listed));
            }
        }
    }

    /// Started again once the wrapper says a different process is the game,
    /// or when it has taken too long to.
    pub fn poll_reload(&mut self, now: f64, game_alive: impl FnOnce(i32) -> bool) {
        let Some((since, was)) = self.reloading else {
            return;
        };
        let moved = || {
            self.session
                .as_ref()
                .and_then(Session::game_pid)
                .filter(|&pid| pid != was)
        };
        if now - since > RELOAD_SECONDS || moved().is_some_and(game_alive) {
            self.reloading = None;
        }
    }
}

/// Whether a listing managed, once it has finished; it is then gone.
fn finished(listing: &mut Option<Listing>, now: f64) -> Option<bool> {
    let managed = listing.as_mut()?.poll(now)?;
    *listing = None;
    Some(managed)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seated(count: usize) -> Vec<Row> {
        (0..count)
            .map(|at| Row {
                icon: Some(at as u8),
                off: false,
                rumble_off: false,
            })
            .collect()
    }

    fn opened(owner: i32) -> MenuDriver {
        let mut driver = MenuDriver::new(None);
        assert_eq!(
            driver.open(Some(owner), &BTreeSet::new(), || seated(2), "", ""),
            Opening::Opened(owner)
        );
        driver
    }

    fn with_video(store: serde_json::Value) -> MenuDriver {
        let table = Table::parse(include_str!("../tests/settings-table.json")).expect("table");
        let scope = settings::Scope {
            machine: "deck-handheld".into(),
            console: "gb".into(),
            game: "env-gb-x".into(),
        };
        let resolved = settings::resolve(&table, &store, &scope);
        MenuDriver::new(None).with_settings(
            Some(table),
            Backends {
                gamescope: true,
                ..Default::default()
            },
            resolved,
        )
    }

    #[test]
    fn remembered_values_are_restored_at_start_and_defaults_are_left_alone() {
        let driver = with_video(serde_json::json!({
            "deck-handheld": { "console": { "gb": { "video.filter": "nearest" } } }
        }));
        let restores = driver.setting_restores();
        assert_eq!(restores.len(), 1, "{restores:?}");
        assert_eq!(
            (restores[0].id.as_str(), restores[0].value.as_str()),
            ("video.filter", "nearest")
        );
        assert_eq!(driver.setting_reads().len(), 4, "every gamescope row reads back");
        let none = MenuDriver::new(None).with_settings(
            None,
            Backends {
                gamescope: true,
                ..Default::default()
            },
            BTreeMap::new(),
        );
        assert!(none.setting_restores().is_empty());
    }

    #[test]
    fn a_menu_choice_is_remembered_once_taken_and_a_restore_or_failure_is_not() {
        let mut driver = with_video(serde_json::json!({}));
        driver.open(Some(1), &BTreeSet::new(), || seated(1), "", "");
        let asked = Action::Setting {
            id: "video.scaler".into(),
            value: "stretch".into(),
        };
        let Some(Step::Setting(job)) = driver.apply(asked.clone(), 1, "", "", 0.0) else {
            panic!("a job for the worker");
        };
        assert_eq!(job.steps.len(), 1);
        let applied = |value: &str, raw: u32| Outcome::Applied {
            id: "video.scaler".into(),
            value: value.into(),
            now: Some(vec![raw]),
        };
        assert_eq!(
            driver.setting_done(&applied("stretch", 4), 0.1),
            Some(("video.scaler".into(), "stretch".into()))
        );
        assert_eq!(driver.setting_done(&applied("stretch", 4), 0.2), None, "once");
        assert_eq!(
            driver.setting_done(&applied("", 2), 0.3),
            None,
            "a read is not a choice"
        );
        driver.apply(asked, 1, "", "", 0.4);
        let failed = Outcome::Failed {
            id: "video.scaler".into(),
            why: "no answer".into(),
        };
        assert_eq!(driver.setting_done(&failed, 0.5), None);
        let bad = Action::Setting {
            id: "video.scaler".into(),
            value: "sideways".into(),
        };
        assert_eq!(driver.apply(bad, 1, "", "", 0.6), None, "not a choice: no job");
    }

    fn live(preset: &str, reconnecting: bool) -> Live {
        Live::parse(&format!(
            r#"{{"pid": 4242, "preset": "{preset}", "resolution": "1920x1080", "fps": 60, "bitrate": 20000,
               "launched": "1920x1080", "reconnecting": {reconnecting}, "pick_fps": 90, "pick_bitrate": 0,
               "presets": {{"low": {{"resolution": "1280x720"}}, "balanced": {{"resolution": "1920x1080"}},
                            "sharp": {{"resolution": "2560x1440"}}, "auto": {{"resolution": "1920x1080"}}}}}}"#
        ))
        .expect("present")
    }

    fn struggling() -> Stats {
        Stats {
            mode: stream::Mode::parse("1920x1080"),
            latency_ms: Some(90),
            loss_pct: Some(12.0),
            ..Stats::default()
        }
    }

    #[test]
    fn a_stream_section_is_offered_while_the_client_streams_at_what_was_picked() {
        let mut driver = MenuDriver::new(None).with_refresh(Some(120));
        driver.stream_seen(Some(live("sharp", false)), None, 10_000.0);
        driver.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        let view = driver.view(10_000.0).expect("present");
        let [section] = &view.settings.sections[..] else {
            panic!("one section: {:?}", view.settings.sections);
        };
        assert_eq!(section.name, "Stream");
        let said: Vec<_> = section
            .lines
            .iter()
            .map(|l| (l.id.as_str(), l.values[l.now].as_str()))
            .collect();
        assert_eq!(
            said,
            [
                ("stream.preset", "sharp"),
                ("stream.fps", "90"),
                ("stream.bitrate", "0")
            ],
            "the picks in effect, 0 for the preset's own"
        );
        let mut none = MenuDriver::new(None);
        none.stream_seen(None, None, 10_000.0);
        none.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        assert!(none.view(10_000.0).expect("present").settings.sections.is_empty());
    }

    #[test]
    fn a_stream_pick_is_a_job_the_menu_stays_down_for_and_the_client_remembers() {
        let mut driver = MenuDriver::new(None).with_refresh(Some(60));
        driver.stream_seen(Some(live("sharp", false)), None, 10_000.0);
        driver.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        let pick = Action::Setting {
            id: "stream.preset".into(),
            value: "low".into(),
        };
        let Some(Step::Setting(job)) = driver.apply(pick, 1, "", "", 0.0) else {
            panic!("a job");
        };
        assert_eq!(
            job.steps,
            [settings::Step::Stream {
                field: StreamField::Preset,
                value: "low".into()
            }]
        );
        assert!(job.read.settles(), "waited on until Moonlight says so");
        assert!(driver.is_open());
        let taken = Outcome::Applied {
            id: "stream.preset".into(),
            value: "low".into(),
            now: Some(vec![0]),
        };
        assert_eq!(
            driver.setting_done(&taken, 0.1),
            None,
            "client-settings.json, not gotg settings"
        );
    }

    #[test]
    fn auto_steps_the_stream_down_by_itself_and_the_bar_says_so() {
        let mut driver = MenuDriver::new(None);
        let t0 = 10_000.0;
        let (mut stepped, mut at) = (None, t0);
        for s in 0..=80 {
            at = t0 + f64::from(s);
            stepped = driver.stream_seen(Some(live("auto", false)), Some(struggling()), at);
            if stepped.is_some() {
                break;
            }
        }
        assert_eq!(
            stepped,
            Some(Choice {
                preset: Preset::Low,
                fps: 90,
                bitrate: 0
            }),
            "the picked frame rate kept"
        );
        assert!(matches!(driver.saying(at), Saying::StreamStepped(Preset::Low)));
        assert!(driver.wants_bar(at));
        assert_eq!(driver.saying(at + STREAM_SAYING_SECONDS), Saying::Nothing);
    }

    #[test]
    fn an_automatic_step_keeps_the_picked_bitrate_cap() {
        let mut driver = MenuDriver::new(None);
        let mut capped = live("auto", false);
        capped.pick_bitrate = 10_000;
        let stepped = (0..=80).find_map(|s| {
            driver.stream_seen(Some(capped.clone()), Some(struggling()), 10_000.0 + f64::from(s))
        });
        assert_eq!(stepped.map(|c| c.bitrate), Some(10_000));
    }

    #[test]
    fn a_hand_picked_preset_is_only_suggested_and_the_menu_shows_it() {
        let mut driver = MenuDriver::new(None);
        let t0 = 10_000.0;
        for s in 0..=71 {
            assert_eq!(
                driver.stream_seen(Some(live("sharp", false)), Some(struggling()), t0 + f64::from(s)),
                None
            );
        }
        assert!(matches!(
            driver.saying(t0 + 72.0),
            Saying::StreamSlow(Preset::Balanced)
        ));
        driver.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        assert_eq!(
            driver.saying(t0 + 72.0),
            Saying::Nothing,
            "the menu is the one saying it now"
        );
        assert_eq!(
            driver.suggested(),
            Some(Preset::Balanced),
            "for the Stream section"
        );
        assert!(driver.stream_due(t0 + 73.0) && !driver.stream_due(t0 + 71.5));
    }

    #[test]
    fn a_menu_held_on_an_unseated_pad_opens_nothing_and_asks_for_no_rows() {
        let mut driver = MenuDriver::new(None);
        let opening = driver.open(None, &BTreeSet::new(), || panic!("no rows for nobody"), "", "");
        assert_eq!(opening, Opening::Unseated);
        assert!(!driver.is_open() && !driver.wants_bar(0.0));
    }

    #[test]
    fn an_open_menu_keeps_the_bar_down() {
        let driver = opened(1);
        assert!(driver.is_open() && driver.wants_bar(0.0));
        assert_eq!(driver.view(0.0).map(|v| v.owner), Some(1));
    }

    #[test]
    fn there_is_no_saves_row_without_a_session_to_load_through() {
        let driver = opened(1);
        assert!(!driver.can_load("/bin/gotg", "env-n64-donkey_kong_64"));
        assert!(driver.view(0.0).is_some_and(|v| !v.saves_row));
    }

    #[test]
    fn close_and_rebind_put_the_menu_away_and_say_whose_pad_to_let_go_of() {
        let mut driver = opened(2);
        assert_eq!(
            driver.apply(Action::Close, 2, "", "", 0.0),
            Some(Step::Close { owner: 2 })
        );
        assert!(!driver.is_open());
        let mut driver = opened(2);
        assert_eq!(
            driver.apply(Action::Rebind(1), 2, "", "", 0.0),
            Some(Step::Rebind { owner: 2, player: 1 })
        );
        assert!(!driver.is_open() && !driver.exiting());
    }

    #[test]
    fn a_single_bind_puts_the_menu_away_and_says_whose_pad_to_let_go_of() {
        let mut driver = opened(2);
        assert_eq!(
            driver.apply(
                Action::Bind {
                    player: 2,
                    control: 4,
                    add: true
                },
                2,
                "",
                "",
                0.0
            ),
            Some(Step::Bind {
                owner: 2,
                player: 2,
                control: 4,
                add: true,
                filed: Filed::InPlay
            })
        );
        assert!(!driver.is_open());
    }

    #[test]
    fn a_walk_from_configure_puts_the_menu_away_and_brings_configure_back_after() {
        let mut driver = MenuDriver::new(None).with_configure(21, true);
        driver.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        let held = |names: &[&str]| names.iter().map(|n| n.to_string()).collect::<BTreeSet<String>>();
        let drive = |driver: &mut MenuDriver, names: &[&str], now: f64| {
            driver.drive(|| seated(2), |_| false, |_| held(names), "", "", Surface::Up, now)
        };
        drive(&mut driver, &["dpup"], 0.05);
        drive(&mut driver, &[], 0.07);
        drive(&mut driver, &["dpright"], 0.1);
        drive(&mut driver, &[], 0.15);
        assert_eq!(
            drive(&mut driver, &["start"], 0.2),
            Some(Step::ListBindings {
                player: 2,
                filed: Filed::InPlay
            })
        );
        drive(&mut driver, &[], 0.25);
        drive(&mut driver, &["rightshoulder"], 0.3);
        drive(&mut driver, &[], 0.35);
        assert_eq!(
            drive(&mut driver, &["a"], 0.4),
            Some(Step::Bind {
                owner: 1,
                player: 2,
                control: 0,
                add: false,
                filed: Filed::Game
            })
        );
        assert!(!driver.is_open());
        assert_eq!(driver.resuming(), Some(1));
        assert_eq!(
            driver.resume(|| seated(2), &held(&["a"]), "", "", 0.45),
            Some(Step::ListBindings {
                player: 2,
                filed: Filed::Game
            }),
            "the same seat and scope, asked again"
        );
        let screen = driver
            .view(0.5)
            .and_then(|v| v.configure)
            .expect("configure back");
        assert_eq!(
            (screen.player, screen.filed, screen.listing),
            (2, Filed::Game, None)
        );
        assert_eq!(driver.resuming(), None);
        assert_eq!(
            drive(&mut driver, &["a"], 0.6),
            None,
            "the A still down is not a press"
        );
    }

    #[test]
    fn a_reset_from_configure_keeps_the_menu_down_and_names_the_scope() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(
                Action::ConfigureForget {
                    player: 2,
                    control: 3,
                    filed: Filed::Game
                },
                1,
                "",
                "",
                0.0
            ),
            Some(Step::Forget {
                player: 2,
                control: Some(3),
                filed: Filed::Game
            })
        );
        assert!(driver.is_open());
    }
    #[test]
    fn a_reset_leaves_the_menu_open_and_names_the_control_for_the_loop() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(
                Action::Forget {
                    player: 1,
                    control: Some(3)
                },
                1,
                "",
                "",
                0.0
            ),
            Some(Step::Forget {
                player: 1,
                control: Some(3),
                filed: Filed::InPlay
            })
        );
        assert!(driver.is_open());
    }

    #[test]
    fn exit_closes_the_menu_and_the_bar_says_saving() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::Exit, 1, "", "", 0.0),
            Some(Step::Exit { owner: 1 })
        );
        assert!(!driver.is_open());
        assert!(driver.exiting() && driver.wants_bar(0.0));
        assert_eq!(driver.saying(0.0), Saying::Saving);
        assert_eq!(driver.leaving(), Some(Leave::Exit));
    }

    #[test]
    fn back_leaves_as_exit_does_and_says_which() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::Back, 1, "", "", 0.0),
            Some(Step::Exit { owner: 1 })
        );
        assert!(driver.exiting() && driver.wants_bar(0.0));
        assert_eq!(
            driver.saying(0.0),
            Saying::Saving,
            "the saves go up on this way out too"
        );
        assert_eq!(driver.leaving(), Some(Leave::Back));
    }

    #[test]
    fn back_is_offered_only_where_a_picker_waits() {
        let rows = || {
            vec![Row {
                icon: Some(0),
                off: false,
                rumble_off: false,
            }]
        };
        let mut plain = MenuDriver::new(None);
        plain.open(Some(1), &BTreeSet::new(), rows, "", "");
        assert!(!plain.view(0.0).is_some_and(|v| v.back_row));
        let mut waiting = MenuDriver::new(None).with_back(true);
        waiting.open(Some(1), &BTreeSet::new(), rows, "", "");
        assert!(waiting.view(0.0).is_some_and(|v| v.back_row));
    }

    #[test]
    fn seat_changes_are_lines_for_danstick_and_leave_the_menu_open() {
        let mut driver = opened(1);
        let mut line = |action| match driver.apply(action, 1, "", "", 0.0) {
            Some(Step::Send(line)) => serde_json::from_str::<serde_json::Value>(&line).expect("json"),
            other => panic!("expected a line, got {other:?}"),
        };
        assert_eq!(
            line(Action::Remove(2)),
            serde_json::json!({"cmd": "unseat", "player": 2})
        );
        assert_eq!(
            line(Action::Move { player: 1, to: 3 }),
            serde_json::json!({"cmd": "move", "player": 1, "to": 3})
        );
        assert_eq!(
            line(Action::Port {
                player: 2,
                open: false
            }),
            serde_json::json!({"cmd": "port", "player": 2, "open": false})
        );
        assert_eq!(
            line(Action::Rumble { player: 3, on: false }),
            serde_json::json!({"cmd": "rumble", "player": 3, "on": false})
        );
        assert!(driver.is_open());
    }

    #[test]
    fn there_is_no_states_row_without_a_keyboard_a_session_and_a_client() {
        let mut driver = MenuDriver::new(None).with_states(true);
        driver.open(Some(1), &BTreeSet::new(), || seated(1), "/bin/gotg", "env-n64");
        assert!(driver.view(0.0).is_some_and(|v| !v.states_row), "no session");
        let dir = std::env::temp_dir().join(format!("gotg-driver-states-{}", std::process::id()));
        std::fs::create_dir_all(&dir).expect("set up by this test");
        let session = Session::at(&dir).expect("an absolute directory");
        let mut driver = MenuDriver::new(Some(session.clone())).with_states(false);
        driver.open(Some(1), &BTreeSet::new(), || seated(1), "/bin/gotg", "env-n64");
        assert!(driver.view(0.0).is_some_and(|v| !v.states_row), "no keyboard");
        let mut driver = MenuDriver::new(Some(session)).with_states(true);
        driver.open(Some(1), &BTreeSet::new(), || seated(1), "/bin/gotg", "env-n64");
        assert!(driver.view(0.0).is_some_and(|v| v.states_row && !v.saves_row));
        std::fs::remove_dir_all(dir).expect("set up by this test");
    }

    #[test]
    fn a_state_closes_the_menu_and_holds_the_pad_back_until_the_hold_is_over() {
        let mut driver = opened(2);
        assert_eq!(
            driver.apply(Action::State { at: 0, save: true }, 2, "", "", 1.0),
            Some(Step::State {
                owner: 2,
                save: true,
                line: None
            })
        );
        assert!(!driver.is_open());
        let a: BTreeSet<String> = ["a".to_owned()].into();
        assert_eq!(driver.release_due(|_| a.clone(), 1.2), None, "A is still down");
        assert_eq!(driver.release_due(|_| BTreeSet::new(), 1.3), Some(2));
        assert_eq!(driver.release_due(|_| BTreeSet::new(), 1.4), None, "once");
        driver.apply(Action::State { at: 0, save: false }, 2, "", "", 5.0);
        assert_eq!(
            driver.release_due(|_| a.clone(), 5.0 + RELEASE_SECONDS + 0.1),
            Some(2),
            "or when the wait is over"
        );
    }

    #[test]
    fn release_due_waits_for_a_and_y_and_no_longer_than_the_limit() {
        let a: BTreeSet<String> = ["a".to_owned()].into();
        let y: BTreeSet<String> = ["y".to_owned()].into();
        let b: BTreeSet<String> = ["b".to_owned()].into();
        let rows: &[(&BTreeSet<String>, f64, bool)] = &[
            (&a, 0.0, false),
            (&y, 0.5, false),
            (&b, 0.0, true),
            (&a, RELEASE_SECONDS - 0.001, false),
            (&a, RELEASE_SECONDS, true),
        ];
        for &(held, after, released) in rows {
            let mut driver = opened(3);
            driver.apply(Action::State { at: 0, save: false }, 3, "", "", 10.0);
            let got = driver.release_due(
                |owner| {
                    assert_eq!(owner, 3);
                    held.clone()
                },
                10.0 + after,
            );
            assert_eq!(got, released.then_some(3), "{held:?} after {after}");
        }
        let mut idle = opened(1);
        assert_eq!(idle.release_due(|_| panic!("nobody to ask about"), 99.0), None);
    }

    #[test]
    fn listing_states_without_a_session_does_nothing() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::ListStates, 1, "/bin/gotg", "env-n64", 0.0),
            None
        );
        driver.poll_listing(1.0);
        assert!(driver.is_open());
    }

    #[test]
    fn the_controls_put_back_close_the_menu_and_start_again() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::Defaults, 1, "/bin/gotg", "env-n64-usa_x", 0.0),
            Some(Step::Defaults { owner: 1 })
        );
        assert!(!driver.is_open());
    }

    #[test]
    fn asking_for_saves_with_no_session_does_nothing() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::ListSaves, 1, "/bin/gotg", "env-x-y", 0.0),
            None
        );
        assert!(driver.is_open());
    }

    #[test]
    fn a_load_of_a_save_that_is_not_listed_closes_the_menu_and_names_no_line() {
        let mut driver = opened(1);
        assert_eq!(
            driver.apply(Action::Load(3), 1, "", "", 0.0),
            Some(Step::Load { owner: 1, line: None })
        );
        assert!(!driver.is_open());
        assert!(
            !driver.reload_started(None),
            "nothing started, so the bar comes up"
        );
        assert_eq!(driver.saying(0.0), Saying::Nothing);
    }

    #[test]
    fn a_load_in_flight_says_loading_until_the_time_is_up() {
        let mut driver = MenuDriver::new(None);
        assert!(driver.reload_started(Some((10.0, 42))));
        assert!(driver.wants_bar(0.0));
        assert_eq!(driver.saying(0.0), Saying::Loading);
        driver.poll_reload(10.0 + RELOAD_SECONDS, |_| true);
        assert!(driver.reloading(), "not yet: the limit is a limit, not a minimum");
        driver.poll_reload(10.1 + RELOAD_SECONDS, |_| true);
        assert!(!driver.reloading() && !driver.wants_bar(0.0));
    }

    #[test]
    fn exit_is_said_before_a_load() {
        let mut driver = opened(1);
        driver.reload_started(Some((0.0, 7)));
        driver.apply(Action::Exit, 1, "", "", 0.0);
        assert_eq!(driver.saying(0.0), Saying::Saving);
    }

    #[test]
    fn a_menu_nobody_can_see_walks_nothing_and_closes_once_the_painter_is_lost() {
        let mut driver = MenuDriver::new(None);
        driver.open(Some(1), &BTreeSet::new(), || seated(2), "", "");
        let held = |names: &[&str]| names.iter().map(|n| n.to_string()).collect::<BTreeSet<String>>();
        let mut drive = |names: &[&str], surface: Surface, now: f64| {
            driver.drive(|| seated(2), |_| false, |_| held(names), "", "", surface, now)
        };
        assert_eq!(drive(&["a"], Surface::Starting, 0.1), None);
        assert_eq!(
            drive(&[], Surface::Starting, 0.2),
            None,
            "no walk while it is still coming up"
        );
        assert_eq!(drive(&["x"], Surface::Starting, 0.3), None, "no unseat");
        assert_eq!(drive(&[], Surface::Lost, 0.4), Some(Step::Close { owner: 1 }));
        assert!(!driver.is_open(), "the pad goes back to the game");
    }

    #[test]
    fn driving_a_closed_menu_asks_for_nothing() {
        let mut driver = MenuDriver::new(None);
        let step = driver.drive(
            || panic!("no rows for a menu that is not there"),
            |_| panic!("no owner"),
            |_| panic!("nothing down"),
            "",
            "",
            Surface::Up,
            0.0,
        );
        assert_eq!(step, None);
    }
}
