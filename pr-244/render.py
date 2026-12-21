"""Render before/after terminal captures to one PNG: render.py <dir> <title-before> <title-after> <legend>."""
import sys, html, subprocess, textwrap
d, tb, ta, legend = sys.argv[1:5]
W, LH, FS = 1500, 22, 15
def block(title, path, y, colour):
    lines = []
    for l in open(path).read().splitlines():
        lines += textwrap.wrap(l, 150, subsequent_indent='    ') or ['']
    h = 46 + LH * len(lines) + 14
    out = [f'<rect x="20" y="{y}" width="{W-40}" height="{h}" rx="8" fill="#1e1e1e" stroke="{colour}" stroke-width="3"/>',
           f'<text x="36" y="{y+30}" fill="{colour}" font-size="19" font-weight="bold">{html.escape(title)}</text>']
    for k, l in enumerate(lines):
        c = '#9cdcfe' if l.startswith('$') else ('#f48771' if any(w in l for w in ('error', 'lower than required', 'no AVX2')) else '#d4d4d4')
        out.append(f'<text x="36" y="{y+58+k*LH}" fill="{c}" font-size="{FS}" xml:space="preserve">{html.escape(l)}</text>')
    return out, h
parts, y = [], 20
for t, f, c in ((tb, 'before.txt', '#c586c0'), (ta, 'after.txt', '#4ec9b0')):
    o, h = block(t, f'{d}/{f}', y, c); parts += o; y += h + 20
parts.append(f'<text x="24" y="{y+10}" fill="#333" font-size="16">{html.escape(legend)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y+30}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#f4f4f4"/>' + ''.join(parts) + '</svg>'
open(f'{d}/capture.svg', 'w').write(svg)
subprocess.run(['rsvg-convert', f'{d}/capture.svg', '-o', f'{d}/capture.png'], check=True)
