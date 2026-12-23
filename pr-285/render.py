"""Before/after of PR 285: SNES Video rows, and what the bar says after a whole walk."""
import json, re, subprocess, sys
from html import escape

repo, after_table = sys.argv[1], sys.argv[2]
base = subprocess.run(["git", "-C", repo, "show", "origin/development:src/client/env/machinery/settings.nix"],
                      capture_output=True, text=True, check=True).stdout
open("base-settings.nix", "w").write(base)
before = json.loads(subprocess.run(["nix", "eval", "--json", "--file", "base-settings.nix", "rows"],
                                   capture_output=True, text=True, check=True).stdout)
after = json.load(open(after_table))["rows"]
scene = open(f"{repo}/rust/crates/gotg-killswitch/src/scene.rs").read()
saved = re.search(r'\(1, _\) => "([^"]+)"', scene).group(1)
nothing = re.search(r'\(2, _\) => "([^"]+)"', scene).group(1)

W, ROW = 1180, 34
out = []
def text(x, y, s, size=17, fill="#e8e8ec", weight="normal", anchor="start"):
    out.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" fill="{fill}" '
               f'font-weight="{weight}" text-anchor="{anchor}">{escape(s)}</text>')
def panel(x, y, title, rows, other_ids):
    text(x, y, title, 20, weight="bold")
    for n, row in enumerate(rows):
        ry = y + 22 + n * ROW
        new = row["id"] not in other_ids
        colour = "#ffb454" if new else "#2a2d36"
        out.append(f'<rect x="{x}" y="{ry}" width="540" height="{ROW-6}" rx="6" fill="{colour}" '
                   f'fill-opacity="{0.25 if new else 1}" stroke="{colour}"/>')
        text(x + 12, ry + 20, row["label"], weight="bold" if new else "normal")
        text(x + 528, ry + 20, " / ".join(c["label"] for c in row["choices"]), 14, "#b8bcc8", anchor="end")
    return y + 22 + len(rows) * ROW

text(30, 40, "PR 285: SNES (ares) Video rows in the overlay, from the settings tables", 22, weight="bold")
ids_b, ids_a = {r["id"] for r in before}, {r["id"] for r in after}
b = panel(30, 84, f"Before: {len(before)} rows", before, ids_a)
a = panel(610, 84, f"After: {len(after)} rows", after, ids_b)
y = max(a, b) + 20
text(30, y, "Orange: only on that side. Scaling (gamescope) could not stretch a game drawn at panel size; "
     "Aspect is applied by the next launch.", 14, "#b8bcc8")
y += 50
text(30, y, "What the bar says after every button of a walk was pressed", 22, weight="bold")
events = ['{"event":"mapping","done":true}   (last step, no "stored")',
          '{"event":"mapping","done":true,"stored":true}   (the walk was kept)']
for n, (title, said, which) in enumerate([("Before", nothing, 0), ("After", saved, 1)]):
    x = 30 + n * 580
    text(x, y + 40, f"{title}: ended on danstick's event {which + 1} of 2", 18, weight="bold")
    for k, e in enumerate(events):
        hit = k == which
        text(x, y + 70 + k * 24, f"{k + 1}. {e}", 13, "#ffb454" if hit else "#b8bcc8")
    out.append(f'<rect x="{x}" y="{y + 126}" width="540" height="46" rx="8" fill="#2a2d36"/>')
    text(x + 270, y + 156, said, 20, anchor="middle", weight="bold")
text(30, y + 200, "Orange: the event the overlay took for the end. Words are scene.rs's own.", 14, "#b8bcc8")
H = y + 225
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#16181d"/>' + "".join(out) + "</svg>"
open("overlay-settings.svg", "w").write(svg)
subprocess.run(["rsvg-convert", "overlay-settings.svg", "-o", "overlay-settings.png"], check=True)
