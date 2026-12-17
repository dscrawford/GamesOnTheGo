"""Render before.txt / after.txt (capture.sh output) side by side as nodes.svg."""
import html, sys
before, after = (open(p).read().rstrip("\n").split("\n") for p in ("before.txt", "after.txt"))
LH, CW, PAD = 17, 7.2, 16
width_col = max(len(l) for l in before + after) * CW + 2 * PAD
rows = max(len(before), len(after))
H = 70 + rows * LH + 76
W = 2 * width_col + 3 * PAD
def col(lines, x, title, colour):
    out = [f'<rect x="{x}" y="50" width="{width_col}" height="{rows*LH+24}" rx="6" fill="#1e1e1e"/>',
           f'<text x="{x}" y="38" font-size="16" font-weight="bold" fill="{colour}">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        fill = "#9cdcfe" if l.startswith("$") else "#d4d4d4"
        if " 13:" in l or "(13:" in l: fill = "#89d185"
        if "0:0" in l or "no such" in l or "(empty)" in l: fill = "#f48771"
        if l.startswith("$"): fill = "#9cdcfe"
        out.append(f'<text x="{x+PAD}" y="{72+i*LH}" font-size="12.5" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>']
svg += col(before, PAD, "Before: 5b5a3f2 (as run on the Deck, 19:11)", "#b3261e")
svg += col(after, 2 * PAD + width_col, "After: fix/stream-host-pad-nodes (#55)", "#1b7f3b")
svg.append(f'<text x="{PAD}" y="{H-30}" font-size="12" fill="#444">Legend: each binary is the stream-host check build, run by capture_nodes.sh against a fake /proc and sysfs shaped like node3</text>')
svg.append(f'<text x="{PAD}" y="{H-14}" font-size="12" fill="#444">(Wolf\'s event saying 0:0; danstick\'s 4 clones on event19-22, js1-4). Red = what the picker could not open, green = the fix.</text>')
svg.append("</svg>")
open("nodes.svg", "w").write("\n".join(svg))
