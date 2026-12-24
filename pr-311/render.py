"""Render PR 311's before/after: pad presses on pad.py's own (fake-clock) timeline, and QA's Steam refusal."""
import json, html, sys
rows = [("Before: development, 15 s wait", "before.json"),
        ("After: default 15 s wait", "after15.json"),
        ("After: Mario Party 4 pc, qaBootWait 25", "after.json")]
W, L, R, T = 1100, 330, 30, 70
span = 60.0
x = lambda t: L + (W - L - R) * t / span
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="560" font-family="DejaVu Sans" font-size="14">',
       '<rect width="100%" height="100%" fill="white"/>',
       '<text x="20" y="30" font-size="20" font-weight="bold">Before / after: when QA\'s pad presses Start (pad.py, simulated clock)</text>',
       f'<text x="20" y="52" fill="#555">Red = Start, blue = A. Grey band = Mario Party 4 USA title taking Start on the Deck (about 22–52 s after the pad is made).</text>']
for i, (label, f) in enumerate(rows):
    y = T + 40 + i * 70
    ev = json.load(open(f))
    out.append(f'<rect x="{x(22)}" y="{y-22}" width="{x(52)-x(22)}" height="44" fill="#e6e6e6"/>')
    out.append(f'<text x="20" y="{y+5}">{html.escape(label)}</text>')
    out.append(f'<line x1="{x(0)}" y1="{y}" x2="{x(span)}" y2="{y}" stroke="#999"/>')
    starts = 0
    for t, b in ev:
        if t > span: continue
        if b == "BTN_START":
            starts += 1 if 22 <= t <= 52 else 0
            out.append(f'<line x1="{x(t)}" y1="{y-18}" x2="{x(t)}" y2="{y+18}" stroke="#d62728" stroke-width="3"/>')
        elif b == "BTN_SOUTH":
            out.append(f'<line x1="{x(t)}" y1="{y-8}" x2="{x(t)}" y2="{y+8}" stroke="#1f77b4" stroke-width="2"/>')
    out.append(f'<text x="{x(span)-150}" y="{y+36}" fill="#d62728" font-size="12">{starts} Start(s) on the title</text>')
ya = T + 40 + 3 * 70 - 20
for s in range(0, 61, 10):
    out.append(f'<text x="{x(s)-8}" y="{ya}" fill="#555" font-size="12">{s}s</text>')
# terminal panel
txt = open("refuse.txt").read().rstrip("\n").split("\n")
py = ya + 25
out.append(f'<text x="20" y="{py}" font-size="16" font-weight="bold">After: gotg qa on a Deck in Game Mode stops before the pad is made</text>')
out.append(f'<rect x="20" y="{py+10}" width="{W-40}" height="{24 + 18*(len(txt)+1)}" fill="#1e1e1e" rx="6"/>')
lines = ["$ gotg qa gamecube/usa.mario_party_4_rev1 pc   (steam -gamepadui running)"] + txt
for j, l in enumerate(lines):
    out.append(f'<text x="34" y="{py+32+18*j}" fill="{"#9cdcfe" if j==0 else "#f0f0f0"}" font-family="DejaVu Sans Mono" font-size="13" xml:space="preserve">{html.escape(l)}</text>')
out.append('</svg>')
open("pr311.svg", "w").write("\n".join(out))
