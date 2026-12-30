//! What to draw, worked out from what the kill switch knows: the seats as the
//! menu lists them, the menu and the rebind as a frame carries them. Each is
//! a pure map from state to a value and the corners (more seats than a frame
//! holds, a drawing numbered like the empty marker, a control the console
//! does not have) are worth a test. Reading a pad is not here; the loop does
//! that and hands over what was `Held`.

use std::collections::HashMap;

use crate::consoles::Console;
use crate::events::Seat;
use crate::frame::{self, EMPTY_SEAT, MenuFrame, ROWS_MAX, Rebinding};
use crate::hover::Target;
use crate::menu::{self, Row};
use crate::pressing::Held;
use crate::rebind::{Rebind, View};
use crate::seating::Seating;

/// The seats as the menu lists them: every slot danstick has, each with the
/// drawing of the pad in it, looked up once per node.
pub fn seat_rows(rebind: &Rebind, seating: &Seating, icons: &mut HashMap<String, u8>) -> Vec<Row> {
    rows_for(
        rebind.seated(),
        rebind.ports_off(),
        rebind.rumble_off(),
        seating.slots(),
        icons,
        crate::icons::resolve,
    )
}

/// `seat_rows`, with the icon lookup (which reads /sys) handed in.
pub fn rows_for(
    seated: &[Seat],
    ports_off: &[i32],
    rumble_off: &[i32],
    slots: i32,
    icons: &mut HashMap<String, u8>,
    mut resolve: impl FnMut(&str, &str) -> u8,
) -> Vec<Row> {
    let slots = seated
        .iter()
        .map(|seat| seat.player)
        .max()
        .unwrap_or(0)
        .max(slots)
        .clamp(1, menu::SEATS_MAX as i32);
    (1..=slots)
        .map(|player| Row {
            icon: seated.iter().find(|seat| seat.player == player).map(|seat| {
                let key = format!("{}|{}", seat.node, seat.name);
                *icons
                    .entry(key)
                    .or_insert_with(|| resolve(&seat.node, &seat.name))
            }),
            off: ports_off.contains(&player),
            rumble_off: rumble_off.contains(&player),
        })
        .collect()
}

/// The controls the cursor can stand on: every one the drawing places.
pub fn targets(console: &Console) -> Vec<Target> {
    console
        .controls
        .iter()
        .enumerate()
        .filter_map(|(control, c)| c.anchor.map(|at| Target { control, at }))
        .collect()
}

pub fn menu_frame(
    view: &menu::View,
    console_index: usize,
    console: &Console,
    held: &[Held; ROWS_MAX],
    reset: bool,
    paddles: u32,
    stream: frame::StreamWords,
) -> MenuFrame {
    let mut icons = [EMPTY_SEAT; ROWS_MAX];
    let mut off = 0u32;
    let mut rumble_off = 0u32;
    for (at, row) in view.rows.iter().take(ROWS_MAX).enumerate() {
        // A drawing numbered like the empty marker would read as empty.
        icons[at] = row.icon.map_or(EMPTY_SEAT, |icon| icon.min(EMPTY_SEAT - 1));
        if row.off {
            off |= 1 << at;
        }
        if row.rumble_off {
            rumble_off |= 1 << at;
        }
    }
    let guest = (view.owner == crate::menu::GUEST).then(|| frame::guest_flags(view.guest));
    MenuFrame {
        // The wire's owner 0 is no menu: a guest's is the seat it stands in.
        owner: if guest.is_some() {
            view.guest.map_or(1, |at| at as i32 + 1)
        } else {
            view.owner
        },
        rows: view.rows.len().min(ROWS_MAX) as u32,
        icons,
        focus: view.focus as u32,
        carried: view.carried.unwrap_or(0),
        a_fill: view.a_fill,
        b_fill: view.b_fill,
        off,
        rumble_off,
        console: console_index as u32,
        pressed: std::array::from_fn(|at| console.pressed(&held[at])),
        sticks: std::array::from_fn(|at| held[at].sticks),
        testing: view.testing,
        hover: view.hover.and_then(|at| i32::try_from(at).ok()).unwrap_or(-1),
        flags: u32::from(reset)
            | u32::from(view.notice) << 1
            | u32::from(view.back_row) << 2
            | if view.asking_defaults {
                frame::FLAG_ASK_DEFAULTS
            } else {
                0
            }
            | guest.unwrap_or(0),
        paddles,
        saves: frame::Saves {
            row: view.saves_row,
            states_row: view.states_row,
            browse: view.saves,
        },
        stream,
        settings: frame::SettingsWords::new(&view.settings),
        configure: frame::ConfigureWords::new(
            view.configure.as_ref(),
            &console
                .controls
                .iter()
                .map(|control| control.id)
                .collect::<Vec<_>>(),
        ),
    }
}

