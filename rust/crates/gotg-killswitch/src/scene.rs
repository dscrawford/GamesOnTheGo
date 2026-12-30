//! What one frame of the bar looks like -- no SDL, so a test can ask where
//! the ring is and whether the bar is on screen at all.
//!
//! The bar comes down from the top edge for two reasons and shows one at a
//! time:
//!
//!   - somebody is holding the exit chord: a red ring closes slowly across
//!     the hold, an X firming up inside it, and the game stops when it
//!     closes. This outranks everything; it is the one thing on screen that
//!     is about to end the session.
//!   - somebody is joining: the pad's own drawing -- the picker's -- revealed
//!     clockwise in its seat's colour over a dim copy of itself, the way the
//!     picker's strip draws a hold, so a hold looks like one thing wherever
//!     it happens. A seat just taken is the whole drawing with a tick, for a
//!     moment before the bar goes back up.
//!
//! Flat shapes are a mesh; a drawing is a [`Sprite`] the painter draws from
//! a texture. What goes over a drawing (the tick) is a second mesh.

use crate::consoles::CONSOLES;
use crate::frame::{EMPTY_SEAT, MenuFrame, Rebinding, Saying};
use crate::leaders;
use crate::loading::SaveLine;
use crate::menu::{Browse, COLUMNS, Listed, Tile};
use crate::shapes::{Colour, Mesh};
use crate::states::StateLine;
use crate::stream::{self, Live, Stats};
use crate::text;
use crate::theme;

/// A pixel and a bit: wider reads as blur, narrower as the staircase back.
const FEATHER: f32 = 1.25;

/// The bar: the picker's background, nearly opaque.
const BAR: Colour = Colour::rgb(theme::BACKGROUND, 0.88);
const RED: Colour = Colour {
    r: 230.0 / 255.0,
    g: 40.0 / 255.0,
    b: 40.0 / 255.0,
    a: 1.0,
};

/// One frame's worth of what the kill switch knows.
#[derive(Debug, Clone, Default)]
pub struct Scene<'a> {
    /// The surface, in pixels.
    pub width: i32,
    /// The bar, in pixels: see [`bar_height`].
    pub bar_height: f32,
    /// The bar: 0 out of sight, 1 all the way down.
    pub position: f64,
    /// Pads holding to join, oldest first: how far, the seat each fills, and
    /// the drawing that stands for it.
    pub fractions: &'a [f32],
    pub players: &'a [i32],
    pub hold_icons: &'a [u8],
    /// The seats on the bar, by player, and their drawings; a bit of
    /// `joined_fresh` per entry says which were just taken and get a tick.
    pub joined: &'a [i32],
    pub joined_icons: &'a [u8],
    pub joined_fresh: u32,
    /// 0..1 through the exit hold; 0 when not held.
    pub exit_progress: f64,
    /// The panel a rebind pulls down, in pixels: see [`panel_height`].
    pub panel_height: f32,
    /// A controller being rebound, if one is.
    pub rebind: Option<Rebinding>,
    /// The menu, if somebody has it down.
    pub menu: Option<MenuFrame>,
    /// Something the bar says on its own.
    pub saying: Saying,
    /// danstick has nobody seated and nobody joining.
    pub nobody: bool,
    /// The saves the menu lists, as the client said them: read by the
    /// painter from the session, never carried in a frame.
    pub saves: &'a [SaveLine],
    pub states: &'a [StateLine],
    /// The stream this machine plays and what it is now, read by the painter
    /// from the client's files.
    pub stream_live: Option<&'a Live>,
    pub stream_stats: Option<&'a Stats>,
    /// The settings table, which names the sections and lines the frame
    /// gives as numbers (`GOTG_SETTINGS`).
    pub settings: Option<&'a crate::settings::Table>,
}

/// A controller's drawing, centred at (`cx`, `cy`) and `height` tall: shown
/// in `colour` clockwise from twelve through `revealed` of a turn, over the
/// whole of it in `under` where it is not yet.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Sprite {
    pub icon: u8,
    pub cx: f32,
    pub cy: f32,
    pub height: f32,
    pub colour: Colour,
    pub revealed: f32,
    pub under: Colour,
    /// A console's drawing in its own colours ([`crate::consoles::picture`];
    /// `icon` is then the console), rather than a pad's silhouette.
    pub picture: bool,
}

/// A pad's silhouette, whole, in `colour`: what every seat, presser and
/// joined icon is. A hold on its way in overrides `revealed`.
fn controller_sprite(icon: u8, cx: f32, cy: f32, height: f32, colour: Colour) -> Sprite {
    Sprite {
        icon,
        cx,
        cy,
        height,
        colour,
        revealed: 1.0,
        under: Colour::rgb(theme::EMPTY, 1.0),
        picture: false,
    }
}

/// A console's drawing in its own colours, whole: the controller a rebind
/// or the menu's test is about. Untinted -- the vertex colour multiplies the
/// drawing's own.
fn lit(console: u32, cx: f32, cy: f32, height: f32) -> Sprite {
    Sprite {
        picture: true,
        ..controller_sprite(
            u8::try_from(console).unwrap_or(0),
            cx,
            cy,
            height,
            Colour::rgb([255, 255, 255], 1.0),
        )
    }
}

/// Where a label sits against its point: its left edge, its middle, or its
/// right edge there; vertically it is always centred on the point.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Align {
    Left,
    Centre,
    Right,
}

/// A line of words, drawn last, over everything else.
#[derive(Debug, Clone, PartialEq)]
pub struct Label {
    pub text: String,
    pub x: f32,
    pub y: f32,
    pub size: f32,
    pub colour: Colour,
    pub align: Align,
}

/// A frame: flat shapes under the drawings, the drawings, what goes on top
/// of them, and the words. Reused from frame to frame.
#[derive(Debug, Clone, Default)]
pub struct Drawing {
    pub under: Mesh,
    pub sprites: Vec<Sprite>,
    /// Leader lines: over the drawing they point into, under its ring.
    pub lines: Mesh,
    pub over: Mesh,
    pub labels: Vec<Label>,
}

impl Drawing {
    fn clear(&mut self) {
        self.under.clear();
        self.sprites.clear();
        self.lines.clear();
        self.over.clear();
        self.labels.clear();
    }
}

/// The bar's height on a screen this tall: big enough to read from a sofa,
/// small enough to leave the game alone. A number rather than worked out
/// from the surface, because on layer-shell the surface *is* the bar and on
/// X11 it is the whole screen. A share of the screen with no ceiling: a cap
/// of 128 px, set for desktop monitors, made it 5.9% of a 4K television
/// against 8.5% of the Deck's own screen. A floor, for a little window.
pub fn bar_height(screen_height: i32) -> f32 {
    (screen_height as f32 * 0.085).max(48.0).round()
}

/// How far a rebind pulls the bar down: room for a controller's drawing big
/// enough to find one button on from a sofa. The overlay's window is this
/// tall wherever it is only a strip, so the panel has somewhere to be.
pub fn panel_height(screen_height: i32) -> f32 {
    (screen_height as f32 * 0.55)
        .round()
        .max(bar_height(screen_height))
}

/// The colour of a seat: config/theme.yaml's `players`, the picker's four.
/// A seat past the last wraps, as the picker's does.
pub fn player_colour(player: i32) -> Colour {
    // `player` crosses the painter's pipe; any i32 is drawable, none panics.
    let Some(seat) = player.checked_sub(1).and_then(|seat| usize::try_from(seat).ok()) else {
        return Colour::rgb(theme::TEXT_DIM, 1.0);
    };
    Colour::rgb(theme::PLAYERS[seat % theme::PLAYERS.len()], 1.0)
}

/// Where the n-th of `count` items sits across a bar this wide: centred, a
/// fixed step apart.
pub fn item_x(width: i32, bar_height: f32, index: usize, count: usize) -> f32 {
    let step = bar_height * 1.15;
    let span = step * count.saturating_sub(1) as f32;
    width as f32 / 2.0 - span / 2.0 + step * index as f32
}

/// The card everything sits on: centred on the top edge, `w` wide and `h`
/// tall, its bottom corners rounded and a hairline under it so it has an
/// edge over a dark scene. Sized to what it holds rather than the width of
/// the screen -- a ring for the exit, a row of pads for joining, a
/// controller for a rebind -- so it covers only as much of the game as it
/// has to, and sits in the middle however wide the screen is.
fn card(mesh: &mut Mesh, cx: f32, top: f32, w: f32, h: f32) {
    let r = (h * 0.22).min(w / 2.0).min(28.0);
    let x = cx - w / 2.0;
    mesh.rect(x, top, w, h - r, BAR);
    mesh.rect(x + r, top + h - r, w - 2.0 * r, r, BAR);
    // Filled quarters: a ring as thick as its radius, centred on half of it.
    mesh.arc(x + r, top + h - r, r / 2.0, r, 0.5, 0.25, BAR, FEATHER);
    mesh.arc(x + w - r, top + h - r, r / 2.0, r, 0.25, 0.25, BAR, FEATHER);
    mesh.rect(
        x + r,
        top + h - 1.0,
        w - 2.0 * r,
        1.0,
        Colour::rgb(theme::TEXT, 0.18),
    );
}

/// How wide the joining card is for `count` pads: the row, and a margin.
pub fn joining_width(bar_height: f32, count: usize) -> f32 {
    (bar_height * 1.15 * count as f32 + bar_height * 0.5).max(exit_width(bar_height))
}

/// How wide the exit card is: the ring and its margin.
pub fn exit_width(bar_height: f32) -> f32 {
    bar_height * 1.6
}

fn exit_ring(mesh: &mut Mesh, cx: f32, cy: f32, radius: f32, width: f32, progress: f64) {
    let p = progress.min(1.0) as f32;
    mesh.arc(cx, cy, radius, width, 0.0, 1.0, RED.with_alpha(0.25), FEATHER);
    mesh.arc(cx, cy, radius, width, 0.0, p, RED, FEATHER);
    // The X firms up as the ring closes, so the last second reads as "now"
    // rather than as more of the same. Mixed towards the bar rather than
    // made see-through: two translucent strokes double up where they cross,
    // and the middle of the X was a brighter square than its arms.
    let reach = radius * 0.42;
    let firm = 0.35 + 0.6 * p;
    let cross = Colour {
        r: BAR.r + (RED.r - BAR.r) * firm,
        g: BAR.g + (RED.g - BAR.g) * firm,
        b: BAR.b + (RED.b - BAR.b) * firm,
        a: 1.0,
    };
    mesh.line(
        cx - reach,
        cy - reach,
        cx + reach,
        cy + reach,
        width * 0.9,
        cross,
        FEATHER,
    );
    mesh.line(
        cx + reach,
        cy - reach,
        cx - reach,
        cy + reach,
        width * 0.9,
        cross,
        FEATHER,
    );
}

/// The seat just taken's tick, on a disc of its colour at the drawing's
/// lower right, so the drawing itself stays the pad somebody is holding.
fn tick(over: &mut Mesh, cx: f32, cy: f32, radius: f32, stroke: f32, colour: Colour) {
    over.disc(cx, cy, radius, colour, FEATHER);
    // Short stroke down, long stroke up.
    let unit = radius * 0.55;
    let ink = BAR.with_alpha(0.95);
    let (x0, y0) = (cx - unit, cy);
    let (x1, y1) = (cx - unit * 0.25, cy + unit * 0.7);
    let (x2, y2) = (cx + unit, cy - unit * 0.75);
    over.line(x0, y0, x1, y1, stroke, ink, FEATHER);
    over.line(x1, y1, x2, y2, stroke, ink, FEATHER);
    // Where the strokes meet, so the corner is a corner and not a notch.
    over.disc(x1, y1, stroke / 2.0, ink, FEATHER);
}

/// Where a rebind's parts go on a panel `panel` tall at `top`: the drawing,
/// centred, and its height and width.
/// Where the labels' rail may reach down to, and where the words under the
/// drawing sit, as fractions of the panel.
const RAIL_BOTTOM: f32 = 0.74;
const SAID_AT: f32 = 0.82;

/// How the rebind panel is laid out: the drawing's centre, height and width,
/// the labels' size, and how wide the card is to hold drawing and labels.
struct RebindLayout {
    cx: f32,
    cy: f32,
    height: f32,
    drawn_width: f32,
    label_size: f32,
    card_width: f32,
}

fn rebind_layout(scene: &Scene, rebind: &Rebinding, top: f32) -> RebindLayout {
    let panel = scene.panel_height;
    labelled_layout(
        scene,
        rebind.console,
        (top + panel * 0.05, top + panel * RAIL_BOTTOM),
        0.0,
    )
}

/// A console's drawing with its labels on rails either side, fitted between
/// `band`'s top and bottom, with `extra` more room past each rail.
fn labelled_layout(scene: &Scene, console: u32, band: (f32, f32), extra: f32) -> RebindLayout {
    let panel = scene.panel_height;
    let screen = scene.width as f32;
    let console = CONSOLES.get(console as usize);
    let aspect = console.map_or(1.6, |console| console.aspect);
    let label_size = panel * 0.045;
    // The longest label a rail holds sets how far the card reaches past the
    // drawing on each side.
    let longest = console
        .map(|console| {
            console
                .controls
                .iter()
                .filter(|c| c.anchor.is_some())
                .map(|c| text::width(c.label, label_size))
                .fold(0.0, f32::max)
        })
        .unwrap_or(0.0);
    let beside = |drawn: f32| drawn * leaders::GUTTER_FRACTION + longest + label_size * 1.5 + extra;
    // The labels may reach 18% of the drawing's height past it at either end
    // (leaders::place's band); that whole band sits between the card's top
    // and the words under it, so a pad with a long rail cannot run into them.
    let (band_top, band_bottom) = band;
    let mut height = (panel * 0.6).min((band_bottom - band_top) / 1.36);
    let mut drawn_width = height * aspect;
    let most = screen * 0.96;
    if drawn_width + 2.0 * beside(drawn_width) > most {
        // Too wide for the screen: a smaller drawing, labels kept readable.
        drawn_width = ((most - 2.0 * (longest + label_size * 1.5 + extra))
            / (1.0 + 2.0 * leaders::GUTTER_FRACTION))
            .max(panel * 0.2);
        height = drawn_width / aspect;
    }
    RebindLayout {
        cx: screen / 2.0,
        cy: band_top + height * 0.18 + height / 2.0,
        height,
        drawn_width,
        label_size,
        card_width: (drawn_width + 2.0 * beside(drawn_width)).min(screen),
    }
}

/// Which rail a control's label goes on when its half would be wrong: the
/// shoulders and triggers sit near the top middle, and a midline split would
/// run their leaders across the pad -- the picker pins them the same way.
fn pinned_side(id: &str) -> Option<leaders::Side> {
    let shoulder = id.ends_with("shoulder") || id.ends_with("trigger");
    if shoulder && id.starts_with("left") {
        Some(leaders::Side::Left)
    } else if (shoulder && id.starts_with("right")) || id.starts_with("rightstick") {
        Some(leaders::Side::Right)
    } else {
        None
    }
}

/// A stick drawn as its travel: where its four directions' circles are on
/// the drawing, the ring through them, and its gate's shape.
struct Ring {
    stick: usize,
    cx: f32,
    cy: f32,
    radius: f32,
    octagon: bool,
}

/// The sticks a console's drawing shows as rings, and the controls they
/// stand in for. A stick is one thing, not four rails of text: its
/// directions are a ring with a dot in it, as the picker drew them. The
/// D-pad keeps its labels -- four switches read that way in the hand -- and
/// so does a group whose gate is `buttons` (an N64's C buttons). One circle
/// alone says nothing of where the middle is, so it takes two.
fn rings(
    console: &crate::consoles::Console,
    at: &dyn Fn((f32, f32)) -> (f32, f32),
    height: f32,
) -> (Vec<Ring>, Vec<usize>) {
    let mut rings = Vec::new();
    let mut taken = Vec::new();
    for (stick, name) in ["leftstick_", "rightstick_"].iter().enumerate() {
        let gate = console.gates[stick];
        if gate == "buttons" {
            continue;
        }
        let ways: Vec<(usize, (f32, f32))> = console
            .controls
            .iter()
            .enumerate()
            .filter(|(_, control)| control.id.starts_with(name))
            .filter_map(|(id, control)| Some((id, at(control.anchor?))))
            .collect();
        if ways.len() < 2 {
            continue;
        }
        let n = ways.len() as f32;
        let (cx, cy) = (
            ways.iter().map(|(_, (x, _))| x).sum::<f32>() / n,
            ways.iter().map(|(_, (_, y))| y).sum::<f32>() / n,
        );
        let reach = ways
            .iter()
            .map(|(_, (x, y))| (x - cx).hypot(y - cy))
            .fold(0.0, f32::max);
        rings.push(Ring {
            stick,
            cx,
            cy,
            // Big enough to see a dot move in: a stick's circles sit close
            // together on a drawing this size, and a ring through them was a
            // speck.
            radius: (reach + height * 0.03).max(height * 0.1),
            octagon: gate == "octagon",
        });
        taken.extend(ways.iter().map(|(id, _)| *id));
    }
    (rings, taken)
}

