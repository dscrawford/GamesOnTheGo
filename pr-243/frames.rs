//! Throwaway: dumps the painter's frames for PR #243's visuals (not committed).
use std::collections::BTreeSet;

use gotg_killswitch::consoles::{self, CONSOLES};
use gotg_killswitch::frame::{Frame, ROWS_MAX};
use gotg_killswitch::icons::icon_for;
use gotg_killswitch::menu::{Menu, Row};
use gotg_killswitch::pairing::Shown;
use gotg_killswitch::pressing::Held;
use gotg_killswitch::views;

#[test]
fn dump() {
    let out = std::env::var("VIZ_OUT").expect("VIZ_OUT");
    let deck = icon_for("Steam Deck", Some("28de:1205"));
    let xbox = icon_for("Xbox Wireless Controller", Some("045e:0b13"));
    let guest = icon_for("8BitDo Ultimate 2C Wireless Controller", Some("2dc8:310a"));
    let rows = vec![
        Row {
            icon: Some(deck),
            off: false,
        },
        Row {
            icon: Some(xbox),
            off: false,
        },
    ];
    let console = consoles::for_platform("n64");
    let joined = [
        Shown {
            player: 1,
            icon: deck,
            fresh: false,
        },
        Shown {
            player: 2,
            icon: xbox,
            fresh: false,
        },
    ];
    let bar = || Frame::pack(1.0, 0.0, &[], &joined);
    std::fs::write(format!("{out}/before.bin"), bar().encode()).unwrap();
    let mut menu = Menu::open_guest(rows, guest, "event9", &BTreeSet::new());
    menu.tick(&BTreeSet::new(), 0.0);
    let held: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
    let frame = views::menu_frame(&menu.view(0.1), console, &CONSOLES[console], &held, true, 0, 0);
    std::fs::write(format!("{out}/after.bin"), bar().with_menu(Some(frame)).encode()).unwrap();
    println!("icons deck={deck} xbox={xbox} guest={guest}");
}
