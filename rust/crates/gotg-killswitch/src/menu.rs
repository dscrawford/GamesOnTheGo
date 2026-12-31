//! The overlay's menu: the seated controllers, a grid of tiles, and the game's controller.
//!
//! Brought down by L + R + Select held for half a second on one pad, and driven by that
//! pad alone -- the player who asked. Two people fighting over one cursor is a
//! problem for later; for now anybody else's presses are not read at all.
//!
//! What it offers, top to bottom:
//!
//! - **The seats**, a line of controllers: where one stands in the line is its
//!   player number. Left and right move along it. A on a controller walks its
//!   buttons again (`map`); L and R carry it one seat over -- danstick swaps it
//!   with whoever is there (`move`); X takes it out of its seat (`unseat`); Y
//!   switches its game port off or on (`port`); Select switches its rumble off or
//!   on (`rumble`); Start opens its Configure screen.
//! - **The tiles**, [`COLUMNS`] to a row: Change bindings, Try buttons, then
//!   what this game has (Load a save, Save states, a settings section each),
//!   Back to GOTG when a picker waits, and Exit. The d-pad walks the grid and A
//!   opens a tile; nothing in the menu is held but the chord that opened it.
//!   - Change bindings puts the cursor on the game's controller drawn below:
//!     on the whole drawing A walks every button again and X resets the walk
//!     (over a port with a mapping of its own, it then asks whether that goes
//!     back to GOTG's too); moved onto one button, A walks it alone (`bind`),
//!     Y adds a second input (`bind` with `add`), X resets it. B goes back up.
//!   - Try buttons gives the owner's presses to the drawing until any one
//!     control is held for [`TEST_EXIT_SECONDS`].
//!   - Load a save and Save states list theirs; A loads a save once asked, A
//!     saves into a slot and Y loads one.
//!   - Back to GOTG and Exit ask first: A again does it, anything else doesn't.
//!
//! B closes the menu from the seats or the tiles, and steps back out of
//! anything opened from them.
//!
//! A button already down when the menu opened -- the chord's own -- is not a
//! press until it has been let go.
//!
//! Pure: it is fed the owner's controls that are down, and a clock, and says
//! what to do. Where those controls come from (danstick's `focus` events, or
//! the pad's clone through SDL) is the loop's business.

use std::collections::{BTreeMap, BTreeSet};

use crate::bindings::Bound;
use crate::configure::{Configure, Filed, Want};
use crate::hover::{self, Hover, Target, Way};
use crate::settings_menu::{Ask, Edges, Settings};

/// Tiles to a row of the grid.
pub const COLUMNS: usize = 3;
/// How long the bar says a reset needs a newer danstick.
pub const NOTICE_SECONDS: f64 = 2.0;
/// Held this long while trying buttons, any one control gives the menu back.
/// Longer than the menu's chord: holding a trigger down is part of trying it.
pub const TEST_EXIT_SECONDS: f64 = 1.0;
/// Seats listed at most: a frame's worth.
pub const SEATS_MAX: usize = 8;

const UP: [&str; 2] = ["dpup", "leftstick_up"];
const DOWN: [&str; 2] = ["dpdown", "leftstick_down"];
const LEFT: [&str; 2] = ["dpleft", "leftstick_left"];
const RIGHT: [&str; 2] = ["dpright", "leftstick_right"];

/// What the menu asks the loop to do.
#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    Close,
    /// Back to the picker that started the game.
    Back,
    Exit,
    Rebind(i32),
    /// One control of `player`'s pad walked again; `add` keeps what it had
    /// and takes the press as a second input.
    Bind {
        player: i32,
        control: usize,
        add: bool,
    },
    /// `player`'s binding for this control, or the whole walk, dropped.
    Forget {
        player: i32,
        control: Option<usize>,
    },
    /// The controller in seat `player` goes to seat `to` (swapping).
    Move {
        player: i32,
        to: i32,
    },
    /// The controller in seat `player` gives up its seat.
    Remove(i32),
    /// The pad at this node, which holds no seat, takes the first free one.
    Seat {
        node: String,
    },
    /// Seat `player`'s game port on (`open`) or off.
    Port {
        player: i32,
        open: bool,
    },
    /// Seat `player`'s rumble on or off.
    Rumble {
        player: i32,
        on: bool,
    },
    /// The saves are wanted: the loop asks the client and says how many with
    /// `saves_listed`.
    ListSaves,
    /// Load the save at this place in the list.
    Load(usize),
    /// The slots are wanted: the loop asks the client and answers with
    /// `states_listed`.
    ListStates,
    /// A state saved into, or loaded from, the slot at this place in the list.
    State {
        at: usize,
        save: bool,
    },
    /// The port's own controller mapping put back to GOTG's: the game starts
    /// again on it.
    Defaults,
    /// Carry out a setting (settings_apply); the menu stays down.
    Setting {
        id: String,
        value: String,
    },
    /// Configure asks danstick for `player`'s inputs.
    ListBindings {
        player: i32,
        filed: Filed,
    },
    /// From Configure: one control walked again, or reset, under the scope chosen there.
    ConfigureBind {
        player: i32,
        control: usize,
        add: bool,
        filed: Filed,
    },
    ConfigureForget {
        player: i32,
        control: usize,
        filed: Filed,
    },
}

/// The saves list -- or the save-state slots -- while it is open.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Browse {
    pub listed: Listed,
    pub selected: usize,
    /// The prompt is up: A loads, B steps back to the list.
    pub confirming: bool,
    /// The slots rather than the saves.
    pub states: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Listed {
    Loading,
    /// The client could not say.
    Failed,
    Ready(usize),
}

/// One tile of the grid.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tile {
    Bindings,
    Try,
    Saves,
    States,
    /// A settings section, by its place among them.
    Section(usize),
    Back,
    Exit,
}

/// What the grid offers, in order: the painter lays out the same list from a
/// frame's flags, so both sides number the tiles alike.
pub fn tiles(guest: bool, saves: bool, states: bool, sections: usize, back: bool) -> Vec<Tile> {
    // A pad with no seat has no walk to try or change.
    let mut tiles = if guest {
        Vec::new()
    } else {
        vec![Tile::Bindings, Tile::Try]
    };
    tiles.extend(saves.then_some(Tile::Saves));
    tiles.extend(states.then_some(Tile::States));
    tiles.extend((0..sections).map(Tile::Section));
    tiles.extend(back.then_some(Tile::Back));
    tiles.push(Tile::Exit);
    tiles
}

/// The tile `way` steps to from tile `at` of `count`; None is off the top.
fn grid_step(at: usize, count: usize, way: Way) -> Option<usize> {
    let (row, col) = (at / COLUMNS, at % COLUMNS);
    let last = count.saturating_sub(1);
    Some(match way {
        Way::Left => at - usize::from(col > 0),
        Way::Right if col + 1 < COLUMNS => (at + 1).min(last),
        Way::Right => at,
        Way::Up if row == 0 => return None,
        Way::Up => at - COLUMNS,
        // Down from above a short last row lands on its last tile.
        Way::Down if (row + 1) * COLUMNS <= last => (at + COLUMNS).min(last),
        Way::Down => at,
    })
}

/// Where the cursor is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Stop {
    Line,
    /// On the game's controller, come down from Change bindings.
    Tester,
    /// The tile at this place in the grid.
    Tile(usize),
}

/// One seat of the line, and the drawing of the pad in it (None empty).
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Row {
    pub icon: Option<u8>,
    /// The game does not hear this seat (its port is off).
    pub off: bool,
    /// The pad in this seat never shakes (its rumble is off).
    pub rumble_off: bool,
}

