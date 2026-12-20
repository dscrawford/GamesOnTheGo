"""Render before/after terminal panels to SVG from captured files: render.py <out.svg> <title> <legend> <panel-title>=<file>..."""
import html, re, sys, textwrap

out, title, legend, *panels = sys.argv[1:]
W, LH, PAD = 1500, 22, 18
def lines_of(path):
    raw = [re.sub(r"/tmp/bats-run-\w+/test/\d+", "$TEST", l.rstrip("\n")) for l in open(path)]
    wrapped = []
    for l in raw:
        wrapped += textwrap.wrap(l, 125, subsequent_indent="    ") or [""]
    return wrapped
blocks = [(t, lines_of(p)) for t, p in (s.split("=", 1) for s in panels)]
H = 90 + sum(60 + LH * len(ls) for _, ls in blocks) + 40
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="15">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
       f'<text x="{PAD}" y="36" font-family="DejaVu Sans" font-size="24" font-weight="bold">{html.escape(title)}</text>',
       f'<text x="{PAD}" y="64" font-family="DejaVu Sans" font-size="15" fill="#555">{html.escape(legend)}</text>']
y = 90
for t, ls in blocks:
    hi = "#b42318" if t.lower().startswith("before") else "#067647"
    svg.append(f'<text x="{PAD}" y="{y+22}" font-family="DejaVu Sans" font-size="18" font-weight="bold" fill="{hi}">{html.escape(t)}</text>')
    svg.append(f'<rect x="{PAD}" y="{y+34}" width="{W-2*PAD}" height="{LH*len(ls)+16}" rx="6" fill="#1e1e1e"/>')
    for i, l in enumerate(ls):
        col = "#f9d65c" if re.search(r"multi-controller|swap-gamepad|hides|PASSED|-> |X ->|Y ->", l) else "#e6e6e6"
        svg.append(f'<text x="{PAD+12}" y="{y+56+i*LH}" fill="{col}" xml:space="preserve">{html.escape(l)}</text>')
    y += 60 + LH * len(ls)
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
