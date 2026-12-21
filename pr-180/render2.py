"""Render demo2.sh's real output, master vs the fix branch, as a titled before/after capture."""
import html, sys
before = open(sys.argv[1]).read().splitlines(); after = open(sys.argv[2]).read().splitlines()
W, lh = 1100, 22
def panel(y, title, legend, body, colour):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="20" y="{y+22}" font-size="14" fill="#555">{html.escape(legend)}</text>',
           f'<rect x="20" y="{y+34}" width="{W-40}" height="{lh*len(body)+20}" rx="6" fill="#1e1e1e"/>']
    for i, l in enumerate(body):
        out.append(f'<text x="34" y="{y+60+i*lh}" font-family="monospace" font-size="14" fill="#ddd" xml:space="preserve">{html.escape(l)}</text>')
    return out, y + 34 + lh*len(body) + 50
p1, y = panel(36, "Before: tr <environ | grep -qxF under pipefail (master d873e4e)",
    "A kill switch with a 180 KB environment: grep quits on its match, tr dies of SIGPIPE, the pipeline fails.", before, "#b00020")
p2, y = panel(y, "After: grep -qxF ... < <(tr <environ) (fix branch)",
    "Same kill switch: the lookup's status is grep's alone.", after, "#1b7f3a")
open(sys.argv[3], "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y-10}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#fff"/>{"".join(p1+p2)}</svg>')
