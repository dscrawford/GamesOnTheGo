"""GOTG#545 before/after, stacked: the press and stick e2e tests and the danstick pin, from development either side of the merge."""
import ast, re, subprocess, sys
from html import escape

repo, out = sys.argv[1:3]
AFTER = "f696615e"; BEFORE = AFTER + "^"
run = lambda *a: subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True, check=True).stdout
show = lambda rev, p: run("show", f"{rev}:{p}")

def side(rev):
    tree = ast.parse(show(rev, "tests/e2e/test_controllers.py"))
    tests = [f.name.removeprefix("test_").replace("_", " ") for f in tree.body
             if isinstance(f, ast.FunctionDef) and re.match(r"test_(a_press_reaches|the_stick)", f.name)]
    pin = re.search(r"github:dscrawford/danstick/([0-9a-f]{7})", show(rev, "flake.nix"))[1]
    return tests, pin

b, a = side(BEFORE), side(AFTER)
W = 1000; s = []
def text(x, y, v, size=22, bold=False, fill="#222"):
    s.append(f'<text x="{x}" y="{y}" font-size="{size}"{" font-weight=\"bold\"" if bold else ""} fill="{fill}">{escape(v)}</text>')
def wrap(t, n=62):
    out, line = [], ""
    for w in t.split():
        if len(line) + len(w) > n: out.append(line.strip()); line = ""
        line += w + " "
    return out + [line.strip()]
text(30, 56, "Game-side checks: a press lands within a frame,", 32, True, "#111")
text(30, 96, "even while the controller is flooded", 32, True, "#111")
y = 110
def panel(title, data, other, colour, after):
    global y
    tests, pin = data
    rows = []
    for t in tests:
        mark = "#1f6f43" if after and t not in other[0] else "#b23b3b" if not after and t not in other[0] else "#222"
        rows += [(l, mark, i == 0) for i, l in enumerate(wrap(("+ " if after and t not in other[0] else "− " if t not in other[0] else "• ") + t))]
    top = y + 26; h = 120 + 36 * len(rows)
    s.append(f'<rect x="20" y="{top}" width="{W-40}" height="{h}" rx="12" fill="{colour}" fill-opacity="0.08" stroke="{colour}" stroke-width="2"/>')
    text(40, top + 44, title, 28, True, colour)
    text(40, top + 84, f"Controller service version: {pin}", 23, fill=colour if pin != other[1] else "#222")
    for i, (l, col, first) in enumerate(rows):
        text(40 if first else 66, top + 124 + 36 * i, l, 23, fill=col)
    y = top + h
panel(f"Before ({run('rev-parse', '--short=8', BEFORE).strip()})", b, a, "#b23b3b", False)
panel(f"After ({AFTER})", a, b, "#1f6f43", True)
y += 46; text(30, y, "+ new check  ·  − replaced (now checks order and end position)", 21, fill="#555")
H = y + 30
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans"><rect width="{W}" height="{H}" fill="#fff"/>' + "\n".join(s) + "</svg>")
