//! What the kill switch tells its painter to draw: one frame of the bar,
//! small enough to cross a pipe in a single atomic write.
//!
//! The drawing is a separate process. The kill switch's loop is the one thing
//! that must keep running while a game is hung -- it is what stops the game --
//! and drawing means talking to a compositor: a round trip, a present that
//! waits for the panel, a connect. Any of those can stall, and a stall in the
//! same loop was a kill chord that did nothing. So the kill switch keeps the
//! chord, danstick's socket and every decision, and hands the painter only this.
//! A painter that hangs misses frames; the kill switch does not notice.
//!
//! Encoded field by field in native byte order: both ends are this binary.

use crate::menu::{Browse, Listed};
use crate::pairing::{HOLDS_MAX, Hold, JOINED_MAX, Shown};
use crate::settings_menu::{self, LINES_MAX, SECTIONS_MAX, Settings, State};
use crate::stream::{self, Preset};

/// "GOSV", so a torn or foreign read is refused.
pub const MAGIC: u32 = 0x5653_4f47;

/// Bytes on the pipe: seven words, the five arrays a word per entry, the
/// rebind's thirteen words, the menu's, one for what the bar is saying, two
/// for back buttons (danstick#9), the Stream section's and the settings', each
/// added last so the words before them stay put.
pub const SIZE: usize = 4
    * (7 + HOLDS_MAX * 3
        + JOINED_MAX * 2
        + REBIND_WORDS
        + MENU_WORDS
        + 3
        + STREAM_WORDS
        + SETTINGS_WORDS
        + CONFIGURE_WORDS);

/// The section count with the open one, the rows shown, and the open
/// section's lines two to a word.
const SETTINGS_WORDS: usize = 2 + LINES_MAX / 2;

// Past PIPE_BUF a write to the painter can be torn.
const _: () = assert!(SIZE <= 4096);

/// Auto-balance's suggestion, and a stamp of the client's files: the words
/// themselves (the stats, each preset's size) the painter reads there.
const STREAM_WORDS: usize = 2;

/// Owner, rows, focus, carried, two fills, the icons, the off mask (rumble's
/// above it), the console, each seat's presses in two words and sticks in one, testing, the
/// hover and the flags, and the saves list.
const MENU_WORDS: usize = 11 + ROWS_MAX + 2 * ROWS_MAX + ROWS_MAX + SAVES_WORDS;

/// The lists' words are not in the frame: it has room for numbers, not for a
/// dozen machine names and dates, so the painter reads them from the session.
const SAVES_WORDS: usize = 3;

/// Seats a menu frame lists.
pub const ROWS_MAX: usize = crate::menu::SEATS_MAX;

/// One bit per seat in the off word.
const SEAT_BITS: u32 = (1 << ROWS_MAX) - 1;
/// Rumble's mask rides in the off word's high half, where an older painter never looks.
const RUMBLE_SHIFT: u32 = 16;

/// A seat with nobody in it, where a drawing would be.
pub const EMPTY_SEAT: u8 = u8::MAX;

/// The menu as the bar draws it: whose it is, the seats (a drawing each, or
/// EMPTY_SEAT), where the cursor is (a seat; `rows` the game's controller;
/// then the saves row when there is one, then Exit), the
/// seat being carried (0 none), the two holds' fills (A's and B's), and what
/// the game's controller shows: each seat's presses and sticks, the owner's
/// trying, the saves list.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MenuFrame {
    pub owner: i32,
    pub rows: u32,
    pub icons: [u8; ROWS_MAX],
    pub focus: u32,
    pub carried: i32,
    pub a_fill: f32,
    pub b_fill: f32,
    /// A bit per seat, seat 1 lowest: the game does not hear it.
    pub off: u32,
    /// A bit per seat, seat 1 lowest: its pad never shakes.
    pub rumble_off: u32,
    /// The game's controller, drawn for everybody to try their buttons on.
    pub console: u32,
    /// Per seat, the console's controls it has down, a bit each in order.
    pub pressed: [u64; ROWS_MAX],
    /// Per seat, left stick x, y, right stick x, y: -1..1, y down.
    pub sticks: [[f32; 4]; ROWS_MAX],
    /// The owner is trying their buttons rather than driving the menu.
    pub testing: bool,
    /// The control under the cursor on the game's controller, -1 for the
    /// whole drawing.
    pub hover: i32,
    /// Bit 0: a reset can be offered (danstick knows `forget`). Bit 1: the
    /// bar is saying a reset needs a newer danstick. Bit 2: Back to GOTG.
    pub flags: u32,
    /// The owner's back buttons added as second inputs: [`crate::paddles::named_for`].
    pub paddles: u32,
    pub saves: Saves,
    pub stream: StreamWords,
    pub settings: SettingsWords,
    pub configure: ConfigureWords,
}

/// The settings rows and the open section, in numbers: the painter names
/// them from its own copy of the table (`GOTG_SETTINGS`), by `shown`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct SettingsWords {
    pub sections: u32,
    /// A bit per row of the table that the menu offers.
    pub shown: u32,
    /// The open section and the line the cursor is on.
    pub open: Option<(u32, u32)>,
    /// Per line of the open section: the choice picked, the one in effect, its state.
    pub lines: [(u8, u8, State); LINES_MAX],
}

impl SettingsWords {
    pub fn new(settings: &Settings) -> Self {
        let mut lines = [(0, 0, State::Set); LINES_MAX];
        let open = settings.open.and_then(|(section, at)| {
            let section_lines = &settings.sections.get(section)?.lines;
            for (slot, line) in lines.iter_mut().zip(section_lines) {
                let byte = |n: usize| u8::try_from(n).unwrap_or(u8::MAX);
                *slot = (byte(line.picked), byte(line.now), line.state);
            }
            Some((section as u32, at as u32))
        });
        Self {
            sections: settings.sections.len().min(SECTIONS_MAX) as u32,
            shown: settings.shown(),
            open,
            lines,
        }
    }

    fn put(self, out: &mut Writer) {
        let (section, at) = self.open.unwrap_or((0, 0));
        out.put_u32(self.sections | u32::from(self.open.is_some()) << 8 | section << 12 | at << 16);
        out.put_u32(self.shown);
        let half = |(picked, now, state): (u8, u8, State)| {
            u32::from(picked & 0x3f) | u32::from(now & 0x3f) << 6 | state.index() << 12
        };
        for pair in self.lines.as_chunks::<2>().0 {
            out.put_u32(half(pair[0]) | half(pair[1]) << 16);
        }
    }

    fn get(from: &mut Reader) -> Self {
        let head = from.get_u32();
        let shown = from.get_u32();
        let sections = (head & 0xff).min(SECTIONS_MAX as u32);
        let section = (head >> 12) & 0xf;
        let open = (head & 1 << 8 != 0 && section < sections)
            .then_some((section, ((head >> 16) & 0xff).min(LINES_MAX as u32 - 1)));
        let half = |h: u32| {
            (
                (h & 0x3f) as u8,
                (h >> 6 & 0x3f) as u8,
                State::from_index(h >> 12 & 3),
            )
        };
        let mut lines = [(0, 0, State::Set); LINES_MAX];
        for pair in lines.as_chunks_mut::<2>().0 {
            let word = from.get_u32();
            *pair = [half(word & 0xffff), half(word >> 16)];
        }
        Self {
            sections,
            shown,
            open,
            lines,
        }
    }
}