/// A stick's gate with a dot where the thumb has it: `at` is -1..1 each way,
/// y down. At rest and untouched, a small dim dot marks the middle, so the
/// ring is not an empty hoop whose meaning has to be guessed.
fn draw_ring(mesh: &mut Mesh, ring: &Ring, at: (f32, f32), ink: Colour, player: Colour, stroke: f32) {
    let r = ring.radius;
    if ring.octagon {
        // Flat side up, as a real gate sits: controllers.py's gate_points.
        let corner = |k: usize| {
            let turn = std::f32::consts::TAU * k as f32 / 8.0 + std::f32::consts::PI / 8.0;
            (ring.cx + r * turn.sin(), ring.cy - r * turn.cos())
        };
        for k in 0..8 {
            let ((x1, y1), (x2, y2)) = (corner(k), corner(k + 1));
            mesh.line(x1, y1, x2, y2, stroke, ink, FEATHER);
            mesh.disc(x1, y1, stroke / 2.0, ink, FEATHER);
        }
    } else {
        mesh.arc(ring.cx, ring.cy, r, stroke, 0.0, 1.0, ink, FEATHER);
    }
    let dot = (r * 0.25).max(3.0);
    if at == (0.0, 0.0) {
        mesh.disc(
            ring.cx,
            ring.cy,
            dot * 0.7,
            Colour::rgb(theme::TEXT_DIM, 0.8),
            FEATHER,
        );
    } else {
        let reach = r - dot;
        mesh.disc(
            ring.cx + at.0 * reach,
            ring.cy + at.1 * reach,
            dot,
            player,
            FEATHER,
        );
    }
}

/// A console's drawing's labels: every control it shows that is not part of
/// a stick drawn as a ring gets a dot, and the lit ones (`lit` says which,
/// and in what colour) a line to their name down a rail on their side. Every
/// name at once was too much to read; placing them all keeps a lit name
/// where it always is. The labels as placed, and the rings, for the caller.
fn labelled(
    console: &crate::consoles::Console,
    layout: &RebindLayout,
    lit: &dyn Fn(usize) -> Option<Colour>,
    also: &dyn Fn(usize) -> Vec<&'static str>,
    drawing: &mut Drawing,
) -> (Vec<leaders::Placed>, Vec<Ring>) {
    let (cx, cy, height, drawn_width) = (layout.cx, layout.cy, layout.height, layout.drawn_width);
    let at = |(u, v): (f32, f32)| {
        (
            cx - drawn_width / 2.0 + u * drawn_width,
            cy - height / 2.0 + v * height,
        )
    };
    let (sticks, taken) = rings(console, &at, height);
    let anchors: Vec<leaders::Anchor> = console
        .controls
        .iter()
        .enumerate()
        .filter(|(id, _)| !taken.contains(id))
        .filter_map(|(id, control)| {
            let (x, y) = at(control.anchor?);
            Some(leaders::Anchor { id, x, y })
        })
        .collect();
    let label_height = layout.label_size * 1.3;
    let diagram = (cx - drawn_width / 2.0, cy - height / 2.0, drawn_width, height);
    let pinned = |id: usize| pinned_side(console.controls[id].id);
    let placed = leaders::place(&anchors, diagram, label_height, &pinned);
    for placed in &placed {
        let control = console.controls[placed.anchor.id];
        // A dot on the button, where the line starts: the picker's.
        let dot = (layout.label_size * 0.14).max(2.0);
        let Some(ink) = lit(placed.anchor.id) else {
            drawing.lines.disc(
                placed.from.0,
                placed.from.1,
                dot,
                Colour::rgb(theme::TEXT_DIM, 0.72),
                FEATHER,
            );
            continue;
        };
        drawing.lines.line(
            placed.from.0,
            placed.from.1,
            placed.to.0,
            placed.to.1,
            2.5,
            ink,
            FEATHER,
        );
        drawing
            .lines
            .disc(placed.from.0, placed.from.1, dot, ink, FEATHER);
        // A back button added to it is named after it: "A + R4".
        let text = std::iter::once(control.label)
            .chain(also(placed.anchor.id))
            .collect::<Vec<_>>()
            .join(" + ");
        drawing.labels.push(Label {
            text,
            x: label_x(placed),
            y: placed.to.1,
            size: layout.label_size,
            colour: ink,
            align: if placed.side == leaders::Side::Left {
                Align::Right
            } else {
                Align::Left
            },
        });
    }
    (placed, sticks)
}

/// Where a placed label's text is anchored: just off the end of its leader.
fn label_x(placed: &leaders::Placed) -> f32 {
    placed.to.0
        + if placed.side == leaders::Side::Left {
            -6.0
        } else {
            6.0
        }
}

/// A controller being rebound: its drawing, the button being asked for
/// ringed in the seat's colour, a dot a step under it, and the ring that
/// fills while the early finish is held.
fn build_rebind(scene: &Scene, rebind: &Rebinding, top: f32, drawing: &mut Drawing) {
    let panel = scene.panel_height;
    let width = scene.width as f32;
    let colour = player_colour(rebind.player);
    let layout = rebind_layout(scene, rebind, top);
    let (cx, cy, height, drawn_width) = (layout.cx, layout.cy, layout.height, layout.drawn_width);
    let total = rebind.total.clamp(0, 40);
    let dots = panel * 0.045 * total as f32;
    let card_width = layout.card_width.max(dots + panel * 0.2).min(width);
    card(&mut drawing.under, cx, top, card_width, panel);
    drawing.sprites.push(lit(rebind.console, cx, cy, height));
    let console = CONSOLES.get(rebind.console as usize);
    let asked = usize::try_from(rebind.control)
        .ok()
        .and_then(|at| console?.controls.get(at));
    // Every control the drawing shows, labelled down a rail on its side with
    // a line to its button -- the picker's controller screen -- the one being
    // asked for lit in the seat's colour.
    if let Some(console) = console {
        let lit = |id: usize| {
            // Asked for, or under a thumb right now: both are this seat's.
            ((rebind.ended == 0 && usize::try_from(rebind.control).ok() == Some(id)) || pressed(rebind, id))
                .then_some(colour)
        };
        let (_, sticks) = labelled(console, &layout, &lit, &|_| Vec::new(), drawing);
        for ring in &sticks {
            // Lit while one of its directions is asked for or pushed.
            let lit = console.controls.iter().enumerate().any(|(id, control)| {
                control.id.starts_with(["leftstick_", "rightstick_"][ring.stick])
                    && ((rebind.ended == 0 && usize::try_from(rebind.control).ok() == Some(id))
                        || pressed(rebind, id))
            });
            let ink = if lit {
                colour
            } else {
                Colour::rgb(theme::TEXT, 0.85)
            };
            let at = (rebind.sticks[ring.stick * 2], rebind.sticks[ring.stick * 2 + 1]);
            draw_ring(
                &mut drawing.lines,
                ring,
                at,
                ink,
                colour,
                if lit { 2.5 } else { 1.75 },
            );
        }
    }
    if rebind.ended == 0
        && let Some((u, v)) = asked.and_then(|control| control.anchor)
    {
        let (x, y) = (
            cx - drawn_width / 2.0 + u * drawn_width,
            cy - height / 2.0 + v * height,
        );
        let radius = height * 0.075;
        drawing.over.disc(x, y, radius, colour.with_alpha(0.28), FEATHER);
        drawing
            .over
            .arc(x, y, radius, radius * 0.28, 0.0, 1.0, colour, FEATHER);
    }
    // A Deck in the hand: its drawing in the card's corner with the back
    // buttons ringed, since none of them is on the game's pad.
    if rebind.ended == 0
        && let Some(deck) = rebind.source.checked_sub(1)
        && let Some(hand) = CONSOLES.get(deck as usize)
    {
        let h = panel * 0.24;
        let w = h * hand.aspect;
        let (dx, dy) = (cx + card_width / 2.0 - w / 2.0 - panel * 0.04, top + panel * 0.74);
        drawing.sprites.push(lit(deck, dx, dy, h));
        let paddles = hand.controls.iter().filter(|c| c.id.starts_with("paddle"));
        for (u, v) in paddles.filter_map(|control| control.anchor) {
            let (x, y) = (dx - w / 2.0 + u * w, dy - h / 2.0 + v * h);
            let r = h * 0.08;
            drawing.over.arc(x, y, r, r * 0.3, 0.0, 1.0, colour, FEATHER);
        }
    }
    // What is being asked for, in words, under the drawing: the button's
    // name as the console config says it, or what is happening instead.
    let said = match (rebind.ended, asked) {
        (1, _) => "Saved".to_owned(),
        (2, _) => "Nothing changed".to_owned(),
        (_, Some(control)) if rebind.source != 0 => {
            format!("Press a back button or any button for {}", control.label)
        }
        (_, Some(control)) => format!("Press {}", control.label),
        (_, None) => "Getting ready".to_owned(),
    };
    let said_size = panel * 0.06;
    let said_y = top + panel * SAID_AT;
    let said_width = text::width(&said, said_size);
    drawing.labels.push(Label {
        text: said,
        x: cx,
        y: said_y,
        size: said_size,
        colour: Colour::rgb(theme::TEXT, 1.0),
        align: Align::Centre,
    });
    // One dot a step, the ones done in the seat's colour.
    let dots_y = top + panel * 0.9;
    let total = rebind.total.clamp(0, 40);
    let step = (panel * 0.045).min(width * 0.8 / total.max(1) as f32);
    for i in 0..total {
        let x = width / 2.0 + (i as f32 - (total - 1) as f32 / 2.0) * step;
        let dot = if i < rebind.index {
            colour
        } else if i == rebind.index && rebind.ended == 0 {
            Colour::rgb(theme::TEXT, 1.0)
        } else {
            Colour::rgb(theme::EMPTY, 1.0)
        };
        drawing.under.disc(x, dots_y, step * 0.28, dot, FEATHER);
    }
    // The early finish: a ring beside the words, filling while the hold that
    // ends the walk runs, as the wizard draws it at the gate.
    let (fx, fy, fr) = (cx + said_width / 2.0 + said_size * 1.2, said_y, said_size * 0.55);
    if rebind.finish > 0.0 && rebind.ended == 0 {
        drawing
            .over
            .arc(fx, fy, fr, fr * 0.3, 0.0, 1.0, colour.with_alpha(0.25), FEATHER);
        drawing.over.arc(
            fx,
            fy,
            fr,
            fr * 0.3,
            0.0,
            rebind.finish.clamp(0.0, 1.0),
            colour,
            FEATHER,
        );
    }
    if rebind.ended == 1 {
        tick(&mut drawing.over, fx, fy, fr, fr * 0.35, colour);
    }
}

/// What the bar says to a room with no controller in it.
pub const NOBODY: &str = "No controllers connected";
pub const NOBODY_HOW: &str = "Hold a button on a controller to join";

/// A game with nobody seated: said, in a card as wide as the words, until
/// somebody's hold starts -- which is the joining card taking its place.
fn build_nobody(scene: &Scene, top: f32, drawing: &mut Drawing) {
    let bar = scene.bar_height;
    let cx = scene.width as f32 / 2.0;
    let (big, small) = (bar * 0.3, bar * 0.19);
    let wide = text::width(NOBODY, big).max(text::width(NOBODY_HOW, small));
    card(
        &mut drawing.under,
        cx,
        top,
        (wide + bar).min(scene.width as f32),
        bar,
    );
    for (text, size, y, colour) in [
        (NOBODY, big, 0.4, theme::TEXT),
        (NOBODY_HOW, small, 0.72, theme::TEXT_DIM),
    ] {
        drawing.labels.push(Label {
            text: text.to_owned(),
            x: cx,
            y: top + bar * y,
            size,
            colour: Colour::rgb(colour, 1.0),
            align: Align::Centre,
        });
    }
}

/// What the bar says while a game stopped from the menu is saving.
pub const SAVING: &str = "Saving your game…";
/// And while a save picked from the menu is put back and the game started.
pub const LOADING: &str = "Loading your save…";

/// A line (and perhaps a second, dimmer one) in a card as wide as the words.
fn build_words(scene: &Scene, top: f32, first: &str, second: Option<&str>, drawing: &mut Drawing) {
    let bar = scene.bar_height;
    let cx = scene.width as f32 / 2.0;
    let (big, small) = (bar * 0.3, bar * 0.19);
    let wide = text::width(first, big).max(second.map_or(0.0, |s| text::width(s, small)));
    card(
        &mut drawing.under,
        cx,
        top,
        (wide + bar).min(scene.width as f32),
        bar,
    );
    let lines: &[(&str, f32, f32, [u8; 3])] = match second {
        Some(second) => &[
            (first, big, 0.4, theme::TEXT),
            (second, small, 0.72, theme::TEXT_DIM),
        ],
        None => &[(first, big, 0.5, theme::TEXT)],
    };
    for &(words, size, y, colour) in lines {
        drawing.labels.push(Label {
            text: words.to_owned(),
            x: cx,
            y: top + bar * y,
            size,
            colour: Colour::rgb(colour, 1.0),
            align: Align::Centre,
        });
    }
}

/// What the menu's footer says, by where the cursor is.
pub const MENU_KEYS: &str = "A  rebind      L / R  move      X  remove      Y  game on/off      Select  rumble on/off      Start  configure      B  close";
/// Under a seat whose rumble is off.
pub const RUMBLE_OFF: &str = "no rumble";
/// A menu opened on a pad that holds no seat, on the free seat it is drawn in.
pub const GUEST_KEYS: &str = "A  take this seat      B  close";
/// On a tile of the grid.
pub const TILE_KEYS: &str = "A  open      B  close";
/// On the game's controller: the whole drawing hovered, or one control.
pub const WHOLE_KEYS: &str = "A  rebind all";
pub const CONTROL_KEYS: &str = "A  rebind      Y  add an input";
pub const RESET_ALL_KEY: &str = "      X  reset all";
pub const RESET_KEY: &str = "      X  reset";
pub const TESTER_BACK_KEY: &str = "      B  back";
pub const NEWER_DANSTICK: &str = "Reset needs a newer danstick";
pub const ASK_DEFAULTS: &str = "Reset the game's own controls to default?      A  yes      B  no";
pub const TESTING_KEYS: &str = "hold any button  stop trying";
/// Back or Exit, asked: A again does it.
pub const CONFIRM_KEYS: &str = "A  yes      anything else  no";
/// What the Stream section says besides its rows (`stream::rows`).
pub const STREAM_SECTION: &str = "Stream";
pub const STREAM_RECONNECTING: &str = "Reconnecting…";
pub const STREAM_APPLY: &str = "A reconnects: a few seconds of black, and the game keeps running.";

pub const SETTINGS_KEYS: &str =
    "up / down  choose      left / right  change      A  apply      X  default      B  back";
/// A section the painter's table does not name.
pub const SECTION_UNNAMED: &str = "Settings";
pub const STATE_WORDS: [&str; 4] = ["now", "set", "applying…", "failed"];

/// The tiles, and what the box under them says of the one under the cursor.
pub const BINDINGS_TILE: &str = "Change bindings";
pub const BINDINGS_HINT: &str = "Rebind every button, or pick one on the controller below";
pub const TRY_TILE: &str = "Try buttons";
pub const TRY_HINT: &str = "Press anything to see it on the controller; hold any button to stop";
pub const SECTION_HINT: &str = "Change the game's {} settings";
pub const BACK_ROW: &str = "Back to GOTG";
pub const BACK_HINT: &str = "Stop the game, keep your saves, and go back to GOTG";
pub const EXIT_GAME: &str = "Exit game";
pub const EXIT_GAME_HINT: &str = "Stop the game and keep your saves";
pub const EXIT_GOTG: &str = "Exit GOTG";
pub const EXIT_GOTG_HINT: &str = "Stop the game, keep your saves, and leave GOTG";
/// Back or Exit after its first A.
pub const CONFIRM_HINT: &str = "{}? Press A again to be sure";
pub const BROWSE_KEYS: &str = "up / down  choose      A  load this one      B  back";
pub const LOAD_KEYS: &str = "A  load      B  back";
pub const SLOTS_KEYS: &str = "up / down  choose      A  save here      Y  load      B  back";

/// The save-states tile, and what its list says.
pub const STATES_ROW: &str = "Save states";
pub const STATES_HINT: &str = "Save into one of the emulator's slots, or load one";
pub const SLOTS_LOADING: &str = "Looking at the slots…";
pub const SLOTS_FAILED: &str = "The slots could not be listed.";
pub const SLOTS_EMPTY: &str = "This emulator has no save states.";
pub const SLOT_EMPTY: &str = "empty";

/// The saves tile, and what its list says when it has no saves to show.
pub const LOAD_ROW: &str = "Load a save";
pub const SAVES_HINT: &str = "Go back to an earlier save: one is kept each time the game is closed";
pub const LIST_LOADING: &str = "Looking for your saves…";
pub const LIST_FAILED: &str = "The saves could not be listed.";
pub const LIST_EMPTY: &str = "No saves yet: one is kept each time the game is closed.";
/// Under the prompt: what becomes of the game as it is now.
pub const KEPT: &str = "What you have now is kept, and can be loaded again from here.";
/// Saves shown at once; the list scrolls to keep the chosen one among them.
const SAVES_VISIBLE: usize = 5;