/// `source` is the drawing of the pad in the hand, when it has back buttons to add.
pub fn rebinding(
    view: &View,
    held: &Held,
    console: &Console,
    console_index: usize,
    source: Option<usize>,
) -> Rebinding {
    Rebinding {
        player: view.player,
        console: console_index as u32,
        control: console
            .control(&view.control)
            .and_then(|at| i32::try_from(at).ok())
            .unwrap_or(-1),
        index: view.index,
        total: view.total,
        finish: view.finish as f32,
        ended: match view.stored {
            None => 0,
            Some(true) => 1,
            Some(false) => 2,
        },
        pressed: console.pressed(held),
        sticks: held.sticks,
        source: source
            .filter(|_| view.adding)
            .and_then(|at| u32::try_from(at + 1).ok())
            .unwrap_or(0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::consoles::{CONSOLES, for_platform};

    fn seat(player: i32, node: &str) -> Seat {
        Seat {
            node: node.into(),
            name: format!("pad {player}"),
            player,
            mapped: true,
        }
    }

    fn view(rows: Vec<Row>) -> menu::View {
        menu::View {
            owner: 2,
            rows,
            guest: None,
            focus: 1,
            carried: None,
            a_fill: 0.5,
            b_fill: 0.25,
            testing: false,
            saves_row: true,
            states_row: false,
            settings: Default::default(),
            back_row: false,
            saves: None,
            hover: None,
            notice: false,
            asking_defaults: false,
            configure: None,
        }
    }

    #[test]
    fn every_drawn_control_of_every_console_can_be_reached_by_the_cursor() {
        use crate::hover::{self, Hover, Way};
        for console in CONSOLES.iter() {
            let targets = targets(console);
            let mut reached = std::collections::BTreeSet::new();
            let mut frontier = vec![Hover::Whole];
            while let Some(from) = frontier.pop() {
                for way in [Way::Up, Way::Down, Way::Left, Way::Right] {
                    if let Hover::Control(c) = hover::step(&targets, from, way)
                        && reached.insert(c)
                    {
                        frontier.push(Hover::Control(c));
                    }
                }
            }
            let missed: Vec<&str> = targets
                .iter()
                .filter(|t| !reached.contains(&t.control))
                .map(|t| console.controls[t.control].id)
                .collect();
            assert!(
                missed.is_empty(),
                "{}: {missed:?} cannot be hovered",
                console.name
            );
        }
    }

    #[test]
    fn the_frame_carries_the_hover_and_whether_reset_is_offered() {
        let console = &CONSOLES[for_platform("n64")];
        let held = std::array::from_fn(|_| Held::default());
        let mut hovered = view(vec![]);
        hovered.hover = Some(3);
        hovered.notice = true;
        let frame = menu_frame(&hovered, 0, console, &held, true, 0, Default::default());
        assert_eq!((frame.hover, frame.flags), (3, 0b11));
        let frame = menu_frame(&view(vec![]), 0, console, &held, false, 0, Default::default());
        assert_eq!((frame.hover, frame.flags), (-1, 0));
    }

    #[test]
    fn every_slot_danstick_has_is_a_row_with_the_drawing_of_whoever_sits_in_it() {
        let mut icons = HashMap::new();
        let rows = rows_for(&[seat(2, "e2")], &[2], &[2], 4, &mut icons, |_, _| 7);
        assert_eq!(
            rows,
            vec![
                Row {
                    icon: None,
                    off: false,
                    rumble_off: false
                },
                Row {
                    icon: Some(7),
                    off: true,
                    rumble_off: true
                },
                Row {
                    icon: None,
                    off: false,
                    rumble_off: false
                },
                Row {
                    icon: None,
                    off: false,
                    rumble_off: false
                },
            ]
        );
    }

    #[test]
    fn a_seat_past_the_slots_danstick_reported_still_gets_a_row_up_to_the_most_a_menu_lists() {
        let mut icons = HashMap::new();
        let rows = rows_for(&[seat(6, "e6")], &[], &[], 4, &mut icons, |_, _| 1);
        assert_eq!(rows.len(), 6);
        assert_eq!(rows[5].icon, Some(1));
        let rows = rows_for(&[seat(99, "e")], &[], &[], 4, &mut icons, |_, _| 1);
        assert_eq!(rows.len(), menu::SEATS_MAX, "no more than the menu has room for");
        assert_eq!(
            rows_for(&[], &[], &[], 0, &mut icons, |_, _| 1).len(),
            1,
            "at least one"
        );
    }

    #[test]
    fn a_pad_is_looked_up_once_per_node_and_name() {
        let mut icons = HashMap::new();
        let mut lookups = 0;
        for _ in 0..3 {
            rows_for(&[seat(1, "e1")], &[], &[], 1, &mut icons, |_, _| {
                lookups += 1;
                3
            });
        }
        assert_eq!(lookups, 1);
    }

    #[test]
    fn the_menu_frame_marks_empty_seats_off_ports_and_keeps_a_drawing_from_looking_empty() {
        let console = &CONSOLES[for_platform("n64")];
        let rows = vec![
            Row {
                icon: Some(4),
                off: false,
                rumble_off: true,
            },
            Row {
                icon: None,
                off: true,
                rumble_off: false,
            },
            Row {
                icon: Some(EMPTY_SEAT),
                off: false,
                rumble_off: false,
            },
        ];
        let held: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
        let frame = menu_frame(&view(rows), 3, console, &held, false, 0, Default::default());
        assert_eq!(frame.icons[..4], [4, EMPTY_SEAT, EMPTY_SEAT - 1, EMPTY_SEAT]);
        assert_eq!((frame.rows, frame.off, frame.console), (3, 0b10, 3));
        assert_eq!(frame.rumble_off, 0b1, "seat one never shakes");
        assert_eq!((frame.owner, frame.focus, frame.carried), (2, 1, 0));
        assert!(frame.saves.row && frame.saves.browse.is_none());
    }

    #[test]
    fn the_menu_frame_lists_no_more_seats_than_a_frame_holds() {
        let console = &CONSOLES[for_platform("n64")];
        let rows = vec![
            Row {
                icon: Some(1),
                off: true,
                rumble_off: false
            };
            ROWS_MAX + 3
        ];
        let held: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
        let frame = menu_frame(&view(rows), 0, console, &held, false, 0, Default::default());
        assert_eq!(
            (frame.rows as usize, frame.off),
            (ROWS_MAX, u32::MAX >> (32 - ROWS_MAX))
        );
    }

    #[test]
    fn a_seats_presses_are_bits_of_the_consoles_own_list() {
        let console = &CONSOLES[for_platform("n64")];
        let first = console.controls[0].id;
        let mut held: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
        held[2].controls.insert(first.to_string());
        held[2].sticks = [0.5, -0.5, 0.0, 1.0];
        let frame = menu_frame(&view(vec![]), 0, console, &held, false, 0, Default::default());
        assert_eq!(frame.pressed[2], 1, "the first control is the lowest bit");
        assert_eq!((frame.pressed[0], frame.pressed[3]), (0, 0));
        assert_eq!(frame.sticks[2], [0.5, -0.5, 0.0, 1.0]);
    }

    fn walking(control: &str, stored: Option<bool>) -> View {
        View {
            player: 3,
            adding: false,
            control: control.into(),
            index: 2,
            total: 14,
            finish: 0.5,
            stored,
            held: None,
        }
    }

    #[test]
    fn a_rebind_names_the_control_by_its_place_in_the_consoles_list_or_minus_one() {
        let console = &CONSOLES[for_platform("n64")];
        let id = console.controls[1].id;
        let held = Held::default();
        let drawn = rebinding(&walking(id, None), &held, console, 5, None);
        assert_eq!((drawn.player, drawn.console, drawn.control), (3, 5, 1));
        assert_eq!((drawn.index, drawn.total, drawn.finish), (2, 14, 0.5));
        let before_first = rebinding(&walking("", None), &held, console, 5, None);
        assert_eq!(before_first.control, -1);
        let unknown = rebinding(&walking("no-such-control", None), &held, console, 5, None);
        assert_eq!(
            unknown.control, -1,
            "a control the console does not draw is walked unlabelled"
        );
    }

    #[test]
    fn a_rebinds_ending_is_kept_or_given_up_on() {
        let console = &CONSOLES[for_platform("n64")];
        let held = Held::default();
        let ended = |stored| rebinding(&walking("", stored), &held, console, 0, None).ended;
        assert_eq!((ended(None), ended(Some(true)), ended(Some(false))), (0, 1, 2));
    }

    #[test]
    fn the_deck_in_the_hand_is_drawn_only_while_a_button_is_added() {
        let console = &CONSOLES[for_platform("xboxseries")];
        let held = Held::default();
        let deck = crate::paddles::deck().expect("config/controllers/steamdeck.yaml");
        let adding = View {
            adding: true,
            ..walking("a", None)
        };
        assert_eq!(
            rebinding(&adding, &held, console, 0, Some(deck)).source,
            deck as u32 + 1
        );
        assert_eq!(
            rebinding(&walking("a", None), &held, console, 0, Some(deck)).source,
            0
        );
        assert_eq!(
            rebinding(&adding, &held, console, 0, None).source,
            0,
            "not a Deck"
        );
    }
}