const _: () = assert!(settings_menu::SECTIONS_MAX <= 15 && LINES_MAX.is_multiple_of(2));

/// Rows of the Configure list a frame carries: the ones on screen. The frame
/// is held under PIPE_BUF's 512, so a whole steamdeck list does not fit.
pub const CONFIGURE_VISIBLE: usize = 8;

/// The Configure screen in numbers: which seat, where the cursor is, and the
/// shown rows' inputs as [`crate::bindings`] words, the painter naming them.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ConfigureWords {
    pub open: bool,
    pub player: u32,
    pub selected: u32,
    pub controls: u32,
    /// The first control shown; `inputs[n]` is control `first + n`'s.
    pub first: u32,
    /// Filed for this game alone, and whether that is offered.
    pub per_game: bool,
    pub game: bool,
    /// danstick has answered for this seat and scope.
    pub listed: bool,
    /// The answer is another scope's walk (the asked one has none), or the pad's own.
    pub inherited: bool,
    pub walked: bool,
    /// danstick was asked and has not answered in [`crate::configure::ASK_SECONDS`].
    pub unanswered: bool,
    /// A bit per shown row with more inputs than its word holds.
    pub more: u32,
    pub inputs: [u32; CONFIGURE_VISIBLE],
}

impl ConfigureWords {
    pub fn new(screen: Option<&crate::configure::Configure>, ids: &[&str]) -> Self {
        let Some(screen) = screen else {
            return Self::default();
        };
        let (first, _) = screen.window(CONFIGURE_VISIBLE);
        let mut words = Self {
            open: true,
            player: screen.player.clamp(0, 255) as u32,
            selected: screen.selected.min(255) as u32,
            controls: ids.len().min(255) as u32,
            first: first.min(255) as u32,
            per_game: screen.per_game,
            game: screen.filed == crate::configure::Filed::Game,
            unanswered: screen.unanswered,
            ..Self::default()
        };
        if let Some(listing) = &screen.listing {
            words.listed = true;
            words.walked = listing.walked;
            words.inherited = !listing.walked || listing.scope != listing.asked;
            for (n, id) in ids.iter().skip(first).take(CONFIGURE_VISIBLE).enumerate() {
                let (word, more) = listing.word(id);
                words.inputs[n] = word;
                words.more |= u32::from(more) << n;
            }
        }
        words
    }

    fn put(self, out: &mut Writer) {
        let bits = u32::from(self.open)
            | u32::from(self.per_game) << 1
            | u32::from(self.game) << 2
            | u32::from(self.listed) << 3
            | u32::from(self.inherited) << 4
            | u32::from(self.walked) << 5
            | u32::from(self.unanswered) << 6;
        out.put_u32(
            bits | (self.player & 0xff) << 8 | (self.selected & 0xff) << 16 | (self.controls & 0xff) << 24,
        );
        out.put_u32((self.first & 0xff) | (self.more & 0xff) << 8);
        self.inputs.iter().for_each(|&word| out.put_u32(word));
    }

    fn get(from: &mut Reader) -> Self {
        let head = from.get_u32();
        let window = from.get_u32();
        let controls = head >> 24;
        Self {
            open: head & 1 != 0,
            per_game: head & 1 << 1 != 0,
            game: head & 1 << 2 != 0,
            listed: head & 1 << 3 != 0,
            inherited: head & 1 << 4 != 0,
            walked: head & 1 << 5 != 0,
            unanswered: head & 1 << 6 != 0,
            player: head >> 8 & 0xff,
            selected: (head >> 16 & 0xff).min(controls.saturating_sub(1)),
            controls,
            first: (window & 0xff).min(controls.saturating_sub(1)),
            more: window >> 8 & 0xff,
            inputs: std::array::from_fn(|_| from.get_u32()),
        }
    }
}

const CONFIGURE_WORDS: usize = 2 + CONFIGURE_VISIBLE;

/// What the Stream section says besides its rows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct StreamWords {
    /// Auto-balance would step down to this.
    pub suggested: Option<Preset>,
    /// Changes when the client's files do, so the painter reads them again.
    pub stamp: u32,
}

impl StreamWords {
    fn put(self, out: &mut Writer) {
        out.put_u32(self.suggested.map_or(0, |p| p.index() as u32 + 1));
        out.put_u32(self.stamp);
    }

    fn get(from: &mut Reader) -> Self {
        let suggested = (from.get_u32() & 0xf)
            .checked_sub(1)
            .and_then(|at| stream::PRESETS.get(at as usize).copied());
        Self {
            suggested,
            stamp: from.get_u32(),
        }
    }
}

/// `flags` bit: danstick answers `forget`, so the hint offers X.
pub const FLAG_RESET: u32 = 1;
/// `flags` bit: the hint says a reset needs a newer danstick.
pub const FLAG_NOTICE: u32 = 2;
/// `flags` bit: a picker waits on the game, so Back to GOTG is a row.
pub const FLAG_BACK: u32 = 4;
/// `flags` bit: the menu is a pad's that holds no seat ([`guest_seat`]).
pub const FLAG_GUEST: u32 = 8;
/// `flags` bits from here: the guest's seat, 1-based, 0 with none free.
const GUEST_SHIFT: u32 = 4;
/// `flags` bit: the hint asks whether a port's own mapping goes back to GOTG's.
pub const FLAG_ASK_DEFAULTS: u32 = 1 << 8;

/// Every `flags` bit the painter reads; the rest are dropped off the wire.
const FLAGS_KNOWN: u32 =
    FLAG_RESET | FLAG_NOTICE | FLAG_BACK | FLAG_GUEST | 0xf << GUEST_SHIFT | FLAG_ASK_DEFAULTS;

/// The flags of a guest drawn in `seat` (0-based), if it has one.
pub fn guest_flags(seat: Option<usize>) -> u32 {
    FLAG_GUEST | (seat.map_or(0, |at| at as u32 + 1) & 0xf) << GUEST_SHIFT
}