/// Where the menu's parts sit, as fractions of the panel.
const LINE_AT: f32 = 0.08;
const GRID_TOP: f32 = 0.15;
const TILE_H: f32 = 0.075;
const TILE_GAP: f32 = 0.012;
/// The hint's box, under the grid, and the room left before the controller.
const HINT_H: f32 = 0.05;
const HINT_BELOW: f32 = 0.02;
const TESTER_BELOW: f32 = 0.03;
const TESTER_BOTTOM: f32 = 0.88;
const KEYS_AT: f32 = 0.94;

/// Where the grid of `count` tiles ends, as a fraction of the panel.
fn grid_bottom(count: usize) -> f32 {
    let rows = count.div_ceil(COLUMNS).max(1) as f32;
    GRID_TOP + rows * TILE_H + (rows - 1.0) * TILE_GAP
}

/// A tile's name, and what the box under the grid says of it.
fn tile_words(tile: Tile, sections: &[(String, Vec<usize>)], back: bool) -> (String, String) {
    let (name, hint) = match tile {
        Tile::Bindings => (BINDINGS_TILE, BINDINGS_HINT.to_owned()),
        Tile::Try => (TRY_TILE, TRY_HINT.to_owned()),
        Tile::Saves => (LOAD_ROW, SAVES_HINT.to_owned()),
        Tile::States => (STATES_ROW, STATES_HINT.to_owned()),
        Tile::Section(n) => {
            let name = sections.get(n).map_or(SECTION_UNNAMED, |(name, _)| name.as_str());
            return (name.to_owned(), SECTION_HINT.replace("{}", &name.to_lowercase()));
        }
        Tile::Back => (BACK_ROW, BACK_HINT.to_owned()),
        Tile::Exit if back => (EXIT_GOTG, EXIT_GOTG_HINT.to_owned()),
        Tile::Exit => (EXIT_GAME, EXIT_GAME_HINT.to_owned()),
    };
    (name.to_owned(), hint)
}

/// The menu: the controllers in a line along the top -- where one stands is
/// its player number, and its colour says the same -- the tiles under them
/// with a box saying what the chosen one does, and the game's controller at
/// the bottom for everybody to try their buttons on.
fn build_menu(scene: &Scene, menu: &MenuFrame, top: f32, drawing: &mut Drawing) {
    let panel = scene.panel_height;
    let width = scene.width as f32;
    let cx = width / 2.0;
    let seats = (menu.rows as usize).min(menu.icons.len());
    let keys_size = panel * 0.034;
    let tester_row = seats;
    let back = menu.flags & crate::frame::FLAG_BACK != 0;
    let guest = menu.flags & crate::frame::FLAG_GUEST != 0;
    let confirming = menu.flags & crate::frame::FLAG_CONFIRM != 0;
    let sections = settings_sections(scene, &menu.settings);
    let tiles = crate::menu::tiles(guest, menu.saves.row, menu.saves.states_row, sections.len(), back);
    let on_tile = (menu.focus as usize)
        .checked_sub(seats + 1)
        .and_then(|at| tiles.get(at).map(|&tile| (at, tile)));
    let browse = menu.saves.browse;
    let settings_open = menu.settings.open;
    let any_panel = settings_open.is_some() || menu.configure.open;
    let on_tester = menu.focus as usize == tester_row && !menu.testing && browse.is_none() && !any_panel;
    let hovered = usize::try_from(menu.hover)
        .ok()
        .filter(|_| on_tester)
        .and_then(|at| {
            CONSOLES
                .get(menu.console as usize)
                .and_then(|c| c.controls.get(at))
        });
    let keys = if menu.configure.open {
        configure_keys(&menu.configure)
    } else if menu.testing {
        TESTING_KEYS.to_owned()
    } else if settings_open.is_some() {
        SETTINGS_KEYS.to_owned()
    } else if let Some(browse) = browse {
        (if browse.states {
            SLOTS_KEYS
        } else if browse.confirming {
            LOAD_KEYS
        } else {
            BROWSE_KEYS
        })
        .to_owned()
    } else if on_tester {
        tester_keys(hovered.map(|c| c.label), menu.flags)
    } else if confirming {
        CONFIRM_KEYS.to_owned()
    } else if on_tile.is_some() {
        TILE_KEYS.to_owned()
    } else if crate::frame::guest_seat(menu.flags) == Some(menu.focus as usize) {
        GUEST_KEYS.to_owned()
    } else {
        MENU_KEYS.to_owned()
    };
    let grid_end = grid_bottom(tiles.len());
    let band = (grid_end + HINT_BELOW + HINT_H + TESTER_BELOW, TESTER_BOTTOM);
    let label_size = panel * 0.04;
    let marker = label_size * 1.3;
    let layout = labelled_layout(
        scene,
        menu.console,
        (top + panel * band.0, top + panel * band.1),
        marker * 2.4,
    );
    let slot = panel * 0.11;
    // Wide enough for the longest name beside its icon.
    let name_size = panel * TILE_H * 0.42;
    let longest = tiles
        .iter()
        .map(|&tile| text::width(&tile_words(tile, &sections, back).0, name_size))
        .fold(0.0, f32::max);
    let tile_w = (panel * 0.36).max(longest + panel * TILE_H * 1.6);
    let grid_w = tile_w * COLUMNS as f32 + panel * TILE_GAP * (COLUMNS - 1) as f32;
    let card_w = layout
        .card_width
        .max(slot * seats as f32 + slot)
        .max(grid_w + panel * 0.08)
        .max(text::width(MENU_KEYS, keys_size) + keys_size * 3.0)
        .min(width * 0.96);
    // Configure widens the menu: the drawing and the list side by side.
    let card_w = if menu.configure.open { width * 0.92 } else { card_w };
    card(&mut drawing.under, cx, top, card_w, panel);
    let dim = Colour::rgb(theme::TEXT_DIM, 1.0);
    build_line(menu, (cx, top + panel * LINE_AT), slot, drawing);
    // An open list or section stands where the tiles and the controller were.
    let area = (top + panel * GRID_TOP, top + panel * TESTER_BOTTOM);
    if menu.configure.open {
        build_configure(scene, menu, area, (cx, card_w), drawing);
    } else if let Some((section, at)) = settings_open {
        let open = sections.get(section as usize);
        build_settings_panel(scene, menu, open, at as usize, area, (cx, card_w), drawing);
    } else if let Some(browse) = browse.filter(|b| !b.confirming) {
        // Not under the prompt: words are drawn over every card, so they
        // would show through it.
        if browse.states {
            build_states_list(scene, menu, &browse, area, (cx, card_w), drawing);
        } else {
            build_saves_list(scene, menu, &browse, area, (cx, card_w), drawing);
        }
    } else if browse.is_none() {
        let grid = Grid {
            left: cx - grid_w / 2.0,
            top: top + panel * GRID_TOP,
            tile: (tile_w, panel * TILE_H),
            gap: panel * TILE_GAP,
        };
        // The cursor is in the grid unless it is on the seats or below.
        let lit = on_tile.filter(|_| !menu.testing).map(|(at, _)| at);
        build_tiles(menu, &tiles, &sections, back, &grid, lit, drawing);
        // The box says what the tile under the cursor does -- or, while the
        // cursor is below, what the tile it came down from does.
        let about = on_tile.map(|(_, tile)| tile).or_else(|| {
            (on_tester || menu.testing)
                .then(|| {
                    tiles
                        .iter()
                        .copied()
                        .find(|&t| t == if menu.testing { Tile::Try } else { Tile::Bindings })
                })
                .flatten()
        });
        if let Some(tile) = about {
            let (name, hint) = tile_words(tile, &sections, back);
            let asking = confirming && matches!(tile, Tile::Back | Tile::Exit);
            let hint = if asking {
                CONFIRM_HINT.replace("{}", &name)
            } else {
                hint
            };
            let (y, h) = (top + panel * (grid_end + HINT_BELOW), panel * HINT_H);
            drawing.under.rect(grid.left, y, grid_w, h, dim.with_alpha(0.08));
            drawing.labels.push(Label {
                text: hint,
                x: cx,
                y: y + h / 2.0,
                size: panel * 0.032,
                colour: if asking {
                    RED
                } else {
                    Colour::rgb(theme::TEXT, 0.9)
                },
                align: Align::Centre,
            });
        }
        // The test is the owner's while it runs: lit in their colour.
        if on_tester || menu.testing {
            let lit = if menu.testing {
                player_colour(menu.owner).with_alpha(0.14)
            } else {
                dim.with_alpha(0.1)
            };
            let (w, h) = (layout.card_width.min(card_w) - label_size, layout.height * 1.4);
            let (x, y) = (cx - w / 2.0, layout.cy - h / 2.0);
            drawing.under.rect(x, y, w, h, lit);
            if on_tester && menu.hover < 0 {
                outline(drawing, (x, y, w, h), player_colour(menu.owner));
            }
        }
        if let Some(console) = CONSOLES.get(menu.console as usize) {
            build_tester(menu, console, &layout, marker, on_tester, drawing);
        }
    }
    if let Some(browse) = browse.filter(|b| b.confirming) {
        build_prompt(scene, menu, &browse, top, drawing);
    }
    let keys_y = top + panel * KEYS_AT;
    drawing.labels.push(Label {
        text: keys.clone(),
        x: cx,
        y: keys_y,
        size: keys_size,
        colour: dim,
        align: Align::Centre,
    });
    if menu.b_fill > 0.0 {
        let x = cx + text::width(&keys, keys_size) / 2.0 + keys_size * 1.2;
        fill_ring(&mut drawing.over, x, keys_y, keys_size * 0.55, menu.b_fill, dim);
    }
}

/// The grid's place on the card: its left edge, its top, a tile's size, and the gap between.
struct Grid {
    left: f32,
    top: f32,
    tile: (f32, f32),
    gap: f32,
}

/// A rectangle's edge, two pixels wide.
fn outline(drawing: &mut Drawing, (x, y, w, h): (f32, f32, f32, f32), ink: Colour) {
    for (x1, y1, x2, y2) in [
        (x, y, x + w, y),
        (x + w, y, x + w, y + h),
        (x + w, y + h, x, y + h),
        (x, y + h, x, y),
    ] {
        drawing
            .lines
            .line(x1, y1, x2, y2, 2.0, ink.with_alpha(0.9), FEATHER);
    }
}

/// The tiles, [`COLUMNS`] to a row: each an icon and its name, the one under
/// the cursor outlined in the owner's colour, Exit in red.
fn build_tiles(
    menu: &MenuFrame,
    tiles: &[Tile],
    sections: &[(String, Vec<usize>)],
    back: bool,
    grid: &Grid,
    lit: Option<usize>,
    drawing: &mut Drawing,
) {
    let (w, h) = grid.tile;
    let owner_icon = usize::try_from(menu.owner - 1)
        .ok()
        .and_then(|at| menu.icons.get(at))
        .copied()
        .filter(|&icon| icon != EMPTY_SEAT);
    for (at, &tile) in tiles.iter().enumerate() {
        let x = grid.left + (at % COLUMNS) as f32 * (w + grid.gap);
        let y = grid.top + (at / COLUMNS) as f32 * (h + grid.gap);
        let on = lit == Some(at);
        let exit = tile == Tile::Exit;
        let fill = match (exit, on) {
            (true, true) => RED.with_alpha(0.3),
            (true, false) => RED.with_alpha(0.12),
            (false, true) => Colour::rgb(theme::TEXT, 0.16),
            (false, false) => Colour::rgb(theme::TEXT, 0.07),
        };
        drawing.under.rect(x, y, w, h, fill);
        if on {
            outline(
                drawing,
                (x, y, w, h),
                if exit { RED } else { player_colour(menu.owner) },
            );
        }
        let ink = match (exit, on) {
            (true, _) => RED,
            (false, true) => Colour::rgb(theme::TEXT, 1.0),
            (false, false) => Colour::rgb(theme::TEXT, 0.75),
        };
        let (name, _) = tile_words(tile, sections, back);
        let icon_x = x + h * 0.6;
        let icon = h * 0.5;
        tile_icon(
            drawing,
            tile,
            &name,
            (icon_x, y + h / 2.0),
            icon,
            ink,
            owner_icon,
            menu.owner,
        );
        drawing.labels.push(Label {
            text: name,
            x: x + h * 1.15,
            y: y + h / 2.0,
            size: h * 0.42,
            colour: ink,
            align: Align::Left,
        });
    }
}

/// A tile's icon, `size` across, centred on `at`: the owner's own controller
/// for the two about their buttons, and line drawings for the rest.
#[allow(clippy::too_many_arguments)]
fn tile_icon(
    drawing: &mut Drawing,
    tile: Tile,
    name: &str,
    (cx, cy): (f32, f32),
    size: f32,
    ink: Colour,
    owner_icon: Option<u8>,
    owner: i32,
) {
    let r = size / 2.0;
    let stroke = (size * 0.09).max(1.5);
    let mesh = &mut drawing.over;
    let line = |mesh: &mut Mesh, x1: f32, y1: f32, x2: f32, y2: f32| {
        mesh.line(
            cx + x1 * r,
            cy + y1 * r,
            cx + x2 * r,
            cy + y2 * r,
            stroke,
            ink,
            FEATHER,
        );
    };
    match tile {
        Tile::Bindings | Tile::Try => {
            let colour = if tile == Tile::Try {
                player_colour(owner)
            } else {
                ink
            };
            match owner_icon {
                Some(icon) => drawing
                    .sprites
                    .push(controller_sprite(icon, cx, cy, size * 0.9, colour)),
                None => mesh.arc(cx, cy, r * 0.8, stroke, 0.0, 1.0, colour, FEATHER),
            }
            if tile == Tile::Bindings {
                // A pencil across the pad's corner.
                line(&mut drawing.over, 0.3, 0.9, 1.0, 0.2);
            }
        }
        Tile::Exit => {
            // A power symbol: a ring open at the top, and a stroke into it.
            mesh.arc(cx, cy + r * 0.1, r * 0.75, stroke, 0.1, 0.8, ink, FEATHER);
            line(mesh, 0.0, -0.9, 0.0, -0.1);
        }
        Tile::Back => {
            // A house.
            line(mesh, -0.9, -0.05, 0.0, -0.85);
            line(mesh, 0.0, -0.85, 0.9, -0.05);
            line(mesh, -0.65, -0.25, -0.65, 0.8);
            line(mesh, 0.65, -0.25, 0.65, 0.8);
            line(mesh, -0.65, 0.8, 0.65, 0.8);
        }
        Tile::Saves => {
            // An arrow down into a tray.
            line(mesh, 0.0, -0.9, 0.0, 0.3);
            line(mesh, -0.4, -0.1, 0.0, 0.3);
            line(mesh, 0.4, -0.1, 0.0, 0.3);
            line(mesh, -0.85, 0.35, -0.85, 0.8);
            line(mesh, -0.85, 0.8, 0.85, 0.8);
            line(mesh, 0.85, 0.8, 0.85, 0.35);
        }
        Tile::States => {
            // A clock face: a slot is a moment.
            mesh.arc(cx, cy, r * 0.8, stroke, 0.0, 1.0, ink, FEATHER);
            line(mesh, 0.0, 0.0, 0.0, -0.5);
            line(mesh, 0.0, 0.0, 0.35, 0.2);
        }
        Tile::Section(_) if name.eq_ignore_ascii_case("video") => {
            // A screen on a stand.
            line(mesh, -0.9, -0.7, 0.9, -0.7);
            line(mesh, 0.9, -0.7, 0.9, 0.4);
            line(mesh, 0.9, 0.4, -0.9, 0.4);
            line(mesh, -0.9, 0.4, -0.9, -0.7);
            line(mesh, 0.0, 0.4, 0.0, 0.8);
            line(mesh, -0.4, 0.8, 0.4, 0.8);
        }
        Tile::Section(_) => {
            // Sliders.
            for (y, knob) in [(-0.55, -0.3), (0.0, 0.4), (0.55, -0.1)] {
                line(mesh, -0.85, y, 0.85, y);
                mesh.disc(cx + knob * r, cy + y * r, stroke * 1.4, ink, FEATHER);
            }
        }
    }
}

/// Configure's footer, and what the list says before danstick has answered.
pub const CONFIGURE_KEYS: &str =
    "up / down  choose      A  rebind      Y  add an input      X  reset      B  back";
pub const CONFIGURE_SCOPE_KEY: &str = "      L / R  this game only";
pub const CONFIGURE_ASKING: &str = "Asking danstick…";
pub const CONFIGURE_UNANSWERED: &str = "danstick did not answer: it may be older than this overlay.";
pub const CONFIGURE_OWN: &str = "Not walked: the pad's own buttons";
pub const CONFIGURE_INHERITED: &str = "Nothing of its own yet: what the game hears now";
use crate::frame::CONFIGURE_VISIBLE;

fn configure_keys(words: &crate::frame::ConfigureWords) -> String {
    if words.per_game {
        format!("{CONFIGURE_KEYS}{CONFIGURE_SCOPE_KEY}")
    } else {
        CONFIGURE_KEYS.to_owned()
    }
}

