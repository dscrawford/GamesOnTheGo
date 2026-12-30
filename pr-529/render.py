"""Before/after plan for the 2026-12-30 example names, as one PNG."""
import html, sys
before = open("before.txt").read().rstrip("\n").split("\n")
after = open("after.txt").read().rstrip("\n").split("\n")
W, LH, X2 = 1900, 22, 960
rows = max(len(before), len(after))
H = 120 + rows * LH + 70
def col(lines, x, title, bad):
    out = [f'<text x="{x}" y="60" font-size="22" font-weight="bold" fill="#111">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        colour = "#b3261e" if bad(l) else "#1b5e20" if "->" in l and "not planned" not in l else "#555"
        out.append(f'<text x="{x}" y="{100 + i*LH}" font-size="15" fill="{colour}" xml:space="preserve">{html.escape(l.strip())}</text>')
    return "\n".join(out)
legend = ("Held = in the catalog before #464 (Cool Hand (Fr,De), Card e-Reader, Cross Rumble, La Edad Perdida). "
          "Red: two releases on one id, or a held id taken over or dropped. Green: planned on an id of its own.")
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">
<rect width="100%" height="100%" fill="#fff"/>
{col(before, 20, "Before: master 69d74639 (#464)", lambda l: any(w in l for w in ("COLLISION", "HELD")))}
{col(after, X2, "After: fix/importer-distinct-release-ids", lambda l: any(w in l for w in ("COLLISION", "HELD")))}
<text x="20" y="{H-25}" font-size="14" fill="#333">{html.escape(legend)}</text>
</svg>'''
open("plan.svg", "w").write(svg)
