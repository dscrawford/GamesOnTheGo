//! Who is holding a button to join, in the order they started -- over a game.
//!
//! The picker draws this in its seat strip (gotg_ui/joining.py); a game had no
//! way to say it at all, so a controller picked up mid-level took a seat with
//! nothing on screen to show the hold was counting. The overlay draws it now,
//! from the same danstick events and by the same rules, which were measured
//! before they were written down:
//!
//!   - A named reading's release is said out loud (`frac: 0`), so silence is
//!     only a safety net for it. danstick sends progress from the loop that
//!     also rescans every device, and on a desktop with many of them readings
//!     arrive ~58 ms apart: taking 50 ms of quiet as a release dropped a
//!     steady press between every reading.
//!   - A nameless reading (an older daemon) has no release to say, so three
//!     frames of silence still ends it.
//!   - A reading smaller than the last one is a new press, at the back.
//!   - Between readings the fill carries on at the hold's own rate, and never
//!     steps backwards when the next reading lands a hair behind it.
//!   - While anybody is holding or has just joined, every seat already taken
//!     is drawn too, in seat order, the new one ticked. The bar used to show
//!     the one pad that had just joined and nothing else, and a second
//!     player had no way to tell from it which player they had become: the
//!     order of the drawings is the player number, which is the one thing
//!     somebody picking up a pad mid-game wants to know.
//!
//! No clock of its own: the loop passes the time, so a test can.

/// Holds drawn at once. Eight people holding buttons is a party this screen
/// has no room to draw anyway; a ninth pushes out the oldest.
pub const HOLDS_MAX: usize = 8;
/// Seats drawn on the bar at once: every seat danstick has, so the line
/// is the menu's.
pub const JOINED_MAX: usize = crate::menu::SEATS_MAX;
/// A key longer than this is cut: two keys sharing their first 95 bytes are
/// two device paths nobody has.
pub const KEY_MAX: usize = 95;

/// Silence that ends a nameless hold.
pub const STALE_ANONYMOUS: f64 = 0.05;
/// Silence that ends a named one: only a daemon gone away mid-press.
pub const STALE_NAMED: f64 = 0.5;
/// How long a hold lasts before the bar comes down for it. Over a game a
/// mashed button is a press of a tenth of a second, and on a docked Deck with
/// four pads mashing the bar came down and went up again five times in four
/// seconds for joins nobody was making.
pub const SHOW_AFTER: f64 = 0.4;
/// How long a seat just taken stays on screen, ticked, before the bar goes up.
pub const JOINED_SHOWN: f64 = 1.5;

/// One pad's hold, as drawn.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Hold {
    /// The node, else the name, else "" for a nameless reading.
    pub key: String,
    /// The last reading; in what [`Pairing::now`] returns, carried to now.
    pub fraction: f64,
    /// When this press began, for the order.
    pub started: f64,
    pub(crate) seen: f64,
    pub(crate) drawn: f64,
    /// The seat it is filling towards, 0 when unsaid.
    pub player: i32,
    /// Which drawing stands for the pad (`icons`).
    pub icon: u8,
}

#[derive(Debug, Clone, Copy)]
struct Joined {
    player: i32,
    icon: u8,
    at: f64,
}

/// One seat on the bar: whose, which drawing, and whether it was just
/// taken (ticked) or was already there (the rest of the line).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Shown {
    pub player: i32,
    pub icon: u8,
    pub fresh: bool,
}

/// The picture of who is joining.
#[derive(Debug, Clone)]
pub struct Pairing {
    holds: Vec<Hold>,
    joined: Vec<Joined>,
    /// Who is seated, as the last `state` said: (player, drawing), by seat.
    seats: Vec<(i32, u8)>,
    /// The length danstick was asked for, to carry fills between readings.
    hold_seconds: f64,
    /// How many seats danstick's last `state` had; None until one arrives,
    /// and again when danstick goes, since then nobody knows.
    room: Option<usize>,
}

/// A key cut to [`KEY_MAX`] bytes, on a character boundary.
fn clip(text: &str) -> &str {
    if text.len() <= KEY_MAX {
        return text;
    }
    let mut end = KEY_MAX;
    while !text.is_char_boundary(end) {
        end -= 1;
    }
    &text[..end]
}

fn key_of<'a>(node: &'a str, name: &'a str) -> &'a str {
    clip(if !node.is_empty() { node } else { name })
}

