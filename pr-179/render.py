"""PR #179: ares inputs vs the controls danstick walks, before and after, from the repo's files."""
import json, re, subprocess, sys
from html import escape
repo, before_rev, after_rev, out = sys.argv[1:5]
def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout
def anchors(text):
    out, on = [], False
    for line in text.splitlines():
        if line.startswith("anchors:"): on = True; continue
        if re.match(r"^[^ #]", line): on = False
        m = on and re.match(r"^  ([a-z_]+): (.+)$", line)
        if m: out.append((m[1], m[2].strip()))
    return out
ELEM = {"leftstick_left": "leftx-", "leftstick_right": "leftx+", "leftstick_up": "lefty-", "leftstick_down": "lefty+",
        "rightstick_left": "rightx-", "rightstick_right": "rightx+", "rightstick_up": "righty-", "rightstick_down": "righty+"}
def bound(table, console, inp):
    v = table[console]["buttons"].get(inp, [])
    return [v] if isinstance(v, str) else v
before = json.loads(show(before_rev, "src/client/data/ares-pads.json"))
after = json.loads(show(after_rev, "src/client/data/ares-pads.json"))
files = subprocess.run(["git", "-C", repo, "ls-tree", "--name-only", after_rev, "config/controllers/"], capture_output=True, text=True).stdout.split()
rows, checked, bad_before, bad_after = [], 0, 0, 0
for f in sorted(files):
    if not f.endswith(".yaml"): continue
    y = show(after_rev, f); an = anchors(y)
    m = re.search(r"^ares: \[(.*)\]$", y, re.M)
    if not an or not m: continue
    for console in [c.strip() for c in m[1].split(",")]:
        for control, inp in an:
            checked += 1; want = ELEM.get(control, control)
            b, a = bound(before, console, inp), bound(after, console, inp)
            bad_before += want not in b; bad_after += want not in a
            if want not in b or b != a:
                rows.append((console, inp, want, b, a))
W, RH, top = 1000, 34, 120
H = top + RH * (len(rows) + 1) + 70
cols = [30, 230, 400, 590, 790]
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>',
     '<text x="30" y="40" font-size="24" font-weight="bold">Before / after: the ares inputs danstick-walked controls reach</text>',
     f'<text x="30" y="72" fill="#444">Each row is a button the overlay draws for a console. "danstick presses" is the clone button for that control.</text>',
     f'<text x="30" y="96" fill="#444">Red: ares is not listening on it. Green: it is. Rows that changed or were wrong; {checked} drawn controls checked.</text>']
hdr = ["Console", "Drawn as", "danstick presses", "Before: ares listens on", "After: ares listens on"]
y = top + RH - 10
for x, h in zip(cols, hdr): s.append(f'<text x="{x}" y="{y}" font-weight="bold">{h}</text>')
s.append(f'<line x1="20" y1="{y+10}" x2="{W-20}" y2="{y+10}" stroke="#888"/>')
for i, (c, inp, want, b, a) in enumerate(rows):
    y = top + RH * (i + 2) - 10
    if i % 2: s.append(f'<rect x="20" y="{y-23}" width="{W-40}" height="{RH}" fill="#f4f4f4"/>')
    s.append(f'<text x="{cols[0]}" y="{y}">{escape(c)}</text><text x="{cols[1]}" y="{y}" font-weight="bold">{escape(inp)}</text>')
    s.append(f'<text x="{cols[2]}" y="{y}" font-family="DejaVu Sans Mono">{want}</text>')
    for x, v in ((cols[3], b), (cols[4], a)):
        ok = want in v
        s.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" fill="{"#1a7f37" if ok else "#cf222e"}">{escape(", ".join(v) or "nothing")} {"✓" if ok else "✗"}</text>')
y = top + RH * (len(rows) + 1) + 40
s.append(f'<text x="30" y="{y}" font-weight="bold">Before: {bad_before} of {checked} drawn controls missed.   After: {bad_after} of {checked}.</text></svg>')
open(out, "w").write("\n".join(s))
