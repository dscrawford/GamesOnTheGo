"""Before/after of PR #320's fetches, from the timing logs in the given directory."""
import html, re, sys
from pathlib import Path

d = Path(sys.argv[1])
names = {"dolphin": "Dolphin (Four Swords split)", "shipwright": "Shipwright (Ocarina of Time)", "2ship": "2Ship2Harkinian (Majora's Mask)"}

def secs(log):
    m, s = re.search(r"^real\s+(\d+)m([\d.]+)s", log, re.M).groups()
    return int(m) * 60 + float(s)

def fmt(t):
    return f"{int(t // 60)}m{int(t % 60):02d}s"

rows = []
for k, title in names.items():
    b, a = (d / f"before-{k}.log").read_text(), (d / f"after-{k}.log").read_text()
    want = re.search(r"^want (\S+)", a, re.M).group(1)
    got = re.search(r"^got\s+(\S+)", a, re.M).group(1)
    rows.append((title, secs(b), b.count("Deleted remote-tracking"), secs(a), a.count("Deleted remote-tracking"), want == got, got))

log = (d / "before-dolphin.log").read_text().replace("\r", "\n")
excerpt = [l for l in log.splitlines() if re.match(r"(Deleted remote-tracking|Total \d+|Nothing new to pack)", l)][:9]

W, mono = 1240, "DejaVu Sans Mono"
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="640" font-family="{mono}">',
       '<rect width="100%" height="100%" fill="#1d2330"/>',
       '<text x="30" y="44" font-size="24" fill="#fff" font-family="DejaVu Sans" font-weight="bold">Before / After: first-launch source fetch, PR #320</text>',
       '<text x="30" y="72" font-size="14" fill="#9aa4b8" font-family="DejaVu Sans">nix-prefetch-git run as fetchgit runs it, in a Scooter sandbox. Times and counts are read from the run logs.</text>',
       '<text x="30" y="112" font-size="16" fill="#ff8a7a" font-weight="bold">Before: dolphin-gba-audio with leaveDotGit (what the TV showed)</text>',
       '<rect x="30" y="124" width="1180" height="200" rx="6" fill="#0f131b"/>']
for i, l in enumerate(excerpt):
    out.append(f'<text x="44" y="{150 + i * 20}" font-size="14" fill="#c8d0e0">{html.escape(l[:120])}</text>')
y = 370
out.append(f'<text x="30" y="{y - 14}" font-size="16" fill="#7ee0a1" font-weight="bold">After: shallow fetch, same bytes</text>')
cols = [30, 420, 600, 800, 960]
for x, h in zip(cols, ["fetch", "before", "branch-deletes", "after", "hash"]):
    out.append(f'<text x="{x}" y="{y + 16}" font-size="14" fill="#9aa4b8">{h}</text>')
for i, (t, bt, bd, at, ad, ok, got) in enumerate(rows):
    yy = y + 50 + i * 44
    out.append(f'<rect x="24" y="{yy - 24}" width="1192" height="38" rx="4" fill="#262e3e"/>')
    cells = [(t, "#fff"), (fmt(bt), "#ff8a7a"), (f"{bd} → {ad}", "#c8d0e0"), (fmt(at), "#7ee0a1"), (("pinned hash ✓ " if ok else "MISMATCH ") + got[7:15], "#7ee0a1" if ok else "#ff5050")]
    for x, (c, col) in zip(cols, cells):
        out.append(f'<text x="{x}" y="{yy}" font-size="15" fill="{col}">{html.escape(c)}</text>')
for i, l in enumerate(["Hashes unchanged, so every env's out path is unchanged: nothing rebuilds.", "The other full-history fetches (nixpkgs' dolphin, vcpkg, gn) are substituted from cache.nixos.org, not cloned."]):
    out.append(f'<text x="30" y="{y + 200 + i * 22}" font-size="14" fill="#9aa4b8" font-family="DejaVu Sans">{html.escape(l)}</text>')
out.append("</svg>")
Path(sys.argv[2]).write_text("\n".join(out))
