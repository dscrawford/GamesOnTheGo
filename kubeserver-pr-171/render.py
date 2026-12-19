"""Before/after of the GOTG image pins in KubeServer config/GOTG/api.yaml: render.py <repo> <before-rev> <after-rev> <title> <out.png>."""
import re, subprocess, sys
repo, before, after, title, out = sys.argv[1:6]
TAGS = {  # registry tag each digest was pushed under (skopeo), for the legend
    "e040ded3": "0.5.5-398c9f7", "a0b2b704": "0.5.5-398c9f7", "4fb1717b": "0.5.5-116e2f9", "751b14ee": "0.5.5-116e2f9",
}
def pins(rev):
    text = subprocess.run(["git", "-C", repo, "show", f"{rev}:config/GOTG/api.yaml"], capture_output=True, text=True, check=True).stdout
    return {m[0]: m[1] for m in re.findall(r"localhost:30500/(gotg-web|gotg-proxy)@sha256:([0-9a-f]{64})", text)}
b, a = pins(before), pins(after)
rows = [("gotg-api", "gotg-web"), ("gotg-library", "gotg-proxy")]
def label(d): return f"{d[:12]}…  ({TAGS.get(d[:8], 'earlier build')})"
W, H = 1100, 120 + 70 * len(rows) + 40
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>',
     f'<text x="24" y="36" font-family="DejaVu Sans" font-size="20" font-weight="bold">{title}</text>',
     f'<text x="24" y="60" font-family="DejaVu Sans" font-size="13" fill="#444">Image pins in config/GOTG/api.yaml, read from git at {before[:7]} (before) and {after[:7]} (after)</text>',
     '<text x="230" y="96" font-family="DejaVu Sans" font-size="15" font-weight="bold" fill="#b00020">Before</text>',
     '<text x="680" y="96" font-family="DejaVu Sans" font-size="15" font-weight="bold" fill="#1b6e20">After</text>']
for i, (deploy, image) in enumerate(rows):
    y = 130 + 70 * i
    changed = b[image] != a[image]
    s += [f'<text x="24" y="{y}" font-family="DejaVu Sans" font-size="14" font-weight="bold">{deploy}</text>',
          f'<text x="24" y="{y+18}" font-family="DejaVu Sans" font-size="12" fill="#555">{image}</text>',
          f'<rect x="220" y="{y-22}" width="400" height="44" rx="6" fill="#fdecee" stroke="#b00020"/>',
          f'<text x="232" y="{y+5}" font-family="DejaVu Sans Mono" font-size="13">{label(b[image])}</text>',
          f'<text x="630" y="{y+5}" font-family="DejaVu Sans" font-size="18">→</text>',
          f'<rect x="670" y="{y-22}" width="400" height="44" rx="6" fill="{"#e8f5e9" if changed else "#eee"}" stroke="{"#1b6e20" if changed else "#999"}"/>',
          f'<text x="682" y="{y+5}" font-family="DejaVu Sans Mono" font-size="13">{label(a[image])}</text>']
s += [f'<text x="24" y="{H-16}" font-family="DejaVu Sans" font-size="12" fill="#555">Both deployments are Recreate: merging restarts them and cuts off downloads in progress. Nothing on screen changes from this PR alone.</text>', "</svg>"]
open(out.replace(".png", ".svg"), "w").write("\n".join(s))
subprocess.run(["rsvg-convert", "-o", out, out.replace(".png", ".svg")], check=True)
print(b, a)
