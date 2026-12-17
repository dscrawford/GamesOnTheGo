"""Render before.txt / after.txt (capture.sh output) side by side as prune.svg."""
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
        if any(w in l for w in ("event0 ", "mice")) and not l.startswith("$"): fill = "#f48771"
        if "not this pod" in l or l.strip() == "event20" or "add " in l: fill = "#89d185"
        if l.startswith("$"): fill = "#9cdcfe"
        out.append(f'<text x="{x+PAD}" y="{72+i*LH}" font-size="12.5" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>']
svg += col(before, PAD, "Before: 8451bbb (#60 as TESTed)", "#b3261e")
svg += col(after, 2 * PAD + width_col, "After: e8ada41", "#1b7f3b")
svg.append(f'<text x="{PAD}" y="{H-30}" font-size="12" fill="#444">Legend: each binary is that commit\'s stream-host check build, run by capture_prune.sh: node3\'s own nodes (as the TEST found them) beside one uinput device of this pod\'s.</text>')
svg.append(f'<text x="{PAD}" y="{H-14}" font-size="12" fill="#444">Red = devices that are not this pod\'s, left in /dev/input; green = the pod\'s own device kept, the rest removed.</text>')
svg.append("</svg>")
open("prune.svg", "w").write("\n".join(svg))