/// The seat (0-based) a guest menu draws the pad in hand in: None for a
/// seated owner's menu, or a guest with no seat free.
pub fn guest_seat(flags: u32) -> Option<usize> {
    if flags & FLAG_GUEST == 0 {
        return None;
    }
    ((flags >> GUEST_SHIFT) & 0xf)
        .checked_sub(1)
        .map(|seat| seat as usize)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Saves {
    pub row: bool,
    pub states_row: bool,
    pub browse: Option<Browse>,
}

const SAVES_ROW: u32 = 1;
const SAVES_CONFIRMING: u32 = 2;
const SAVES_LISTING_STATES: u32 = 4;
const SAVES_STATES_ROW: u32 = 8;

impl Saves {
    fn put(self, out: &mut Writer) {
        self.words().into_iter().for_each(|word| out.put_u32(word));
    }

    fn get(from: &mut Reader) -> Self {
        Self::from_words([from.get_u32(), from.get_u32(), from.get_u32()])
    }

    fn words(self) -> [u32; SAVES_WORDS] {
        let (state, count, selected) = match self.browse {
            None => (0, 0, 0),
            Some(b) => match b.listed {
                Listed::Loading => (1, 0, 0),
                Listed::Failed => (2, 0, 0),
                Listed::Ready(n) => (3, n as u32, b.selected as u32),
            },
        };
        let (confirming, states) = self.browse.map_or((false, false), |b| (b.confirming, b.states));
        let bit = |on: bool, mask: u32| if on { mask } else { 0 };
        [
            bit(self.row, SAVES_ROW)
                | bit(confirming, SAVES_CONFIRMING)
                | bit(states, SAVES_LISTING_STATES)
                | bit(self.states_row, SAVES_STATES_ROW)
                | state << 8,
            count,
            selected,
        ]
    }

    /// Whatever arrived, a list that can be drawn: the cursor on a save that
    /// is there, and no list at all for a state there is none of.
    fn from_words(words: [u32; SAVES_WORDS]) -> Self {
        let [flags, count, selected] = words;
        let listed = match (flags >> 8) & 0xff {
            1 => Some(Listed::Loading),
            2 => Some(Listed::Failed),
            3 => Some(Listed::Ready(count as usize)),
            _ => None,
        };
        Self {
            row: flags & SAVES_ROW != 0,
            states_row: flags & SAVES_STATES_ROW != 0,
            browse: listed.map(|listed| Browse {
                listed,
                selected: (selected as usize).min((count as usize).saturating_sub(1)),
                confirming: flags & SAVES_CONFIRMING != 0,
                states: flags & SAVES_LISTING_STATES != 0,
            }),
        }
    }
}

/// Four stick axes in a word, a signed byte each: a dot on a ring a few
/// dozen pixels wide cannot show finer than that.
fn pack_sticks(sticks: [f32; 4]) -> u32 {
    sticks.iter().enumerate().fold(0, |word, (at, axis)| {
        let byte = (axis.clamp(-1.0, 1.0) * 127.0).round() as i8 as u8;
        word | u32::from(byte) << (8 * at)
    })
}

fn unpack_sticks(word: u32) -> [f32; 4] {
    std::array::from_fn(|at| f32::from((word >> (8 * at)) as u8 as i8) / 127.0)
}

/// Where the layout is written down once per direction: a cursor over the
/// frame's bytes that moves a word at a time, so a field named in `put` and
/// the same field named in `get` are in the same place by construction and
/// no offset is counted by hand. Every wire value is one 32-bit word (a
/// `u64` is two, low first; an icon is a `u8` widened).
struct Writer {
    bytes: [u8; SIZE],
    at: usize,
}

impl Writer {
    fn new() -> Self {
        Self {
            bytes: [0; SIZE],
            at: 0,
        }
    }

    fn put(&mut self, word: [u8; 4]) {
        if let Some(slot) = self.bytes.get_mut(self.at..self.at + 4) {
            slot.copy_from_slice(&word);
        }
        self.at += 4;
    }

    fn put_u32(&mut self, value: u32) {
        self.put(value.to_ne_bytes());
    }

    fn put_i32(&mut self, value: i32) {
        self.put(value.to_ne_bytes());
    }

    fn put_f32(&mut self, value: f32) {
        self.put(value.to_ne_bytes());
    }

    fn put_u8(&mut self, value: u8) {
        self.put_u32(u32::from(value));
    }

    fn put_u64(&mut self, value: u64) {
        self.put_u32(value as u32);
        self.put_u32((value >> 32) as u32);
    }

    /// The bytes, once every word the layout names has been written.
    fn finish(self) -> [u8; SIZE] {
        debug_assert_eq!(self.at, SIZE, "the layout writes exactly SIZE bytes");
        self.bytes
    }
}

struct Reader<'a> {
    bytes: &'a [u8; SIZE],
    at: usize,
}

impl<'a> Reader<'a> {
    fn new(bytes: &'a [u8; SIZE]) -> Self {
        Self { bytes, at: 0 }
    }

    fn get(&mut self) -> [u8; 4] {
        let word = self
            .bytes
            .get(self.at..self.at + 4)
            .and_then(|slot| <[u8; 4]>::try_from(slot).ok())
            .unwrap_or_default();
        self.at += 4;
        word
    }

    fn get_u32(&mut self) -> u32 {
        u32::from_ne_bytes(self.get())
    }

    fn get_i32(&mut self) -> i32 {
        i32::from_ne_bytes(self.get())
    }

    fn get_f32(&mut self) -> f32 {
        f32::from_ne_bytes(self.get())
    }

    /// A drawing past the table is drawn as the fallback, by `icons`.
    fn get_u8(&mut self) -> u8 {
        u8::try_from(self.get_u32()).unwrap_or(u8::MAX)
    }

    fn get_u64(&mut self) -> u64 {
        let low = u64::from(self.get_u32());
        low | u64::from(self.get_u32()) << 32
    }

    /// A number that came through a pipe: not a number is the middle, and
    /// one off its travel is at its edge.
    fn get_f32_within(&mut self, low: f32, high: f32) -> f32 {
        let value = self.get_f32();
        if value.is_finite() {
            value.clamp(low, high)
        } else {
            0.0_f32.clamp(low, high)
        }
    }

    fn finish(&self) {
        debug_assert_eq!(self.at, SIZE, "the layout reads exactly SIZE bytes");
    }
}

/// What the bar says in words when it says something on its own.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Saying {
    #[default]
    Nothing,
    /// The game has been stopped from the menu and its saves are on their way.
    Saving,
    /// A save picked from the menu is being put back and the game started on it.
    Loading,
    /// The stream struggled and was stepped down to this preset (Auto).
    StreamStepped(Preset),
    /// The stream struggles: this preset is suggested in the menu.
    StreamSlow(Preset),
}

const REBIND_WORDS: usize = 13;

/// A rebind as the bar draws it: which seat, on which console's drawing,
/// which control (an index into that console's, -1 before the first step),
/// how far through, the early-finish hold, how it ended, and what the
/// player is pressing.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rebinding {
    pub player: i32,
    pub console: u32,
    pub control: i32,
    pub index: i32,
    pub total: i32,
    pub finish: f32,
    /// 0 still walking, 1 kept, 2 given up on.
    pub ended: u32,
    /// The console's controls down, a bit each in its order.
    pub pressed: u64,
    /// Left stick x, y, right stick x, y: -1..1, y down.
    pub sticks: [f32; 4],
    /// One more than the drawing of the pad in the hand, shown beside the
    /// game's while a back button may be added (a Deck); 0 for none.
    pub source: u32,
}