impl Pairing {
    pub fn new(hold_seconds: f64) -> Self {
        Self {
            holds: Vec::with_capacity(HOLDS_MAX),
            joined: Vec::with_capacity(JOINED_MAX),
            seats: Vec::new(),
            hold_seconds,
            room: None,
        }
    }

    /// A `state` said this many seats are taken; None for no daemon.
    pub fn room(&mut self, seated: Option<usize>) {
        self.room = seated;
    }

    /// A `state` said who is seated: each seat's player and drawing. Drawn
    /// beside a hold or a fresh join so the order can be read off the bar.
    pub fn seats(&mut self, seats: &[(i32, u8)]) {
        let mut seats: Vec<(i32, u8)> = seats.iter().copied().filter(|&(player, _)| player > 0).collect();
        seats.sort_by_key(|&(player, _)| player);
        seats.dedup_by_key(|&mut (player, _)| player);
        self.seats = seats;
    }

    /// Nobody is seated and nobody is joining: a game with no controller,
    /// which the bar says rather than leaving the room to guess why nothing
    /// moves.
    pub fn nobody(&mut self, now: f64) -> bool {
        self.room == Some(0) && !self.busy(now)
    }

    /// One `progress` event. `node` and `name` may be empty; `player` is 0
    /// when the event did not say.
    pub fn progress(&mut self, node: &str, name: &str, frac: f64, player: i32, icon: u8, now: f64) {
        let key = key_of(node, name);
        let found = self.holds.iter().position(|hold| hold.key == key);
        if frac <= 0.0 {
            // A release said out loud -- the one thing silence cannot tell
            // apart when two pads are holding.
            if let Some(at) = found {
                self.holds.remove(at);
            }
            return;
        }
        match found {
            Some(at) if frac >= self.holds[at].fraction - 1e-6 => {
                let hold = &mut self.holds[at];
                hold.fraction = frac;
                hold.seen = now;
                hold.icon = icon;
                if player > 0 {
                    hold.player = player;
                }
            }
            _ => {
                // A new hold, or the same pad starting again: danstick's
                // fraction only climbs within one press, so a smaller one is a
                // different press, and it goes to the back however small the gap.
                let fresh = Hold {
                    key: key.to_owned(),
                    fraction: frac,
                    started: now,
                    seen: now,
                    drawn: 0.0,
                    player,
                    icon,
                };
                match found {
                    Some(at) => self.holds[at] = fresh,
                    None if self.holds.len() < HOLDS_MAX => self.holds.push(fresh),
                    None => {
                        let oldest = oldest_by(&self.holds, |hold| hold.started);
                        self.holds[oldest] = fresh;
                    }
                }
            }
        }
    }

    /// A seat was taken: that pad's hold is over -- everybody else's is not --
    /// and the new seat shows as joined for a moment.
    ///
    /// Only the pad that took the seat stops filling. Two people holding A a
    /// moment apart are two seats, and clearing every hold on the first claim
    /// emptied the second one's drawing while they were still holding. A claim
    /// that names nobody cannot say whose fill it ended, so it ends them all.
    pub fn claim(&mut self, node: &str, name: &str, player: i32, icon: u8, now: f64) {
        if key_of(node, name).is_empty() {
            self.holds.clear();
        } else {
            self.seated(node, name, player);
        }
        if player <= 0 {
            return;
        }
        if let Some(joined) = self.joined.iter_mut().find(|joined| joined.player == player) {
            joined.at = now;
            joined.icon = icon;
        } else if self.joined.len() < JOINED_MAX {
            self.joined.push(Joined {
                player,
                icon,
                at: now,
            });
        } else {
            let oldest = oldest_by(&self.joined, |joined| joined.at);
            self.joined[oldest] = Joined {
                player,
                icon,
                at: now,
            };
        }
    }

    /// A `state` says this pad is seated: its hold is finished, nobody
    /// else's. By identity, not by seat number -- a reading's number is the
    /// seat it is filling towards, and it is stale for a tick after somebody
    /// else's claim.
    pub fn seated(&mut self, node: &str, name: &str, player: i32) {
        let (node, name) = (clip(node), clip(name));
        self.holds.retain(|hold| {
            let gone = if hold.key.is_empty() {
                // Nameless: the seat number is all there is.
                player > 0 && hold.player == player
            } else {
                (!node.is_empty() && hold.key == node) || (!name.is_empty() && hold.key == name)
            };
            !gone
        });
    }

