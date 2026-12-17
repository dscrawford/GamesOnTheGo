"""Render before.txt / after.txt (capture.sh output) side by side as stream-host.svg."""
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
        if any(k in l for k in ("Xbox pads", "manifest.json", "GST_CUDA_NVRTC_LIBNAME=/", "netrc", "named no")): fill = "#89d185"
        if "none" in l or "unset" in l or "no, " in l or "exits 2" in l: fill = "#f48771"
        out.append(f'<text x="{x+PAD}" y="{72+i*LH}" font-size="12.5" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
    return out
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>']
svg += col(before, PAD, "Before: master (the 2026-12-17 Deck run)", "#b3261e")
svg += col(after, 2 * PAD + width_col, "After: fix/stream-host-first-run", "#1b7f3b")
svg.append(f'<text x="{PAD}" y="{H-14}" font-size="12" fill="#444">Legend: each binary is the stream-host check build, run by capture.sh against tests/stream-host/stub.py (stub service + Wolf API); red = what broke the stream, green = the fix. The image carries CUDA 12.9 nvrtc, not the check\'s stand-in.</text>')
svg.append("</svg>")
open("stream-host.svg", "w").write("\n".join(svg))
