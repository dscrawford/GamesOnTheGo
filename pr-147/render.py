"""PR visuals for docs/streaming-onboarding.md: the docs' outline before/after, and the
real terminal capture of the wrong-user snag it fixes. Inputs sit beside this file."""
import re, subprocess, sys
from pathlib import Path
from xml.sax.saxutils import escape
here = Path(__file__).parent
FONT = "DejaVu Sans Mono"
LH, CW = 18, 7.8

def heads(md):
    out, fence = [], False
    for l in md.splitlines():
        if l.startswith("```"): fence = not fence
        elif not fence and re.match(r"#{1,3} ", l): out.append(l)
    return out

def panel(x, y, w, title, lines, mark=lambda l: None):
    h = 40 + LH * len(lines) + 10
    s = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="#1e1e24" stroke="#444"/>',
         f'<text x="{x+12}" y="{y+24}" font-family="DejaVu Sans" font-weight="bold" font-size="15" fill="#fff">{escape(title)}</text>']
    for i, l in enumerate(lines):
        c = mark(l) or "#d0d0d0"
        if c != "#d0d0d0":
            s.append(f'<rect x="{x+6}" y="{y+40+i*LH-13}" width="{w-12}" height="{LH}" fill="{c}" opacity="0.25"/>')
        s.append(f'<text x="{x+12}" y="{y+40+i*LH}" font-family="{FONT}" font-size="13" fill="#e8e8e8" xml:space="preserve">{escape(l)}</text>')
    return s, h

def svg(name, w, title, legend, panels):
    body, y, hmax = [], 70, 0
    x = 20
    for p in panels:
        s, h = panel(x, y, p[0], *p[1:])
        body += s; x += p[0] + 20; hmax = max(hmax, h)
    H = y + hmax + 50
    doc = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{H}">',
           f'<rect width="100%" height="100%" fill="#121216"/>',
           f'<text x="20" y="34" font-family="DejaVu Sans" font-weight="bold" font-size="20" fill="#fff">{escape(title)}</text>',
           *body,
           f'<text x="20" y="{H-18}" font-family="DejaVu Sans" font-size="13" fill="#aaa">{escape(legend)}</text>', "</svg>"]
    (here / f"{name}.svg").write_text("\n".join(doc))
    subprocess.run(["rsvg-convert", here / f"{name}.svg", "-o", here / f"{name}.png"], check=True)

# 1. Outline: README before / after, and the new guide.
before = heads((here / "README.before.md").read_text())
after = heads((here / "README.after.md").read_text())
guide = heads((here / "streaming-onboarding.md").read_text())
new = set(after) - set(before)
GREEN = "#2ea043"
svg("outline", 1180, "Before / after: where a person finds how to stream",
    f"Headings read from README.md on master and on the branch, and docs/streaming-onboarding.md. Green: new ({len(new)} README section, {len(guide)} guide headings).",
    [(330, f"Before: README.md ({len(before)} headings)", before),
     (330, f"After: README.md ({len(after)} headings)", after, lambda l: GREEN if l in new else None),
     (460, f"After: docs/streaming-onboarding.md (new)", guide, lambda l: GREEN)])

# 2. The snag, as the real CLI printed it.
def tx(f): return (here / f).read_text().rstrip("\n").splitlines()
wrong = ["# the Deck, signed in as daniel"] + tx("hosts-daniel2.txt")
right = ["# the Deck, signed in as dscrawford (the desktop's user)"] + tx("hosts-deck2.txt")
wrong = [l.replace("\t", "  ") for l in wrong]; right = [l.replace("\t", "  ") for l in right]
RED = "#da3633"
svg("wrong-user", 1180, "Before / after: the guide's step 1, the Deck that saw no machines",
    "Real `gotg stream hosts` output against a real GOTG service; the desktop hosts as dscrawford. Red: the snag; green: after the fix.",
    [(560, "Before: Deck as daniel", wrong, lambda l: RED if l.startswith("no stream") else None),
     (560, "After: Deck as dscrawford", right, lambda l: GREEN if l.startswith("desktop") else None)])