impl Rebinding {
    /// What the wire says when there is no rebind: player 0.
    const NONE: Self = Self {
        player: 0,
        console: 0,
        control: -1,
        index: 0,
        total: 0,
        finish: 0.0,
        ended: 0,
        pressed: 0,
        sticks: [0.0; 4],
        source: 0,
    };

    fn put(&self, out: &mut Writer) {
        out.put_i32(self.player);
        out.put_u32(self.console);
        out.put_i32(self.control);
        out.put_i32(self.index);
        out.put_i32(self.total);
        out.put_f32(self.finish);
        out.put_u32(self.ended);
        out.put_u64(self.pressed);
        self.sticks.iter().for_each(|&axis| out.put_f32(axis));
    }

    fn get(from: &mut Reader) -> Self {
        Self {
            player: from.get_i32(),
            console: from.get_u32(),
            control: from.get_i32(),
            index: from.get_i32(),
            total: from.get_i32(),
            finish: from.get_f32(),
            ended: from.get_u32(),
            pressed: from.get_u64(),
            sticks: std::array::from_fn(|_| from.get_f32_within(-1.0, 1.0)),
            source: 0,
        }
    }
}

impl MenuFrame {
    /// What the wire says when there is no menu: owner 0.
    const NONE: Self = Self {
        owner: 0,
        rows: 0,
        icons: [EMPTY_SEAT; ROWS_MAX],
        focus: 0,
        carried: 0,
        a_fill: 0.0,
        b_fill: 0.0,
        off: 0,
        rumble_off: 0,
        console: 0,
        pressed: [0; ROWS_MAX],
        sticks: [[0.0; 4]; ROWS_MAX],
        testing: false,
        hover: -1,
        flags: 0,
        paddles: 0,
        saves: Saves {
            row: false,
            states_row: false,
            browse: None,
        },
        stream: StreamWords {
            suggested: None,
            stamp: 0,
        },
        settings: SettingsWords {
            sections: 0,
            shown: 0,
            open: None,
            lines: [(0, 0, State::Set); LINES_MAX],
        },
        configure: ConfigureWords {
            open: false,
            player: 0,
            selected: 0,
            controls: 0,
            first: 0,
            per_game: false,
            game: false,
            listed: false,
            inherited: false,
            walked: false,
            unanswered: false,
            more: 0,
            inputs: [0; CONFIGURE_VISIBLE],
        },
    };

    fn put(&self, out: &mut Writer) {
        out.put_i32(self.owner);
        out.put_u32(self.rows);
        out.put_u32(self.focus);
        out.put_i32(self.carried);
        out.put_f32(self.a_fill);
        out.put_f32(self.b_fill);
        self.icons.iter().for_each(|&icon| out.put_u8(icon));
        out.put_u32(self.off & SEAT_BITS | (self.rumble_off & SEAT_BITS) << RUMBLE_SHIFT);
        out.put_u32(self.console);
        self.pressed.iter().for_each(|&down| out.put_u64(down));
        self.sticks
            .iter()
            .for_each(|&axes| out.put_u32(pack_sticks(axes)));
        out.put_u32(u32::from(self.testing));
        out.put_i32(self.hover);
        out.put_u32(self.flags);
        self.saves.put(out);
    }

    fn get(from: &mut Reader) -> Self {
        let mut menu = Self {
            owner: from.get_i32(),
            rows: from.get_u32().min(ROWS_MAX as u32),
            // A seat, the tester, saves, states, the sections, Back, or Exit.
            focus: from.get_u32().min((ROWS_MAX + 4 + SECTIONS_MAX) as u32),
            carried: from.get_i32(),
            a_fill: from.get_f32_within(0.0, 1.0),
            b_fill: from.get_f32_within(0.0, 1.0),
            icons: std::array::from_fn(|_| from.get_u8()),
            off: from.get_u32(),
            rumble_off: 0,
            console: from.get_u32(),
            pressed: std::array::from_fn(|_| from.get_u64()),
            sticks: std::array::from_fn(|_| unpack_sticks(from.get_u32())),
            testing: from.get_u32() != 0,
            hover: Some(from.get_i32())
                .filter(|h| (-1..64).contains(h))
                .unwrap_or(-1),
            flags: from.get_u32() & FLAGS_KNOWN,
            paddles: 0,
            saves: Saves::get(from),
            stream: StreamWords::default(),
            settings: SettingsWords::default(),
            configure: ConfigureWords::default(),
        };
        menu.rumble_off = menu.off >> RUMBLE_SHIFT & SEAT_BITS;
        menu.off &= SEAT_BITS;
        menu
    }
}

/// One frame, in fixed arrays as it crosses the pipe: nothing to allocate
/// per frame at either end, and no way to hold more than a frame can say.
#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Frame {
    /// The bar: 0 out of sight, 1 all the way down.
    pub position: f32,
    /// 0..1 through the exit hold.
    pub exit_progress: f32,
    hold_fraction: [f32; HOLDS_MAX],
    hold_player: [i32; HOLDS_MAX],
    hold_icon: [u8; HOLDS_MAX],
    hold_count: usize,
    joined: [i32; JOINED_MAX],
    joined_icon: [u8; JOINED_MAX],
    joined_count: usize,
    /// Which of `joined` were just taken (ticked), a bit per entry.
    joined_fresh: u32,
    /// On the wire as player 0 when there is none.
    pub rebind: Option<Rebinding>,
    /// On the wire as owner 0 when there is none.
    pub menu: Option<MenuFrame>,
    pub saying: Saying,
    /// danstick has nobody seated and nobody joining.
    pub nobody: bool,
}

impl Frame {
    /// Filled from what the kill switch knows, cut to what a frame holds.
    /// `joined` is the seat line, as `Pairing::line` gives it.
    pub fn pack(position: f64, exit_progress: f64, holds: &[Hold], joined: &[Shown]) -> Self {
        let mut frame = Self {
            position: position as f32,
            exit_progress: exit_progress as f32,
            hold_count: holds.len().min(HOLDS_MAX),
            joined_count: joined.len().min(JOINED_MAX),
            ..Self::default()
        };
        for (i, hold) in holds.iter().take(HOLDS_MAX).enumerate() {
            frame.hold_fraction[i] = hold.fraction as f32;
            frame.hold_player[i] = hold.player;
            frame.hold_icon[i] = hold.icon;
        }
        for (i, shown) in joined.iter().take(JOINED_MAX).enumerate() {
            frame.joined[i] = shown.player;
            frame.joined_icon[i] = shown.icon;
            if shown.fresh {
                frame.joined_fresh |= 1 << i;
            }
        }
        frame
    }

    pub fn with_nobody(self, nobody: bool) -> Self {
        Self { nobody, ..self }
    }

    pub fn with_menu(self, menu: Option<MenuFrame>) -> Self {
        Self { menu, ..self }
    }

    pub fn with_saying(self, saying: Saying) -> Self {
        Self { saying, ..self }
    }

