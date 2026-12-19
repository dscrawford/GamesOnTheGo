"""Before/after terminal captures (capture.sh on master and on the PR branch) as one PNG."""
import subprocess, sys
from xml.sax.saxutils import escape

before, after = (open(p).read().rstrip("\n").split("\n") for p in ("before.txt", "after.txt"))
W, LH, PAD, TOP = 760, 19, 18, 70
rows = max(len(before), len(after))
H = TOP + rows * LH + 70
def panel(x, title, lines, other, accent):
    out = [f'<rect x="{x}" y="50" width="{W}" height="{rows*LH+PAD*2}" rx="8" fill="#1e1f24"/>',
           f'<text x="{x+4}" y="38" font-size="18" font-weight="bold" fill="{accent}">{escape(title)}</text>']
    for i, line in enumerate(lines):
        y = TOP + PAD + i * LH
        changed = line not in other and not line.startswith("$")
        if changed:
            out.append(f'<rect x="{x+6}" y="{y-14}" width="{W-12}" height="{LH}" fill="{accent}" opacity="0.18"/>')
        fill = "#9ecbff" if line.startswith("$") else ("#ffffff" if changed else "#c9ccd3")
        out.append(f'<text x="{x+PAD}" y="{y}" font-size="13.5" fill="{fill}" xml:space="preserve">{escape(line)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W*2+60}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#f4f4f6"/>']
svg += panel(20, "Before (master): the bridge offers node3's LAN address alone", before, after, "#d9534f")
svg += panel(W + 40, "After (PR #123): LAN + tailnet both offered; the error names both causes", after, before, "#2e9e5b")
svg.append(f'<text x="20" y="{H-18}" font-size="13" fill="#333">Legend: real output of capture.sh on each checkout '
           '(host.sh run with a stub bridge, bridge_config called, app.js read). Shaded lines differ between the two.</text>')
svg.append("</svg>")
open("pr-123.svg", "w").write("\n".join(svg))
subprocess.run(["rsvg-convert", "-o", sys.argv[1] if len(sys.argv) > 1 else "before-after.png", "pr-123.svg"], check=True)
