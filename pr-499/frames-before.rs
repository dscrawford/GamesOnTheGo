//! Throwaway: the development branch's menu frames, for the PR's before images.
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
    let rows = vec![Row { icon: Some(deck), off: false }, Row { icon: Some(xbox), off: false }];
    let joined = [Shown { player: 1, icon: deck, fresh: false }, Shown { player: 2, icon: xbox, fresh: false }];
    let console = consoles::for_platform("n64");
    let table = gotg_killswitch::settings::Table::parse(include_str!("settings-table.json")).expect("table");
    let resolved = gotg_killswitch::settings::resolve(
        &table,
        &serde_json::json!({}),
        &gotg_killswitch::settings::Scope { machine: "deck-handheld".into(), console: "gb".into(), game: "x".into() },
    );
    let session = gotg_killswitch::settings::Session { gamescope: true, ..Default::default() };
    let settings = gotg_killswitch::settings_menu::Settings::new(&table, session, &resolved);
    let held: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
    let dump = |name: &str, menu: &Menu, now: f64| {
        let frame = views::menu_frame(&menu.view(now), console, &CONSOLES[console], &held, true, 0, Default::default());
        let bar = Frame::pack(1.0, 0.0, &[], &joined).with_menu(Some(frame));
        std::fs::write(format!("{out}/{name}.bin"), bar.encode()).expect("write");
    };
    let mut menu = Menu::open(1, rows.clone(), &BTreeSet::new())
        .with_saves()
        .with_states()
        .with_settings(settings.clone())
        .with_back();
    menu.tick(&BTreeSet::new(), 0.0);
    dump("grid", &menu, 0.1);
    let mut menu = Menu::open(1, rows.clone(), &BTreeSet::new());
    menu.tick(&BTreeSet::new(), 0.0);
    dump("plain-try", &menu, 0.1);
}
