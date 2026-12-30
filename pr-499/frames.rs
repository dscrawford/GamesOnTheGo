//! Throwaway: dumps the painter's menu frames for the PR's visuals (not committed).
use std::collections::BTreeSet;

use gotg_killswitch::consoles::{self, CONSOLES};
use gotg_killswitch::frame::{Frame, ROWS_MAX};
use gotg_killswitch::icons::icon_for;
use gotg_killswitch::menu::{Menu, Row};
use gotg_killswitch::pairing::Shown;
use gotg_killswitch::pressing::Held;
use gotg_killswitch::views;

fn held(names: &[&str]) -> BTreeSet<String> {
    names.iter().map(|n| n.to_string()).collect()
}

#[test]
fn dump() {
    let out = std::env::var("VIZ_OUT").expect("VIZ_OUT");
    let deck = icon_for("Steam Deck", Some("28de:1205"));
    let xbox = icon_for("Xbox Wireless Controller", Some("045e:0b13"));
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
    let console = consoles::for_platform("n64");
    let table = gotg_killswitch::settings::Table::parse(include_str!("settings-table.json")).expect("table");
    let resolved = gotg_killswitch::settings::resolve(
        &table,
        &serde_json::json!({}),
        &gotg_killswitch::settings::Scope {
            machine: "deck-handheld".into(),
            console: "gb".into(),
            game: "x".into(),
        },
    );
    let session = gotg_killswitch::settings::Session {
        gamescope: true,
        ..Default::default()
    };
    let settings = gotg_killswitch::settings_menu::Settings::new(&table, session, &resolved);
    let held_all: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
    let dump = |name: &str, menu: &Menu, now: f64, held: &[Held; ROWS_MAX]| {
        let frame = views::menu_frame(
            &menu.view(now),
            console,
            &CONSOLES[console],
            held,
            true,
            0,
            Default::default(),
        );
        let bar = Frame::pack(1.0, &[], &joined).with_menu(Some(frame));
        std::fs::write(format!("{out}/{name}.bin"), bar.encode()).unwrap();
    };
    let open = |extras: bool| {
        let mut menu = Menu::open(1, rows.clone(), &BTreeSet::new());
        if extras {
            menu = menu
                .with_saves()
                .with_states()
                .with_settings(settings.clone())
                .with_back();
        }
        menu.tick(&BTreeSet::new(), 0.0);
        menu
    };
    let step = |menu: &mut Menu, name: &str, t: f64| {
        menu.tick(&held(&[name]), t);
        menu.tick(&BTreeSet::new(), t + 0.02);
    };
    // 1. Opened, with every extra: the cursor on Change bindings.
    let menu = open(true);
    dump("grid", &menu, 0.1, &held_all);
    // 2. Plain game, one row: Try buttons lit.
    let mut menu = open(false);
    step(&mut menu, "dpright", 0.1);
    dump("plain-try", &menu, 0.2, &held_all);
    // 3. Exit asked.
    let mut menu = open(true);
    step(&mut menu, "dpdown", 0.1);
    step(&mut menu, "dpdown", 0.2);
    step(&mut menu, "dpright", 0.3);
    step(&mut menu, "a", 0.4);
    dump("confirm", &menu, 0.5, &held_all);
    // 4. Trying buttons, A held half way to stopping.
    let mut menu = open(false);
    step(&mut menu, "dpright", 0.1);
    step(&mut menu, "a", 0.2);
    menu.tick(&held(&["a"]), 1.0);
    menu.tick(&held(&["a"]), 1.5);
    let mut pressing: [Held; ROWS_MAX] = std::array::from_fn(|_| Held::default());
    pressing[0] = Held {
        controls: held(&["a"]),
        sticks: [0.6, -0.4, 0.0, 0.0],
    };
    dump("trying", &menu, 1.5, &pressing);
}
