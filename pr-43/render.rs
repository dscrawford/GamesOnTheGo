//! Renders gotg-killswitch's real menu and rebind frames to SVG (raster layers
//! as an embedded PNG, labels as text). Args: <out-prefix> <title>.
use base64::Engine;
use gotg_killswitch::consoles::{self, CONSOLES};
use gotg_killswitch::frame::{MenuFrame, Rebinding, ROWS_MAX};
use gotg_killswitch::scene::{self, Align, Drawing, Scene};
use gotg_killswitch::shapes::Mesh;
use tiny_skia::*;

const W: i32 = 1280;

fn mesh(px: &mut Pixmap, m: &Mesh) {
    for t in m.indices.chunks(3) {
        let v: Vec<_> = t.iter().map(|&i| m.vertices[i as usize]).collect();
        let a = (v[0].colour.a + v[1].colour.a + v[2].colour.a) / 3.0;
        if a <= 0.01 { continue; }
        let c = v.iter().fold((0.0, 0.0, 0.0), |s, x| (s.0 + x.colour.r / 3.0, s.1 + x.colour.g / 3.0, s.2 + x.colour.b / 3.0));
        let mut pb = PathBuilder::new();
        pb.move_to(v[0].x, v[0].y); pb.line_to(v[1].x, v[1].y); pb.line_to(v[2].x, v[2].y); pb.close();
        let Some(p) = pb.finish() else { continue };
        let mut paint = Paint::default();
        paint.set_color(Color::from_rgba(c.0, c.1, c.2, a.min(1.0)).unwrap());
        paint.anti_alias = true;
        px.fill_path(&p, &paint, FillRule::Winding, Transform::identity(), None);
    }
}

fn sprite(px: &mut Pixmap, s: &scene::Sprite) {
    let h = s.height.round().max(1.0) as u32;
    let got = if s.picture { consoles::picture(s.icon as usize, h) } else { gotg_killswitch::icons::silhouette(s.icon, h) };
    let Some((w, rgba)) = got else { return };
    let mut img = Pixmap::new(w, h).unwrap();
    for (i, p) in rgba.chunks(4).enumerate() {
        let c = ColorU8::from_rgba(
            (p[0] as f32 * s.colour.r) as u8, (p[1] as f32 * s.colour.g) as u8,
            (p[2] as f32 * s.colour.b) as u8, (p[3] as f32 * s.colour.a) as u8);
        img.pixels_mut()[i] = c.premultiply();
    }
    let (l, t) = ((s.cx - w as f32 / 2.0).round() as i32, (s.cy - h as f32 / 2.0).round() as i32);
    px.draw_pixmap(l, t, img.as_ref(), &PixmapPaint::default(), Transform::identity(), None);
}

fn hex(c: gotg_killswitch::shapes::Colour) -> String {
    format!("#{:02x}{:02x}{:02x}", (c.r * 255.0) as u8, (c.g * 255.0) as u8, (c.b * 255.0) as u8)
}

fn esc(s: &str) -> String { s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;") }

/// The drawing as an SVG fragment at y offset `dy`, and how many control names it says.
fn render(d: &Drawing, h: i32, console: usize) -> (String, usize) {
    let mut px = Pixmap::new(W as u32, h as u32).unwrap();
    px.fill(Color::from_rgba8(38, 52, 44, 255)); // a stand-in game behind the overlay
    mesh(&mut px, &d.under);
    for s in &d.sprites { sprite(&mut px, s); }
    mesh(&mut px, &d.lines);
    mesh(&mut px, &d.over);
    let png = px.encode_png().unwrap();
    let mut svg = format!(r#"<image width="{W}" height="{h}" href="data:image/png;base64,{}"/>"#,
        base64::engine::general_purpose::STANDARD.encode(png));
    for l in &d.labels {
        let anchor = match l.align { Align::Left => "start", Align::Centre => "middle", Align::Right => "end" };
        svg += &format!(r#"<text x="{}" y="{}" font-size="{}" fill="{}" fill-opacity="{}" text-anchor="{anchor}" dominant-baseline="central" font-family="DejaVu Sans" font-weight="bold">{}</text>"#,
            l.x, l.y, l.size * 0.8, hex(l.colour), l.colour.a, esc(&l.text));
    }
    let names = CONSOLES[console].controls.iter().filter(|c| d.labels.iter().any(|l| l.text == c.label)).count();
    (svg, names)
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let (out, title) = (&args[1], &args[2]);
    let n64 = consoles::for_platform("n64");
    let ctl = |id: &str| CONSOLES[n64].control(id).unwrap();
    let panel = scene::panel_height(800);
    let base = Scene { width: W, bar_height: scene::bar_height(800), position: 1.0, panel_height: panel, ..Scene::default() };
    let mut pressed = [0u64; ROWS_MAX];
    pressed[2] = 1 << ctl("a");
    let menu = Scene {
        menu: Some(MenuFrame {
            owner: 1, rows: 3, icons: [2, 255, 5, 255, 255, 255, 255, 255], focus: 0, carried: 0,
            a_fill: 0.0, b_fill: 0.0, off: 0, console: n64 as u32, pressed: pressed.map(|p| p as _),
            sticks: [[0.0; 4]; ROWS_MAX], testing: false, hover: -1, flags: 0,
            saves: Default::default(),
        }),
        ..base
    };
    let rebind = Scene {
        rebind: Some(Rebinding { player: 2, console: n64 as u32, control: ctl("b") as i32, index: 3, total: 14,
            finish: 0.0, ended: 0, pressed: 0, sticks: [0.0; 4] }),
        ..base
    };
    let h = panel.ceil() as i32;
    let head = 70;
    let mut body = String::new();
    let mut y = head;
    for (what, sc) in [("Menu: player 3 (green) pressing A", menu), ("Rebind: player 2 asked for B", rebind)] {
        let mut d = Drawing::default();
        scene::build(&sc, &mut d);
        let (frag, names) = render(&d, h, n64);
        body += &format!(r##"<text x="16" y="{}" font-size="20" fill="#ddd" font-family="DejaVu Sans">{what} -- {names} button name(s) drawn</text><g transform="translate(0,{})">{frag}</g>"##, y + 24, y + 36);
        y += 36 + h + 10;
    }
    let svg = format!(r##"<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}"><rect width="100%" height="100%" fill="#16161a"/><text x="16" y="34" font-size="28" font-weight="bold" fill="#fff" font-family="DejaVu Sans">{}</text><text x="16" y="60" font-size="17" fill="#aaa" font-family="DejaVu Sans">Real gotg-killswitch frames (scene::build), N64 layout. Legend: names are what the overlay draws; dots mark walked buttons.</text>{body}</svg>"##, esc(title));
    std::fs::write(format!("{out}.svg"), svg).unwrap();
}
