"""Render before/after terminal captures to one SVG."""
import html, sys
before, after, out = sys.argv[1:4]
W, LH, PAD = 1000, 18, 16
def panel(y, title, legend, lines, colour):
    h = PAD * 2 + 44 + LH * len(lines)
    s = [f'<rect x="10" y="{y}" width="{W-20}" height="{h}" rx="8" fill="#1e1e2e" stroke="{colour}" stroke-width="3"/>',
         f'<text x="26" y="{y+28}" fill="{colour}" font-size="17" font-weight="bold">{html.escape(title)}</text>',
         f'<text x="26" y="{y+48}" fill="#a6adc8" font-size="13">{html.escape(legend)}</text>']
    for i, ln in enumerate(lines):
        fill = "#89b4fa" if ln.startswith("$") else ("#f38ba8" if "error" in ln or "needs the" in ln else "#cdd6f4")
        if "mother_3.english" in ln and not ln.startswith("$"):
            fill = "#a6e3a1"
        s.append(f'<text x="26" y="{y+72+i*LH}" fill="{fill}" font-size="13" xml:space="preserve">{html.escape(ln)}</text>')
    return s, h
b = open(before).read().rstrip("\n").split("\n")
a = open(after).read().rstrip("\n").split("\n")
p1, h1 = panel(10, "Before: master has no English Mother 3", "Terminal capture on master: no variant attribute, no file.", b, "#f38ba8")
p2, h2 = panel(20 + h1, "After: gba jpn.mother_3 english", "Terminal capture on this PR: the variant builds, and a wrong dump is refused with nothing written (green = new).", a, "#a6e3a1")
H = 30 + h1 + h2
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="{W}" height="{H}" fill="#11111b"/>', *p1, *p2, "</svg>"]
open(out, "w").write("\n".join(svg))
