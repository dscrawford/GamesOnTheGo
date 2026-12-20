"""Render the PR #171 before/after terminal capture to SVG."""
import html, sys
d = sys.argv[1]
def lines(f): return [l.rstrip("\n") for l in open(f"{d}/{f}")]
probe, before, after = lines("probe.txt"), lines("before.txt"), lines("after.txt")
rows, y = [], 40
def text(s, x, color="#ddd", size=15, bold=False):
    global y
    rows.append(f'<text x="{x}" y="{y}" fill="{color}" font-size="{size}" font-family="DejaVu Sans Mono"{" font-weight=\"bold\"" if bold else ""}>{html.escape(s)}</text>')
    y += size + 9
def colour(l): return "#f66" if l.startswith("not ok") or l.endswith("=0") else "#6d6"
text("Why Pikmin heard no press: SDL 2.30.12 (Open Nectar 0.9.2's), virtual pad, A held", 20, "#fff", 18, True)
text("$ probe {game|picker}   # which X window has input focus", 20, "#9cf")
for l in probe: text(l.replace("  ", " "), 20, colour(l), 13)
y += 14
text("Before (master e80be3e): the new bats tests", 20, "#fff", 18, True)
for l in before: text(l, 20, colour(l))
y += 14
text("After (fix/pikmin-background-pads): the same tests", 20, "#fff", 18, True)
for l in after: text(l, 20, colour(l))
y += 6
text("Legend: red = press lost / test fails; green = press heard / test passes", 20, "#aaa", 13)
print(f'<svg xmlns="http://www.w3.org/2000/svg" width="1180" height="{y+10}"><rect width="100%" height="100%" fill="#1e1e1e"/>{"".join(rows)}</svg>')