    pub fn with_rebind(self, rebind: Option<Rebinding>) -> Self {
        Self { rebind, ..self }
    }

    pub fn hold_fraction(&self) -> &[f32] {
        &self.hold_fraction[..self.hold_count]
    }

    pub fn hold_player(&self) -> &[i32] {
        &self.hold_player[..self.hold_count]
    }

    pub fn hold_icon(&self) -> &[u8] {
        &self.hold_icon[..self.hold_count]
    }

    pub fn joined(&self) -> &[i32] {
        &self.joined[..self.joined_count]
    }

    /// Which of them were just taken, a bit per entry of `joined`.
    pub fn joined_fresh(&self) -> u32 {
        self.joined_fresh
    }

    pub fn joined_icon(&self) -> &[u8] {
        &self.joined_icon[..self.joined_count]
    }

    pub fn encode(&self) -> [u8; SIZE] {
        let mut out = Writer::new();
        out.put_u32(MAGIC);
        out.put_f32(self.position);
        out.put_f32(self.exit_progress);
        out.put_u32(self.hold_count as u32);
        out.put_u32(self.joined_count as u32);
        out.put_u32(u32::from(self.nobody));
        out.put_u32(self.joined_fresh);
        self.hold_fraction.iter().for_each(|&value| out.put_f32(value));
        self.hold_player.iter().for_each(|&value| out.put_i32(value));
        self.hold_icon.iter().for_each(|&value| out.put_u8(value));
        self.joined.iter().for_each(|&value| out.put_i32(value));
        self.joined_icon.iter().for_each(|&value| out.put_u8(value));
        self.rebind.unwrap_or(Rebinding::NONE).put(&mut out);
        self.menu.unwrap_or(MenuFrame::NONE).put(&mut out);
        let (saying, preset) = match self.saying {
            Saying::Nothing => (0, None),
            Saying::Saving => (1, None),
            Saying::Loading => (2, None),
            Saying::StreamStepped(p) => (3, Some(p)),
            Saying::StreamSlow(p) => (4, Some(p)),
        };
        out.put_u32(saying | preset.map_or(0, |p| p.index() as u32) << 8);
        out.put_u32(self.rebind.map_or(0, |rebind| rebind.source));
        out.put_u32(self.menu.map_or(0, |menu| menu.paddles));
        self.menu
            .map_or(StreamWords::default(), |menu| menu.stream)
            .put(&mut out);
        self.menu
            .map_or(SettingsWords::default(), |menu| menu.settings)
            .put(&mut out);
        self.menu
            .map_or(ConfigureWords::default(), |menu| menu.configure)
            .put(&mut out);
        out.finish()
    }

