"""GOTG#545 before/after: the controller e2e suite as development and the PR branch have it."""
import ast, re, subprocess, sys
from html import escape

repo, out = sys.argv[1], sys.argv[2]
BEFORE, AFTER = "origin/development", "test/danstick-flood-e2e"

def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

def short(rev):
    return subprocess.run(["git", "-C", repo, "rev-parse", "--short=8", rev], capture_output=True, text=True, check=True).stdout.strip()

def first_sentence(doc):
    para = " ".join(doc.split("\n\n")[0].split())
    m = re.search(r"\.(\s|$)", para)
    para = para[: m.end()].strip() if m else para
    return para if len(para) <= 140 else para[:para.rfind(" ", 0, 137)] + " …"


def side(rev):
    tree = ast.parse(show(rev, "tests/e2e/test_controllers.py"))
    tests = [(f.name, first_sentence(ast.get_docstring(f) or ""))
             for f in tree.body if isinstance(f, ast.FunctionDef)
             and f.name.startswith("test_") and re.search(r"inside_a_frame|stick", f.name)]
    pad = ast.parse(show(rev, "tests/e2e/fakepad.py"))
    init = next(n for c in pad.body if isinstance(c, ast.ClassDef) and c.name == "FakePad"
                for n in c.body if isinstance(n, ast.FunctionDef) and n.name == "__init__")
    args = [a.arg for a in init.args.args + init.args.kwonlyargs if a.arg != "self"]
    pin = re.search(r"github:dscrawford/danstick/([0-9a-f]{7})", show(rev, "flake.nix"))[1]
    return tests, args, pin

b, a = side(BEFORE), side(AFTER)
W, H = 1500, 860
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>',
     '<text x="40" y="48" font-size="28" font-weight="bold" fill="#111">GOTG#545: a press inside a frame, under a rumble flood and a stick flood</text>',
     '<text x="40" y="78" font-size="16" fill="#555">tests/e2e/test_controllers.py (stick and inside-a-frame tests), FakePad&#8217;s options and the danstick pin, read from each branch. Green is new, red is gone.</text>']

def wrap(t, n):
    out, line = [], ""
    for w in t.split():
        if len(line) + len(w) > n:
            out.append(line.strip()); line = ""
        line += w + " "
    return out + [line.strip()]

def panel(x, title, colour, data, other, after):
    tests, args, pin = data
    s.append(f'<rect x="{x}" y="100" width="690" height="730" rx="10" fill="{colour}" fill-opacity="0.07" stroke="{colour}"/>')
    s.append(f'<text x="{x+20}" y="134" font-size="21" font-weight="bold" fill="{colour}">{escape(title)}</text>')
    new_pin = pin != other[2]
    s.append(f'<text x="{x+20}" y="166" font-size="16" fill="{("#1f6f43" if after else "#b23b3b") if new_pin else "#222"}">danstick pinned at {pin}</text>')
    s.append(f'<text x="{x+20}" y="198" font-size="16" font-weight="bold" fill="#222">{len(tests)} tests</text>')
    y = 226
    names = {n for n, _ in other[0]}
    for name, doc in tests:
        new = name not in names
        c = ("#1f6f43" if after else "#b23b3b") if new else "#222"
        label = name.removeprefix("test_").replace("_", " ") + ("" if after or not new else " (gone)")
        for i, l in enumerate(wrap(label, 62)):
            s.append(f'<text x="{x+20}" y="{y}" font-size="15" font-weight="bold" fill="{c}">{escape(l)}</text>'); y += 19
        for l in wrap(doc, 72):
            s.append(f'<text x="{x+34}" y="{y}" font-size="14" fill="#555">{escape(l)}</text>'); y += 18
        y += 10
    s.append(f'<text x="{x+20}" y="{y+8}" font-size="16" font-weight="bold" fill="#222">FakePad options</text>')
    y += 32
    for l in wrap(", ".join(args), 70):
        s.append(f'<text x="{x+20}" y="{y}" font-size="14" fill="#333">{escape(l)}</text>'); y += 18
    added = [g for g in args if g not in other[1]]
    if added and after:
        s.append(f'<text x="{x+20}" y="{y+4}" font-size="14" fill="#1f6f43">new: {escape(", ".join(added))}</text>')

panel(40, f"Before: development ({short(BEFORE)})", "#b23b3b", b, a, False)
panel(770, f"After: #545 ({short(AFTER)})", "#1f6f43", a, b, True)
s.append('</svg>')
open(out, "w").write("\n".join(s))
