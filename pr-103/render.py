"""Before (master dbbc5ea) / after (#103): the request states the owner's page reads for node3's first DK64 play."""
import html
def rows(f): return [l.split("\t", 1) for l in open(f).read().splitlines()]
W = 1240
def panel(y, title, legend, items, colour):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="20" y="{y+22}" font-size="13" fill="#9aa">{html.escape(legend)}</text>']
    for i, (state, reason) in enumerate(items):
        yy = y + 52 + i * 26
        c = "#ffb070" if state == "ended" else "#ddd"
        out.append(f'<text x="20" y="{yy}" font-size="14" fill="#889" xml:space="preserve">{state:8}</text>')
        out.append(f'<text x="110" y="{yy}" font-size="14" fill="{c}" xml:space="preserve">{html.escape(reason)}</text>')
    return out
b, a = rows("before.txt"), rows("after.txt")
svg = panel(32, "Before: master dbbc5ea", "the same text for minutes, then a status number; the build's error only in the pod's log", b, "#ff6b6b")
y2 = 32 + 52 + 26 * len(b) + 30
svg += panel(y2, "After: #103 (host.sh build_progress / build_failed on node3's own build lines)", "each derivation as it starts, then the build's first error", a, "#6bdc8b")
H = y2 + 52 + 26 * len(a) + 20
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">', f'<rect width="{W}" height="{H}" fill="#16181c"/>', *svg, "</svg>"]
open("pr103-builds.svg", "w").write("\n".join(svg))