#[derive(Debug, Clone)]
pub struct Menu {
    /// The player who opened it, and whose presses drive it.
    pub owner: i32,
    /// The line, seat 1 first, up to the last seated controller.
    rows: Vec<Row>,
    /// The seat the cursor is on in the line (0-based), kept while it is
    /// below so up comes back to it.
    along: usize,
    /// The tile the cursor was last on, for down from the line to come back to.
    tile_at: usize,
    stop: Stop,
    /// The owner is trying their buttons: none of them drive the menu.
    testing: bool,
    /// While testing, when each control still down went down.
    held_since: BTreeMap<String, f64>,
    /// The painter has a surface up. Unseen, B alone is heard: a blind press
    /// once bound d-pad right to a trigger.
    seen: bool,
    /// Down when the menu opened, and not yet let go.
    ignored: BTreeSet<String>,
    last: BTreeSet<String>,
    /// Back or Exit asked "are you sure": A again does it.
    confirming: bool,
    /// The owner's pad has been seen in its seat, and then the seat emptied:
    /// the pad was switched off or went out of range. Nobody can close the
    /// menu from a pad that is gone, and while it is open danstick may be
    /// holding that player -- so it closes itself.
    owner_seen: bool,
    owner_gone: bool,
    /// Opened on a pad that holds no seat (owner [`GUEST`]): its node, its
    /// drawing, and the free seat it is drawn in, which A takes.
    guest: Option<Guest>,
    done: bool,
    /// The game keeps its saves to itself, so a save can be loaded.
    offer_saves: bool,
    offer_states: bool,
    /// A picker is waiting on the game: Back to GOTG is a tile.
    offer_back: bool,
    /// The settings sections, and the one open.
    settings: Settings,
    /// A bit per listed slot that holds a state: what Y can load.
    loadable_slots: u64,
    browse: Option<Browse>,
    /// The game's controller as drawn: which controls can be hovered, and
    /// where the cursor is among them while on the tester.
    targets: Vec<Target>,
    hover: Hover,
    /// Y went down on a hovered control; it fires when let go, so the press
    /// is over before danstick listens for the one to add.
    y_armed: bool,
    /// Until when the bar says a reset needs a newer danstick.
    notice_until: Option<f64>,
    /// The game is a port with a mapping of its own that X can put back.
    offer_defaults: bool,
    /// Asking whether it should.
    asking_defaults: bool,
    /// The Configure screen, while open; the game's control count and whether
    /// the game is known, to open it with.
    configure: Option<Configure>,
    controls: usize,
    per_game: bool,
}

/// What the painter needs of the menu.
#[derive(Debug, Clone, PartialEq)]
pub struct View {
    pub owner: i32,
    pub rows: Vec<Row>,
    /// The seat (0-based) the pad in hand is drawn in, for a menu opened on
    /// a pad that holds no seat: free, and A takes it.
    pub guest: Option<usize>,
    /// A seat of the line, `rows.len()` for the game's controller, or one
    /// past that plus the tile's place in the grid.
    pub focus: usize,
    /// 0..1 through the hold that stops a test.
    pub b_fill: f32,
    pub testing: bool,
    /// Back or Exit, under the cursor, is asking to be pressed again.
    pub confirming: bool,
    /// There is a Load a save tile.
    pub saves_row: bool,
    /// And a Save states tile.
    pub states_row: bool,
    /// The settings sections, a tile each, and the open one.
    pub settings: Settings,
    /// And Back to GOTG.
    pub back_row: bool,
    /// The saves list or the slots, while one is open.
    pub saves: Option<Browse>,
    /// The control under the cursor on the game's controller; None is the
    /// whole drawing.
    pub hover: Option<usize>,
    /// The bar is saying a reset needs a newer danstick.
    pub notice: bool,
    /// The bar is asking whether the port's own mapping goes back to GOTG's.
    pub asking_defaults: bool,
    /// The Configure screen, while open.
    pub configure: Option<Configure>,
}

impl Menu {
    /// Opened by `owner`, whose controls down right now are `down` (the
    /// chord's own), over the seats in `rows`. The cursor starts on the
    /// owner's own seat.
    pub fn open(owner: i32, rows: Vec<Row>, down: &BTreeSet<String>) -> Self {
        Self::opened(owner, rows, down, None).with_owner_checked()
    }

    /// Opened on a pad with no seat: drawn in the first free seat, which A takes.
    pub fn open_guest(rows: Vec<Row>, icon: u8, node: &str, down: &BTreeSet<String>) -> Self {
        let guest = Guest {
            node: node.to_owned(),
            icon,
            at: None,
        };
        let mut menu = Self::opened(GUEST, Vec::new(), down, Some(guest));
        menu.seats(rows);
        menu.along = menu.guest_at().unwrap_or(0);
        menu
    }

    fn opened(owner: i32, rows: Vec<Row>, down: &BTreeSet<String>, guest: Option<Guest>) -> Self {
        Self {
            owner,
            rows: line(rows),
            along: usize::try_from(owner - 1).unwrap_or(0),
            tile_at: 0,
            // A guest is there to take a seat; anybody else to use a tile.
            stop: if guest.is_some() {
                Stop::Line
            } else {
                Stop::Tile(0)
            },
            testing: false,
            held_since: BTreeMap::new(),
            seen: true,
            ignored: down.clone(),
            last: down.clone(),
            confirming: false,
            owner_seen: false,
            owner_gone: false,
            guest,
            done: false,
            offer_saves: false,
            offer_states: false,
            offer_back: false,
            settings: Settings::default(),
            loadable_slots: 0,
            browse: None,
            targets: Vec::new(),
            hover: Hover::Whole,
            y_armed: false,
            notice_until: None,
            offer_defaults: false,
            asking_defaults: false,
            configure: None,
            controls: 0,
            per_game: false,
        }
    }

    /// Whether the painter has the menu on screen. Unseen, only B (held, it
    /// closes) is heard, and what is held then must be let go once seen.
    pub fn seen(&mut self, seen: bool) {
        self.seen = seen;
    }

    /// The seat (0-based) the guest pad is drawn in, if it has one.
    pub fn guest_at(&self) -> Option<usize> {
        self.guest.as_ref().and_then(|guest| guest.at)
    }

    /// With a saves row: for a game whose saves are its own.
    pub fn with_saves(mut self) -> Self {
        self.offer_saves = true;
        self
    }

    /// X on the whole drawing also offers the port's mapping back to GOTG's.
    pub fn with_defaults(mut self) -> Self {
        self.offer_defaults = true;
        self
    }

    pub fn with_states(mut self) -> Self {
        self.offer_states = true;
        self
    }

    /// With the settings sections, a row each.
    pub fn with_settings(mut self, settings: Settings) -> Self {
        self.settings = settings;
        self
    }

    /// The worker carried a setting out; `read` is its read-back.
    pub fn setting_applied(&mut self, id: &str, value: &str, read: Option<&str>) {
        self.settings.applied(id, value, read);
    }

    pub fn setting_failed(&mut self, id: &str, now: f64) {
        self.settings.failed(id, now);
    }

    /// With Back to GOTG: a picker started the game and is waiting on it.
    pub fn with_back(mut self) -> Self {
        self.offer_back = true;
        self
    }

    /// With the controls the drawing places, for the cursor to walk.
    pub fn with_targets(mut self, targets: Vec<Target>) -> Self {
        self.targets = targets;
        self
    }

    /// With the game's control count for Configure, and whether this game is known
    /// (so a walk can be filed for it alone).
    pub fn with_configure(mut self, controls: usize, per_game: bool) -> Self {
        self.controls = controls;
        self.per_game = per_game;
        self
    }

    /// Opened on Configure as it was before a walk took the pad away.
    pub fn with_screen(mut self, screen: Configure) -> Self {
        self.configure = Some(screen);
        self
    }

    /// danstick said what a seat has bound.
    pub fn bindings_listed(&mut self, listing: Bound) {
        if let Some(screen) = self.configure.as_mut() {
            screen.listed(listing);
        }
    }

    /// The open Configure screen, for the driver to bring back after a walk.
    pub fn screen(&self) -> Option<&Configure> {
        self.configure.as_ref()
    }

    fn configure_tick(&mut self, down: &BTreeSet<String>, now: f64) -> Option<Action> {
        let live: Vec<&str> = down
            .iter()
            .filter(|c| !self.ignored.contains(*c) && !self.last.contains(*c))
            .map(String::as_str)
            .collect();
        let y_down = down.contains("y");
        self.last = down.clone();
        let ask = self.configure.as_mut()?.press(&live, y_down)?;
        self.configure_action(ask, now)
    }

    fn configure_action(&mut self, ask: Want, now: f64) -> Option<Action> {
        let screen = self.configure.as_mut()?;
        let player = screen.player;
        if matches!(ask, Want::List(_) | Want::Forget { .. }) {
            screen.asked(now);
        }
        match ask {
            Want::Back => {
                self.configure = None;
                None
            }
            Want::List(filed) => Some(Action::ListBindings { player, filed }),
            Want::Bind { control, add, filed } => {
                self.done = true;
                Some(Action::ConfigureBind {
                    player,
                    control,
                    add,
                    filed,
                })
            }
            Want::Forget { control, filed } => Some(Action::ConfigureForget {
                player,
                control,
                filed,
            }),
        }
    }

    /// danstick does not know `forget`: said on the bar for a while.
    pub fn refused_reset(&mut self, now: f64) {
        self.notice_until = Some(now + NOTICE_SECONDS);
    }

    /// What the client said: how many saves, or None when it could not say.
    pub fn saves_listed(&mut self, count: Option<usize>) {
        if let Some(browse) = self.browse.as_mut().filter(|b| !b.states) {
            browse.listed = count.map_or(Listed::Failed, Listed::Ready);
            browse.selected = 0;
            browse.confirming = false;
        }
    }