/// Configure over the tester's band: the drawing, the chosen control ringed,
/// and the list of controls beside their inputs.
fn build_configure(
    scene: &Scene,
    menu: &MenuFrame,
    area: (f32, f32),
    (cx, card_w): (f32, f32),
    drawing: &mut Drawing,
) {
    let words = &menu.configure;
    let Some(console) = CONSOLES.get(menu.console as usize) else {
        return;
    };
    let panel = scene.panel_height;
    let (top, bottom) = area;
    let ink = player_colour(words.player as i32);
    let dim = dim_colour();
    let text_colour = Colour::rgb(theme::TEXT, 1.0);
    let big = panel * 0.036;
    let small = panel * 0.03;
    let left = cx - card_w / 2.0 + big;
    let right = cx + card_w / 2.0 - big;
    // The title: whose, which controller, and where a walk from here goes.
    let scope = if words.game {
        "this game only".to_owned()
    } else {
        format!("every {} game", console.label)
    };
    drawing.labels.push(Label {
        text: format!("Player {}  ·  {}  ·  {scope}", words.player, console.label),
        x: cx,
        y: top + big * 0.6,
        size: big,
        colour: ink,
        align: Align::Centre,
    });
    let body_top = top + big * 2.0;
    // The drawing, the left half.
    let half = (right - left) / 2.0;
    let height = ((bottom - body_top) * 0.8).min(half / console.aspect.max(0.1) * 0.9);
    let width = height * console.aspect;
    let (dx, dy) = (left + half / 2.0, body_top + (bottom - body_top) / 2.0);
    drawing.sprites.push(lit(menu.console, dx, dy, height));
    let selected = words.selected as usize;
    if let Some((ax, ay)) = console.controls.get(selected).and_then(|c| c.anchor) {
        let (x, y) = (dx - width / 2.0 + ax * width, dy - height / 2.0 + ay * height);
        let r = height * 0.07;
        drawing
            .over
            .arc(x, y, r, (r * 0.22).max(2.0), 0.0, 1.0, ink, FEATHER);
    }
    // The list, the right half.
    let list_left = left + half + big;
    if !words.listed {
        drawing.labels.push(Label {
            text: (if words.unanswered {
                CONFIGURE_UNANSWERED
            } else {
                CONFIGURE_ASKING
            })
            .to_owned(),
            x: list_left,
            y: dy,
            size: big,
            colour: dim,
            align: Align::Left,
        });
        return;
    }
    let count = (words.controls as usize).min(console.controls.len());
    let row_h = ((bottom - body_top) / (CONFIGURE_VISIBLE as f32 + 1.0)).min(big * 1.9);
    let first = words.first as usize;
    let icon = menu
        .icons
        .get((words.player as usize).wrapping_sub(1))
        .copied()
        .filter(|i| *i != EMPTY_SEAT);
    for (n, at) in (first..count).take(CONFIGURE_VISIBLE).enumerate() {
        let y = body_top + row_h * (n as f32 + 0.5);
        let on = at == selected;
        if on {
            drawing.under.rect(
                list_left - big * 0.4,
                y - row_h / 2.0,
                right - list_left + big * 0.4,
                row_h,
                ink.with_alpha(0.22),
            );
        }
        let label = console.controls[at].label;
        drawing.labels.push(Label {
            text: label.split(" (").next().unwrap_or(label).to_owned(),
            x: list_left,
            y,
            size: big,
            colour: if on { text_colour } else { dim },
            align: Align::Left,
        });
        let more = words.more >> n & 1 == 1;
        drawing.labels.push(Label {
            text: crate::bindings::named(words.inputs[n], more, icon),
            x: right,
            y,
            size: big,
            colour: if on { text_colour } else { dim },
            align: Align::Right,
        });
    }
    if words.inherited {
        drawing.labels.push(Label {
            text: (if words.walked {
                CONFIGURE_INHERITED
            } else {
                CONFIGURE_OWN
            })
            .to_owned(),
            x: list_left + (right - list_left) / 2.0,
            y: body_top + row_h * (CONFIGURE_VISIBLE as f32 + 0.5),
            size: small,
            colour: dim,
            align: Align::Centre,
        });
    }
}

/// The sections the frame's `shown` rows make in the painter's table, each
/// with its rows; numbered sections when the table is missing or another.
pub fn settings_sections(scene: &Scene, words: &crate::frame::SettingsWords) -> Vec<(String, Vec<usize>)> {
    let mut found = scene.settings.map_or_else(Vec::new, |table| {
        table.sections_where(|at, _| at < 32 && words.shown & 1 << at != 0)
    });
    found.truncate(words.sections as usize);
    while found.len() < words.sections as usize {
        found.push((SECTION_UNNAMED.to_owned(), Vec::new()));
    }
    found
}

/// What a settings line says of its value: the choice's label, and where
/// the cursor is, the arrows that change it.
pub fn setting_value(row: &crate::settings::Row, picked: usize, lit: bool) -> String {
    let label = row.choices.get(picked).map_or("?", |c| c.label.as_str());
    if lit {
        format!("‹   {label}   ›")
    } else {
        label.to_owned()
    }
}

/// An open settings section over `area`: its name, then a line per setting
/// with its label, its choice and whether that is in effect.
fn build_settings_panel(
    scene: &Scene,
    menu: &MenuFrame,
    open: Option<&(String, Vec<usize>)>,
    cursor: usize,
    area: (f32, f32),
    (cx, card_w): (f32, f32),
    drawing: &mut Drawing,
) {
    let panel = scene.panel_height;
    let ink = Colour::rgb(theme::TEXT, 1.0);
    let dim = Colour::rgb(theme::TEXT_DIM, 1.0);
    let heading = panel * 0.045;
    let title = open.map_or(SECTION_UNNAMED, |(name, _)| name.as_str());
    drawing.labels.push(Label {
        text: title.to_owned(),
        x: cx,
        y: area.0 + heading * 0.6,
        size: heading,
        colour: ink,
        align: Align::Centre,
    });
    let rows: Vec<&crate::settings::Row> = match (scene.settings, open) {
        (Some(table), Some((_, rows))) => rows.iter().filter_map(|&at| table.rows.get(at)).collect(),
        _ => Vec::new(),
    };
    let stream = (title == STREAM_SECTION).then(|| stream_lines(scene, menu, &rows));
    let mut y = area.0 + heading * 1.6;
    let small = panel * 0.03;
    if let Some((now, _)) = &stream {
        drawing.labels.push(Label {
            text: now.clone(),
            x: cx,
            y: y + small * 0.2,
            size: small,
            colour: dim,
            align: Align::Centre,
        });
        y += small * 1.4;
    }
    let row_h =
        ((area.1 - y) / crate::settings_menu::LINES_MAX.min(rows.len().max(5)) as f32).min(panel * 0.09);
    let row_w = (card_w * 0.8).min(scene.width as f32 * 0.9);
    let left = cx - row_w / 2.0;
    let tint = player_colour(menu.owner);
    let mut lit_box = None;
    for (at, (row, (picked, now, state))) in rows.iter().zip(menu.settings.lines).enumerate() {
        let top = y + row_h * at as f32;
        let lit = at == cursor;
        if lit {
            lit_box = Some((left, top + row_h * 0.08, row_w, row_h * 0.84));
        }
        let cy = top + row_h / 2.0;
        let size = row_h * 0.38;
        let colour = if lit { ink } else { dim };
        drawing.labels.push(Label {
            text: row.label.clone(),
            x: left + size,
            y: cy,
            size,
            colour,
            align: Align::Left,
        });
        drawing.labels.push(Label {
            text: setting_value(row, picked as usize, lit),
            x: left + row_w * 0.6,
            y: cy,
            size,
            colour: ink,
            align: Align::Centre,
        });
        let word = match state {
            crate::settings_menu::State::Now | crate::settings_menu::State::Set if picked != now => "",
            _ => STATE_WORDS[state.index() as usize],
        };
        drawing.labels.push(Label {
            text: word.to_owned(),
            x: left + row_w - size,
            y: cy,
            size: size * 0.8,
            colour: if state == crate::settings_menu::State::Failed {
                RED
            } else {
                dim
            },
            align: Align::Right,
        });
    }
    if let Some((x, y, w, h)) = lit_box {
        drawing.under.rect(x, y, w, h, tint.with_alpha(0.22));
    }
    if let Some((_, note)) = stream {
        let below = y + row_h * rows.len() as f32 + small;
        let mut said = vec![(STREAM_APPLY.to_owned(), dim)];
        said.splice(0..0, note);
        for (n, (text, colour)) in said.into_iter().enumerate() {
            drawing.labels.push(Label {
                text,
                x: cx,
                y: below + small * 1.6 * n as f32,
                size: small,
                colour,
                align: Align::Centre,
            });
        }
    }
}

/// The Stream section's own words: what the stream is now, and a note on
/// the preset under the cursor -- auto-balance's suggestion, or that it is
/// sharper than a resume can go.
fn stream_lines(
    scene: &Scene,
    menu: &MenuFrame,
    rows: &[&crate::settings::Row],
) -> (String, Option<(String, Colour)>) {
    let live = scene.stream_live;
    let now = if live.is_some_and(|l| l.reconnecting) {
        STREAM_RECONNECTING.to_owned()
    } else {
        let line = scene
            .stream_stats
            .map_or_else(|| "Connecting…".to_owned(), Stats::line);
        match live.map(|l| l.host.as_str()).filter(|h| !h.is_empty()) {
            Some(host) => format!("From {host}:  {line}"),
            None => line,
        }
    };
    let picked = rows
        .iter()
        .zip(menu.settings.lines)
        .find(|(row, _)| row.id == stream::PRESET_ID)
        .and_then(|(row, (picked, ..))| row.choices.get(picked as usize))
        .and_then(|c| stream::Preset::from_key(&c.value));
    let note = if let Some(preset) = menu.stream.suggested {
        Some((
            format!("The stream is struggling: {} is suggested.", preset.label()),
            RED,
        ))
    } else if let (Some(live), Some(preset)) = (live, picked)
        && live.sharper_later(preset)
    {
        let started = live.launched.map_or(String::new(), |m| m.text());
        Some((
            format!("Sharper from the next stream: this game was started at {started}."),
            dim_colour(),
        ))
    } else {
        None
    };
    (now, note)
}

fn dim_colour() -> Colour {
    Colour::rgb(theme::TEXT_DIM, 1.0)
}

/// A hold's ring: faint all the way round, and `fill` of a turn in `ink`.
fn fill_ring(over: &mut Mesh, x: f32, y: f32, radius: f32, fill: f32, ink: Colour) {
    over.arc(
        x,
        y,
        radius,
        radius * 0.3,
        0.0,
        1.0,
        ink.with_alpha(0.25),
        FEATHER,
    );
    over.arc(x, y, radius, radius * 0.3, 0.0, fill, ink, FEATHER);
}

/// Where a list's rows go, once there is something to list.
struct ListRows {
    first: usize,
    selected: usize,
    top: f32,
    row_h: f32,
    big: f32,
    small: f32,
    row_w: f32,
    left: f32,
}

/// The first entry shown and the one chosen, `visible` at a time around it.
fn list_window(selected: usize, count: usize, visible: usize) -> (usize, usize) {
    let selected = selected.min(count.saturating_sub(1));
    let first = selected
        .saturating_sub(visible / 2)
        .min(count.saturating_sub(visible));
    (first, selected)
}

/// A list's words: its heading, and the line for loading, failed and empty.
struct ListWords {
    title: &'static str,
    loading: &'static str,
    failed: &'static str,
    empty: &'static str,
}

const SAVES_WORDS: ListWords = ListWords {
    title: LOAD_ROW,
    loading: LIST_LOADING,
    failed: LIST_FAILED,
    empty: LIST_EMPTY,
};

const STATES_WORDS: ListWords = ListWords {
    title: STATES_ROW,
    loading: SLOTS_LOADING,
    failed: SLOTS_FAILED,
    empty: SLOTS_EMPTY,
};

/// What the bar says when auto-balance has a word.
pub fn stream_words(saying: Saying) -> Option<(String, String)> {
    match saying {
        Saying::StreamStepped(preset) => Some((
            format!("Stream stepped down to {}", preset.label()),
            "Frames were being lost; the game kept running.".to_owned(),
        )),
        Saying::StreamSlow(preset) => Some((
            "The stream is struggling".to_owned(),
            format!("L + R + Select, then Stream: {} is suggested", preset.label()),
        )),
        _ => None,
    }
}

/// A list's heading over `area`, and either a line on why there is nothing
/// to show (None) or where its `count` rows go.
fn build_list_frame(
    scene: &Scene,
    browse: &Browse,
    area: (f32, f32),
    (cx, card_w): (f32, f32),
    words: &ListWords,
    count: usize,
    drawing: &mut Drawing,
) -> Option<ListRows> {
    let panel = scene.panel_height;
    let heading = panel * 0.045;
    drawing.labels.push(Label {
        text: words.title.to_owned(),
        x: cx,
        y: area.0 + heading * 0.6,
        size: heading,
        colour: Colour::rgb(theme::TEXT, 1.0),
        align: Align::Centre,
    });
    let line = match browse.listed {
        Listed::Loading => Some(words.loading),
        Listed::Failed => Some(words.failed),
        Listed::Ready(0) => Some(words.empty),
        Listed::Ready(_) if count == 0 => Some(words.loading),
        Listed::Ready(_) => None,
    };
    if let Some(line) = line {
        drawing.labels.push(Label {
            text: line.to_owned(),
            x: cx,
            y: (area.0 + area.1) / 2.0,
            size: panel * 0.035,
            colour: Colour::rgb(theme::TEXT_DIM, 1.0),
            align: Align::Centre,
        });
        return None;
    }
    let (first, selected) = list_window(browse.selected, count, SAVES_VISIBLE);
    let top = area.0 + heading * 1.6;
    let row_h = (area.1 - top) / SAVES_VISIBLE as f32;
    let row_w = (card_w * 0.8).min(scene.width as f32 * 0.9);
    Some(ListRows {
        first,
        selected,
        top,
        row_h,
        big: row_h * 0.36,
        small: row_h * 0.24,
        row_w,
        left: cx - row_w / 2.0,
    })
}

fn lit_row(drawing: &mut Drawing, rows: &ListRows, y: f32, tint: Colour) {
    drawing.under.rect(
        rows.left,
        y + rows.row_h * 0.06,
        rows.row_w,
        rows.row_h * 0.88,
        tint.with_alpha(0.22),
    );
}

/// The saves, newest first, over `area` (top and bottom): a date as the
/// picker says it and a line on where it was made, the chosen one lit. Or a
/// line on why there are none to show.
fn build_saves_list(
    scene: &Scene,
    menu: &MenuFrame,
    browse: &Browse,
    area: (f32, f32),
    at: (f32, f32),
    drawing: &mut Drawing,
) {
    let Some(rows) = build_list_frame(scene, browse, area, at, &SAVES_WORDS, scene.saves.len(), drawing)
    else {
        return;
    };
    let dim = Colour::rgb(theme::TEXT_DIM, 1.0);
    let ink = Colour::rgb(theme::TEXT, 1.0);
    for (slot, line) in scene
        .saves
        .iter()
        .enumerate()
        .skip(rows.first)
        .take(SAVES_VISIBLE)
    {
        let y = rows.top + (slot - rows.first) as f32 * rows.row_h;
        let lit = slot == rows.selected;
        if lit {
            lit_row(drawing, &rows, y, player_colour(menu.owner));
        }
        drawing.labels.push(Label {
            text: line.when.clone(),
            x: rows.left + rows.big * 0.6,
            y: y + rows.row_h * 0.36,
            size: rows.big,
            colour: ink,
            align: Align::Left,
        });
        drawing.labels.push(Label {
            text: line.detail.clone(),
            x: rows.left + rows.big * 0.6,
            y: y + rows.row_h * 0.72,
            size: rows.small,
            colour: if lit { ink } else { dim },
            align: Align::Left,
        });
    }
}

/// The save-state slots over `area`: empty ones say so, and the chosen one
/// carries the ring of the hold that saves into or loads it.
fn build_states_list(
    scene: &Scene,
    menu: &MenuFrame,
    browse: &Browse,
    area: (f32, f32),
    at: (f32, f32),
    drawing: &mut Drawing,
) {
    let Some(rows) = build_list_frame(
        scene,
        browse,
        area,
        at,
        &STATES_WORDS,
        scene.states.len(),
        drawing,
    ) else {
        return;
    };
    let dim = Colour::rgb(theme::TEXT_DIM, 1.0);
    let ink = Colour::rgb(theme::TEXT, 1.0);
    let tint = player_colour(menu.owner);
    for (at, line) in scene
        .states
        .iter()
        .enumerate()
        .skip(rows.first)
        .take(SAVES_VISIBLE)
    {
        let y = rows.top + (at - rows.first) as f32 * rows.row_h;
        let lit = at == rows.selected;
        if lit {
            lit_row(drawing, &rows, y, tint);
        }
        let when = if line.present() {
            line.when.as_str()
        } else {
            SLOT_EMPTY
        };
        drawing.labels.push(Label {
            text: format!("Slot {}   {when}", line.slot),
            x: rows.left + rows.big * 0.6,
            y: y + rows.row_h * 0.36,
            size: rows.big,
            colour: if line.present() { ink } else { dim },
            align: Align::Left,
        });
        if line.present() {
            drawing.labels.push(Label {
                text: line.detail.clone(),
                x: rows.left + rows.big * 0.6,
                y: y + rows.row_h * 0.72,
                size: rows.small,
                colour: if lit { ink } else { dim },
                align: Align::Left,
            });
        }
    }
}

