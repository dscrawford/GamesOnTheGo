//! Dumps the menu's real scene (before: the tester hovering one button; after:
//! Configure) as JSON for /workspace/viz/render.py. Not part of the repo.

use gotg_killswitch::bindings::Bound;
use gotg_killswitch::configure::Configure;
use gotg_killswitch::consoles::{self, CONSOLES};
use gotg_killswitch::frame::{ConfigureWords, EMPTY_SEAT, MenuFrame, ROWS_MAX};
use gotg_killswitch::scene::{self, Drawing, Scene};
use serde_json::{Value, json};

fn mesh(m: &gotg_killswitch::shapes::Mesh) -> Value {
    let tris: Vec<Value> = m
        .indices
        .chunks(3)
        .filter(|t| t.len() == 3)
        .map(|t| {
            let v: Vec<Value> = t
                .iter()
                .map(|&i| {
                    let v = &m.vertices[i as usize];
                    json!([v.x, v.y, v.colour.r, v.colour.g, v.colour.b, v.colour.a])
                })
                .collect();
            Value::Array(v)
        })
        .collect();
    Value::Array(tris)
}

fn dump(scene: &Scene, name: &str, out: &std::path::Path) {
    let mut drawing = Drawing::default();
    scene::build(scene, &mut drawing);
    let mut sprites = Vec::new();
    for (n, s) in drawing.sprites.iter().enumerate() {
        let h = s.height.round().max(1.0) as u32;
        let pic = if s.picture {
            consoles::picture(s.icon as usize, h)
        } else {
            gotg_killswitch::icons::silhouette(s.icon, h)
        };
        if let Some((w, rgba)) = pic {
            let file = out.join(format!("{name}-sprite{n}.rgba"));
            std::fs::write(&file, &rgba).expect("sprite");
            sprites.push(json!({"file": file, "w": w, "h": h, "cx": s.cx, "cy": s.cy, "picture": s.picture,
                "colour": [s.colour.r, s.colour.g, s.colour.b, s.colour.a]}));
        }
    }
    let labels: Vec<Value> = drawing
        .labels
        .iter()
        .map(|l| {
            json!({"text": l.text, "x": l.x, "y": l.y, "size": l.size,
                "colour": [l.colour.r, l.colour.g, l.colour.b, l.colour.a], "align": format!("{:?}", l.align)})
        })
        .collect();
    let doc = json!({"width": scene.width, "height": scene.panel_height.ceil(),
        "under": mesh(&drawing.under), "lines": mesh(&drawing.lines), "over": mesh(&drawing.over),
        "sprites": sprites, "labels": labels});
    std::fs::write(out.join(format!("{name}.json")), doc.to_string()).expect("json");
}

fn frame(console: usize) -> MenuFrame {
    let mut icons = [EMPTY_SEAT; ROWS_MAX];
    let names = gotg_killswitch::icons::NAMES;
    let at = |n: &str| names.iter().position(|x| *x == n).unwrap_or(0) as u8;
    icons[0] = at("xbox");
    icons[1] = at("playstation");
    MenuFrame {
        owner: 1,
        rows: 2,
        icons,
        focus: 2,
        carried: 0,
        a_fill: 0.0,
        b_fill: 0.0,
        off: 0,
        console: console as u32,
        pressed: [0; ROWS_MAX],
        sticks: [[0.0; 4]; ROWS_MAX],
        testing: false,
        hover: -1,
        flags: 1,
        paddles: 0,
        saves: Default::default(),
        stream: Default::default(),
        settings: Default::default(),
        configure: Default::default(),
    }
}

#[test]
fn dump_before_and_after() {
    let Some(out) = std::env::var_os("VIZ_OUT") else {
        return;
    };
    let out = std::path::PathBuf::from(out);
    let console = consoles::for_platform("gamecube");
    let gc = &CONSOLES[console];
    let base = Scene {
        width: 1280,
        bar_height: scene::bar_height(800),
        position: 1.0,
        panel_height: scene::panel_height(800),
        ..Scene::default()
    };
    // Before: the tester, the cursor on B.
    let mut before = frame(console);
    before.hover = gc.control("b").map_or(-1, |b| b as i32);
    dump(&Scene { menu: Some(before), ..base.clone() }, "before", &out);
    // After: Configure for seat 2 (a DualSense), B chosen, danstick's answer as it would come.
    let event = json!({"event": "bindings", "player": 2, "asked": "console:gamecube", "scope": "console:gamecube",
        "walked": true, "controls": {
        "a": [{"own": "a", "sdl": "b0"}], "b": [{"own": "x", "sdl": "b2"}], "x": [{"own": "b", "sdl": "b1"}],
        "y": [{"own": "y", "sdl": "b3"}], "start": [{"own": "start", "sdl": "b9"}],
        "dpup": [{"own": "dpup", "sdl": "h0.1"}], "dpdown": [{"own": "dpdown", "sdl": "h0.4"}],
        "dpleft": [{"own": "dpleft", "sdl": "h0.8"}], "dpright": [{"own": "dpright", "sdl": "h0.2"}],
        "lefttrigger": [{"own": "lefttrigger", "sdl": "+a2"}], "righttrigger": [{"own": "righttrigger", "sdl": "+a5"}],
        "leftshoulder": [{"own": "leftshoulder", "sdl": "b4"}, {"own": "rightshoulder", "sdl": "b5"}]}});
    let listing = Bound::parse(event.as_object().expect("object")).expect("a listing");
    let (mut screen, _) = Configure::open(2, gc.controls.len(), true);
    screen.selected = gc.control("b").unwrap_or(0);
    screen.listed(listing);
    let ids: Vec<&str> = gc.controls.iter().map(|c| c.id).collect();
    let mut after = frame(console);
    after.focus = 1;
    after.configure = ConfigureWords::new(Some(&screen), &ids);
    dump(&Scene { menu: Some(after), ..base }, "after", &out);
}
