"""Render before.txt / after.txt (demo.sh on master and on the PR branch) side by side."""
import html, sys
before, after = (open(f).read().rstrip("\n").split("\n") for f in ("before.txt", "after.txt"))
cw, lh, pad, top = 8.4, 19, 18, 70
width = int(max(len(l) for l in before + after) * cw) + 2 * pad
rows = max(len(before), len(after))
H = top + rows * lh + 50
def panel(x, title, lines, accent):
    out = [f'<rect x="{x}" y="0" width="{width}" height="{H}" fill="#1e1f24"/>',
           f'<rect x="{x}" y="0" width="{width}" height="44" fill="{accent}"/>',
           f'<text x="{x+pad}" y="29" font-size="17" font-weight="bold" fill="#fff" font-family="DejaVu Sans">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        col = "#8fd18f" if l.startswith("$") else ("#f0c674" if ("Virtual-gotg" in l or "kwin" in l or "platforms: [\"" in l) else "#d8d8d8")
        out.append(f'<text x="{x+pad}" y="{top+i*lh}" font-size="14" fill="{col}" font-family="DejaVu Sans Mono" xml:space="preserve">{html.escape(l)}</text>')
    return out
W = 2 * width + 12
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H+30}">', f'<rect width="{W}" height="{H+30}" fill="#0f1013"/>']
svg += panel(0, "Before (master): a Plasma host", before, "#7a3b3b")
svg += panel(width + 12, "After (feat/stream-game-kde): a Plasma host", after, "#2f6b3f")
svg.append(f'<text x="{pad}" y="{H+20}" font-size="13" fill="#aaa" font-family="DejaVu Sans">Legend: the client\'s own run/prep functions on each branch over a stub KWin (demo.sh); yellow = the KWin virtual output Sunshine now captures.</text>')
svg.append("</svg>")
open("plasma-host.svg", "w").write("\n".join(svg))
