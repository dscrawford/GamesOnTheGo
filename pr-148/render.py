"""Before/after images for the back-button PRs, from the repos' real files.

usage: python render.py <GamesOnTheGo> <danstick-paddles> <danstick-deck> <out-dir>
Writes SVGs; rsvg-convert turns them into PNGs.
"""

import html
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import yaml

GOTG, PADDLES, DECK, OUT = (Path(p) for p in sys.argv[1:5])
SVG_NS = "{http://www.w3.org/2000/svg}"
NEW = "#ff7a1a"
OLD = "#4aa3ff"
INK = "#e8ecf1"
DIM = "#8a93a0"
BG = "#15171b"


def anchors(svg: Path) -> tuple[dict[str, tuple[float, float]], tuple[float, float, float, float]]:
    root = ET.parse(svg).getroot()
    box = tuple(float(v) for v in root.get("viewBox").split())
    found = {}
    for c in root.iter(f"{SVG_NS}circle"):
        cid = c.get("id") or ""
        if cid.startswith("anchor-"):
            found[cid[len("anchor-"):]] = (float(c.get("cx")), float(c.get("cy")))
    return found, box


def controller(cfg: str):
    data = yaml.safe_load((GOTG / "config/controllers" / f"{cfg}.yaml").read_text())
    art = GOTG / "src/ui/assets/controllers" / f"{data['artwork']}.svg"
    marks, box = anchors(art)
    aliases = data.get("anchors") or {}
    placed = {}
    for cid, label in data["controls"].items():
        at = marks.get(cid) or marks.get(aliases.get(cid, ""))
        if at:
            placed[cid] = (at, str(label))
    return data, art, placed, box


def text(x, y, s, size=22, fill=INK, anchor="start", weight="normal"):
    return (f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" fill="{fill}" '
            f'text-anchor="{anchor}" font-weight="{weight}">{html.escape(s)}</text>')


def panel(cfg, x0, y0, w, title, highlight=lambda cid: False, labels=False):
    data, art, placed, (bx, by, bw, bh) = controller(cfg)
    scale = w / bw
    h = bh * scale
    body = ET.tostring(ET.parse(art).getroot().find(f"{SVG_NS}g"), encoding="unicode")
    body = re.sub(r"ns0:", "", body).replace('xmlns:ns0="http://www.w3.org/2000/svg"', "")
    out = [text(x0, y0 - 14, title, 26, weight="bold"),
           f'<g transform="translate({x0},{y0 + 10}) scale({scale})">{body}</g>']
    for cid, ((cx, cy), label) in placed.items():
        px, py = x0 + (cx - bx) * scale, y0 + 10 + (cy - by) * scale
        new = highlight(cid)
        colour = NEW if new else OLD
        if new:
            out.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="22" fill="none" stroke="{colour}" stroke-width="4"/>')
        else:
            out.append(f'<circle cx="{px:.1f}" cy="{py:.1f}" r="6" fill="{colour}" stroke="{BG}" stroke-width="2"/>')
        if labels and new:
            out.append(text(px, py + 34, label, 20, NEW, "middle", "bold"))
    return out, h + 10, data, placed


def page(name, width, height, parts, legend):
    svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
           f'viewBox="0 0 {width} {height}">', f'<rect width="100%" height="100%" fill="{BG}"/>']
    svg += parts
    svg.append(text(30, height - 22, legend, 19, DIM))
    svg.append("</svg>")
    (OUT / f"{name}.svg").write_text("\n".join(svg))


def git_show(repo: Path, ref: str, path: str) -> str:
    return subprocess.run(["git", "-C", str(repo), "show", f"{ref}:{path}"],
                          check=True, capture_output=True, text=True).stdout


def canonical(src: str) -> list[str]:
    block = src.split("pub const CANONICAL_ORDER")[1].split("];")[0]
    return [re.sub(r"(?<!^)([A-Z])", r"_\1", n).lower() for n in re.findall(r"Control::(\w+)", block)]


# GOTG: what a Deck seat saw on Y (add an input) over an Xbox game, and what it sees now.
series_parts, sh, _, series_placed = panel("xboxseries", 30, 90, 620, "Before: Y on A shows the game's pad only")
deck_parts, dh, deck, deck_placed = panel("steamdeck", 700, 90, 700,
                                          "After: the Deck beside it, back buttons ringed",
                                          highlight=lambda c: c.startswith("paddle"))
