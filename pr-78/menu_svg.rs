//! The overlay's menu as its own scene code builds it, written out as SVG.
//! usage: menu_svg <focus> <a_fill> <flags>   (copied into examples/ for the render only)

use gotg_killswitch::frame::{EMPTY_SEAT, MenuFrame, ROWS_MAX, Saves};
use gotg_killswitch::scene::{Align, Drawing, Scene, bar_height, build, panel_height};
use gotg_killswitch::shapes::{Colour, Mesh};

fn rgba(c: Colour) -> String {
    format!(
        "rgba({},{},{},{:.3})",
        (c.r * 255.0) as u8,
        (c.g * 255.0) as u8,
        (c.b * 255.0) as u8,
        c.a
    )
}

fn mesh(out: &mut String, m: &Mesh) {
    for t in m.indices.chunks(3) {
        let [a, b, c] = [t[0], t[1], t[2]].map(|i| m.vertices[i as usize]);
        out.push_str(&format!(
            "<polygon points='{},{} {},{} {},{}' fill='{}'/>\n",
            a.x, a.y, b.x, b.y, c.x, c.y, rgba(a.colour)
        ));
    }
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let focus: u32 = args[1].parse().expect("focus");
    let a_fill: f32 = args[2].parse().expect("fill");
    let flags: u32 = args[3].parse().expect("flags");
    let mut icons = [EMPTY_SEAT; ROWS_MAX];
    icons[0] = 2;
    icons[2] = 5;
    let scene = Scene {
        width: 1280,
        bar_height: bar_height(800),
        position: 1.0,
        panel_height: panel_height(800),
        menu: Some(MenuFrame {
            owner: 1,
            rows: 3,
            icons,
            focus,
            carried: 0,
            a_fill,
            b_fill: 0.0,
            off: 0,
            console: gotg_killswitch::consoles::for_platform("n64") as u32,
            pressed: [0; ROWS_MAX],
            sticks: [[0.0; 4]; ROWS_MAX],
            testing: false,
            hover: -1,
            flags,
            saves: Saves::default(),
        }),
        ..Scene::default()
    };
    let mut d = Drawing::default();
    build(&scene, &mut d);
    let mut out = String::from(
        "<svg xmlns='http://www.w3.org/2000/svg' width='1280' height='800'>\n<rect width='1280' height='800' fill='#2b3a2b'/>\n",
    );
    mesh(&mut out, &d.under);
    for s in &d.sprites {
        let w = s.height * if s.picture { 1.6 } else { 1.4 };
        out.push_str(&format!(
            "<rect x='{}' y='{}' width='{}' height='{}' rx='8' fill='none' stroke='{}' stroke-width='3' stroke-dasharray='{}'/>\n",
            s.cx - w / 2.0,
            s.cy - s.height / 2.0,
            w,
            s.height,
            rgba(s.colour),
            if s.picture { "8 6" } else { "0" }
        ));
    }
    mesh(&mut out, &d.lines);
    mesh(&mut out, &d.over);
    for l in &d.labels {
        let anchor = match l.align {
            Align::Centre => "middle",
            Align::Left => "start",
            Align::Right => "end",
        };
        out.push_str(&format!(
            "<text x='{}' y='{}' font-family='DejaVu Sans' font-weight='bold' font-size='{}' fill='{}' xml:space='preserve' text-anchor='{}' dominant-baseline='central'>{}</text>\n",
            l.x, l.y, l.size, rgba(l.colour), anchor, esc(&l.text)
        ));
    }
    out.push_str("</svg>\n");
    print!("{out}");
}