    /// What the client said of the slots: how many, and a bit per slot that
    /// holds a state; None when it could not say.
    pub fn states_listed(&mut self, listed: Option<(usize, u64)>) {
        if let Some(browse) = self.browse.as_mut().filter(|b| b.states) {
            browse.listed = listed.map_or(Listed::Failed, |(count, _)| Listed::Ready(count));
            browse.selected = 0;
            self.loadable_slots = listed.map_or(0, |(_, loadable)| loadable);
        }
    }

    fn with_owner_checked(mut self) -> Self {
        self.check_owner();
        self
    }

    fn check_owner(&mut self) {
        let seated = usize::try_from(self.owner - 1)
            .ok()
            .and_then(|at| self.rows.get(at))
            .is_some_and(|row| row.icon.is_some());
        if seated {
            self.owner_seen = true;
        } else if self.owner_seen {
            self.owner_gone = true;
        }
    }

    /// The seats changed (a join, a leave, a move landing): the line follows,
    /// the cursor stays on the same seat.
    pub fn seats(&mut self, rows: Vec<Row>) {
        self.rows = line(rows);
        if let Some(guest) = self.guest.as_mut() {
            guest.at = self.rows.iter().position(|row| row.icon.is_none());
            if guest.at.is_none() && self.rows.len() < SEATS_MAX {
                guest.at = Some(self.rows.len());
                self.rows.push(Row::default());
            }
            if let Some(at) = guest.at {
                self.rows[at].icon = Some(guest.icon);
            }
            return;
        }
        self.check_owner();
    }

    /// Where the cursor is: a seat of the line, `rows.len()` for the game's
    /// controller -- which is also where it is while nobody has been reported
    /// seated -- or one past that plus the tile's place in the grid.
    fn focus(&self) -> usize {
        match self.stop {
            Stop::Line if !self.rows.is_empty() => self.along.min(self.rows.len() - 1),
            Stop::Line | Stop::Tester => self.rows.len(),
            Stop::Tile(at) => self.rows.len() + 1 + at,
        }
    }

    fn tiles(&self) -> Vec<Tile> {
        tiles(
            self.guest.is_some(),
            self.offer_saves,
            self.offer_states,
            self.settings.sections.len(),
            self.offer_back,
        )
    }

    /// The tile under the cursor, if it is on one.
    fn tile(&self) -> Option<Tile> {
        match self.stop {
            Stop::Tile(at) => self.tiles().get(at).copied(),
            _ => None,
        }
    }

    /// danstick says the owner's pad went away, which may be before its seat
    /// empties -- or never, if the seat is kept for the pad's return.
    pub fn pad_gone(&mut self, player: i32) {
        if player == self.owner {
            self.owner_gone = true;
        }
    }

    fn seated(&self, at: usize) -> bool {
        self.guest_at() != Some(at) && self.rows.get(at).is_some_and(|row| row.icon.is_some())
    }

    /// The controls that went down this frame, not counting the chord's own.
    fn pressed(&mut self, down: &BTreeSet<String>) -> Pressed {
        self.ignored.retain(|control| down.contains(control));
        let new: BTreeSet<String> = down
            .iter()
            .filter(|c| !self.ignored.contains(*c) && !self.last.contains(*c))
            .cloned()
            .collect();
        self.last = down.clone();
        Pressed(new)
    }

    /// One frame of the owner's controls. At most one action a frame.
    pub fn tick(&mut self, down: &BTreeSet<String>, now: f64) -> Option<Action> {
        if self.done {
            return None;
        }
        if self.owner_gone {
            self.done = true;
            return Some(Action::Close);
        }
        // The chord's own buttons count once they have been let go.
        self.ignored.retain(|control| down.contains(control));
        if !self.seen {
            self.ignored.extend(down.iter().filter(|c| *c != "b").cloned());
        }
        if self.testing {
            self.test(down, now);
            return None;
        }
        if self.configure.is_some() {
            return self.configure_tick(down, now);
        }
        let pressed = self.pressed(down);
        if self.browse.is_some() {
            return self.browse_tick(&pressed);
        }
        if self.settings.open.is_some() {
            return self.settings_tick(&pressed, now);
        }
        if self.asking_defaults {
            return self.defaults_tick(&pressed);
        }
        if self.confirming {
            if pressed.0.is_empty() {
                return None;
            }
            self.confirming = false;
            if pressed.any(&["a"]) {
                self.done = true;
                return Some(if self.tile() == Some(Tile::Back) {
                    Action::Back
                } else {
                    Action::Exit
                });
            }
            // Whatever else was pressed is a no, and is not read as anything more.
            return None;
        }
        let way = if pressed.any(&UP) {
            Some(Way::Up)
        } else if pressed.any(&DOWN) {
            Some(Way::Down)
        } else if pressed.any(&LEFT) {
            Some(Way::Left)
        } else if pressed.any(&RIGHT) {
            Some(Way::Right)
        } else {
            None
        };
        match self.stop {
            Stop::Line => self.line_tick(&pressed, way, now),
            Stop::Tester => self.tester_tick(&pressed, down, way),
            Stop::Tile(at) => self.tile_tick(&pressed, way, at),
        }
    }

    fn line_tick(&mut self, pressed: &Pressed, way: Option<Way>, now: f64) -> Option<Action> {
        let at = self.focus();
        match way {
            Some(Way::Left | Way::Right) if !self.rows.is_empty() => {
                let step = if way == Some(Way::Left) { -1 } else { 1 };
                self.along = (at as i32 + step).clamp(0, self.rows.len() as i32 - 1) as usize;
                return None;
            }
            Some(Way::Down) => {
                self.stop = Stop::Tile(self.tile_at.min(self.tiles().len() - 1));
                return None;
            }
            _ => {}
        }
        if pressed.any(&["b"]) {
            self.done = true;
            return Some(Action::Close);
        }
        if let (true, Some(guest)) = (self.guest_at() == Some(at), &self.guest)
            && pressed.any(&["a"])
        {
            self.done = true;
            return Some(Action::Seat {
                node: guest.node.clone(),
            });
        }
        if !self.seated(at) {
            return None;
        }
        let player = at as i32 + 1;
        let shoulder = if pressed.any(&["leftshoulder"]) {
            -1
        } else if pressed.any(&["rightshoulder"]) {
            1
        } else {
            0
        };
        let to = player + shoulder;
        if shoulder != 0 && to >= 1 && to as usize <= self.rows.len() {
            self.along = (to - 1) as usize;
            return Some(Action::Move { player, to });
        }
        if pressed.any(&["a"]) {
            self.done = true;
            return Some(Action::Rebind(player));
        }
        if pressed.any(&["x"]) {
            return Some(Action::Remove(player));
        }
        if pressed.any(&["y"]) {
            return Some(Action::Port {
                player,
                open: self.rows[at].off,
            });
        }
        if pressed.any(&["back"]) {
            return Some(Action::Rumble {
                player,
                on: self.rows[at].rumble_off,
            });
        }
        if pressed.any(&["start"]) && self.controls > 0 {
            let (screen, ask) = Configure::open(player, self.controls, self.per_game);
            self.configure = Some(screen);
            return self.configure_action(ask, now);
        }
        None
    }

    fn tile_tick(&mut self, pressed: &Pressed, way: Option<Way>, at: usize) -> Option<Action> {
        let tiles = self.tiles();
        if let Some(way) = way {
            match grid_step(at, tiles.len(), way) {
                Some(to) => self.stop = Stop::Tile(to),
                None => {
                    self.tile_at = at;
                    self.stop = Stop::Line;
                }
            }
            return None;
        }
        if pressed.any(&["b"]) {
            self.done = true;
            return Some(Action::Close);
        }
        if !pressed.any(&["a"]) {
            return None;
        }
        match tiles.get(at).copied()? {
            Tile::Bindings => {
                self.tile_at = at;
                self.stop = Stop::Tester;
                self.hover = Hover::Whole;
                None
            }
            Tile::Try => {
                self.testing = true;
                self.held_since.clear();
                self.ignored = self.last.clone();
                None
            }
            Tile::Saves | Tile::States => {
                let states = tiles[at] == Tile::States;
                self.browse = Some(Browse {
                    listed: Listed::Loading,
                    selected: 0,
                    confirming: false,
                    states,
                });
                Some(if states {
                    Action::ListStates
                } else {
                    Action::ListSaves
                })
            }
            Tile::Section(n) => {
                self.settings.open_section(n);
                None
            }
            Tile::Back | Tile::Exit => {
                self.confirming = true;
                None
            }
        }
    }