paddles = [c for c in deck_placed if c.startswith("paddle")]
note = [text(30, 90 + max(sh, dh) + 50,
             f"xboxseries.yaml: {len(series_placed)} controls drawn, no back buttons.   "
             f"steamdeck.yaml (layout {deck['layout']}): {len(deck_placed)} drawn, "
             f"{len(paddles)} back buttons ({', '.join(deck['controls'][p] for p in sorted(paddles))}).", 21),
        text(30, 90 + max(sh, dh) + 85,
             'After an add, the menu labels the button "A + R4" (paddles.rs, from danstick\'s mapping input).',
             21, NEW)]
page("overlay", 1440, int(90 + max(sh, dh) + 140), series_parts + deck_parts + note,
     "Blue dot: an anchor the overlay walks and labels. Orange ring: a back button, new in this PR. Drawn from the PR branch's SVG and YAML.")

# danstick #10: the canonical vocabulary before (main) and after (branch).
before = canonical(git_show(PADDLES, "origin/main", "rust/crates/danstick-core/src/control.rs"))
after = canonical(git_show(PADDLES, "HEAD", "rust/crates/danstick-core/src/control.rs"))
rows = []
for i, name in enumerate(after):
    colour = INK if name in before else NEW
    rows.append(text(60 + (i // 16) * 420, 140 + (i % 16) * 30, f"{i + 1:>2}  {name}", 21, colour))
parts = [text(30, 50, f"Before: {len(before)} controls, ending at {before[-1]}", 26, weight="bold"),
         text(30, 90, f"After: {len(after)}, paddle1-4 appended (never reordered)", 26, NEW, weight="bold")] + rows
page("vocabulary", 900, 680, parts,
     "From control.rs on main and feat/paddles. Orange: appended here.")

# danstick #12: who reads the Deck while Steam holds it.
buttons = re.findall(r"\((\d+), (\d), (0x[0-9A-F]+)\),\s*//\s*([^\n]+)",
                     (DECK / "rust/crates/danstick-input/src/deck.rs").read_text())
grips = [b for b in buttons if b[2] in ("0x224", "0x225", "0x226", "0x227")]


def box(x, y, w, h, label, sub, colour):
    return [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="14" fill="#23262b" stroke="{colour}" stroke-width="3"/>',
            text(x + w / 2, y + 38, label, 22, INK, "middle", "bold"), text(x + w / 2, y + 68, sub, 18, DIM, "middle")]


def arrow(x1, y1, x2, y2, colour):
    return (f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{colour}" stroke-width="4" '
            f'marker-end="url(#a{colour[1:]})"/>')


defs = "".join(f'<defs><marker id="a{c[1:]}" markerWidth="10" markerHeight="10" refX="8" refY="5" orient="auto">'
               f'<path d="M0,0 L10,5 L0,10 z" fill="{c}"/></marker></defs>' for c in (OLD, NEW, DIM))
parts = [defs, text(30, 50, "Before: Steam holds the Deck's hidraw; danstick sees only Steam's mirror", 24, weight="bold")]
parts += box(30, 80, 300, 90, "Deck hidraw (28de:1205)", "the vendor interface", DIM)
parts += box(430, 80, 300, 90, "Steam", "holds it; evdev node withdrawn", DIM)
parts += box(830, 80, 340, 90, "28de:11ff Xbox 360 mirror", "no back buttons", OLD)
parts += box(1230, 80, 200, 90, "danstick", "R4 never arrives", OLD)
parts += [arrow(330, 125, 425, 125, DIM), arrow(730, 125, 825, 125, DIM), arrow(1170, 125, 1225, 125, OLD)]
parts.append(text(30, 250, "After: danstick reads the same hidraw beside Steam (deck.rs) and drops the mirror", 24, NEW, weight="bold"))
parts += box(30, 280, 300, 90, "Deck hidraw (28de:1205)", "read-only, beside Steam", NEW)
parts += box(430, 280, 360, 90, "deck::Source  →  \"Steam Deck\"", f"{len(buttons)} buttons, the node's own codes", NEW)
parts += box(890, 280, 300, 90, "danstick seat", "the Steam mirror is held", NEW)
parts += [arrow(330, 325, 425, 325, NEW), arrow(790, 325, 885, 325, NEW)]
parts.append(text(30, 430, "Back buttons decoded (byte.bit → code), from deck.rs:", 21))
for i, (byte, bit, code, what) in enumerate(grips):
    parts.append(text(60 + i * 340, 470, f"{byte}.{bit} → {code}  {what.split(',')[0]}", 21, NEW))
page("deck-hidraw", 1460, 540, parts,
     "Before: hid-steam behaviour (docs/STEAM-DECK.md). After: deck.rs on feat/deck-hidraw. Nothing visible on screen, only what danstick can read.")