    fn expire(&mut self, now: f64) {
        self.holds.retain(|hold| {
            let stale = if hold.key.is_empty() {
                STALE_ANONYMOUS
            } else {
                STALE_NAMED
            };
            now - hold.seen <= stale
        });
        self.joined.retain(|joined| now - joined.at <= JOINED_SHOWN);
    }

    /// The holds to draw, oldest press first, carried forward to `now`.
    /// Drops the ones whose readings stopped.
    pub fn now(&mut self, now: f64) -> Vec<Hold> {
        self.expire(now);
        let rate = self.hold_seconds;
        let mut out: Vec<Hold> = self
            .holds
            .iter_mut()
            .map(|hold| {
                let mut carried = hold.fraction;
                if rate > 0.0 && now > hold.seen {
                    carried += (now - hold.seen) / rate;
                }
                let carried = carried.min(1.0).max(hold.drawn);
                hold.drawn = carried;
                Hold {
                    fraction: carried,
                    ..hold.clone()
                }
            })
            .collect();
        // Stable, so two presses in the same instant keep their order.
        out.sort_by(|a, b| a.started.total_cmp(&b.started));
        out
    }

    /// The seats that joined in the last [`JOINED_SHOWN`] seconds, oldest
    /// first, as (player, drawing).
    pub fn joined(&mut self, now: f64) -> Vec<(i32, u8)> {
        self.expire(now);
        let mut joined = self.joined.clone();
        joined.sort_by(|a, b| a.at.total_cmp(&b.at));
        joined
            .into_iter()
            .map(|joined| (joined.player, joined.icon))
            .collect()
    }

    /// The seats to draw, by player: nothing when the bar has no reason to
    /// be down, otherwise everybody seated, the ones that joined in the last
    /// [`JOINED_SHOWN`] seconds marked fresh. A claim lands before the
    /// `state` that lists its seat, so a fresh seat the list lacks is drawn
    /// from the claim.
    pub fn line(&mut self, now: f64) -> Vec<Shown> {
        if !self.busy(now) {
            return Vec::new();
        }
        let mut line: Vec<Shown> = self
            .seats
            .iter()
            .map(|&(player, icon)| {
                let joined = self.joined.iter().find(|joined| joined.player == player);
                Shown {
                    player,
                    icon: joined.map_or(icon, |joined| joined.icon),
                    fresh: joined.is_some(),
                }
            })
            .collect();
        for joined in &self.joined {
            if !line.iter().any(|shown| shown.player == joined.player) {
                line.push(Shown {
                    player: joined.player,
                    icon: joined.icon,
                    fresh: true,
                });
            }
        }
        line.sort_by_key(|shown| shown.player);
        line.truncate(JOINED_MAX);
        line
    }

    /// The pad whose hold has lasted [`SHOW_AFTER`], oldest press first: the
    /// one the bar comes down for.
    pub fn holding(&mut self, now: f64) -> Option<String> {
        self.expire(now);
        let rate = self.hold_seconds;
        self.holds
            .iter()
            .filter(|hold| now - hold.started >= SHOW_AFTER || hold.fraction * rate >= SHOW_AFTER)
            .min_by(|a, b| a.started.total_cmp(&b.started))
            .map(|hold| hold.key.clone())
    }

    /// Whether the bar comes down for somebody joining: a hold that has lasted,
    /// or a seat just taken.
    pub fn showing(&mut self, now: f64) -> bool {
        self.holding(now).is_some() || !self.joined.is_empty()
    }

    /// Whether there is anything to show.
    pub fn busy(&mut self, now: f64) -> bool {
        self.expire(now);
        !self.holds.is_empty() || !self.joined.is_empty()
    }
}

