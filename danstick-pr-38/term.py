"""Two terminal captures side by side as an SVG: term.py before.txt after.txt "Before: ..." "After: ..." legend out.svg"""
import sys, html
b, a, tb, ta, legend, out = sys.argv[1:7]
def panel(path, x0, title):
    lines = open(path).read().rstrip("\n").split("\n")
    p = [f'<text x="{x0}" y="34" font-size="20" font-weight="bold" font-family="DejaVu Sans">{html.escape(title)}</text>',
         f'<rect x="{x0}" y="48" width="600" height="{len(lines)*20+20}" rx="6" fill="#1e1e1e"/>']
    for i, l in enumerate(lines):
        col = "#7fd37f" if l.startswith("$") else "#e0e0e0"
        p.append(f'<text x="{x0+12}" y="{72+i*20}" font-size="13" fill="{col}" font-family="DejaVu Sans Mono" xml:space="preserve">{html.escape(l)}</text>')
    return p, 48 + len(lines) * 20 + 20
pa, ha = panel(b, 20, tb); pb, hb = panel(a, 640, ta); h = max(ha, hb)
leg = "".join(f'<text x="20" y="{h+26+i*20}" font-size="14" fill="#444" font-family="DejaVu Sans">{html.escape(t)}</text>' for i, t in enumerate(legend.split("|")))
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="1260" height="{h+30+20*len(legend.split("|"))}"><rect width="100%" height="100%" fill="white"/>{"".join(pa+pb)}{leg}</svg>')
