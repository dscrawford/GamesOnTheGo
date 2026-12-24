"""PR 306 before/after: the keys MP4 pc's preLaunch writes into Party Board's config.json, read from the real file at each commit."""
import subprocess, html, re
F = "src/client/env/games/gamecube/usa.mario_party_4_rev1.pc.nix"
def keys(rev):
    src = subprocess.run(["git", "-C", "/workspace/GamesOnTheGo", "show", f"{rev}:{F}"], capture_output=True, text=True).stdout
    return [l.strip().rstrip(",") for l in src.splitlines() if re.match(r'\s+"(backend|game|video)\.', l)]
cols = [("Before: f51ddd51 (development)", keys("f51ddd51")), ("After: 493d6f19 (#306 merged)", keys("493d6f19"))]
old = set(cols[0][1])
W = 1100
o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="330" font-family="DejaVu Sans" font-size="14">', '<rect width="100%" height="100%" fill="white"/>',
     '<text x="20" y="30" font-size="20" font-weight="bold">Before / after: config.json keys written by Mario Party 4 pc\'s preLaunch</text>',
     '<text x="20" y="52" fill="#555">Green = new. Without wasPresetChosen, Party Board opens its Welcome window on fresh state, blocking the pads and eating Start.</text>']
for i, (t, ks) in enumerate(cols):
    x = 20 + i * 540
    o.append(f'<text x="{x}" y="90" font-weight="bold">{html.escape(t)} — {len(ks)} keys</text>')
    for j, k in enumerate(ks):
        y = 120 + j * 26
        new = k not in old
        if new: o.append(f'<rect x="{x-4}" y="{y-17}" width="500" height="24" fill="#d4f7d4"/>')
        o.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" font-size="13" fill="{"#1a7f1a" if new else "#222"}">{html.escape(k)}</text>')
o.append('</svg>')
open("pr306.svg", "w").write("\n".join(o))