/// The index of the smallest `key`: the entry that gives way when full.
fn oldest_by<T>(items: &[T], key: impl Fn(&T) -> f64) -> usize {
    items
        .iter()
        .enumerate()
        .min_by(|a, b| key(a.1).total_cmp(&key(b.1)))
        .map_or(0, |(at, _)| at)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn near(a: f64, b: f64, tolerance: f64) -> bool {
        (a - b).abs() <= tolerance
    }

    fn fresh() -> Pairing {
        Pairing::new(1.5)
    }

    #[test]
    fn a_mashed_press_brings_no_bar_and_a_held_one_does() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "Pad", 0.05, 3, 0, 10.0);
        assert!(p.busy(10.1) && !p.showing(10.1), "a tenth of a second is a mash");
        p.progress("/dev/input/event9", "Pad", 0.0, 3, 0, 10.12);
        assert!(!p.showing(10.5), "let go before it lasted");
        p.progress("/dev/input/event9", "Pad", 0.05, 3, 0, 11.0);
        p.progress("/dev/input/event9", "Pad", 0.25, 3, 0, 11.35);
        assert!(!p.showing(11.35));
        p.progress("/dev/input/event9", "Pad", 0.3, 3, 0, 11.4);
        assert_eq!(p.holding(11.4).as_deref(), Some("/dev/input/event9"));
        p.claim("/dev/input/event9", "Pad", 3, 0, 12.5);
        assert!(p.showing(12.6), "a seat just taken still shows");
    }

    #[test]
    fn a_hold_already_long_on_its_first_reading_shows_at_once() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.5, 1, 0, 10.0);
        assert!(p.showing(10.0));
    }

    #[test]
    fn a_named_hold_survives_the_daemon_pausing_to_rescan() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "Pad", 0.30, 1, 0, 10.0);
        assert!(
            (1..=7).all(|frame| p.now(10.0 + f64::from(frame) * 0.016).len() == 1),
            "drawn through 120 ms"
        );
        let out = p.now(10.12);
        assert!(
            near(out[0].fraction, 0.30 + 0.12 / 1.5, 1e-6),
            "carried at the hold's own rate"
        );
    }

    #[test]
    fn a_named_release_is_immediate() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.5, 1, 0, 10.0);
        p.progress("/dev/input/event9", "", 0.0, 0, 0, 10.02);
        assert!(p.now(10.02).is_empty());
    }

    #[test]
    fn a_daemon_that_dies_mid_hold_empties_the_bar_eventually() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.5, 1, 0, 10.0);
        assert_eq!(
            p.now(10.0 + STALE_NAMED - 0.01).len(),
            1,
            "still drawn inside the safety net"
        );
        assert!(
            p.now(10.0 + STALE_NAMED + 0.01).is_empty(),
            "and gone just past it"
        );
    }

    #[test]
    fn a_nameless_reading_still_ends_with_silence() {
        let mut p = fresh();
        p.progress("", "", 0.5, 0, 0, 10.0);
        assert!(p.now(10.0 + STALE_ANONYMOUS + 0.01).is_empty());
    }

    #[test]
    fn the_first_press_is_drawn_first() {
        let mut p = fresh();
        p.progress("/dev/input/event12", "", 0.2, 2, 0, 10.00);
        p.progress("/dev/input/event9", "", 0.1, 1, 0, 10.30);
        let out = p.now(10.31);
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].key, "/dev/input/event12");
    }

    #[test]
    fn a_fill_that_goes_backwards_is_a_new_press_at_the_back() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.6, 1, 0, 10.00);
        p.progress("/dev/input/event12", "", 0.3, 2, 0, 10.10);
        p.progress("/dev/input/event9", "", 0.05, 2, 0, 10.20);
        let out = p.now(10.21);
        assert_eq!(out.len(), 2);
        assert_eq!(
            out[1].key, "/dev/input/event9",
            "let go and pressed again goes behind"
        );
    }

    #[test]
    fn the_sweep_never_steps_backwards() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.30, 1, 0, 10.0);
        let ahead = p.now(10.10)[0].fraction;
        p.progress("/dev/input/event9", "", 0.36, 1, 0, 10.10);
        assert!(p.now(10.10)[0].fraction >= ahead);
    }

    #[test]
    fn a_claim_ends_that_hold_and_shows_the_seat_for_a_moment() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.99, 2, 0, 10.0);
        p.claim("/dev/input/event9", "", 2, 0, 10.01);
        assert!(p.now(10.02).is_empty(), "the fill that took the seat is over");
        assert_eq!(p.joined(10.02), vec![(2, 0)], "and player two shows as joined");
        assert!(p.busy(10.02 + JOINED_SHOWN - 0.01), "for a moment");
        assert!(
            !p.busy(10.02 + JOINED_SHOWN + 0.01),
            "and then nothing is left to show"
        );
    }

    #[test]
    fn a_claim_leaves_the_other_holds_filling() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.99, 1, 0, 10.0);
        p.progress("/dev/input/event12", "", 0.40, 2, 0, 10.0);
        p.claim("/dev/input/event9", "Pad", 1, 0, 10.01);
        let out = p.now(10.02);
        assert_eq!(
            out.len(),
            1,
            "somebody else's claim does not empty a second person's drawing"
        );
        assert_eq!(out[0].key, "/dev/input/event12");
        assert!(out[0].fraction >= 0.40);
    }

    #[test]
    fn a_state_drops_only_the_hold_that_became_a_seat() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.5, 1, 0, 10.0);
        p.progress("/dev/input/event12", "", 0.2, 2, 0, 10.0);
        // The second pad's reading still says seat one: stale by a tick after
        // somebody else's claim. Identity settles it, not the number.
        p.seated("/dev/input/event3", "Other", 1);
        assert_eq!(p.now(10.01).len(), 2, "a stale seat number drops nobody");
        p.seated("/dev/input/event9", "Pad", 1);
        let out = p.now(10.01);
        assert_eq!(out.len(), 1);
        assert_eq!(
            out[0].key, "/dev/input/event12",
            "the pad now seated is dropped by its node"
        );
    }

    #[test]
    fn nothing_to_show_is_not_busy() {
        assert!(!fresh().busy(10.0));
    }

    #[test]
    fn a_ninth_hold_evicts_the_oldest() {
        let mut p = fresh();
        for i in 0..HOLDS_MAX {
            p.progress(
                &format!("/dev/input/event{i}"),
                "",
                0.1,
                i as i32 + 1,
                0,
                10.0 + i as f64 * 0.01,
            );
        }
        let at = 10.0 + HOLDS_MAX as f64 * 0.01;
        assert_eq!(p.now(at).len(), HOLDS_MAX);
        p.progress("/dev/input/eventNEW", "", 0.1, 9, 0, at);
        let keys: Vec<String> = p.now(at).into_iter().map(|hold| hold.key).collect();
        assert_eq!(keys.len(), HOLDS_MAX);
        assert!(
            !keys.contains(&"/dev/input/event0".into()),
            "the oldest gives way"
        );
        assert!(keys.contains(&"/dev/input/eventNEW".into()), "not the newest");
    }

    #[test]
    fn a_fifth_joined_seat_evicts_the_oldest() {
        let mut p = fresh();
        for player in 1..=JOINED_MAX as i32 {
            p.claim("", "", player, 0, 10.0 + f64::from(player) * 0.1);
        }
        let at = 10.0 + JOINED_MAX as f64 * 0.1 + 0.1;
        p.claim("", "", 9, 0, at);
        let joined: Vec<i32> = p.joined(at).into_iter().map(|(player, _)| player).collect();
        assert_eq!(joined.len(), JOINED_MAX);
        assert!(joined.contains(&9) && !joined.contains(&1));
    }

    #[test]
    fn the_line_is_every_seat_in_order_with_the_new_one_ticked() {
        let mut p = fresh();
        p.seats(&[(1, 3), (2, 5)]);
        assert!(p.line(10.0).is_empty(), "nothing to say until somebody joins");
        // The claim says seat 3 before the state lists it.
        p.claim("/dev/input/event7", "", 3, 7, 10.0);
        let line = p.line(10.1);
        assert_eq!(
            line.iter()
                .map(|s| (s.player, s.icon, s.fresh))
                .collect::<Vec<_>>(),
            [(1, 3, false), (2, 5, false), (3, 7, true)]
        );
        // The state arrives: the same line, and nothing drawn twice.
        p.seats(&[(2, 5), (3, 7), (1, 3)]);
        assert_eq!(p.line(10.2), line);
        // The moment passes and the line goes with it.
        assert!(p.line(10.0 + JOINED_SHOWN + 0.1).is_empty());
    }

    #[test]
    fn a_hold_alone_brings_the_seats_down_with_it() {
        let mut p = fresh();
        p.seats(&[(1, 3)]);
        p.progress("/dev/input/event9", "", 0.4, 2, 6, 10.0);
        let line = p.line(10.01);
        assert_eq!(line.len(), 1, "the seat already taken, beside the hold");
        assert!(!line[0].fresh, "and not ticked: it is not new");
    }

    #[test]
    fn a_repeated_claim_refreshes_rather_than_duplicates() {
        let mut p = fresh();
        p.claim("", "", 3, 0, 10.0);
        p.claim("", "", 3, 0, 10.0 + JOINED_SHOWN - 0.1);
        assert_eq!(p.joined(10.0 + JOINED_SHOWN + 0.05).len(), 1);
    }

    #[test]
    fn a_claim_with_no_player_ends_the_holds_but_seats_nobody() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.5, 1, 0, 10.0);
        p.claim("", "", 0, 0, 10.0);
        assert!(p.now(10.0).is_empty() && p.joined(10.0).is_empty());
    }

    #[test]
    fn nobody_is_said_only_when_danstick_has_said_so_and_nobody_is_joining() {
        let mut p = fresh();
        assert!(!p.nobody(0.0), "no daemon: nothing known");
        p.room(Some(0));
        assert!(p.nobody(0.0));
        p.progress("/dev/input/event9", "Pad", 0.2, 1, 0, 0.0);
        assert!(!p.nobody(0.1), "somebody is joining");
        p.room(Some(1));
        p.seated("/dev/input/event9", "Pad", 1);
        assert!(!p.nobody(0.2));
        p.room(None);
        assert!(!p.nobody(0.2), "danstick gone: unknown, not empty");
    }

    #[test]
    fn an_unsaid_seated_player_clears_no_anonymous_hold() {
        let mut p = fresh();
        p.progress("", "", 0.5, 0, 0, 10.0);
        p.seated("", "", 0);
        assert_eq!(p.now(10.0).len(), 1);
    }

    #[test]
    fn a_name_keyed_hold_is_cleared_by_name() {
        let mut p = fresh();
        p.progress("", "Xbox Pad", 0.5, 1, 0, 10.0);
        p.seated("/dev/input/event9", "Xbox Pad", 1);
        assert!(p.now(10.0).is_empty());
    }

    #[test]
    fn a_later_reading_with_no_player_keeps_the_known_seat() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.2, 2, 0, 10.0);
        p.progress("/dev/input/event9", "", 0.3, 0, 0, 10.05);
        assert_eq!(p.now(10.05)[0].player, 2);
    }

    #[test]
    fn an_oversize_key_is_cut_on_a_character_boundary() {
        let long = "é".repeat(80); // 160 bytes, two per character
        assert_eq!(
            clip(&long).len(),
            94,
            "cut to the last whole character under the limit"
        );
        let mut p = fresh();
        p.progress(&long, "", 0.5, 1, 0, 10.0);
        p.seated(&long, "", 1);
        assert!(p.now(10.0).is_empty(), "and matched the same way it was stored");
    }

    #[test]
    fn two_nameless_holds_at_once_share_one_drawing() {
        // An older daemon gives no way to tell two nameless pads apart, so a
        // second nameless press reads as the first one's, not a second drawing.
        let mut p = fresh();
        p.progress("", "", 0.2, 1, 0, 10.0);
        p.progress("", "", 0.3, 2, 0, 10.01);
        assert_eq!(p.now(10.01).len(), 1);
    }

    #[test]
    fn a_reading_past_full_is_drawn_full() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 1.5, 1, 0, 10.0);
        assert_eq!(p.now(10.0)[0].fraction, 1.0);
    }

    #[test]
    fn presses_in_the_same_instant_keep_their_order() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "", 0.1, 1, 0, 10.0);
        p.progress("/dev/input/event12", "", 0.1, 2, 0, 10.0);
        let keys: Vec<String> = p.now(10.0).into_iter().map(|hold| hold.key).collect();
        assert_eq!(keys, ["/dev/input/event9", "/dev/input/event12"]);
        p.claim("", "", 1, 0, 10.0);
        p.claim("", "", 2, 0, 10.0);
        assert_eq!(p.joined(10.0), [(1, 0), (2, 0)]);
    }

    #[test]
    fn a_key_at_the_limit_is_kept_whole_and_one_over_is_cut() {
        assert_eq!(clip(&"a".repeat(KEY_MAX)).len(), KEY_MAX);
        assert_eq!(clip(&"a".repeat(KEY_MAX + 1)).len(), KEY_MAX);
    }

    #[test]
    fn a_hold_and_its_seat_keep_the_pad_s_drawing() {
        let mut p = fresh();
        p.progress("/dev/input/event9", "Xbox Pad", 0.5, 1, 7, 10.0);
        assert_eq!(p.now(10.0)[0].icon, 7);
        p.claim("/dev/input/event9", "Xbox Pad", 1, 7, 10.1);
        assert_eq!(p.joined(10.1), [(1, 7)]);
    }
}
