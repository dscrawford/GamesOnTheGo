"""Render before.txt / after.txt as side-by-side terminal panels (SVG -> PNG)."""
import html, subprocess, sys
here = sys.argv[1]
W, LH, PAD, CW = 900, 20, 16, 8.4
def panel(x, title, legend, lines, colour):
    h = PAD * 2 + 56 + LH * len(lines)
    out = [f'<rect x="{x}" y="0" width="{W}" height="{h}" rx="8" fill="#1e1e2e"/>',
           f'<text x="{x+PAD}" y="30" fill="{colour}" font-size="18" font-weight="bold">{html.escape(title)}</text>',
           f'<text x="{x+PAD}" y="52" fill="#a6adc8" font-size="13">{html.escape(legend)}</text>']
    for i, l in enumerate(lines):
        c = "#89b4fa" if l.startswith("$") else ("#f38ba8" if "error" in l or "is not it" in l or "needs the" in l else "#cdd6f4")
        out.append(f'<text x="{x+PAD}" y="{88+i*LH}" fill="{c}" font-size="14" xml:space="preserve">{html.escape(l)}</text>')
    return out, h
b = open(f"{here}/before.txt").read().splitlines()
a = open(f"{here}/after.txt").read().splitlines()
pb, hb = panel(0, "Before: master", "No Smash Remix: the client refuses the variant.", b, "#f38ba8")
pa, ha = panel(W + 20, "After: feat/smash-remix", f"A remix variant on ares: xdelta patch, Expansion Pak, base ROM checked", a, "#a6e3a1")
H = max(hb, ha)
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W+20}" height="{H}" font-family="monospace"><rect width="100%" height="100%" fill="#11111b"/>' + "".join(pb + pa) + "</svg>"
open(f"{here}/remix.svg", "w").write(svg)
subprocess.run(["rsvg-convert", f"{here}/remix.svg", "-o", f"{here}/remix.png"], check=True)
