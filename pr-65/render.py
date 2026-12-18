"""Before/after diagram for the per-game streaming design, from the PR branch's docs."""
import re, sys, html
doc = open(sys.argv[1]).read()
out = sys.argv[2]
cards = re.findall(r"^(\d+)\. \*\*(.+?)\*\*", doc.split("## Follow-up cards", 1)[1].split("## What becomes", 1)[0], re.M)
exps = re.findall(r"^- \*\*(E\d)\. (.+?)\*\*", doc, re.M)
exps = [(n, t.rstrip(":. ")) for n, t in exps]
W, H = 1400, 880
e = html.escape
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="15">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>']
def box(x, y, w, h, fill, lines, bold=False):
    s.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{fill}" stroke="#444"/>')
    for i, t in enumerate(lines):
        wt = "bold" if bold and i == 0 else "normal"
        s.append(f'<text x="{x+10}" y="{y+22+i*19}" font-weight="{wt}">{e(t)}</text>')
def arrow(x1, y1, x2, y2, label=""):
    s.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="#333" stroke-width="2" marker-end="url(#a)"/>')
    if label:
        s.append(f'<text x="{(x1+x2)/2-60}" y="{(y1+y2)/2-6}" font-size="13" fill="#333">{e(label)}</text>')
s.append('<defs><marker id="a" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto"><path d="M0,0 L10,4 L0,8 z" fill="#333"/></marker></defs>')
s.append('<text x="20" y="34" font-size="22" font-weight="bold">Before: Moonlight streams the host\'s desktop with a picker on it</text>')
box(20, 55, 300, 90, "#eee", ["Deck", "Moonlight → app \"GOTG\"", "(browse on the host)"], True)
box(420, 55, 520, 150, "#fdd", ["Host: Sunshine / Wolf pod", "captures DP-3 (owner's monitor) / cage in software",
    "gotg-stream-session → picker → game", "desktop's sound sink taken while connected",
    "overlay without a display in the pod", "a game on the owner's screen"], True)
arrow(320, 100, 420, 100, "GameStream")
s.append('<text x="20" y="270" font-size="22" font-weight="bold">After: pick on the Deck, "Stream from desktop", one game and nothing else</text>')
box(20, 290, 300, 130, "#eee", ["Deck (your picker)", "Zelda ▸ Stream from desktop", "gotg stream play desktop n64/zelda",
    "saves push · moonlight --quit-after", "saves pull after"], True)
box(420, 290, 260, 110, "#def", ["GOTG service", "POST /stream/requests", "claim by the host (same user,", "stream grant) · registry v2"], True)
box(780, 290, 600, 150, "#dfd", ["Host app \"GOTG game\" → gotg stream game", "claims the request",
    "headless output HEADLESS-1 (sway) / Wolf's compositor (pod)", "gamescope -f -- gotg play n64/zelda",
    "own audio sink · keyboard/mouse off", "game exits → stream ends; stream closed → game ends"], True)
arrow(320, 330, 420, 330, "request")
arrow(680, 345, 780, 345, "claim")
s.append('<path d="M320,410 C550,480 700,480 780,420" stroke="#080" stroke-width="2" fill="none" marker-end="url(#a)"/>')
s.append('<text x="470" y="478" font-size="13" fill="#080">GameStream: only HEADLESS-1, only the game\'s sound</text>')
s.append('<text x="20" y="500" font-size="14" fill="#06c">Second mode (§8, decided): a TV, a phone or the browser client starts app "GOTG", the host picker, on the same session display.</text>')
y = 535
s.append(f'<text x="20" y="{y}" font-size="20" font-weight="bold">Follow-up cards, in landing order ({len(cards)}, from docs/streaming-per-game.md)</text>')
for i, (n, t) in enumerate(cards):
    s.append(f'<text x="30" y="{y+28+i*22}">{n}. {e(t)}</text>')
x2 = 860
s.append(f'<text x="{x2}" y="{y}" font-size="20" font-weight="bold">Experiments ({len(exps)})</text>')
for i, (n, t) in enumerate(exps):
    words, line, lines = t.split(), "", []
    for w in words:
        if len(line + w) > 52: lines.append(line); line = ""
        line += w + " "
    lines.append(line)
    s.append(f'<text x="{x2+10}" y="{y+28+i*44}"><tspan font-weight="bold">{n}</tspan> {e(lines[0])}</text>')
    if len(lines) > 1:
        s.append(f'<text x="{x2+44}" y="{y+48+i*44}">{e(" ".join(lines[1:]))}</text>')
s.append(f'<text x="20" y="{H-16}" font-size="13" fill="#555">Legend: red = what the stream shows today; green = the per-game session. Docs only: no code changes in this PR.</text>')
s.append('</svg>')
open(out, "w").write("\n".join(s))
print(len(cards), "cards,", len(exps), "experiments")
