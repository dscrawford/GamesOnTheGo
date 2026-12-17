"""Render before.txt / after.txt (capture.sh output) side by side as tmp.svg."""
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
        if any(k in l for k in ("revoked", "registered", "POST /stream/hosts,")): fill = "#89d185"
        if any(k in l for k in ("mktemp", "curl:", "no answer", "missed")): fill = "#f48771"
        out.append(f'<text x="{x+PAD}" y="{72+i*LH}" font-size="12.5" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>']
svg += col(before, PAD, "Before: 2f5d2da (#47, as rolled out)", "#b3261e")
svg += col(after, 2 * PAD + width_col, "After: 5b5a3f2 (#52 merged)", "#1b7f3b")
svg.append(f'<text x="{PAD}" y="{H-14}" font-size="12" fill="#444">Legend: each binary is the stream-host check build of that commit, run by capture_tmp.sh with TMPDIR at a directory that does not exist (the image had no /tmp) against tests/stream-host/stub.py; red = what failed in the pod, green = the fix.</text>')
svg.append("</svg>")
open("tmp.svg", "w").write("\n".join(svg))
