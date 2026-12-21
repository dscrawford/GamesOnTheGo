"""Render demo.sh's real output as a titled before/after terminal capture."""
import html, sys
lines = open(sys.argv[1]).read().splitlines()
before = [l for l in lines[:2]]; after = [l for l in lines[2:4]]
W, lh = 1100, 22
def panel(y, title, legend, body, colour):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="20" y="{y+22}" font-size="14" fill="#555">{html.escape(legend)}</text>',
           f'<rect x="20" y="{y+34}" width="{W-40}" height="{lh*len(body)+20}" rx="6" fill="#1e1e1e"/>']
    for i, l in enumerate(body):
        out.append(f'<text x="34" y="{y+60+i*lh}" font-family="monospace" font-size="14" fill="#ddd" xml:space="preserve">{html.escape(l)}</text>')
    return out, y + 34 + lh*len(body) + 50
parts, y = panel(36, "Before: the test polled /proc/$ks/cmdline (master before #178)",
    "The stand-in's exec held back 0.5 s, as on a loaded runner: the poll passes while argv0 is still bash.", before, "#b00020")
p2, y = panel(y, "After: real_killswitch waits for the stand-in's ready file (#178)",
    "Same delay: the wait ends only once the exec has happened and the USR1 trap is set.", after, "#1b7f3a")
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y-10}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#fff"/>{"".join(parts+p2)}</svg>'
open(sys.argv[2], "w").write(svg)
