"""Render before.txt / after.txt (capture.sh output) side by side as walk.svg."""
import html, sys
before, after = (open(p).read().rstrip("\n").split("\n") for p in ("before.txt", "after.txt"))
LH, CW, PAD = 17, 7.2, 16
width_col = max(len(l) for l in before + after) * CW + 2 * PAD
rows = max(len(before), len(after))
H = 70 + rows * LH + 60
W = 2 * width_col + 3 * PAD
def col(lines, x, title, colour):
    out = [f'<rect x="{x}" y="50" width="{width_col}" height="{rows*LH+24}" rx="6" fill="#1e1e1e"/>',
           f'<text x="{x}" y="38" font-size="16" font-weight="bold" fill="{colour}">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        fill = "#9cdcfe" if l.startswith("$") else "#d4d4d4"
        if "statx" in l or l.startswith("not ok"): fill = "#f48771"
        if l.startswith("ok") or "tests ok" in l: fill = "#89d185"
        out.append(f'<text x="{x+PAD}" y="{72+i*LH}" font-size="12.5" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>']
svg += col(before, PAD, "Before: master (a56f839), test only", "#b3261e")
svg += col(after, 2 * PAD + width_col, "After: fix/stream-nodes-after-init (#69, 0ef6418)", "#1b7f3b")
svg.append(f'<text x="{PAD}" y="{H-14}" font-size="12" fill="#444">Legend: the check\'s own bats output for one test: a stub entrypoint doing what Wolf\'s ensure-groups does (glob, -e, stat under set -e) with node3\'s nodes in place. Red = Wolf\'s init fails; green = passes.</text>')
svg.append("</svg>")
open("nodes.svg", "w").write("\n".join(svg))