    /// On the game's controller: the cursor walks its controls; up and down
    /// leave it only from the whole drawing, back to Change bindings.
    fn tester_tick(
        &mut self,
        pressed: &Pressed,
        down: &BTreeSet<String>,
        way: Option<Way>,
    ) -> Option<Action> {
        let leave = match way {
            Some(Way::Up | Way::Down) if self.hover == Hover::Whole => true,
            Some(way) => {
                let was = self.hover;
                self.hover = hover::step(&self.targets, self.hover, way);
                if self.hover != was {
                    self.y_armed = false;
                }
                false
            }
            None => pressed.any(&["b"]),
        };
        if leave {
            self.stop = Stop::Tile(self.tile_at);
            self.hover = Hover::Whole;
            self.y_armed = false;
            return None;
        }
        if pressed.any(&["x"]) {
            if self.offer_defaults && self.hover == Hover::Whole {
                self.asking_defaults = true;
            }
            return Some(Action::Forget {
                player: self.owner,
                control: self.hover.control(),
            });
        }
        // Y fires when let go, so the press is over before danstick listens
        // for the input to add.
        if pressed.any(&["y"]) && self.hover != Hover::Whole {
            self.y_armed = true;
        } else if self.y_armed && !down.contains("y") {
            self.y_armed = false;
            if let Some(control) = self.hover.control() {
                self.done = true;
                return Some(Action::Bind {
                    player: self.owner,
                    control,
                    add: true,
                });
            }
        }
        if pressed.any(&["a"]) {
            self.done = true;
            return Some(match self.hover {
                Hover::Whole => Action::Rebind(self.owner),
                Hover::Control(control) => Action::Bind {
                    player: self.owner,
                    control,
                    add: false,
                },
            });
        }
        None
    }

    /// The saves list or the slots: up and down choose, B steps back. On the
    /// saves A asks and A again loads; on the slots A saves and Y loads.
    fn browse_tick(&mut self, pressed: &Pressed) -> Option<Action> {
        let loadable_slots = self.loadable_slots;
        let browse = self.browse.as_mut()?;
        if pressed.any(&["b"]) {
            if browse.confirming {
                browse.confirming = false;
            } else {
                self.browse = None;
            }
            return None;
        }
        let Listed::Ready(count) = browse.listed else {
            return None;
        };
        if count == 0 {
            return None;
        }
        if browse.confirming {
            if pressed.any(&["a"]) {
                self.done = true;
                return Some(Action::Load(browse.selected));
            }
            return None;
        }
        if pressed.any(&DOWN) {
            browse.selected = (browse.selected + 1).min(count - 1);
        } else if pressed.any(&UP) {
            browse.selected = browse.selected.saturating_sub(1);
        } else if pressed.any(&["a"]) {
            if !browse.states {
                browse.confirming = true;
                return None;
            }
            self.done = true;
            return Some(Action::State {
                at: browse.selected,
                save: true,
            });
        } else if browse.states && pressed.any(&["y"]) && loadable_slots & (1 << browse.selected.min(63)) != 0
        {
            self.done = true;
            return Some(Action::State {
                at: browse.selected,
                save: false,
            });
        }
        None
    }

    /// An open settings section: its own presses, B back to the tiles.
    fn settings_tick(&mut self, pressed: &Pressed, now: f64) -> Option<Action> {
        let edges = Edges {
            up: pressed.any(&UP),
            down: pressed.any(&DOWN),
            left: pressed.any(&LEFT),
            right: pressed.any(&RIGHT),
            a: pressed.any(&["a"]),
            x: pressed.any(&["x"]),
            b: pressed.any(&["b"]),
        };
        match self.settings.tick(edges, now)? {
            Ask::Apply { id, value } => Some(Action::Setting { id, value }),
            Ask::Leave => None,
        }
    }

    /// The owner's buttons are theirs to try: nothing drives the menu until
    /// one control has been held for [`TEST_EXIT_SECONDS`].
    fn test(&mut self, down: &BTreeSet<String>, now: f64) {
        self.ignored.retain(|control| down.contains(control));
        self.held_since.retain(|control, _| down.contains(control));
        for control in down.iter().filter(|c| !self.ignored.contains(*c)) {
            self.held_since.entry(control.clone()).or_insert(now);
        }
        if self.test_fill(now) >= 1.0 {
            self.testing = false;
            self.held_since.clear();
            // What was held to stop presses nothing after it.
            self.ignored = down.clone();
        }
        self.last = down.clone();
    }

    /// 0..1 through the longest hold while testing.
    fn test_fill(&self, now: f64) -> f32 {
        self.held_since
            .values()
            .map(|since| ((now - since) / TEST_EXIT_SECONDS).clamp(0.0, 1.0) as f32)
            .fold(0.0, f32::max)
    }

    /// The question after a whole reset: A puts the port's mapping back,
    /// anything else leaves it.
    fn defaults_tick(&mut self, pressed: &Pressed) -> Option<Action> {
        if pressed.0.is_empty() {
            return None;
        }
        self.asking_defaults = false;
        if pressed.any(&["a"]) {
            self.done = true;
            return Some(Action::Defaults);
        }
        None
    }

    pub fn view(&self, now: f64) -> View {
        View {
            owner: self.owner,
            rows: self.rows.clone(),
            guest: self.guest_at(),
            focus: self.focus(),
            b_fill: if self.testing { self.test_fill(now) } else { 0.0 },
            testing: self.testing,
            confirming: self.confirming,
            saves_row: self.offer_saves,
            states_row: self.offer_states,
            settings: self.settings.clone(),
            back_row: self.offer_back,
            saves: self.browse,
            hover: self.hover.control(),
            notice: self.notice_until.is_some_and(|until| now < until),
            asking_defaults: self.asking_defaults,
            configure: self.configure.clone().map(|mut screen| {
                screen.unanswered = screen.late(now);
                screen
            }),
        }
    }
}

/// The controls that went down in one frame.
struct Pressed(BTreeSet<String>);

impl Pressed {
    fn any(&self, names: &[&str]) -> bool {
        names.iter().any(|name| self.0.contains(*name))
    }
}

/// The owner of a menu opened on a pad that holds no seat.
pub const GUEST: i32 = -1;

#[derive(Debug, Clone, PartialEq)]
struct Guest {
    node: String,
    icon: u8,
    at: Option<usize>,
}

/// The seats as a line: at most `SEATS_MAX`, ending at the last seated
/// controller, so where each stands is its player number.
fn line(rows: Vec<Row>) -> Vec<Row> {
    let mut rows: Vec<Row> = rows.into_iter().take(SEATS_MAX).collect();
    while rows.last().is_some_and(|row| row.icon.is_none()) {
        rows.pop();
    }
    rows
}

/// The controls danstick reports for a held player (its `focus` events), for
/// the menu to read instead of the clone the game is also reading. Empty until
/// danstick says anything -- an older daemon never will, and the loop reads
/// the clone as well, so the menu works either way.
#[derive(Debug, Clone, Default)]
pub struct Focused {
    pub player: i32,
    pub down: BTreeSet<String>,
    /// Left stick x, y, right stick x, y: -1..1, y down.
    pub sticks: [f32; 4],
    /// danstick said it does not know `focus`: it is not asked again.
    pub refused: bool,
}

impl Focused {
    /// What `owner` has down, as danstick says; nothing for anybody else.
    pub fn of(&self, owner: i32) -> BTreeSet<String> {
        if self.player == owner {
            self.down.clone()
        } else {
            BTreeSet::new()
        }
    }

    /// `owner`'s pad as the controller test draws it.
    pub fn held(&self, owner: i32) -> crate::pressing::Held {
        crate::pressing::Held {
            controls: self.of(owner),
            sticks: if self.player == owner {
                self.sticks
            } else {
                [0.0; 4]
            },
        }
    }

    pub fn clear(&mut self) {
        self.down.clear();
        self.sticks = [0.0; 4];
    }
}