    /// The frame in these bytes, if they are one this painter can draw: the
    /// right magic, and counts no larger than the arrays, whatever arrived.
    /// A drawing past the table is drawn as the fallback, by `icons`.
    pub fn decode(bytes: &[u8; SIZE]) -> Option<Self> {
        let mut from = Reader::new(bytes);
        let magic = from.get_u32();
        let position = from.get_f32();
        let exit_progress = from.get_f32();
        let (hold_count, joined_count) = (from.get_u32() as usize, from.get_u32() as usize);
        if magic != MAGIC || hold_count > HOLDS_MAX || joined_count > JOINED_MAX {
            return None;
        }
        let nobody = from.get_u32() != 0;
        let joined_fresh = from.get_u32() & ((1u32 << joined_count) - 1);
        let hold_fraction = std::array::from_fn(|_| from.get_f32());
        let hold_player = std::array::from_fn(|_| from.get_i32());
        let hold_icon = std::array::from_fn(|_| from.get_u8());
        let joined = std::array::from_fn(|_| from.get_i32());
        let joined_icon = std::array::from_fn(|_| from.get_u8());
        let mut rebind = Rebinding::get(&mut from);
        let mut menu = MenuFrame::get(&mut from);
        let said = from.get_u32();
        let preset = stream::PRESETS[((said >> 8) as usize).min(stream::PRESETS.len() - 1)];
        let saying = match said & 0xff {
            1 => Saying::Saving,
            2 => Saying::Loading,
            3 => Saying::StreamStepped(preset),
            4 => Saying::StreamSlow(preset),
            _ => Saying::Nothing,
        };
        rebind.source = from.get_u32();
        menu.paddles = from.get_u32();
        menu.stream = StreamWords::get(&mut from);
        menu.settings = SettingsWords::get(&mut from);
        menu.configure = ConfigureWords::get(&mut from);
        from.finish();
        Some(Self {
            position,
            exit_progress,
            hold_fraction,
            hold_player,
            hold_icon,
            hold_count,
            joined,
            joined_icon,
            joined_count,
            joined_fresh,
            rebind: (rebind.player > 0).then_some(rebind),
            menu: (menu.owner > 0).then_some(menu),
            saying,
            nobody,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hold(fraction: f64, player: i32, icon: u8) -> Hold {
        Hold {
            fraction,
            player,
            icon,
            ..Hold::default()
        }
    }

    fn shown(player: i32, icon: u8, fresh: bool) -> Shown {
        Shown { player, icon, fresh }
    }

    /// Corner values through the pipe: every optional present and absent, the
    /// counts at their maxima, the fresh bits at their edges, a menu with
    /// every field at its limit. `decode(encode(f)) == f` for each.
    #[test]
    fn encode_and_decode_are_inverse_at_the_corners() {
        let holds = vec![hold(1.0, i32::MAX, u8::MAX); HOLDS_MAX];
        let joined: Vec<Shown> = (0..JOINED_MAX)
            .map(|i| shown(i as i32 + 1, u8::MAX, i == 0 || i == JOINED_MAX - 1))
            .collect();
        let limits = MenuFrame {
            owner: i32::MAX,
            rows: ROWS_MAX as u32,
            icons: [0; ROWS_MAX],
            // Decode clamps the cursor to the last row (Exit): the largest
            // value that survives is ROWS_MAX + 2.
            focus: ROWS_MAX as u32 + 2,
            carried: -1,
            a_fill: 1.0,
            b_fill: 1.0,
            off: SEAT_BITS,
            rumble_off: SEAT_BITS,
            console: u32::MAX,
            pressed: [u64::MAX; ROWS_MAX],
            sticks: [[-1.0, 1.0, -1.0, 1.0]; ROWS_MAX],
            testing: true,
            hover: 63,
            flags: FLAG_RESET | FLAG_NOTICE | FLAG_BACK,
            paddles: 0,
            stream: Default::default(),
            settings: Default::default(),
            configure: Default::default(),
            saves: Saves {
                row: true,
                states_row: false,
                browse: Some(Browse {
                    listed: Listed::Ready(usize::from(u8::MAX)),
                    selected: usize::from(u8::MAX) - 1,
                    confirming: true,
                    states: false,
                }),
            },
        };
        let empty_seats = MenuFrame {
            icons: [EMPTY_SEAT; ROWS_MAX],
            carried: 0,
            ..limits
        };
        let rebinding = Rebinding {
            player: i32::MAX,
            console: u32::MAX,
            control: -1,
            index: -1,
            total: i32::MAX,
            finish: 1.0,
            ended: 2,
            pressed: u64::MAX,
            sticks: [-1.0, 1.0, 0.0, -1.0],
            source: 0,
        };
        let bare = Frame::pack(0.0, 0.0, &[], &[]);
        let full = Frame::pack(1.0, 1.0, &holds, &joined);
        for frame in [
            bare,
            full,
            full.with_menu(Some(limits)),
            full.with_menu(Some(empty_seats)),
            Frame {
                rebind: Some(rebinding),
                ..full
            },
            Frame {
                rebind: Some(rebinding),
                ..bare
            }
            .with_menu(Some(limits))
            .with_saying(Saying::Saving)
            .with_nobody(true),
            bare.with_saying(Saying::Loading),
        ] {
            assert_eq!(Frame::decode(&frame.encode()), Some(frame));
        }
        let past = full.with_menu(Some(MenuFrame {
            focus: u32::MAX,
            ..limits
        }));
        assert_eq!(
            Frame::decode(&past.encode())
                .and_then(|f| f.menu)
                .map(|m| m.focus),
            Some((ROWS_MAX + 4 + SECTIONS_MAX) as u32),
            "a cursor past Exit is drawn on Exit"
        );
    }

    /// A frame with something in every field, distinct values throughout.
    fn golden_frame() -> Frame {
        let holds = [hold(0.25, 2, 5), hold(0.5, 3, 9)];
        let joined = [shown(1, 4, false), shown(2, 6, true), shown(3, 7, true)];
        Frame {
            rebind: Some(Rebinding {
                player: 2,
                console: 5,
                control: 3,
                index: 4,
                total: 14,
                finish: 0.25,
                ended: 1,
                pressed: 1 << 40 | 0b101,
                sticks: [-1.0, 0.5, 0.0, 0.25],
                source: 0,
            }),
            ..Frame::pack(0.75, 0.5, &holds, &joined)
        }
        .with_menu(Some(MenuFrame {
            owner: 2,
            rows: 3,
            icons: std::array::from_fn(|i| if i < 3 { i as u8 + 10 } else { EMPTY_SEAT }),
            focus: 4,
            carried: -1,
            a_fill: 0.5,
            b_fill: 0.25,
            off: 0b10,
            rumble_off: 0,
            console: 6,
            pressed: std::array::from_fn(|i| (1 << (33 + i)) | i as u64),
            sticks: std::array::from_fn(|i| [i as f32 / 8.0, -1.0, 0.5, 1.0]),
            testing: true,
            hover: -1,
            flags: 0b11,
            paddles: 0,
            stream: Default::default(),
            settings: Default::default(),
            configure: Default::default(),
            saves: Saves {
                row: true,
                states_row: false,
                browse: Some(Browse {
                    listed: Listed::Ready(7),
                    selected: 3,
                    confirming: true,
                    states: false,
                }),
            },
        }))
        .with_saying(Saying::Saving)
        .with_nobody(true)
    }

    /// The wire format, word by word, as it was before encode and decode
    /// shared one cursor. The painter is a separate process and a frame from
    /// an older killswitch must still read: if this fails, the layout moved.
    const GOLDEN: [u32; SIZE / 4] = [
        0x56534f47, 0x3f400000, 0x3f000000, 0x00000002, 0x00000003, 0x00000001, 0x00000006, 0x3e800000,
        0x3f000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000002,
        0x00000003, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000005,
        0x00000009, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000001,
        0x00000002, 0x00000003, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000004,
        0x00000006, 0x00000007, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000002,
        0x00000005, 0x00000003, 0x00000004, 0x0000000e, 0x3e800000, 0x00000001, 0x00000005, 0x00000100,
        0xbf800000, 0x3f000000, 0x00000000, 0x3e800000, 0x00000002, 0x00000003, 0x00000004, 0xffffffff,
        0x3f000000, 0x3e800000, 0x0000000a, 0x0000000b, 0x0000000c, 0x000000ff, 0x000000ff, 0x000000ff,
        0x000000ff, 0x000000ff, 0x00000002, 0x00000006, 0x00000000, 0x00000002, 0x00000001, 0x00000004,
        0x00000002, 0x00000008, 0x00000003, 0x00000010, 0x00000004, 0x00000020, 0x00000005, 0x00000040,
        0x00000006, 0x00000080, 0x00000007, 0x00000100, 0x7f408100, 0x7f408110, 0x7f408120, 0x7f408130,
        0x7f408140, 0x7f40814f, 0x7f40815f, 0x7f40816f, 0x00000001, 0xffffffff, 0x00000003, 0x00000303,
        0x00000007, 0x00000003, 0x00000001, 0x00000000, 0x00000000,
        // The Stream section's, with none: no suggestion, no stamp.
        0x00000000, 0x00000000,
        // The settings', with none: no sections, no rows, each line "set".
        0x00000000, 0x00000000, 0x10001000, 0x10001000, 0x10001000, 0x10001000,
        // Configure's, closed: the head, the window, a word per row shown.
        0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000, 0x00000000,
        0x00000000, 0x00000000,
    ];

    #[test]
    fn the_wire_format_is_the_one_the_painter_reads() {
        let bytes = golden_frame().encode();
        let words: Vec<u32> = bytes
            .as_chunks::<4>()
            .0
            .iter()
            .map(|c| u32::from_ne_bytes(*c))
            .collect();
        assert_eq!(words, GOLDEN, "encoded bytes");
        let mut golden = [0u8; SIZE];
        for (chunk, word) in golden.as_chunks_mut::<4>().0.iter_mut().zip(GOLDEN) {
            *chunk = word.to_ne_bytes();
        }
        // Sticks are quantised to a byte an axis, so compare the bytes again.
        let decoded = Frame::decode(&golden).expect("the old frame still reads");
        assert_eq!(decoded.encode(), golden, "decoded and encoded again");
        assert_eq!(decoded.menu.map(|m| (m.owner, m.focus)), Some((2, 4)));
        assert_eq!(decoded.rebind.map(|r| r.pressed), Some(1 << 40 | 0b101));
    }

    #[test]
    fn a_seats_rumble_rides_above_the_off_mask() {
        let mut frame = golden_frame();
        let menu = frame.menu.as_mut().expect("a menu");
        menu.rumble_off = 0b101;
        let decoded = Frame::decode(&frame.encode())
            .and_then(|f| f.menu)
            .expect("a menu");
        assert_eq!((decoded.off, decoded.rumble_off), (0b10, 0b101));
    }

    #[test]
    fn the_stream_section_and_its_sayings_cross_the_pipe() {
        let base = golden_frame();
        let mut menu = base.menu.expect("present");
        for words in [
            StreamWords::default(),
            StreamWords {
                suggested: None,
                stamp: 7,
            },
            StreamWords {
                suggested: Some(Preset::Balanced),
                stamp: u32::MAX,
            },
        ] {
            menu.stream = words;
            let frame = base.with_menu(Some(menu));
            assert_eq!(
                Frame::decode(&frame.encode())
                    .expect("present")
                    .menu
                    .expect("present")
                    .stream,
                words
            );
        }
        for saying in [
            Saying::StreamStepped(Preset::Low),
            Saying::StreamSlow(Preset::Sharp),
        ] {
            let frame = base.with_saying(saying);
            assert_eq!(Frame::decode(&frame.encode()).expect("present").saying, saying);
        }
    }

    #[test]
    fn a_frame_carries_what_the_bar_draws() {
        let frame = Frame::pack(
            0.75,
            0.0,
            &[hold(0.25, 2, 5), hold(0.5, 3, 9)],
            &[shown(1, 4, false), shown(2, 6, true)],
        );
        let back = Frame::decode(&frame.encode());
        assert_eq!(
            back.as_ref(),
            Some(&frame),
            "the painter reads back what was packed"
        );
        assert_eq!(frame.hold_player(), [2, 3], "holds in order");
        assert_eq!(frame.hold_fraction(), [0.25, 0.5]);
        assert_eq!(frame.hold_icon(), [5, 9], "each with its pad's drawing");
        assert_eq!((frame.joined(), frame.joined_icon()), (&[1, 2][..], &[4, 6][..]));
        assert_eq!(frame.joined_fresh(), 0b10, "only the second was just taken");
    }

    #[test]
    fn a_rebind_crosses_the_pipe_and_its_absence_does_too() {
        let rebinding = Rebinding {
            player: 2,
            console: 5,
            control: 3,
            index: 3,
            total: 14,
            finish: 0.25,
            ended: 0,
            pressed: 1 << 40 | 0b101,
            sticks: [-1.0, 0.5, 0.0, 0.25],
            source: 7,
        };
        let frame = Frame {
            rebind: Some(rebinding),
            ..Frame::pack(1.0, 0.0, &[], &[])
        };
        assert_eq!(
            Frame::decode(&frame.encode()).and_then(|f| f.rebind),
            Some(rebinding)
        );
        let none = Frame::pack(1.0, 0.0, &[], &[]);
        assert_eq!(Frame::decode(&none.encode()).map(|f| f.rebind), Some(None));
        assert_eq!(Frame::decode(&none.encode()).map(|f| f.nobody), Some(false));
        let menu = MenuFrame {
            owner: 2,
            rows: 4,
            icons: [
                3, 5, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT,
            ],
            focus: 4,
            carried: 0,
            a_fill: 0.5,
            b_fill: 0.0,
            off: 0b10,
            rumble_off: 0,
            console: 3,
            pressed: [0b101, 1 << 40, 0, 0, 0, 0, 0, 0],
            sticks: [
                [0.0; 4],
                [-1.0, 1.0, 0.0, 0.0],
                [0.0; 4],
                [0.0; 4],
                [0.0; 4],
                [0.0; 4],
                [0.0; 4],
                [0.0; 4],
            ],
            testing: true,
            hover: 5,
            flags: FLAG_RESET,
            paddles: 0x0100_0003,
            stream: Default::default(),
            settings: Default::default(),
            configure: Default::default(),
            saves: Saves {
                row: true,
                states_row: false,
                browse: Some(Browse {
                    listed: Listed::Ready(7),
                    selected: 3,
                    confirming: true,
                    states: false,
                }),
            },
        };
        let with_menu = none.with_menu(Some(menu)).with_saying(Saying::Saving);
        let back = Frame::decode(&with_menu.encode()).expect("a frame");
        assert_eq!((back.menu, back.saying), (Some(menu), Saying::Saving));
        assert_eq!(Frame::decode(&none.encode()).map(|f| f.menu), Some(None));
        let nobody = none.with_nobody(true);
        assert_eq!(Frame::decode(&nobody.encode()).map(|f| f.nobody), Some(true));
        let wild = Frame {
            rebind: Some(Rebinding {
                sticks: [f32::NAN, 7.0, f32::NEG_INFINITY, -0.5],
                ..rebinding
            }),
            ..none
        };
        assert_eq!(
            Frame::decode(&wild.encode())
                .and_then(|f| f.rebind)
                .map(|r| r.sticks),
            Some([0.0, 1.0, 0.0, -0.5]),
            "a stick off its travel is drawn at its edge or in the middle"
        );
    }

    #[test]
    fn a_saves_list_crosses_the_pipe_in_each_of_its_states() {
        let base = Frame::pack(1.0, 0.0, &[], &[]);
        for browse in [
            None,
            Some(Browse {
                listed: Listed::Loading,
                selected: 0,
                confirming: false,
                states: false,
            }),
            Some(Browse {
                listed: Listed::Failed,
                selected: 0,
                confirming: false,
                states: false,
            }),
            Some(Browse {
                listed: Listed::Ready(0),
                selected: 0,
                confirming: false,
                states: false,
            }),
            Some(Browse {
                listed: Listed::Ready(12),
                selected: 11,
                confirming: false,
                states: false,
            }),
        ] {
            let saves = Saves {
                row: true,
                states_row: true,
                browse,
            };
            let frame = base.with_menu(Some(MenuFrame {
                saves,
                ..menu_frame()
            }));
            let back = Frame::decode(&frame.encode())
                .and_then(|f| f.menu)
                .map(|m| m.saves);
            assert_eq!(back, Some(saves));
        }
        let loading = base.with_saying(Saying::Loading);
        assert_eq!(
            Frame::decode(&loading.encode()).map(|f| f.saying),
            Some(Saying::Loading)
        );
    }

    #[test]
    fn the_states_bits_cross_the_pipe_in_every_combination() {
        let base = Frame::pack(1.0, 0.0, &[], &[]);
        let listings = [
            None,
            Some(Listed::Loading),
            Some(Listed::Failed),
            Some(Listed::Ready(0)),
            Some(Listed::Ready(9)),
        ];
        for row in [false, true] {
            for states_row in [false, true] {
                for listed in listings {
                    for (states, confirming) in [(false, false), (true, false), (false, true), (true, true)] {
                        let saves = Saves {
                            row,
                            states_row,
                            browse: listed.map(|listed| Browse {
                                listed,
                                selected: if listed == Listed::Ready(9) { 8 } else { 0 },
                                confirming,
                                states,
                            }),
                        };
                        let frame = base.with_menu(Some(MenuFrame {
                            owner: 1,
                            saves,
                            ..MenuFrame::NONE
                        }));
                        let back = Frame::decode(&frame.encode())
                            .and_then(|f| f.menu)
                            .map(|m| m.saves);
                        assert_eq!(back, Some(saves), "{saves:?}");
                    }
                }
            }
        }
    }

    #[test]
    fn a_saves_list_past_its_end_or_in_no_state_is_drawn_safely() {
        let frame = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(menu_frame()));
        let mut bytes = frame.encode();
        // Before the saying word, the two back-button words, the stream's, the settings' and Configure's.
        let at = 4 * (SIZE / 4 - 3 - STREAM_WORDS - SETTINGS_WORDS - CONFIGURE_WORDS - SAVES_WORDS);
        // Ready, five saves, the cursor on the ninth.
        bytes[at..at + 4].copy_from_slice(&(1u32 | 3 << 8).to_ne_bytes());
        bytes[at + 4..at + 8].copy_from_slice(&5u32.to_ne_bytes());
        bytes[at + 8..at + 12].copy_from_slice(&9u32.to_ne_bytes());
        let browse = Frame::decode(&bytes)
            .and_then(|f| f.menu)
            .and_then(|m| m.saves.browse);
        assert_eq!(browse.map(|b| b.selected), Some(4), "on the last of them");
        bytes[at..at + 4].copy_from_slice(&(1u32 | 9 << 8).to_ne_bytes());
        let browse = Frame::decode(&bytes)
            .and_then(|f| f.menu)
            .and_then(|m| m.saves.browse);
        assert_eq!(browse, None, "a state there is none of is no list");
    }

    fn menu_frame() -> MenuFrame {
        MenuFrame {
            owner: 1,
            rows: 1,
            icons: [EMPTY_SEAT; ROWS_MAX],
            focus: 0,
            carried: 0,
            a_fill: 0.0,
            b_fill: 0.0,
            off: 0,
            rumble_off: 0,
            console: 0,
            pressed: [0; ROWS_MAX],
            sticks: [[0.0; 4]; ROWS_MAX],
            testing: false,
            hover: -1,
            flags: 0,
            paddles: 0,
            stream: Default::default(),
            settings: Default::default(),
            configure: Default::default(),
            saves: Saves::default(),
        }
    }

    #[test]
    fn a_hover_off_the_end_of_the_controls_decodes_as_the_whole_controller() {
        let mut frame = MenuFrame::NONE;
        frame.owner = 1;
        frame.hover = 64;
        frame.flags = u32::MAX;
        let bytes = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(frame)).encode();
        let menu = Frame::decode(&bytes).and_then(|f| f.menu).expect("a menu");
        assert_eq!((menu.hover, menu.flags), (-1, FLAGS_KNOWN));
    }

    #[test]
    fn the_settings_words_cross_the_pipe_and_a_bad_section_is_none() {
        let mut lines = [(0, 0, State::Set); LINES_MAX];
        lines[0] = (4, 2, State::Applying);
        lines[7] = (63, 1, State::Failed);
        let words = SettingsWords {
            sections: 2,
            shown: 0b1011,
            open: Some((1, 7)),
            lines,
        };
        let frame = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(MenuFrame {
            settings: words,
            ..menu_frame()
        }));
        let back = Frame::decode(&frame.encode())
            .and_then(|f| f.menu)
            .map(|m| m.settings);
        assert_eq!(back, Some(words));
        let beyond = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(MenuFrame {
            settings: SettingsWords {
                open: Some((2, 0)),
                ..words
            },
            ..menu_frame()
        }));
        let back = Frame::decode(&beyond.encode())
            .and_then(|f| f.menu)
            .map(|m| m.settings.open);
        assert_eq!(back, Some(None), "section 2 of 2");
    }

    #[test]
    fn the_configure_words_cross_the_pipe_and_a_cursor_past_the_list_is_kept_on_it() {
        let mut inputs = [0; CONFIGURE_VISIBLE];
        inputs[0] = 0x4001;
        inputs[7] = 0x4009 | 0x8009 << 16;
        let words = ConfigureWords {
            open: true,
            player: 3,
            selected: 20,
            controls: 21,
            first: 13,
            per_game: true,
            game: true,
            listed: true,
            inherited: false,
            walked: true,
            unanswered: true,
            more: 1 << 7,
            inputs,
        };
        let frame = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(MenuFrame {
            configure: words,
            ..menu_frame()
        }));
        let back = Frame::decode(&frame.encode())
            .and_then(|f| f.menu)
            .map(|m| m.configure);
        assert_eq!(back, Some(words));
        let past = Frame::pack(1.0, 0.0, &[], &[]).with_menu(Some(MenuFrame {
            configure: ConfigureWords {
                selected: 40,
                ..words
            },
            ..menu_frame()
        }));
        let back = Frame::decode(&past.encode())
            .and_then(|f| f.menu)
            .map(|m| m.configure.selected);
        assert_eq!(back, Some(20), "the last control");
    }

    #[test]
    fn a_frame_fits_a_pipe_write_whole() {
        // Written in one go and read back whole only below PIPE_BUF, which
        // POSIX guarantees is at least 512.
        const { assert!(SIZE <= 512) };
    }

    #[test]
    fn a_frame_that_is_not_one_is_refused() {
        let mut bytes = Frame::pack(1.0, 0.0, &[], &[]).encode();
        bytes[0] ^= 0xff;
        assert_eq!(Frame::decode(&bytes), None, "the wrong magic");
        let mut bytes = Frame::pack(1.0, 0.0, &[], &[]).encode();
        bytes[12..16].copy_from_slice(&(HOLDS_MAX as u32 + 1).to_ne_bytes());
        assert_eq!(Frame::decode(&bytes), None, "a count past the arrays");
    }

    #[test]
    fn packing_more_than_fits_is_cut() {
        let holds = vec![hold(0.1, 1, 0); HOLDS_MAX + 3];
        let frame = Frame::pack(1.0, 0.0, &holds, &[shown(1, 0, true); JOINED_MAX + 2]);
        assert_eq!(
            (frame.hold_fraction().len(), frame.joined().len()),
            (HOLDS_MAX, JOINED_MAX)
        );
        assert!(Frame::decode(&frame.encode()).is_some());
    }

    #[test]
    fn decode_accepts_exactly_the_maximum_counts() {
        let holds = vec![hold(0.5, 1, 2); HOLDS_MAX];
        let frame = Frame::pack(1.0, 0.0, &holds, &[shown(1, 2, false); JOINED_MAX]);
        assert_eq!(
            Frame::decode(&frame.encode()),
            Some(frame),
            "the maximum itself is not refused"
        );
    }

    #[test]
    fn a_guest_menu_says_which_free_seat_it_is_drawn_in() {
        assert_eq!(guest_seat(guest_flags(Some(2))), Some(2));
        assert_eq!(guest_seat(guest_flags(None)), None);
        assert_eq!(guest_seat(FLAG_BACK | FLAG_RESET), None, "a seated owner's menu");
        assert_eq!(guest_seat(guest_flags(Some(0)) | FLAG_BACK), Some(0));
        let menu = MenuFrame {
            owner: 3,
            flags: guest_flags(Some(2)) | FLAG_BACK,
            ..menu_frame()
        };
        let back = Frame::decode(&Frame::default().with_menu(Some(menu)).encode()).and_then(|f| f.menu);
        assert_eq!(
            back.map(|m| guest_seat(m.flags)),
            Some(Some(2)),
            "lost on the wire"
        );
    }
}