/// Before a save is loaded, what loading it means: a card over the list.
fn build_prompt(scene: &Scene, menu: &MenuFrame, browse: &Browse, top: f32, drawing: &mut Drawing) {
    let Some(line) = scene.saves.get(browse.selected) else {
        return;
    };
    let panel = scene.panel_height;
    let cx = scene.width as f32 / 2.0;
    let question = format!("Load the save from {}?", line.when);
    let (big, small) = (panel * 0.05, panel * 0.032);
    let wide = text::width(&question, big).max(text::width(KEPT, small)) + big * 2.0;
    let (w, h) = (wide.min(scene.width as f32 * 0.94), panel * 0.3);
    let y = top + panel * 0.33;
    // In the owner's colour, as the lit save was: the panel's own would not
    // stand out from the panel.
    let tint = player_colour(menu.owner);
    drawing.under.rect(cx - w / 2.0, y, w, h, tint.with_alpha(0.2));
    drawing.labels.push(Label {
        text: question.clone(),
        x: cx,
        y: y + h * 0.32,
        size: big,
        colour: Colour::rgb(theme::TEXT, 1.0),
        align: Align::Centre,
    });
    drawing.labels.push(Label {
        text: KEPT.to_owned(),
        x: cx,
        y: y + h * 0.62,
        size: small,
        colour: Colour::rgb(theme::TEXT_DIM, 1.0),
        align: Align::Centre,
    });
}

/// The seats, small, in a line centred on `at`: where one stands is its
/// player number. The one under the cursor is lit, a gap before a later
/// controller is a faint ring, and a seat the game does not hear is dimmed.
fn build_line(menu: &MenuFrame, at: (f32, f32), slot: f32, drawing: &mut Drawing) {
    let seats = (menu.rows as usize).min(menu.icons.len());
    let dim = Colour::rgb(theme::TEXT_DIM, 1.0);
    let first = at.0 - slot * seats as f32 / 2.0;
    for seat_at in 0..seats {
        let seat = seat_at as i32 + 1;
        let x = first + (seat_at as f32 + 0.5) * slot;
        let focused = menu.focus as usize == seat_at && !menu.testing;
        let y = at.1;
        if focused {
            let lit = dim.with_alpha(0.18);
            let side = slot * 0.9;
            drawing
                .under
                .rect(x - side / 2.0, y - side / 2.0, side, side, lit);
        }
        let icon = menu.icons[seat_at];
        if icon == EMPTY_SEAT {
            let radius = slot * 0.08;
            drawing.over.arc(
                x,
                y,
                radius,
                radius * 0.25,
                0.0,
                1.0,
                dim.with_alpha(0.5),
                FEATHER,
            );
            continue;
        }
        let off = menu.off & (1 << seat_at) != 0;
        // The pad in hand, in the free seat A would give it: faint until taken.
        let guest = crate::frame::guest_seat(menu.flags) == Some(seat_at);
        drawing.sprites.push(controller_sprite(
            icon,
            x,
            y,
            slot * 0.64,
            player_colour(seat).with_alpha(if off || guest { 0.35 } else { 1.0 }),
        ));
        if guest {
            drawing.labels.push(Label {
                text: "you".to_owned(),
                x,
                y: y + slot * 0.42,
                size: slot * 0.16,
                colour: player_colour(seat),
                align: Align::Centre,
            });
        }
        if off {
            drawing.labels.push(Label {
                text: "game off".to_owned(),
                x: x + slot * 0.5,
                y: y + slot * 0.3,
                size: slot * 0.16,
                colour: RED,
                align: Align::Right,
            });
        }
        if menu.rumble_off & (1 << seat_at) != 0 {
            drawing.labels.push(Label {
                text: RUMBLE_OFF.to_owned(),
                x: x - slot * 0.5,
                y: y + slot * 0.3,
                size: slot * 0.16,
                colour: RED,
                align: Align::Left,
            });
        }
    }
}

/// The game's controller with its buttons named, for everybody to try:
/// beside the name of a button somebody has down, that person's own
/// controller, small and in their colour -- two on one button side by side,
/// outwards from the name. A stick is a ring with a dot per player who has
/// it off-centre, where they have it; nobody's, and a dim dot marks the
/// middle. A group bound as a stick that is buttons in the hand (an N64's C
/// buttons) is named and marked as buttons.
/// The footer on the game's controller: what A, Y, X and B do for what
/// is hovered -- X unless danstick has refused a reset.
fn tester_keys(hovered: Option<&str>, flags: u32) -> String {
    if flags & crate::frame::FLAG_ASK_DEFAULTS != 0 {
        return ASK_DEFAULTS.to_owned();
    }
    if flags & crate::frame::FLAG_NOTICE != 0 {
        return NEWER_DANSTICK.to_owned();
    }
    let reset = flags & crate::frame::FLAG_RESET != 0;
    let mut keys = match hovered {
        None => WHOLE_KEYS.to_owned(),
        Some(label) => CONTROL_KEYS.replacen("rebind", &format!("rebind {label}"), 1),
    };
    if reset {
        keys.push_str(if hovered.is_none() {
            RESET_ALL_KEY
        } else {
            RESET_KEY
        });
    }
    keys.push_str(TESTER_BACK_KEY);
    keys
}

fn build_tester(
    menu: &MenuFrame,
    console: &crate::consoles::Console,
    layout: &RebindLayout,
    marker: f32,
    on_tester: bool,
    drawing: &mut Drawing,
) {
    drawing
        .sprites
        .push(lit(menu.console, layout.cx, layout.cy, layout.height));
    let seats: Vec<usize> = (0..(menu.rows as usize).min(menu.icons.len()))
        .filter(|&at| menu.icons[at] != EMPTY_SEAT)
        .collect();
    let pressers = |id: usize| -> Vec<usize> {
        seats
            .iter()
            .copied()
            .filter(|&at| id < 64 && menu.pressed[at] & 1 << id != 0)
            .collect()
    };
    let hovered = usize::try_from(menu.hover).ok().filter(|_| on_tester);
    let owner = player_colour(menu.owner);
    let lit = |id: usize| {
        if hovered == Some(id) {
            Some(owner)
        } else {
            (!pressers(id).is_empty()).then_some(Colour::rgb(theme::TEXT, 1.0))
        }
    };
    let also = |id: usize| crate::paddles::named_for(menu.paddles, id);
    let (placed, rings) = labelled(console, layout, &lit, &also, drawing);
    // The hovered control ringed on the drawing: at its label's leader, or
    // for a stick direction on the gate, where that direction's dot would go.
    let hover_ring = |drawing: &mut Drawing, x: f32, y: f32| {
        let r = (layout.label_size * 0.45).max(5.0);
        drawing.over.arc(x, y, r, r * 0.3, 0.0, 1.0, owner, FEATHER);
    };
    if let Some(id) = hovered {
        if let Some(placed) = placed.iter().find(|p| p.anchor.id == id) {
            hover_ring(drawing, placed.from.0, placed.from.1);
        } else if let Some((ring, (dx, dy))) = rings.iter().find_map(|ring| {
            let prefix = ["leftstick_", "rightstick_"][ring.stick];
            let way = console.controls[id].id.strip_prefix(prefix)?;
            let unit = match way {
                "up" => (0.0, -1.0),
                "down" => (0.0, 1.0),
                "left" => (-1.0, 0.0),
                "right" => (1.0, 0.0),
                _ => return None,
            };
            Some((ring, unit))
        }) {
            let reach = ring.radius * 1.5;
            hover_ring(drawing, ring.cx + dx * reach, ring.cy + dy * reach);
        }
    }
    for placed in &placed {
        let words = text::width(console.controls[placed.anchor.id].label, layout.label_size);
        let outward = if placed.side == leaders::Side::Left {
            -1.0
        } else {
            1.0
        };
        let edge = label_x(placed) + outward * words;
        for (nth, at) in pressers(placed.anchor.id).into_iter().enumerate() {
            drawing.sprites.push(controller_sprite(
                menu.icons[at],
                edge + outward * marker * (0.75 + 1.1 * nth as f32),
                placed.to.1,
                marker,
                player_colour(at as i32 + 1),
            ));
        }
    }
    let stroke = 2.0;
    for ring in &rings {
        // Wider than the rebind's: several dots have to be told apart in it.
        let ring = &Ring {
            radius: ring.radius * 1.5,
            ..*ring
        };
        let ink = Colour::rgb(theme::TEXT, 0.85);
        let pushed: Vec<(usize, (f32, f32))> = seats
            .iter()
            .map(|&at| {
                (
                    at,
                    (
                        menu.sticks[at][ring.stick * 2],
                        menu.sticks[at][ring.stick * 2 + 1],
                    ),
                )
            })
            .filter(|(_, (x, y))| x.hypot(*y) > crate::pressing::STICK_DEAD)
            .collect();
        // The ring and the dim middle, drawn as a stick nobody has touched.
        draw_ring(&mut drawing.lines, ring, (0.0, 0.0), ink, ink, stroke);
        let dot = (ring.radius * 0.2).max(4.0);
        for (at, (x, y)) in pushed {
            let reach = ring.radius - dot;
            // A square gate's corner is past the circle: kept on the ring.
            let (x, y) = if x.hypot(y) > 1.0 {
                (x / x.hypot(y), y / x.hypot(y))
            } else {
                (x, y)
            };
            drawing.lines.disc(
                ring.cx + x * reach,
                ring.cy + y * reach,
                dot,
                player_colour(at as i32 + 1),
                FEATHER,
            );
        }
    }
}

/// Whether control `id` of the console is down on the seat being rebound.
fn pressed(rebind: &Rebinding, id: usize) -> bool {
    id < 64 && rebind.pressed & (1 << id) != 0
}