impl crate::events::Listen for Focused {
    fn apply(&mut self, event: &crate::events::Event) {
        if event.refuses("focus") {
            self.refused = true;
        }
        // A stick is said as its axes; the menu steps on its directions, as
        // a clone's stick reads (pressing.rs's AXIS_ON).
        if let crate::events::Event::FocusStick { player, stick, x, y } = event {
            if *player != self.player {
                self.player = *player;
                self.clear();
            }
            let at = if stick == "right" { 2 } else { 0 };
            self.sticks[at] = *x;
            self.sticks[at + 1] = *y;
            let on = crate::pressing::AXIS_ON;
            let ways = [
                ("left", *x <= -on),
                ("right", *x >= on),
                ("up", *y <= -on),
                ("down", *y >= on),
            ];
            for (way, pushed) in ways {
                let control = format!("{stick}stick_{way}");
                if pushed {
                    self.down.insert(control);
                } else {
                    self.down.remove(&control);
                }
            }
        }
        if let crate::events::Event::Focus {
            player,
            control,
            down,
        } = event
        {
            if *player != self.player {
                self.player = *player;
                self.clear();
            }
            if *down {
                self.down.insert(control.clone());
            } else {
                self.down.remove(control);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::events::Listen;

    fn held(names: &[&str]) -> BTreeSet<String> {
        names.iter().map(|n| n.to_string()).collect()
    }

    fn room(seated: usize, slots: usize) -> Vec<Row> {
        (0..slots)
            .map(|at| Row {
                icon: (at < seated).then_some(at as u8),
                off: false,
                rumble_off: false,
            })
            .collect()
    }

    /// Feed `names` held from `from` to `to` in 50 ms steps; the actions.
    fn hold(menu: &mut Menu, names: &[&str], from: f64, to: f64) -> Vec<Action> {
        let mut out = Vec::new();
        let mut t = from;
        while t <= to + 1e-9 {
            out.extend(menu.tick(&held(names), t));
            t += 0.05;
        }
        out
    }

    /// A press and its release; what the press did.
    fn press(menu: &mut Menu, name: &str, at: f64) -> Option<Action> {
        let action = menu.tick(&held(&[name]), at);
        assert_eq!(menu.tick(&held(&[]), at + 0.02), None, "a release does nothing");
        action
    }

    fn tap(menu: &mut Menu, name: &str, at: f64) {
        press(menu, name, at);
    }

    const CHORD: [&str; 3] = ["back", "leftshoulder", "rightshoulder"];

    /// Opened on two seats of four by `owner`, the chord let go.
    fn opened(owner: i32) -> Menu {
        let mut menu = Menu::open(owner, room(2, 4), &held(&CHORD));
        assert_eq!(menu.tick(&held(&[]), 0.0), None);
        menu
    }

    /// The focus of the tile at `at`, with two seats in the line.
    fn tile(at: usize) -> usize {
        3 + at
    }

    // --- the grid ----------------------------------------------------------------

    #[test]
    fn the_tiles_are_the_two_about_buttons_then_what_the_game_has_then_the_ways_out() {
        assert_eq!(
            tiles(false, true, true, 2, true),
            vec![
                Tile::Bindings,
                Tile::Try,
                Tile::Saves,
                Tile::States,
                Tile::Section(0),
                Tile::Section(1),
                Tile::Back,
                Tile::Exit
            ]
        );
        assert_eq!(
            tiles(false, false, false, 0, false),
            vec![Tile::Bindings, Tile::Try, Tile::Exit]
        );
        assert_eq!(
            tiles(true, false, false, 0, false),
            vec![Tile::Exit],
            "a pad with no seat has no walk"
        );
    }

    #[test]
    fn the_grid_is_walked_three_to_a_row_and_up_from_the_top_row_leaves_it() {
        assert_eq!(grid_step(0, 5, Way::Right), Some(1));
        assert_eq!(
            grid_step(2, 5, Way::Right),
            Some(2),
            "no wrapping onto the next row"
        );
        assert_eq!(grid_step(4, 5, Way::Right), Some(4), "nor past the last tile");
        assert_eq!(grid_step(0, 5, Way::Left), Some(0));
        assert_eq!(grid_step(1, 5, Way::Down), Some(4));
        assert_eq!(
            grid_step(2, 5, Way::Down),
            Some(4),
            "onto a short row's last tile"
        );
        assert_eq!(grid_step(3, 5, Way::Down), Some(3), "the bottom row stays");
        assert_eq!(grid_step(4, 5, Way::Up), Some(1));
        assert_eq!(grid_step(1, 5, Way::Up), None);
    }

    #[test]
    fn it_opens_on_change_bindings_and_the_chords_own_buttons_are_not_presses() {
        let mut menu = Menu::open(
            1,
            room(2, 4),
            &held(&["back", "leftshoulder", "rightshoulder", "a"]),
        );
        assert_eq!(menu.view(0.0).focus, tile(0));
        assert_eq!(
            menu.tick(&held(&["a"]), 0.1),
            None,
            "the A held through the chord"
        );
        assert_eq!(menu.view(0.1).focus, tile(0));
        menu.tick(&held(&[]), 0.2);
        assert_eq!(press(&mut menu, "a", 0.3), None);
        assert_eq!(menu.view(0.4).focus, 2, "a fresh A opens the tile");
    }

    #[test]
    fn up_from_the_grid_is_the_owners_seat_and_down_comes_back_to_the_same_tile() {
        let mut menu = opened(2).with_back();
        tap(&mut menu, "dpright", 0.1);
        assert_eq!(menu.view(0.1).focus, tile(1));
        tap(&mut menu, "dpup", 0.2);
        assert_eq!(menu.view(0.2).focus, 1, "seat two");
        tap(&mut menu, "dpleft", 0.3);
        assert_eq!(menu.view(0.3).focus, 0);
        tap(&mut menu, "dpdown", 0.4);
        assert_eq!(menu.view(0.4).focus, tile(1), "back on Try buttons");
        tap(&mut menu, "dpdown", 0.5);
        assert_eq!(menu.view(0.5).focus, tile(3), "Exit, under Try");
    }

    #[test]
    fn b_closes_the_menu_from_the_tiles_and_from_the_seats_at_once() {
        let mut menu = opened(1);
        assert_eq!(press(&mut menu, "b", 0.1), Some(Action::Close));
        let mut menu = opened(1);
        tap(&mut menu, "dpup", 0.1);
        assert_eq!(press(&mut menu, "b", 0.2), Some(Action::Close));
    }

    // --- Exit and Back --------------------------------------------------------------

    fn on_exit(menu: &mut Menu, back: bool) {
        // Bindings, Try, [Back,] Exit: the last tile of the row.
        for t in [0.05, 0.1, 0.15] {
            tap(menu, "dpright", t);
        }
        let last = if back { 3 } else { 2 };
        assert_eq!(menu.view(0.2).focus, tile(last.min(2)));
        if back {
            tap(menu, "dpdown", 0.2);
            assert_eq!(menu.view(0.2).focus, tile(3));
        }
    }

    #[test]
    fn exit_asks_and_a_second_a_exits() {
        let mut menu = opened(1);
        on_exit(&mut menu, false);
        assert_eq!(press(&mut menu, "a", 0.3), None);
        assert!(menu.view(0.3).confirming);
        assert_eq!(press(&mut menu, "a", 0.4), Some(Action::Exit));
    }

    #[test]
    fn anything_but_a_after_exit_is_a_no_and_does_nothing_else() {
        let mut menu = opened(1);
        on_exit(&mut menu, false);
        tap(&mut menu, "a", 0.3);
        assert_eq!(press(&mut menu, "b", 0.4), None, "B answers, and does not close");
        assert!(!menu.view(0.4).confirming);
        tap(&mut menu, "a", 0.5);
        assert_eq!(press(&mut menu, "dpleft", 0.6), None);
        assert_eq!(menu.view(0.6).focus, tile(2), "nor move");
    }

    #[test]
    fn back_to_gotg_is_a_tile_only_when_a_picker_waits_and_asks_like_exit() {
        assert!(!opened(1).view(0.0).back_row);
        let mut menu = opened(1).with_back();
        assert!(menu.view(0.0).back_row);
        tap(&mut menu, "dpright", 0.05);
        tap(&mut menu, "dpright", 0.1);
        assert_eq!(press(&mut menu, "a", 0.2), None, "Back, third in the row");
        assert_eq!(press(&mut menu, "a", 0.3), Some(Action::Back));
        let mut menu = opened(1).with_back();
        on_exit(&mut menu, true);
        tap(&mut menu, "a", 0.3);
        assert_eq!(
            press(&mut menu, "a", 0.4),
            Some(Action::Exit),
            "Exit under it still exits"
        );
    }

    // --- the seats ---------------------------------------------------------------------

    fn on_seat(owner: i32) -> Menu {
        let mut menu = opened(owner);
        tap(&mut menu, "dpup", 0.05);
        assert_eq!(menu.view(0.05).focus, owner as usize - 1);
        menu
    }

    #[test]
    fn a_on_a_seated_controller_rebinds_it() {
        let mut menu = on_seat(1);
        tap(&mut menu, "dpright", 0.1);
        assert_eq!(menu.tick(&held(&["a"]), 0.2), Some(Action::Rebind(2)));
    }

    #[test]
    fn the_line_ends_at_the_last_seated_controller() {
        let mut menu = on_seat(1);
        assert_eq!(menu.view(0.1).rows.len(), 2);
        for t in [0.1, 0.2, 0.3] {
            tap(&mut menu, "dpright", t);
        }
        assert_eq!(menu.view(0.4).focus, 1, "no further than seat two");
    }

    #[test]
    fn the_shoulders_carry_a_controller_one_seat_over_and_the_cursor_goes_with_it() {
        let mut menu = on_seat(1);
        assert_eq!(
            press(&mut menu, "leftshoulder", 0.1),
            None,
            "seat one is the first"
        );
        assert_eq!(
            press(&mut menu, "rightshoulder", 0.2),
            Some(Action::Move { player: 1, to: 2 })
        );
        assert_eq!(menu.view(0.3).focus, 1);
        assert_eq!(
            press(&mut menu, "rightshoulder", 0.3),
            None,
            "seat two is the last"
        );
        assert_eq!(
            press(&mut menu, "leftshoulder", 0.4),
            Some(Action::Move { player: 2, to: 1 })
        );
    }

    #[test]
    fn x_takes_a_controller_out_of_its_seat_and_y_switches_its_port() {
        let mut menu = on_seat(1);
        assert_eq!(menu.tick(&held(&["x"]), 0.1), Some(Action::Remove(1)));
        assert_eq!(menu.tick(&held(&["x"]), 0.15), None, "a press, not a repeat");
        menu.tick(&held(&[]), 0.2);
        assert_eq!(
            press(&mut menu, "y", 0.3),
            Some(Action::Port {
                player: 1,
                open: false
            })
        );
        let mut rows = room(2, 4);
        rows[0].off = true;
        menu.seats(rows);
        assert_eq!(
            press(&mut menu, "y", 0.4),
            Some(Action::Port {
                player: 1,
                open: true
            })
        );
    }

    #[test]
    fn an_empty_seat_does_nothing() {
        let gap = vec![
            Row {
                icon: Some(0),
                off: false,
                rumble_off: false,
            },
            Row::default(),
            Row {
                icon: Some(1),
                off: false,
                rumble_off: false,
            },
        ];
        let mut menu = Menu::open(1, gap, &held(&[])).with_configure(21, false);
        tap(&mut menu, "dpup", 0.05);
        tap(&mut menu, "dpright", 0.1);
        for (at, name) in ["a", "x", "y", "start", "rightshoulder"].into_iter().enumerate() {
            assert_eq!(press(&mut menu, name, 0.2 + at as f64 * 0.1), None, "{name}");
        }
    }

    // --- Configure ----------------------------------------------------------------

    fn configuring(owner: i32, seat: i32) -> Menu {
        let mut menu = on_seat(owner).with_configure(21, true);
        for _ in owner..seat {
            tap(&mut menu, "dpright", 0.05);
        }
        assert_eq!(
            menu.tick(&held(&["start"]), 0.1),
            Some(Action::ListBindings {
                player: seat,
                filed: Filed::InPlay
            })
        );
        menu.tick(&held(&[]), 0.12);
        menu
    }

    #[test]
    fn start_on_a_seat_opens_configure_for_that_seat_and_asks_what_it_has_bound() {
        let menu = configuring(1, 2);
        let screen = menu.view(0.2).configure.expect("configure open");
        assert_eq!((screen.player, screen.controls, screen.selected), (2, 21, 0));
    }

    #[test]
    fn start_with_no_controls_described_opens_nothing() {
        let mut bare = on_seat(1);
        assert_eq!(bare.tick(&held(&["start"]), 0.1), None);
    }

    #[test]
    fn configure_walks_resets_and_adds_for_the_seat_not_the_owner() {
        let mut menu = configuring(1, 2);
        tap(&mut menu, "dpdown", 0.2);
        assert_eq!(
            menu.tick(&held(&["x"]), 0.3),
            Some(Action::ConfigureForget {
                player: 2,
                control: 1,
                filed: Filed::InPlay
            })
        );
        menu.tick(&held(&[]), 0.32);
        assert_eq!(
            menu.tick(&held(&["a"]), 0.4),
            Some(Action::ConfigureBind {
                player: 2,
                control: 1,
                add: false,
                filed: Filed::InPlay
            })
        );
        assert_eq!(menu.tick(&held(&[]), 0.5), None, "a walk ends the menu's turn");
    }

    #[test]
    fn a_shoulder_files_for_this_game_and_b_goes_back_to_the_line() {
        let mut menu = configuring(1, 1);
        assert_eq!(
            menu.tick(&held(&["rightshoulder"]), 0.2),
            Some(Action::ListBindings {
                player: 1,
                filed: Filed::Game
            })
        );
        menu.tick(&held(&[]), 0.22);
        assert_eq!(menu.tick(&held(&["b"]), 0.3), None);
        menu.tick(&held(&[]), 0.32);
        assert!(menu.view(0.4).configure.is_none());
        assert_eq!(menu.view(0.4).focus, 0, "back on the seat");
    }

    #[test]
    fn danstick_s_answer_reaches_the_open_screen_only_for_its_seat() {
        let mut menu = configuring(1, 2);
        menu.bindings_listed(Bound {
            player: 1,
            ..Bound::default()
        });
        assert!(menu.view(0.2).configure.and_then(|c| c.listing).is_none());
        menu.bindings_listed(Bound {
            player: 2,
            ..Bound::default()
        });
        assert!(menu.view(0.2).configure.and_then(|c| c.listing).is_some());
    }

    // --- Change bindings: the game's controller -----------------------------------

    fn face() -> Vec<Target> {
        [
            (0, 0.8, 0.6),
            (1, 0.9, 0.5),
            (2, 0.2, 0.4),
            (3, 0.2, 0.6),
            (4, 0.1, 0.5),
            (5, 0.3, 0.5),
        ]
        .into_iter()
        .map(|(control, x, y)| Target { control, at: (x, y) })
        .collect()
    }

    fn on_tester(owner: i32) -> Menu {
        let mut menu = opened(owner).with_targets(face());
        assert_eq!(press(&mut menu, "a", 0.05), None);
        let view = menu.view(0.05);
        assert_eq!((view.focus, view.hover), (2, None), "the whole controller");
        menu
    }

    #[test]
    fn on_the_whole_controller_a_walks_every_button_of_the_owners_pad() {
        let mut menu = on_tester(2);
        assert_eq!(menu.tick(&held(&["a"]), 0.1), Some(Action::Rebind(2)));
        assert_eq!(menu.tick(&held(&[]), 0.2), None, "and the menu is done");
    }

    #[test]
    fn b_or_up_from_the_whole_controller_goes_back_to_change_bindings() {
        let mut menu = on_tester(1);
        assert_eq!(
            press(&mut menu, "b", 0.1),
            None,
            "B steps back, it does not close"
        );
        assert_eq!(menu.view(0.1).focus, tile(0));
        tap(&mut menu, "a", 0.2);
        tap(&mut menu, "dpup", 0.3);
        assert_eq!(menu.view(0.3).focus, tile(0));
    }

    #[test]
    fn a_button_hovered_takes_a_as_a_rebind_of_that_button_only() {
        let mut menu = on_tester(1);
        tap(&mut menu, "dpright", 0.1);
        let hovered = menu.view(0.1).hover.expect("a button hovered");
        assert_eq!(
            menu.tick(&held(&["a"]), 0.2),
            Some(Action::Bind {
                player: 1,
                control: hovered,
                add: false
            })
        );
    }

    #[test]
    fn y_on_a_hovered_button_adds_an_input_to_it_once_let_go() {
        let mut menu = on_tester(1);
        tap(&mut menu, "dpright", 0.1);
        let hovered = menu.view(0.1).hover.expect("a button hovered");
        assert_eq!(menu.tick(&held(&["y"]), 0.2), None, "not while it is down");
        assert_eq!(
            menu.tick(&held(&[]), 0.3),
            Some(Action::Bind {
                player: 1,
                control: hovered,
                add: true
            })
        );
    }

    #[test]
    fn x_resets_the_hovered_button_or_the_whole_walk_and_the_menu_stays_down() {
        let mut menu = on_tester(1);
        assert_eq!(
            press(&mut menu, "x", 0.1),
            Some(Action::Forget {
                player: 1,
                control: None
            })
        );
        tap(&mut menu, "dpright", 0.2);
        let hovered = menu.view(0.2).hover;
        assert_eq!(
            press(&mut menu, "x", 0.3),
            Some(Action::Forget {
                player: 1,
                control: hovered
            })
        );
        assert!(!menu.view(0.4).asking_defaults, "off a port, nothing is asked");
    }

    #[test]
    fn over_a_port_a_whole_reset_asks_and_a_puts_its_mapping_back() {
        let mut menu = on_tester(1).with_defaults();
        tap(&mut menu, "x", 0.1);
        assert!(menu.view(0.1).asking_defaults);
        assert_eq!(press(&mut menu, "a", 0.2), Some(Action::Defaults));
    }

    #[test]
    fn b_answers_no_and_does_not_close() {
        let mut menu = on_tester(1).with_defaults();
        tap(&mut menu, "x", 0.1);
        assert_eq!(press(&mut menu, "b", 0.2), None);
        assert!(!menu.view(0.2).asking_defaults);
        assert_eq!(menu.view(0.2).focus, 2, "still on the controller");
    }

    #[test]
    fn up_and_down_on_a_button_move_between_buttons_and_left_and_right_never_leave() {
        let mut menu = on_tester(1);
        tap(&mut menu, "dpleft", 0.1);
        assert!(menu.view(0.1).hover.is_some());
        tap(&mut menu, "dpdown", 0.2);
        assert_eq!(menu.view(0.2).focus, 2, "a button's down stays on the drawing");
    }

    #[test]
    fn a_refused_reset_is_said_for_two_seconds() {
        let mut menu = on_tester(1);
        menu.refused_reset(1.0);
        assert!(menu.view(2.9).notice);
        assert!(!menu.view(3.1).notice);
    }

    // --- Try buttons ------------------------------------------------------------------

    fn trying() -> Menu {
        let mut menu = opened(1);
        tap(&mut menu, "dpright", 0.05);
        assert_eq!(press(&mut menu, "a", 0.1), None);
        assert!(menu.view(0.2).testing);
        menu
    }

    #[test]
    fn trying_buttons_reads_nothing_until_one_is_held_for_a_second() {
        let mut menu = trying();
        for (at, name) in ["b", "a", "dpup", "x"].into_iter().enumerate() {
            assert_eq!(press(&mut menu, name, 0.3 + at as f64 * 0.1), None, "{name}");
        }
        assert!(hold(&mut menu, &["rightshoulder"], 1.0, 1.9).is_empty());
        assert!(menu.view(1.9).testing, "nine tenths of a second is still trying");
        assert!(menu.view(1.9).b_fill > 0.8);
        menu.tick(&held(&[]), 2.0);
        assert!(hold(&mut menu, &["a"], 2.1, 3.15).is_empty());
        assert!(!menu.view(3.2).testing, "a second of A gives the menu back");
        assert_eq!(menu.view(3.2).focus, tile(1));
        assert_eq!(
            menu.tick(&held(&["a"]), 3.3),
            None,
            "the A that stopped it is not a press"
        );
    }

    #[test]
    fn a_hold_in_the_test_is_of_one_control_and_starts_over_when_let_go() {
        let mut menu = trying();
        hold(&mut menu, &["a"], 0.3, 1.0);
        menu.tick(&held(&[]), 1.05);
        hold(&mut menu, &["b"], 1.1, 1.8);
        assert!(menu.view(1.8).testing);
    }

    // --- loading a save ------------------------------------------------------

    fn with_saves() -> Menu {
        let mut menu = opened(1).with_saves();
        // Bindings, Try, Load a save.
        tap(&mut menu, "dpright", 0.05);
        tap(&mut menu, "dpright", 0.1);
        menu
    }

    fn browsing(count: usize) -> Menu {
        let mut menu = with_saves();
        assert_eq!(press(&mut menu, "a", 0.15), Some(Action::ListSaves));
        menu.saves_listed(Some(count));
        menu
    }

    #[test]
    fn the_saves_tile_lists_them_and_shows_them_loading() {
        assert!(!opened(1).view(0.0).saves_row);
        let mut menu = with_saves();
        assert_eq!(menu.view(0.12).focus, tile(2));
        assert_eq!(press(&mut menu, "a", 0.15), Some(Action::ListSaves));
        let browse = menu.view(0.2).saves.expect("open");
        assert_eq!((browse.listed, browse.states), (Listed::Loading, false));
    }

    #[test]
    fn up_and_down_walk_the_saves_and_stop_at_the_ends() {
        let mut menu = browsing(3);
        for t in [0.3, 0.4, 0.5] {
            tap(&mut menu, "dpdown", t);
        }
        assert_eq!(menu.view(0.6).saves.expect("open").selected, 2);
        tap(&mut menu, "dpup", 0.7);
        assert_eq!(menu.view(0.8).saves.expect("open").selected, 1);
    }

    #[test]
    fn a_asks_first_and_a_again_loads() {
        let mut menu = browsing(3);
        tap(&mut menu, "dpdown", 0.3);
        assert_eq!(press(&mut menu, "a", 0.4), None);
        assert!(menu.view(0.5).saves.expect("open").confirming);
        assert_eq!(press(&mut menu, "a", 0.6), Some(Action::Load(1)));
    }

    #[test]
    fn b_steps_back_from_the_prompt_then_from_the_list_and_never_closes() {
        let mut menu = browsing(3);
        tap(&mut menu, "a", 0.3);
        assert_eq!(press(&mut menu, "b", 0.4), None);
        assert!(!menu.view(0.5).saves.expect("open").confirming);
        assert_eq!(press(&mut menu, "b", 0.6), None);
        assert!(menu.view(0.7).saves.is_none());
        assert_eq!(menu.view(0.7).focus, tile(2), "back on the tile");
    }

    #[test]
    fn nothing_to_load_while_the_list_is_loading_failed_or_empty() {
        let mut menu = with_saves();
        tap(&mut menu, "a", 0.15);
        assert_eq!(press(&mut menu, "a", 0.3), None, "loading");
        menu.saves_listed(None);
        assert_eq!(menu.view(0.4).saves.expect("open").listed, Listed::Failed);
        assert_eq!(press(&mut menu, "a", 0.5), None);
        menu.saves_listed(Some(0));
        assert_eq!(press(&mut menu, "a", 0.6), None);
    }

    // --- save states -----------------------------------------------------------------

    fn slots(count: usize, present: u64) -> Menu {
        let mut menu = opened(1).with_states();
        tap(&mut menu, "dpright", 0.05);
        tap(&mut menu, "dpright", 0.1);
        assert_eq!(press(&mut menu, "a", 0.15), Some(Action::ListStates));
        menu.states_listed(Some((count, present)));
        menu
    }

    #[test]
    fn a_saves_into_a_slot_and_y_loads_one_that_holds_a_state() {
        let mut menu = slots(3, 0b010);
        assert_eq!(press(&mut menu, "y", 0.3), None, "slot one is empty");
        tap(&mut menu, "dpdown", 0.4);
        assert_eq!(
            press(&mut menu, "y", 0.5),
            Some(Action::State { at: 1, save: false })
        );
        let mut menu = slots(3, 0);
        assert_eq!(
            press(&mut menu, "a", 0.3),
            Some(Action::State { at: 0, save: true })
        );
    }

    #[test]
    fn an_answer_for_the_other_list_is_ignored() {
        let mut menu = slots(3, 0);
        menu.saves_listed(Some(7));
        assert_eq!(menu.view(0.3).saves.expect("open").listed, Listed::Ready(3));
    }

    // --- settings ----------------------------------------------------------------

    fn with_video(menu: Menu) -> Menu {
        let table =
            crate::settings::Table::parse(include_str!("../tests/settings-table.json")).expect("table");
        let resolved = crate::settings::resolve(
            &table,
            &serde_json::json!({}),
            &crate::settings::Scope {
                machine: "deck-handheld".into(),
                console: "gb".into(),
                game: "x".into(),
            },
        );
        let session = crate::settings::Session {
            gamescope: true,
            ..Default::default()
        };
        menu.with_settings(Settings::new(&table, session, &resolved))
    }

    #[test]
    fn a_section_tile_opens_and_a_choice_is_applied_with_the_menu_still_down() {
        let mut menu = with_video(opened(1));
        // Bindings, Try, Video; Exit on the next row.
        tap(&mut menu, "dpright", 0.1);
        tap(&mut menu, "dpright", 0.2);
        assert_eq!(menu.view(0.2).focus, tile(2));
        tap(&mut menu, "dpdown", 0.25);
        assert_eq!(menu.view(0.25).focus, tile(3), "Exit, under the section");
        tap(&mut menu, "dpup", 0.3);
        assert_eq!(menu.view(0.3).focus, tile(0), "up from Exit is the first column");
        tap(&mut menu, "dpright", 0.35);
        tap(&mut menu, "dpright", 0.4);
        tap(&mut menu, "a", 0.5);
        assert_eq!(menu.view(0.5).settings.open, Some((0, 0)));
        tap(&mut menu, "dpright", 0.6);
        assert_eq!(
            menu.tick(&held(&["a"]), 0.7),
            Some(Action::Setting {
                id: "video.scaler".into(),
                value: "fit".into()
            })
        );
        menu.tick(&held(&[]), 0.72);
        menu.setting_applied("video.scaler", "fit", Some("fit"));
        let line = &menu.view(0.8).settings.sections[0].lines[0];
        assert_eq!((line.now, line.state), (1, crate::settings_menu::State::Now));
        tap(&mut menu, "b", 0.9);
        assert_eq!(menu.view(0.9).settings.open, None, "B steps back to the tiles");
        assert_eq!(menu.view(0.9).focus, tile(2));
        assert!(
            hold(&mut menu, &[], 1.0, 1.5).is_empty(),
            "and the menu stays down"
        );
    }

    // --- a pad with no seat ------------------------------------------------------

    fn guest(rows: Vec<Row>) -> Menu {
        let mut menu = Menu::open_guest(rows, 9, "event9", &held(&CHORD));
        assert_eq!(menu.tick(&held(&[]), 0.0), None);
        menu
    }

    #[test]
    fn a_pad_with_no_seat_is_drawn_in_the_first_free_seat_and_a_takes_it() {
        let mut menu = guest(room(2, 4));
        let view = menu.view(0.1);
        assert_eq!((view.owner, view.guest, view.focus), (GUEST, Some(2), 2));
        assert_eq!(view.rows.len(), 3, "the line ends at the pad in hand");
        assert_eq!(view.rows[2].icon, Some(9), "drawn as its own controller");
        assert_eq!(
            menu.tick(&held(&["a"]), 0.2),
            Some(Action::Seat {
                node: "event9".into()
            })
        );
        assert_eq!(menu.tick(&held(&["a"]), 0.3), None, "one seat asked for, once");
    }

    #[test]
    fn a_pad_with_no_seat_still_moves_and_removes_the_seated() {
        let mut menu = guest(room(2, 4));
        tap(&mut menu, "dpleft", 0.1);
        assert_eq!(press(&mut menu, "x", 0.2), Some(Action::Remove(2)));
        assert_eq!(
            press(&mut menu, "leftshoulder", 0.3),
            Some(Action::Move { player: 2, to: 1 })
        );
    }

    #[test]
    fn the_pad_in_hand_is_not_a_seat_to_remove_or_rebind_and_has_only_the_way_out_below() {
        let mut menu = guest(room(2, 4));
        assert_eq!(press(&mut menu, "x", 0.1), None);
        assert_eq!(press(&mut menu, "y", 0.2), None);
        tap(&mut menu, "dpdown", 0.3);
        assert_eq!(menu.view(0.3).focus, 3 + 1, "Exit, the only tile");
    }

    #[test]
    fn the_pad_in_hand_follows_the_first_free_seat() {
        let mut menu = guest(room(2, 4));
        menu.seats(vec![
            Row {
                icon: Some(0),
                off: false,
                rumble_off: false,
            },
            Row::default(),
            Row {
                icon: Some(2),
                off: false,
                rumble_off: false,
            },
        ]);
        assert_eq!(menu.view(0.1).guest, Some(1));
        menu.seats(room(SEATS_MAX, SEATS_MAX));
        let full = menu.view(0.2);
        assert_eq!(full.guest, None, "no seat free, none offered");
        assert!(full.rows.iter().all(|row| row.icon != Some(9)));
    }

    // --- unseen: the painter has no surface -----------------------------------------

    const EVERY: [&str; 12] = [
        "a",
        "x",
        "y",
        "start",
        "back",
        "dpup",
        "dpdown",
        "dpleft",
        "dpright",
        "leftshoulder",
        "rightshoulder",
        "lefttrigger",
    ];

    /// Everything a person pressing blind might do, from `from`: each control
    /// tapped, held a second, and A held with each direction.
    fn mash(menu: &mut Menu, from: f64) -> Vec<Action> {
        let mut out = Vec::new();
        let mut t = from;
        for name in EVERY {
            out.extend(menu.tick(&held(&[name]), t));
            out.extend(menu.tick(&held(&[]), t + 0.02));
            out.extend(hold(menu, &[name], t + 0.05, t + 1.05));
            out.extend(menu.tick(&held(&[]), t + 1.1));
            for way in ["dpleft", "dpright", "dpup", "dpdown"] {
                out.extend(hold(menu, &["a", way], t + 1.15, t + 1.8));
                out.extend(menu.tick(&held(&[]), t + 1.85));
            }
            t += 2.0;
        }
        out
    }

    #[test]
    fn an_unseen_menu_refuses_every_binding_verb() {
        let on_line = || {
            let mut menu = Menu::open(1, room(3, 4), &held(&[])).with_configure(21, true);
            menu.tick(&held(&[]), 0.0);
            menu
        };
        let on_a_button = || {
            let mut menu = on_tester(1);
            tap(&mut menu, "dpright", 0.1);
            menu
        };
        for (name, mut menu) in [
            ("the line", on_line()),
            ("the whole controller", on_tester(1)),
            ("one button", on_a_button()),
            ("configure", configuring(1, 2)),
        ] {
            menu.seen(false);
            assert_eq!(
                mash(&mut menu, 1.0),
                [],
                "{name}: no walk, add, reset, move or unseat"
            );
            menu.seen(true);
            assert!(
                !mash(&mut menu, 100.0).is_empty(),
                "{name}: the same presses do something once it is seen"
            );
        }
    }

    #[test]
    fn b_still_steps_back_and_closes_an_unseen_menu() {
        let mut menu = on_tester(1);
        menu.seen(false);
        assert_eq!(
            press(&mut menu, "b", 0.2),
            None,
            "off the controller, onto the tiles"
        );
        assert_eq!(press(&mut menu, "b", 0.3), Some(Action::Close));
    }

    #[test]
    fn a_button_held_while_unseen_waits_to_be_let_go_once_seen() {
        let mut menu = on_tester(2);
        menu.seen(false);
        assert_eq!(menu.tick(&held(&["a"]), 0.2), None);
        menu.seen(true);
        assert_eq!(menu.tick(&held(&["a"]), 0.3), None, "still the unseen press");
        assert_eq!(menu.tick(&held(&[]), 0.4), None);
        assert_eq!(menu.tick(&held(&["a"]), 0.5), Some(Action::Rebind(2)));
    }

    // --- the owner's pad going away ------------------------------------------------

    #[test]
    fn a_menu_whose_pad_went_away_closes_itself() {
        let mut menu = opened(1);
        assert_eq!(menu.tick(&held(&[]), 0.1), None);
        menu.seats(room(0, 4));
        assert_eq!(menu.tick(&held(&[]), 0.2), Some(Action::Close));
        assert_eq!(menu.tick(&held(&["a"]), 0.3), None, "and stays closed");
    }

    #[test]
    fn a_menu_closes_when_danstick_says_its_pad_went_though_the_seat_is_kept() {
        let mut menu = opened(2);
        menu.pad_gone(1);
        assert_eq!(menu.tick(&held(&[]), 0.1), None, "somebody else's pad");
        menu.pad_gone(2);
        assert_eq!(menu.tick(&held(&[]), 0.2), Some(Action::Close));
    }

    #[test]
    fn a_seat_not_yet_reported_is_not_a_pad_gone() {
        // Opened before danstick's first `state` says who is seated: nothing
        // was ever seen there, so nothing has gone.
        let mut menu = Menu::open(1, room(0, 4), &held(&[]));
        assert_eq!(menu.tick(&held(&[]), 0.1), None);
        menu.seats(room(1, 4));
        menu.seats(room(1, 4));
        assert_eq!(menu.tick(&held(&[]), 0.2), None);
    }

    #[test]
    fn danstick_saying_a_stick_as_axes_is_a_direction_the_menu_steps_on() {
        use crate::events::Event;
        let mut focused = Focused::default();
        let stick = |y: f32| Event::FocusStick {
            player: 1,
            stick: "left".into(),
            x: 0.0,
            y,
        };
        focused.apply(&stick(0.9));
        assert!(focused.of(1).contains("leftstick_down"));
        assert_eq!(
            focused.held(1).sticks,
            [0.0, 0.9, 0.0, 0.0],
            "and where, for the test's dot"
        );
        assert!(focused.of(2).is_empty(), "only the player it is about");
        focused.apply(&stick(0.1));
        assert!(focused.of(1).is_empty(), "back in the middle is let go");
    }

    #[test]
    fn select_switches_a_seats_rumble_off_and_back_on() {
        let mut menu = on_seat(1);
        assert_eq!(
            menu.tick(&held(&["back"]), 0.1),
            Some(Action::Rumble { player: 1, on: false })
        );
        assert_eq!(menu.tick(&held(&["back"]), 0.15), None, "a press, not a repeat");
        menu.tick(&held(&[]), 0.2);
        let mut rows = room(2, 4);
        rows[0].rumble_off = true;
        menu.seats(rows);
        assert_eq!(
            menu.tick(&held(&["back"]), 0.3),
            Some(Action::Rumble { player: 1, on: true }),
            "a seat with rumble off is switched back on"
        );
    }
}