/// The frame, into `drawing` (cleared first).
pub fn build(scene: &Scene, drawing: &mut Drawing) {
    drawing.clear();
    if scene.position <= 0.0 {
        return;
    }
    // A rebind is the whole panel coming down, unless the exit is being held:
    // that is about to end the game, rebinding or not.
    if let Some(rebind) = scene.rebind.filter(|_| scene.exit_progress <= 0.0) {
        let top = -scene.panel_height * (1.0 - scene.position as f32);
        build_rebind(scene, &rebind, top, drawing);
        return;
    }
    // The menu is the same panel, for the player who asked for it.
    if let Some(menu) = scene.menu.filter(|_| scene.exit_progress <= 0.0) {
        let top = -scene.panel_height * (1.0 - scene.position as f32);
        build_menu(scene, &menu, top, drawing);
        return;
    }
    let bar = scene.bar_height;
    let width = scene.width as f32;
    let top = -bar * (1.0 - scene.position as f32);
    let count = scene.joined.len() + scene.fractions.len();
    if scene.saying == Saying::Saving && scene.exit_progress <= 0.0 {
        build_words(scene, top, SAVING, None, drawing);
        return;
    }
    if scene.saying == Saying::Loading && scene.exit_progress <= 0.0 {
        build_words(scene, top, LOADING, None, drawing);
        return;
    }
    if let Some((first, second)) = stream_words(scene.saying).filter(|_| scene.exit_progress <= 0.0) {
        build_words(scene, top, &first, Some(&second), drawing);
        return;
    }
    if scene.nobody && count == 0 && scene.exit_progress <= 0.0 {
        build_nobody(scene, top, drawing);
        return;
    }
    let mesh = &mut drawing.under;
    let card_width = if scene.exit_progress > 0.0 {
        exit_width(bar)
    } else {
        joining_width(bar, count)
    };
    card(mesh, width / 2.0, top, card_width.min(width), bar);

    let cy = top + bar / 2.0;
    if scene.exit_progress > 0.0 {
        exit_ring(
            mesh,
            width / 2.0,
            cy,
            bar * 0.30,
            bar * 0.085,
            scene.exit_progress,
        );
        return;
    }
    let icon_height = bar * 0.62;
    let x = |at| item_x(scene.width, bar, at, count);
    for (at, (&player, &icon)) in scene.joined.iter().zip(scene.joined_icons).enumerate() {
        let colour = player_colour(player);
        drawing
            .sprites
            .push(controller_sprite(icon, x(at), cy, icon_height, colour));
        // The tick is for the seat just taken; the rest of the line is there
        // so its place in it can be read.
        if scene.joined_fresh >> at & 1 == 1 {
            let (tx, ty) = (x(at) + icon_height * 0.5, cy + icon_height * 0.32);
            tick(&mut drawing.over, tx, ty, bar * 0.13, bar * 0.045, colour);
        }
    }
    let offset = scene.joined.len();
    let holds = scene.fractions.iter().zip(scene.players).zip(scene.hold_icons);
    for (i, ((&fraction, &player), &icon)) in holds.enumerate() {
        drawing.sprites.push(Sprite {
            revealed: fraction.clamp(0.0, 1.0),
            ..controller_sprite(icon, x(offset + i), cy, icon_height, player_colour(player))
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_bar_is_the_same_share_of_a_television_as_of_a_deck() {
        // Capped at 128 px, it was 5.9% of a 4K television against 8.5% of
        // the Deck's own screen: thin from the sofa, the one place it is read.
        let share = |height: i32| bar_height(height) / height as f32;
        assert!(
            (share(2160) - share(800)).abs() < 0.002,
            "{} vs {}",
            share(2160),
            share(800)
        );
        assert_eq!(bar_height(2160), 184.0);
        // Still never too small to read on a little window.
        assert_eq!(bar_height(300), 48.0);
    }
    use crate::pairing::{HOLDS_MAX, JOINED_MAX};

    fn near(a: f32, b: f32, tolerance: f32) -> bool {
        (a - b).abs() <= tolerance
    }

    fn lowest_y(mesh: &Mesh) -> f32 {
        mesh.vertices.iter().map(|v| v.y).fold(f32::INFINITY, f32::min)
    }

    fn down(exit_progress: f64) -> Scene<'static> {
        Scene {
            width: 1280,
            bar_height: bar_height(800),
            position: 1.0,
            exit_progress,
            ..Scene::default()
        }
    }

    fn n64() -> (u32, usize) {
        let console = crate::consoles::for_platform("n64");
        let a = CONSOLES[console].control("a").expect("an N64 has A");
        (console as u32, a)
    }

    fn rebinding(control: i32, ended: u32) -> Scene<'static> {
        let (console, _) = n64();
        Scene {
            panel_height: panel_height(800),
            rebind: Some(Rebinding {
                player: 2,
                console,
                control,
                index: 3,
                total: 14,
                finish: 0.0,
                ended,
                pressed: 0,
                sticks: [0.0; 4],
                source: 0,
            }),
            ..down(0.0)
        }
    }

    fn highest_y(mesh: &Mesh) -> f32 {
        mesh.vertices
            .iter()
            .map(|v| v.y)
            .fold(f32::NEG_INFINITY, f32::max)
    }

    #[test]
    fn a_rebind_pulls_the_panel_down_with_the_consoles_drawing_in_colour() {
        let (console, a) = n64();
        let mut drawing = Drawing::default();
        build(&rebinding(a as i32, 0), &mut drawing);
        assert!(
            near(highest_y(&drawing.under), panel_height(800), 2.0),
            "the panel, not the bar: {}",
            highest_y(&drawing.under)
        );
        assert!(
            panel_height(800) > bar_height(800) * 2.0,
            "and it is further down"
        );
        let [picture] = drawing.sprites.as_slice() else {
            panic!("one drawing: {:?}", drawing.sprites)
        };
        assert!(picture.picture && u32::from(picture.icon) == console);
    }

    #[test]
    fn the_button_being_asked_for_is_ringed_where_the_drawing_has_it() {
        let (_, a) = n64();
        let scene = rebinding(a as i32, 0);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let (u, v) = CONSOLES[n64().0 as usize].controls[a].anchor.expect("A is drawn");
        let picture = drawing.sprites[0];
        let width = picture.height * CONSOLES[n64().0 as usize].aspect;
        let (x, y) = (
            picture.cx - width / 2.0 + u * width,
            picture.cy - picture.height / 2.0 + v * picture.height,
        );
        let ring = &drawing.over.vertices;
        assert!(!ring.is_empty(), "a ring over the drawing");
        let (mx, my) = (
            ring.iter().map(|p| p.x).sum::<f32>() / ring.len() as f32,
            ring.iter().map(|p| p.y).sum::<f32>() / ring.len() as f32,
        );
        assert!(
            near(mx, x, 2.0) && near(my, y, 2.0),
            "ring at ({mx}, {my}), A at ({x}, {y})"
        );
        assert!(
            ring.iter().any(|p| near(p.colour.r, player_colour(2).r, 0.01)),
            "in the seat's colour"
        );
    }

    #[test]
    fn a_button_the_drawing_cannot_show_rings_nothing_and_a_rebind_before_its_first_step_neither() {
        let nes = crate::consoles::for_platform("nes");
        let trigger = CONSOLES[nes]
            .control("lefttrigger")
            .expect("danstick's NES layout has one");
        for control in [trigger as i32, -1] {
            let mut drawing = Drawing::default();
            let scene = rebinding(control, 0);
            let scene = Scene {
                rebind: scene.rebind.map(|r| Rebinding {
                    console: nes as u32,
                    ..r
                }),
                ..scene
            };
            build(&scene, &mut drawing);
            assert!(
                drawing.over.vertices.is_empty(),
                "control {control} ringed something"
            );
            assert_eq!(drawing.sprites.len(), 1, "the drawing is still there");
        }
    }

    #[test]
    fn the_exit_outranks_a_rebind() {
        let (_, a) = n64();
        let mut drawing = Drawing::default();
        build(
            &Scene {
                exit_progress: 0.5,
                ..rebinding(a as i32, 0)
            },
            &mut drawing,
        );
        assert!(
            drawing.sprites.is_empty(),
            "no controller while the game is being stopped"
        );
        assert!(
            near(highest_y(&drawing.under), bar_height(800), 2.0),
            "and only the bar"
        );
    }

    #[test]
    fn the_button_being_asked_for_is_named_in_words() {
        let (console, a) = n64();
        let label = CONSOLES[console as usize].controls[a].label;
        let mut drawing = Drawing::default();
        build(&rebinding(a as i32, 0), &mut drawing);
        let said: Vec<&str> = drawing.labels.iter().map(|l| l.text.as_str()).collect();
        assert!(said.contains(&format!("Press {label}").as_str()), "{said:?}");
        build(&rebinding(a as i32, 1), &mut drawing);
        assert!(drawing.labels.iter().any(|l| l.text == "Saved"));
    }

    #[test]
    fn every_label_stays_above_the_words_under_the_drawing() {
        // A GameCube pad has eleven labels down one side: its rail ran into
        // "Press D-pad up" and the finish ring beside it.
        for platform in ["n64", "gamecube", "switch", "snes", "no-such-platform"] {
            let console = crate::consoles::for_platform(platform);
            let mut drawing = Drawing::default();
            build(
                &Scene {
                    rebind: Some(Rebinding {
                        player: 1,
                        console: console as u32,
                        control: 0,
                        index: 0,
                        total: 14,
                        finish: 0.0,
                        ended: 0,
                        pressed: 0,
                        sticks: [0.0; 4],
                        source: 0,
                    }),
                    ..rebinding(0, 0)
                },
                &mut drawing,
            );
            let said = drawing
                .labels
                .iter()
                .find(|l| l.text.starts_with("Press"))
                .expect("words");
            for label in drawing.labels.iter().filter(|l| l.align != Align::Centre) {
                assert!(
                    label.y + label.size / 2.0 < said.y - said.size / 2.0,
                    "{platform}: {} at {} runs into the words at {}",
                    label.text,
                    label.y,
                    said.y
                );
            }
        }
    }

    #[test]
    fn a_pressed_button_lights_its_label_in_the_seats_colour() {
        let (console, a) = n64();
        let b = CONSOLES[console as usize].control("b").expect("an N64 has B");
        let label_of = |drawing: &Drawing, text: &str| {
            drawing
                .labels
                .iter()
                .find(|label| label.text == text)
                .map(|label| label.colour)
                .unwrap_or_else(|| panic!("no {text} label"))
        };
        let mut scene = rebinding(a as i32, 0);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert!(
            !drawing.labels.iter().any(|l| l.text == "B"),
            "B is not pressed, so not named"
        );
        if let Some(rebind) = &mut scene.rebind {
            rebind.pressed = 1 << b;
        }
        build(&scene, &mut drawing);
        assert_eq!(label_of(&drawing, "B"), player_colour(2), "B, pressed, is lit");
        assert_eq!(
            label_of(&drawing, "A"),
            player_colour(2),
            "and A is still asked for"
        );
    }

    #[test]
    fn a_stick_is_a_ring_not_four_labels_and_its_dot_follows_the_thumb() {
        let gamecube = crate::consoles::for_platform("gamecube");
        let scene = |sticks: [f32; 4]| Scene {
            rebind: Some(Rebinding {
                console: gamecube as u32,
                control: -1,
                sticks,
                ..rebinding(0, 0).rebind.expect("a rebind")
            }),
            ..rebinding(0, 0)
        };
        let mut drawing = Drawing::default();
        build(&scene([0.0; 4]), &mut drawing);
        assert!(
            !drawing.labels.iter().any(|label| label.text.contains("stick")),
            "no stick direction has a label of its own: {:?}",
            drawing.labels.iter().map(|l| &l.text).collect::<Vec<_>>()
        );
        let ring = Ring {
            stick: 0,
            cx: 100.0,
            cy: 100.0,
            radius: 20.0,
            octagon: true,
        };
        let seat = player_colour(2);
        let dot_at = |at: (f32, f32)| {
            let mut mesh = Mesh::default();
            draw_ring(&mut mesh, &ring, at, Colour::rgb(theme::TEXT_DIM, 0.8), seat, 2.0);
            let dot: Vec<_> = mesh.vertices.iter().filter(|p| p.colour == seat).collect();
            let n = dot.len().max(1) as f32;
            (
                dot.iter().map(|p| p.x).sum::<f32>() / n,
                dot.iter().map(|p| p.y).sum::<f32>() / n,
                dot.len(),
            )
        };
        assert_eq!(dot_at((0.0, 0.0)).2, 0, "at rest, no seat's dot: the dim middle");
        let (x, y, _) = dot_at((1.0, 0.0));
        assert!(
            near(x, 115.0, 1.0) && near(y, 100.0, 1.0),
            "pushed right: ({x}, {y})"
        );
        let (x, y, _) = dot_at((0.0, -1.0));
        assert!(near(x, 100.0, 1.0) && near(y, 85.0, 1.0), "pushed up: ({x}, {y})");
    }

    #[test]
    fn an_n64s_c_buttons_stay_four_labels_and_its_stick_is_an_octagon() {
        let n64 = &CONSOLES[n64().0 as usize];
        assert_eq!(n64.gates, ["octagon", "buttons"]);
        let c_up = n64.control("rightstick_up").expect("C-up is the right stick's");
        let mut drawing = Drawing::default();
        build(&rebinding(c_up as i32, 0), &mut drawing);
        let texts: Vec<&str> = drawing.labels.iter().map(|l| l.text.as_str()).collect();
        assert!(texts.contains(&"C-up"), "{texts:?}");
        assert!(!texts.iter().any(|t| t.starts_with("Control stick")), "{texts:?}");
    }

    #[test]
    fn a_room_with_nobody_seated_is_told_so_until_somebody_joins() {
        let said = |scene: &Scene| {
            let mut drawing = Drawing::default();
            build(scene, &mut drawing);
            drawing.labels.iter().any(|label| label.text == NOBODY)
        };
        let nobody = Scene {
            nobody: true,
            ..down(0.0)
        };
        assert!(said(&nobody));
        let joining = Scene {
            fractions: &[0.4],
            players: &[1],
            hold_icons: &[0],
            ..nobody.clone()
        };
        assert!(!said(&joining), "a hold is the joining card instead");
        assert!(!said(&Scene { ..down(0.5) }), "the exit outranks it");
        assert!(!said(&Scene {
            nobody: false,
            ..down(0.0)
        }));
    }

    fn menu(focus: u32) -> Scene<'static> {
        Scene {
            panel_height: panel_height(800),
            menu: Some(MenuFrame {
                owner: 1,
                rows: 3,
                icons: [
                    2, EMPTY_SEAT, 5, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT, EMPTY_SEAT,
                ],
                focus,
                b_fill: 0.0,
                off: 0b100,
                rumble_off: 0b1,
                console: crate::consoles::for_platform("gb") as u32,
                pressed: [0; crate::frame::ROWS_MAX],
                sticks: [[0.0; 4]; crate::frame::ROWS_MAX],
                testing: false,
                hover: -1,
                flags: 0,
                paddles: 0,
                stream: Default::default(),
                settings: Default::default(),
                configure: Default::default(),
                saves: crate::frame::Saves::default(),
            }),
            ..down(0.0)
        }
    }

    fn hovering(hover: i32, flags: u32) -> Scene<'static> {
        let mut scene = menu(3);
        if let Some(frame) = scene.menu.as_mut() {
            frame.hover = hover;
            frame.flags = flags;
        }
        scene
    }

    #[test]
    fn the_whole_controller_hovered_is_outlined_and_says_rebind_all_reset_and_back() {
        let said = texts(&hovering(-1, crate::frame::FLAG_RESET));
        let keys = said.last().expect("a footer");
        assert!(keys.starts_with(WHOLE_KEYS), "{keys}");
        assert!(
            keys.contains("X  reset all") && keys.ends_with(TESTER_BACK_KEY),
            "{keys}"
        );
        let mut drawing = Drawing::default();
        build(&hovering(-1, 0), &mut drawing);
        let owner = player_colour(1);
        assert!(
            drawing
                .lines
                .vertices
                .iter()
                .any(|v| v.colour == owner.with_alpha(0.9)),
            "an outline in the owner's colour"
        );
    }

    #[test]
    fn a_hovered_button_is_ringed_and_its_label_lit_in_the_owners_colour() {
        let console = &CONSOLES[crate::consoles::for_platform("gb")];
        let a = console.control("a").expect("a");
        let scene = hovering(a as i32, 0);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let owner = player_colour(1);
        let label = drawing
            .labels
            .iter()
            .find(|l| l.text == console.controls[a].label)
            .expect("A's label");
        assert_eq!(label.colour, owner);
        assert!(drawing.over.vertices.iter().any(|v| v.colour == owner), "a ring");
        let keys = drawing.labels.last().expect("a footer");
        assert_eq!(
            keys.text,
            format!(
                "A  rebind {}      Y  add an input{TESTER_BACK_KEY}",
                console.controls[a].label
            )
        );
    }

    #[test]
    fn a_back_button_added_to_a_is_named_beside_a() {
        let console = &CONSOLES[crate::consoles::for_platform("gb")];
        let a = console.control("a").expect("a");
        let mut scene = hovering(a as i32, 0);
        if let Some(frame) = scene.menu.as_mut() {
            // Paddle 1 (R4) presses A: its byte holds one more than A's place.
            frame.paddles = a as u32 + 1;
        }
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let named = format!("{} + R4", console.controls[a].label);
        assert!(
            drawing.labels.iter().any(|l| l.text == named),
            "{:?}",
            drawing.labels.iter().map(|l| &l.text).collect::<Vec<_>>()
        );
    }

    #[test]
    fn adding_on_a_deck_draws_the_deck_with_its_back_buttons_ringed() {
        let (_, a) = n64();
        let deck = crate::paddles::deck().expect("steamdeck.yaml");
        let mut plain = Drawing::default();
        build(&rebinding(a as i32, 0), &mut plain);
        let mut scene = rebinding(a as i32, 0);
        if let Some(rebind) = scene.rebind.as_mut() {
            rebind.source = deck as u32 + 1;
        }
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert_eq!(
            drawing.sprites.len(),
            plain.sprites.len() + 1,
            "the Deck beside the N64 pad"
        );
        assert!(
            drawing.over.vertices.len() > plain.over.vertices.len(),
            "four rings"
        );
        assert!(
            drawing
                .labels
                .iter()
                .any(|l| l.text.starts_with("Press a back button")),
            "{:?}",
            drawing.labels.iter().map(|l| &l.text).collect::<Vec<_>>()
        );
        let mut done = scene.clone();
        if let Some(rebind) = done.rebind.as_mut() {
            rebind.ended = 1;
        }
        let mut drawing = Drawing::default();
        build(&done, &mut drawing);
        assert_eq!(
            drawing.sprites.len(),
            plain.sprites.len(),
            "gone once it is saved"
        );
    }
    #[test]
    fn a_hovered_stick_direction_is_ringed_on_its_gate() {
        let n64 = crate::consoles::for_platform("n64");
        let console = &CONSOLES[n64];
        let up = console.control("leftstick_up").expect("stick up");
        let mut scene = hovering(up as i32, 0);
        if let Some(frame) = scene.menu.as_mut() {
            frame.console = n64 as u32;
        }
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let owner = player_colour(1);
        let ringed: Vec<&crate::shapes::Vertex> = drawing
            .over
            .vertices
            .iter()
            .filter(|v| v.colour == owner)
            .collect();
        assert!(!ringed.is_empty(), "a ring in the owner's colour");
        let plain = {
            let mut drawing = Drawing::default();
            build(
                &{
                    let mut s = hovering(-1, 0);
                    if let Some(frame) = s.menu.as_mut() {
                        frame.console = n64 as u32;
                    }
                    s
                },
                &mut drawing,
            );
            drawing
        };
        let gate_y = plain.lines.vertices.iter().map(|v| v.y).fold(0.0, f32::max);
        assert!(
            ringed.iter().all(|v| v.y < gate_y),
            "the ring sits on the drawing, above the panel's foot"
        );
    }

    #[test]
    fn reset_is_offered_only_while_danstick_has_not_refused_one() {
        let keys = texts(&hovering(-1, 0)).pop().expect("a footer");
        assert!(!keys.contains("reset"), "{keys}");
        let keys = texts(&hovering(0, crate::frame::FLAG_RESET))
            .pop()
            .expect("a footer");
        assert!(keys.contains("X  reset") && !keys.contains("reset all"), "{keys}");
    }

    #[test]
    fn over_a_port_the_whole_reset_asks_about_the_games_own_controls() {
        let flags = crate::frame::FLAG_RESET | crate::frame::FLAG_ASK_DEFAULTS;
        let keys = texts(&hovering(-1, flags)).pop().expect("a footer");
        assert_eq!(keys, ASK_DEFAULTS);
    }

    #[test]
    fn a_reset_refused_says_it_needs_a_newer_danstick() {
        let keys = texts(&hovering(0, crate::frame::FLAG_NOTICE))
            .pop()
            .expect("a footer");
        assert_eq!(keys, NEWER_DANSTICK);
    }

    #[test]
    fn the_menu_is_a_line_of_controllers_in_player_order_and_tiles() {
        let mut drawing = Drawing::default();
        build(&menu(0), &mut drawing);
        let texts: Vec<&str> = drawing.labels.iter().map(|l| l.text.as_str()).collect();
        for want in ["game off", RUMBLE_OFF, "Exit game", MENU_KEYS] {
            assert!(texts.contains(&want), "{want} missing from {texts:?}");
        }
        assert!(
            !texts.contains(&"A (bottom face)"),
            "nobody pressing, no button named"
        );
        assert!(
            !texts.iter().any(|t| t.starts_with("Player")),
            "no \"Player N\" to read"
        );
        let line_y = drawing.sprites.iter().find(|s| !s.picture).expect("the line").cy;
        let pads: Vec<&Sprite> = drawing
            .sprites
            .iter()
            .filter(|s| !s.picture && (s.cy - line_y).abs() < 1.0)
            .collect();
        assert_eq!(pads.len(), 2, "two seated pads, two drawings");
        assert!(
            drawing.sprites.iter().any(|s| s.picture),
            "and the game's controller"
        );
        let xs: Vec<f32> = pads.iter().map(|s| s.cx).collect();
        assert!(xs[0] < xs[1], "player one left of player three");
        assert!((pads[0].cy - pads[1].cy).abs() < 0.01, "one line");
        let gap = xs[1] - xs[0];
        let slot = gap / 2.0;
        assert!(slot > 0.0, "the empty second seat keeps its place between them");
        let off = drawing.labels.iter().find(|l| l.text == "game off").expect("off");
        assert!(
            (off.x - xs[1]).abs() < slot / 2.0 + 0.01,
            "under player three, whose port is off"
        );
        let quiet = drawing
            .labels
            .iter()
            .find(|l| l.text == RUMBLE_OFF)
            .expect("no rumble");
        assert!(
            (quiet.x - xs[0]).abs() < slot / 2.0 + 0.01,
            "under player one, whose rumble is off"
        );
    }

    fn lines() -> Vec<SaveLine> {
        ["today, 21:10", "yesterday, 08:02", "Sep 20, 10:00"]
            .iter()
            .enumerate()
            .map(|(at, when)| SaveLine {
                id: format!("remote:{}", 3 - at),
                when: (*when).to_owned(),
                detail: format!("daniel-deck · saved to the service {at}"),
            })
            .collect()
    }

    fn with_saves(focus: u32, browse: Option<Browse>, lines: &[SaveLine]) -> Scene<'_> {
        let mut scene = menu(focus);
        scene.saves = lines;
        if let Some(frame) = scene.menu.as_mut() {
            frame.saves = crate::frame::Saves {
                row: true,
                states_row: false,
                browse,
            };
        }
        scene
    }

    fn slots() -> Vec<StateLine> {
        vec![
            StateLine {
                slot: 1,
                when: "today, 21:10".to_owned(),
                detail: "usa.zelda".to_owned(),
            },
            StateLine {
                slot: 2,
                when: String::new(),
                detail: String::new(),
            },
        ]
    }

    fn with_states(focus: u32, browse: Option<Browse>, lines: &[StateLine]) -> Scene<'_> {
        let mut scene = menu(focus);
        scene.states = lines;
        if let Some(frame) = scene.menu.as_mut() {
            frame.saves = crate::frame::Saves {
                row: true,
                states_row: true,
                browse,
            };
        }
        scene
    }

    #[test]
    fn the_list_window_keeps_the_chosen_entry_among_the_visible() {
        assert_eq!(list_window(0, 3, 5), (0, 0));
        assert_eq!(list_window(2, 3, 5), (0, 2));
        assert_eq!(list_window(0, 20, 5), (0, 0));
        assert_eq!(list_window(10, 20, 5), (8, 10));
        assert_eq!(list_window(19, 20, 5), (15, 19));
        assert_eq!(list_window(99, 20, 5), (15, 19), "past the end is the end");
        assert_eq!(list_window(3, 0, 5), (0, 0), "nothing to show");
    }

    #[test]
    fn an_emulator_with_save_states_has_a_tile_after_the_saves() {
        // Three seats and the tester: Bindings 4, Try 5, saves 6, states 7, Exit 8.
        let said = texts(&with_states(7, None, &[]));
        assert!(said.iter().any(|t| t == STATES_ROW), "{said:?}");
        assert!(said.iter().any(|t| t == LOAD_ROW));
        assert!(said.iter().any(|t| t == STATES_HINT), "{said:?}");
        assert!(said.iter().any(|t| t == TILE_KEYS), "{said:?}");
        assert!(
            texts(&with_states(8, None, &[]))
                .iter()
                .any(|t| t == EXIT_GAME_HINT)
        );
        assert!(!texts(&with_saves(6, None, &[])).iter().any(|t| t == STATES_ROW));
    }

    #[test]
    fn the_slots_say_their_number_when_each_was_written_or_that_it_is_empty() {
        let lines = slots();
        let browse = Browse {
            listed: Listed::Ready(2),
            selected: 0,
            confirming: false,
            states: true,
        };
        let scene = with_states(5, Some(browse), &lines);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let said: Vec<&str> = drawing.labels.iter().map(|l| l.text.as_str()).collect();
        assert!(said.contains(&"Slot 1   today, 21:10"), "{said:?}");
        assert!(said.contains(&"usa.zelda"));
        assert!(said.contains(&"Slot 2   empty"));
        assert!(said.contains(&SLOTS_KEYS));
        for (listed, want) in [
            (Listed::Loading, SLOTS_LOADING),
            (Listed::Failed, SLOTS_FAILED),
            (Listed::Ready(0), SLOTS_EMPTY),
        ] {
            let browse = Browse { listed, ..browse };
            let said = texts(&with_states(5, Some(browse), &[]));
            assert!(said.iter().any(|t| t == want), "{want} missing from {said:?}");
        }
    }

    fn texts(scene: &Scene) -> Vec<String> {
        let mut drawing = Drawing::default();
        build(scene, &mut drawing);
        drawing.labels.iter().map(|l| l.text.clone()).collect()
    }

    fn configure_scene(listed: bool, inherited: bool) -> Scene<'static> {
        let mut scene = menu(0);
        let frame = scene.menu.as_mut().expect("a menu");
        let mut inputs = [0; crate::frame::CONFIGURE_VISIBLE];
        // The Game Boy's A on the pad's own B, and its B on button 9 and its own A.
        inputs[0] = u32::from(crate::bindings::Input::Own(1).word());
        inputs[1] = u32::from(crate::bindings::Input::Button(9).word())
            | u32::from(crate::bindings::Input::Own(0).word()) << 16;
        frame.configure = crate::frame::ConfigureWords {
            open: true,
            player: 1,
            selected: 1,
            controls: CONSOLES[frame.console as usize].controls.len() as u32,
            first: 0,
            per_game: true,
            game: false,
            listed,
            inherited,
            walked: true,
            unanswered: false,
            more: 0,
            inputs,
        };
        scene
    }

    #[test]
    fn configure_lists_each_control_beside_its_inputs_named_by_the_pad_in_hand() {
        let said = texts(&configure_scene(true, false));
        let gb = CONSOLES[crate::consoles::for_platform("gb")];
        assert!(
            said.iter()
                .any(|t| t.starts_with("Player 1") && t.contains(gb.label)),
            "{said:?}"
        );
        let first = gb.controls[0].label.split(" (").next().expect("a label");
        assert!(said.iter().any(|t| t == first), "{first} in {said:?}");
        let pad = crate::bindings::own_name("b", Some(2));
        assert!(said.contains(&pad), "{pad} in {said:?}");
        let both = format!("Button 9 + {}", crate::bindings::own_name("a", Some(2)));
        assert!(said.contains(&both), "{both} in {said:?}");
        assert_eq!(
            said.last().map(String::as_str),
            Some(format!("{CONFIGURE_KEYS}{CONFIGURE_SCOPE_KEY}").as_str())
        );
        assert!(
            !said.iter().any(|t| t == CONFIGURE_INHERITED),
            "the scope's own walk"
        );
    }

    #[test]
    fn configure_says_it_is_asking_and_when_the_walk_is_another_scopes() {
        assert!(
            texts(&configure_scene(false, false))
                .iter()
                .any(|t| t == CONFIGURE_ASKING)
        );
        assert!(
            texts(&configure_scene(true, true))
                .iter()
                .any(|t| t == CONFIGURE_INHERITED)
        );
    }
    #[test]
    fn a_game_with_its_own_saves_has_a_tile_to_load_one() {
        // Three seats and the tester: Bindings 4, Try 5, the saves 6, Exit 7.
        let said = texts(&with_saves(6, None, &[]));
        assert!(said.iter().any(|t| t == LOAD_ROW), "{said:?}");
        assert!(said.iter().any(|t| t == SAVES_HINT), "{said:?}");
        assert!(said.iter().any(|t| t == "Exit game"));
        assert!(!texts(&menu(0)).iter().any(|t| t == LOAD_ROW), "and none without");
    }

    fn stream_live() -> &'static Live {
        Box::leak(Box::new(
            Live::parse(
                r#"{"pid": 4242, "host": "desk", "display": "docked", "preset": "balanced", "resolution": "1920x1080",
                    "fps": 60, "bitrate": 20000, "launched": "1920x1080", "reconnecting": false,
                    "presets": {"low": {"resolution": "1280x720", "bitrate": 10000},
                                "balanced": {"resolution": "1920x1080", "bitrate": 20000},
                                "sharp": {"resolution": "2560x1440", "bitrate": 40000},
                                "auto": {"resolution": "1920x1080", "bitrate": 0}}}"#,
            )
            .expect("present"),
        ))
    }

    fn stream_stats() -> &'static Stats {
        Box::leak(Box::new(
            Stats::parse(
                r#"{"resolution": "1920x1080", "fps": 60, "bitrate": 20000, "codec": "HEVC", "latency_ms": 12, "loss_pct": 0.5, "idr_requests": 0}"#,
            )
            .expect("present"),
        ))
    }

    /// Three seats and the tester: Bindings 4, Try 5, the Stream section 6, Exit 7. `open`:
    /// the section open on this line; `picked`, each line's choice.
    fn streaming(
        focus: u32,
        open: Option<u32>,
        picked: [u8; 3],
        suggested: Option<crate::stream::Preset>,
    ) -> Scene<'static> {
        let table = Box::leak(Box::new(
            crate::settings::Table::default()
                .with_rows(stream::rows(stream_live(), &stream::fps_choices(None))),
        ));
        let mut scene = menu(focus);
        if let Some(frame) = scene.menu.as_mut() {
            frame.stream = crate::frame::StreamWords { suggested, stamp: 1 };
            let mut lines = [(0, 0, crate::settings_menu::State::Set); crate::settings_menu::LINES_MAX];
            for (line, at) in lines.iter_mut().zip(picked) {
                *line = (at, at, crate::settings_menu::State::Now);
            }
            frame.settings = crate::frame::SettingsWords {
                sections: 1,
                shown: 0b111,
                open: open.map(|at| (0, at)),
                lines,
            };
        }
        Scene {
            stream_live: Some(stream_live()),
            stream_stats: Some(stream_stats()),
            settings: Some(table),
            ..scene
        }
    }

    fn video_table() -> &'static crate::settings::Table {
        static TABLE: std::sync::OnceLock<crate::settings::Table> = std::sync::OnceLock::new();
        TABLE.get_or_init(|| {
            crate::settings::Table::parse(include_str!("../tests/settings-table.json")).expect("table")
        })
    }

    /// Three seats and the tester: Bindings 4, Try 5, Video 6, Exit 7.
    fn with_video(focus: u32, open: Option<(u32, u32)>) -> Scene<'static> {
        let mut scene = menu(focus);
        if let Some(frame) = scene.menu.as_mut() {
            let mut lines = [(0, 0, crate::settings_menu::State::Set); crate::settings_menu::LINES_MAX];
            lines[0] = (4, 0, crate::settings_menu::State::Applying);
            lines[1] = (1, 1, crate::settings_menu::State::Now);
            frame.settings = crate::frame::SettingsWords {
                sections: 1,
                shown: 0b11,
                open,
                lines,
            };
        }
        Scene {
            settings: Some(video_table()),
            ..scene
        }
    }

    #[test]
    fn a_settings_section_is_a_tile_and_opens_into_its_lines() {
        let said = texts(&with_video(6, None));
        assert!(said.iter().any(|t| t == "Video"), "{said:?}");
        assert!(
            said.iter().any(|t| t == "Change the game's video settings"),
            "{said:?}"
        );
        let open = texts(&with_video(6, Some((0, 0))));
        for word in [
            "Scaling",
            "‹   Stretch   ›",
            "applying…",
            "Filter",
            "Sharp",
            "now",
            SETTINGS_KEYS,
        ] {
            assert!(open.iter().any(|t| t == word), "{word} in {open:?}");
        }
        let unnamed = texts(&Scene {
            settings: None,
            ..with_video(6, None)
        });
        assert!(unnamed.iter().any(|t| t == SECTION_UNNAMED), "{unnamed:?}");
    }

    #[test]
    fn a_streamed_game_has_a_stream_section_before_exit() {
        let said = texts(&streaming(6, None, [1, 0, 0], None));
        assert!(said.iter().any(|t| t == STREAM_SECTION), "{said:?}");
        assert!(said.iter().any(|t| t == TILE_KEYS), "{said:?}");
        assert!(
            !texts(&menu(0)).iter().any(|t| t == STREAM_SECTION),
            "and none without"
        );
        let on_exit = texts(&streaming(7, None, [1, 0, 0], None));
        assert!(
            on_exit.iter().any(|t| t == EXIT_GAME_HINT),
            "Exit is one tile further on: {on_exit:?}"
        );
    }

    #[test]
    fn the_stream_section_says_what_is_in_effect_and_its_three_rows() {
        let said = texts(&streaming(6, Some(0), [1, 0, 0], None));
        for word in [
            "From desk:  1920x1080 @ 60 fps  ·  20 Mbps  ·  HEVC  ·  12 ms  ·  0.5% loss",
            "‹   Balanced (1920x1080)   ›",
            "Frame rate",
            "Bitrate",
            "The preset's",
            STREAM_APPLY,
            SETTINGS_KEYS,
        ] {
            assert!(said.iter().any(|t| t == word), "{word} in {said:?}");
        }
    }

    #[test]
    fn going_sharper_than_the_game_started_says_it_waits_for_the_next_stream() {
        let said = texts(&streaming(6, Some(2), [2, 4, 4], None));
        for word in [
            "Sharper from the next stream: this game was started at 1920x1080.",
            "120 fps",
            "‹   at most 40 Mbps   ›",
        ] {
            assert!(said.iter().any(|t| t == word), "{word} in {said:?}");
        }
        let said = texts(&streaming(
            6,
            Some(0),
            [0, 0, 0],
            Some(crate::stream::Preset::Low),
        ));
        assert!(
            said.iter()
                .any(|t| t == "The stream is struggling: Low latency is suggested."),
            "{said:?}"
        );
    }

    #[test]
    fn the_bar_says_when_the_stream_was_stepped_down_or_struggles() {
        use crate::stream::Preset;
        for (saying, first) in [
            (
                Saying::StreamStepped(Preset::Low),
                "Stream stepped down to Low latency",
            ),
            (Saying::StreamSlow(Preset::Balanced), "The stream is struggling"),
        ] {
            let said = texts(&Scene { saying, ..down(0.0) });
            assert!(said.iter().any(|t| t == first), "{said:?}");
        }
    }

    fn with_back(focus: u32) -> Scene<'static> {
        let mut scene = menu(focus);
        if let Some(frame) = scene.menu.as_mut() {
            frame.flags = crate::frame::FLAG_BACK;
        }
        scene
    }

    #[test]
    fn a_picker_waiting_puts_back_to_gotg_before_an_exit_that_says_gotg() {
        // Three seats and the tester: Bindings 4, Try 5, Back 6, Exit 7.
        let said = texts(&with_back(6));
        assert!(said.iter().any(|t| t == BACK_ROW), "{said:?}");
        assert!(said.iter().any(|t| t == BACK_HINT), "{said:?}");
        assert!(said.iter().any(|t| t == EXIT_GOTG));
        assert!(!said.iter().any(|t| t == EXIT_GAME));
        assert!(texts(&with_back(7)).iter().any(|t| t == EXIT_GOTG_HINT));
        let plain = texts(&menu(6));
        assert!(!plain.iter().any(|t| t == BACK_ROW), "no picker, no Back");
        assert!(plain.iter().any(|t| t == EXIT_GAME));
    }

    #[test]
    fn exit_asked_says_so_in_red_and_what_answers_it() {
        let mut scene = with_back(7);
        if let Some(frame) = scene.menu.as_mut() {
            frame.flags |= crate::frame::FLAG_CONFIRM;
        }
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let asked = drawing
            .labels
            .iter()
            .find(|l| l.text == "Exit GOTG? Press A again to be sure")
            .expect("the question");
        assert_eq!(asked.colour, RED);
        assert_eq!(drawing.labels.last().map(|l| l.text.as_str()), Some(CONFIRM_KEYS));
    }

    #[test]
    fn the_saves_list_says_when_and_where_each_was_made() {
        let lines = lines();
        let browse = Browse {
            listed: Listed::Ready(3),
            selected: 1,
            confirming: false,
            states: false,
        };
        let said = texts(&with_saves(6, Some(browse), &lines));
        for line in &lines {
            assert!(said.contains(&line.when), "{} missing from {said:?}", line.when);
            assert!(said.contains(&line.detail));
        }
        assert!(said.iter().any(|t| t == BROWSE_KEYS));
        assert!(
            !said.iter().any(|t| t == "A (bottom face)"),
            "the list stands where the tester was"
        );
    }

    #[test]
    fn the_prompt_names_the_save_and_what_happens_to_the_one_here() {
        let lines = lines();
        let browse = Browse {
            listed: Listed::Ready(3),
            selected: 2,
            confirming: true,
            states: false,
        };
        let scene = with_saves(6, Some(browse), &lines);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let said: Vec<&str> = drawing.labels.iter().map(|l| l.text.as_str()).collect();
        assert!(said.contains(&"Load the save from Sep 20, 10:00?"), "{said:?}");
        assert!(said.contains(&KEPT));
        assert!(said.contains(&LOAD_KEYS));
    }

    #[test]
    fn a_list_still_coming_failed_or_empty_says_so() {
        for (listed, want) in [
            (Listed::Loading, LIST_LOADING),
            (Listed::Failed, LIST_FAILED),
            (Listed::Ready(0), LIST_EMPTY),
        ] {
            let browse = Browse {
                listed,
                selected: 0,
                confirming: false,
                states: false,
            };
            let said = texts(&with_saves(6, Some(browse), &[]));
            assert!(said.iter().any(|t| t == want), "{want} missing from {said:?}");
        }
    }

    #[test]
    fn the_bar_says_a_save_is_loading() {
        let scene = Scene {
            saying: Saying::Loading,
            ..down(0.0)
        };
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert!(drawing.labels.iter().any(|l| l.text == LOADING));
    }

    #[test]
    fn a_press_is_marked_by_the_pressers_controller_beside_the_button() {
        let (console, _) = n64();
        let a = CONSOLES[console as usize].control("a").expect("an N64 has A");
        let mut scene = menu(0);
        let frame = scene.menu.as_mut().expect("menu");
        frame.console = console;
        // Players one and three both on A; nobody else pressing anything.
        frame.pressed[0] = 1 << a;
        frame.pressed[2] = 1 << a;
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let marks = marks(&drawing);
        assert_eq!(marks.len(), 2, "one mark per presser");
        assert_eq!(
            (marks[0].icon, marks[1].icon),
            (2, 5),
            "each their own controller"
        );
        assert_eq!(marks[0].colour, player_colour(1));
        assert_eq!(marks[1].colour, player_colour(3));
        let label = drawing.labels.iter().find(|l| l.text == "A").expect("A is named");
        assert_eq!(label.colour, Colour::rgb(theme::TEXT, 1.0), "and lit");
        assert!(
            (marks[0].cy - label.y).abs() < 0.01 && (marks[1].cy - label.y).abs() < 0.01,
            "beside its name"
        );
        let (near, far) = ((marks[0].cx - label.x).abs(), (marks[1].cx - label.x).abs());
        assert!(near < far, "the second outwards from the first");
        // Nobody pressing: nothing beside any button.
        build(&menu(0), &mut drawing);
        assert!(super::tests::marks(&drawing).is_empty());
    }

    /// Which of the console's controls the drawing names, in label order.
    fn named(drawing: &Drawing, console: u32) -> Vec<&'static str> {
        let controls = &CONSOLES[console as usize].controls;
        let mut names: Vec<&'static str> = controls
            .iter()
            .map(|c| c.label)
            .filter(|name| drawing.labels.iter().any(|l| l.text == *name))
            .collect();
        names.dedup();
        names
    }

    #[test]
    fn the_menu_names_only_the_buttons_being_pressed() {
        let (console, a) = n64();
        let mut scene = menu(0);
        scene.menu.as_mut().expect("menu").console = console;
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert_eq!(named(&drawing, console), Vec::<&str>::new(), "nobody pressing");
        scene.menu.as_mut().expect("menu").pressed[2] = 1 << a;
        build(&scene, &mut drawing);
        assert_eq!(named(&drawing, console), vec!["A"], "player three on A");
    }

    #[test]
    fn the_button_under_the_cursor_is_named_alone() {
        let mut scene = hovering(0, 0);
        let frame = scene.menu.as_mut().expect("menu");
        let console = frame.console;
        let controls = CONSOLES[console as usize].controls;
        let b = CONSOLES[console as usize].control("b").expect("a Game Boy has B");
        frame.hover = b as i32;
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert_eq!(named(&drawing, console), vec![controls[b].label]);
    }

    #[test]
    fn a_rebind_names_the_button_asked_for_and_any_held_down() {
        let (console, a) = n64();
        let b = CONSOLES[console as usize].control("b").expect("an N64 has B");
        let mut scene = rebinding(a as i32, 0);
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert_eq!(named(&drawing, console), vec!["A"]);
        scene.rebind.as_mut().expect("rebind").pressed = 1 << b;
        build(&scene, &mut drawing);
        let mut said = named(&drawing, console);
        said.sort_unstable();
        assert_eq!(said, vec!["A", "B"]);
        // Kept: nothing asked for any more, nothing named.
        build(&rebinding(a as i32, 1), &mut drawing);
        assert_eq!(named(&drawing, console), Vec::<&str>::new());
    }

    /// The controllers drawn beside a button: every small pad off the line.
    /// The pads drawn beside the game's controller: not the line, nor a tile's icon above it.
    fn marks(drawing: &Drawing) -> Vec<&Sprite> {
        let pad = drawing
            .sprites
            .iter()
            .find(|s| s.picture)
            .expect("the game's controller");
        let above = pad.cy - pad.height * 0.75;
        drawing
            .sprites
            .iter()
            .filter(|s| !s.picture && s.cy > above)
            .collect()
    }

    #[test]
    fn a_trigger_danstick_says_the_owner_pulled_is_marked_beside_its_name() {
        use crate::events::{Event, Listen};
        let console = crate::consoles::for_platform("generic");
        let generic = &CONSOLES[console];
        let mut focused = crate::menu::Focused::default();
        for (control, down) in [("lefttrigger", true), ("righttrigger", true)] {
            focused.apply(&Event::Focus {
                player: 1,
                control: control.into(),
                down,
            });
        }
        let held = focused.held(1);
        let mut scene = menu(0);
        let frame = scene.menu.as_mut().expect("menu");
        frame.console = console as u32;
        frame.pressed[0] = held.bits(generic.controls.iter().map(|control| control.id));
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let marks = marks(&drawing);
        for name in ["Left trigger", "Right trigger"] {
            let label = drawing.labels.iter().find(|l| l.text == name).expect(name);
            assert!(
                marks.iter().any(|m| (m.cy - label.y).abs() < 0.01),
                "{name} has no mark: {marks:?}"
            );
        }
    }

    #[test]
    fn an_n64s_c_buttons_are_buttons_and_its_stick_a_dot() {
        let (console, _) = n64();
        let n64 = &CONSOLES[console as usize];
        let c_up = n64.control("rightstick_up").expect("C-up is the right stick's");
        let mut scene = menu(0);
        let frame = scene.menu.as_mut().expect("menu");
        frame.console = console;
        frame.pressed[0] = 1 << c_up;
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        let label = drawing
            .labels
            .iter()
            .find(|l| l.text == n64.controls[c_up].label)
            .expect("C-up is named, not drawn as a ring");
        let marks = marks(&drawing);
        assert_eq!(marks.len(), 1);
        assert!((marks[0].cy - label.y).abs() < 0.01, "marked beside its name");
        // The control stick is a ring: its halves are not named, and moving
        // it draws a dot in the mover's colour.
        assert!(
            !drawing
                .labels
                .iter()
                .any(|l| l.text == n64.controls[n64.control("leftstick_up").expect("stick")].label)
        );
        let still = drawing.lines.vertices.len();
        scene.menu.as_mut().expect("menu").sticks[2] = [0.8, -0.3, 0.0, 0.0];
        build(&scene, &mut drawing);
        assert!(drawing.lines.vertices.len() > still, "player three's dot");
        let wanted = player_colour(3);
        assert!(
            drawing.lines.vertices.iter().any(|v| v.colour == wanted),
            "in player three's colour"
        );
    }

    #[test]
    fn the_tiles_stand_three_to_a_row_and_the_box_under_them_says_what_the_lit_one_does() {
        // Three seats and the tester: Bindings 4, Try 5, saves 6, Exit 7.
        let mut drawing = Drawing::default();
        build(&with_saves(5, None, &[]), &mut drawing);
        let at = |name: &str| {
            let label = drawing.labels.iter().find(|l| l.text == name).expect(name);
            (label.x, label.y)
        };
        let (bindings, try_, saves, exit) = (at(BINDINGS_TILE), at(TRY_TILE), at(LOAD_ROW), at(EXIT_GAME));
        assert!(bindings.0 < try_.0 && try_.0 < saves.0, "one row, left to right");
        assert!((bindings.1 - saves.1).abs() < 0.01);
        assert!(
            exit.1 > bindings.1 && (exit.0 - bindings.0).abs() < 0.01,
            "Exit starts the next row"
        );
        let hint = at(TRY_HINT);
        let pad = drawing
            .sprites
            .iter()
            .find(|s| s.picture)
            .expect("the game's controller");
        assert!(
            exit.1 < hint.1 && hint.1 < pad.cy,
            "the box under the tiles, the controller under it"
        );
        assert_eq!(drawing.labels.last().map(|l| l.text.as_str()), Some(TILE_KEYS));
    }

    #[test]
    fn exit_under_the_cursor_is_red_and_outlined() {
        let mut drawing = Drawing::default();
        build(&menu(6), &mut drawing);
        let exit = drawing
            .labels
            .iter()
            .find(|l| l.text == "Exit game")
            .expect("exit");
        assert_eq!(exit.colour, RED);
        assert!(
            drawing
                .lines
                .vertices
                .iter()
                .any(|v| v.colour == RED.with_alpha(0.9))
        );
    }

    #[test]
    fn a_game_saving_on_its_way_out_says_so() {
        let mut drawing = Drawing::default();
        build(
            &Scene {
                saying: Saying::Saving,
                ..down(0.0)
            },
            &mut drawing,
        );
        assert!(drawing.labels.iter().any(|l| l.text == SAVING));
    }

    #[test]
    fn a_kept_rebind_ends_on_a_tick_and_rings_no_button() {
        let (_, a) = n64();
        let mut walking = Drawing::default();
        build(&rebinding(a as i32, 0), &mut walking);
        let mut kept = Drawing::default();
        build(&rebinding(a as i32, 1), &mut kept);
        let mut dropped = Drawing::default();
        build(&rebinding(a as i32, 2), &mut dropped);
        assert!(!kept.over.vertices.is_empty(), "a tick");
        assert!(dropped.over.vertices.is_empty(), "nothing kept, nothing ticked");
        let ring_at =
            |d: &Drawing| d.over.vertices.iter().map(|p| p.y).sum::<f32>() / d.over.vertices.len() as f32;
        assert!(
            ring_at(&kept) > ring_at(&walking) + 50.0,
            "the tick sits by the words under the drawing, not on A"
        );
    }

    fn span_x(mesh: &Mesh) -> (f32, f32) {
        let xs = mesh.vertices.iter().map(|v| v.x);
        (
            xs.clone().fold(f32::INFINITY, f32::min),
            xs.fold(f32::NEG_INFINITY, f32::max),
        )
    }

    #[test]
    fn the_card_is_centred_and_no_wider_than_it_has_to_be() {
        let mut drawing = Drawing::default();
        build(&down(0.5), &mut drawing);
        let (left, right) = span_x(&drawing.under);
        assert!(near((left + right) / 2.0, 640.0, 1.0), "centred: {left}..{right}");
        assert!(
            right - left < 400.0,
            "an exit ring's card, not the screen: {}",
            right - left
        );
    }

    #[test]
    fn the_exit_card_is_smallest_and_a_rebind_card_largest() {
        let width_of = |scene: &Scene| {
            let mut drawing = Drawing::default();
            build(scene, &mut drawing);
            let (left, right) = span_x(&drawing.under);
            right - left
        };
        let exit = width_of(&down(0.5));
        let joining = width_of(&Scene {
            joined: &[1, 2, 3],
            joined_icons: &[0, 0, 0],
            ..down(0.0)
        });
        let (_, a) = n64();
        let rebind = width_of(&rebinding(a as i32, 0));
        assert!(
            exit < joining && joining < rebind,
            "{exit} < {joining} < {rebind}"
        );
    }

    #[test]
    fn a_card_of_more_pads_is_wider() {
        let bar = bar_height(800);
        assert!(joining_width(bar, 4) > joining_width(bar, 1));
        assert_eq!(
            joining_width(bar, 0),
            exit_width(bar),
            "never smaller than the exit's"
        );
    }

    #[test]
    fn a_bar_out_of_sight_draws_nothing() {
        let mut drawing = Drawing::default();
        build(
            &Scene {
                position: 0.0,
                joined: &[1],
                joined_icons: &[0],
                ..down(0.5)
            },
            &mut drawing,
        );
        assert!(drawing.under.vertices.is_empty() && drawing.sprites.is_empty());
    }

    #[test]
    fn the_bar_comes_down_from_the_top_edge() {
        let mut drawing = Drawing::default();
        build(&down(0.5), &mut drawing);
        assert!(
            near(lowest_y(&drawing.under), 0.0, 0.01),
            "all the way down, it sits on the top edge"
        );
        build(
            &Scene {
                position: 0.5,
                ..down(0.5)
            },
            &mut drawing,
        );
        assert!(
            near(lowest_y(&drawing.under), -bar_height(800) / 2.0, 0.01),
            "half way, half above"
        );
    }

    #[test]
    fn the_exit_ring_outranks_joining() {
        let mut drawing = Drawing::default();
        let scene = Scene {
            fractions: &[0.5],
            players: &[2],
            hold_icons: &[3],
            ..down(0.5)
        };
        build(&scene, &mut drawing);
        assert!(
            drawing.sprites.is_empty(),
            "no pad's drawing while the exit is held"
        );
        // Only the exit's card and ring: nothing reaches past it to where a
        // joining pad would be drawn.
        let reach = exit_width(bar_height(800)) / 2.0 + FEATHER + 0.5;
        assert!(
            drawing
                .under
                .vertices
                .iter()
                .all(|v| (v.x - 640.0).abs() <= reach)
        );
    }

    #[test]
    fn a_hold_is_its_pad_s_drawing_revealed_in_its_seat_s_colour() {
        let mut drawing = Drawing::default();
        let scene = Scene {
            fractions: &[0.4],
            players: &[2],
            hold_icons: &[7],
            ..down(0.0)
        };
        build(&scene, &mut drawing);
        let [sprite] = drawing.sprites[..] else {
            panic!("one hold, one drawing: {:?}", drawing.sprites)
        };
        assert_eq!((sprite.icon, sprite.revealed), (7, 0.4));
        assert_eq!(sprite.colour, player_colour(2));
        assert_eq!(
            sprite.under,
            Colour::rgb(theme::EMPTY, 1.0),
            "over the empty seat's dim copy"
        );
        assert!(near(sprite.cx, 640.0, 1e-3), "centred");
        assert!(
            drawing.over.vertices.is_empty(),
            "no tick until the seat is taken"
        );
    }

    #[test]
    fn a_seat_just_taken_is_the_whole_drawing_with_a_tick() {
        let mut drawing = Drawing::default();
        build(
            &Scene {
                joined: &[1],
                joined_icons: &[4],
                joined_fresh: 1,
                ..down(0.0)
            },
            &mut drawing,
        );
        let [sprite] = drawing.sprites[..] else {
            panic!("one seat, one drawing")
        };
        assert_eq!(
            (sprite.icon, sprite.revealed, sprite.colour),
            (4, 1.0, player_colour(1))
        );
        assert!(!drawing.over.vertices.is_empty(), "and its tick over it");
    }

    #[test]
    fn the_seats_already_taken_line_up_before_the_new_one_without_a_tick() {
        let mut drawing = Drawing::default();
        build(
            &Scene {
                joined: &[1, 2, 3],
                joined_icons: &[4, 4, 5],
                joined_fresh: 0b100,
                ..down(0.0)
            },
            &mut drawing,
        );
        assert_eq!(drawing.sprites.len(), 3, "every seat, whole");
        assert!(drawing.sprites.iter().all(|sprite| sprite.revealed == 1.0));
        assert!(
            drawing.sprites.windows(2).all(|pair| pair[0].cx < pair[1].cx),
            "left to right is the player number"
        );
        let ticks = drawing.over.vertices.len();
        build(
            &Scene {
                joined: &[1, 2, 3],
                joined_icons: &[4, 4, 5],
                joined_fresh: 0b111,
                ..down(0.0)
            },
            &mut drawing,
        );
        assert_eq!(
            drawing.over.vertices.len(),
            3 * ticks,
            "one tick, for the one seat just taken"
        );
    }

    #[test]
    fn items_are_centred_and_evenly_spaced() {
        let bar = bar_height(800);
        assert!(
            near(item_x(1280, bar, 0, 1), 640.0, 1e-3),
            "one item sits in the middle"
        );
        let (left, right) = (item_x(1280, bar, 0, 2), item_x(1280, bar, 1, 2));
        assert!(
            near(640.0 - left, right - 640.0, 1e-3),
            "two sit either side of it"
        );
    }

    #[test]
    fn seats_are_the_picker_s_colours() {
        let (one, five) = (player_colour(1), player_colour(5));
        assert!(
            near(one.r, 96.0 / 255.0, 1e-6) && near(one.g, 176.0 / 255.0, 1e-6),
            "player one is blue"
        );
        assert_eq!(five, one, "a fifth wraps round to the first colour");
        assert_eq!(
            player_colour(0),
            Colour::rgb(theme::TEXT_DIM, 1.0),
            "no seat is dim"
        );
    }

    #[test]
    fn a_full_scene_draws_every_seat_in_order() {
        let bar = bar_height(800);
        let count = HOLDS_MAX + JOINED_MAX;
        assert!(near(
            item_x(1280, bar, 0, count) + item_x(1280, bar, count - 1, count),
            1280.0,
            1e-3
        ));
        let fractions = [0.3; HOLDS_MAX];
        let players: Vec<i32> = (1..=HOLDS_MAX as i32).collect();
        let joined: Vec<i32> = (1..=JOINED_MAX as i32).collect();
        let (icons, joined_icons) = ([1; HOLDS_MAX], [2; JOINED_MAX]);
        let scene = Scene {
            fractions: &fractions,
            players: &players,
            hold_icons: &icons,
            joined: &joined,
            joined_icons: &joined_icons,
            ..down(0.0)
        };
        let mut drawing = Drawing::default();
        build(&scene, &mut drawing);
        assert_eq!(drawing.sprites.len(), count, "seats first, then holds");
        assert!(
            drawing.sprites.windows(2).all(|pair| pair[0].cx < pair[1].cx),
            "left to right"
        );
        assert!(drawing.sprites[..JOINED_MAX].iter().all(|s| s.revealed == 1.0));
    }

    #[test]
    fn any_player_number_from_the_pipe_is_drawable() {
        // A frame's player numbers are not range-checked on the way in.
        for player in [i32::MIN, -1, 0] {
            assert_eq!(
                player_colour(player),
                Colour::rgb(theme::TEXT_DIM, 1.0),
                "{player}"
            );
        }
        for player in [i32::MAX, 100] {
            let _ = player_colour(player);
        }
    }
}
