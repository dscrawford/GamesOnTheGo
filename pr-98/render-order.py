"""Before: node3's Wolf log at f034798 (pasted by the owner). After: the bridge's log from the PR's test of the same switch."""
import html
before = open("before.txt").read().splitlines()
after = [l.replace("gotg-stream-bridge: ", "") for l in open("after.txt").read().splitlines()]
def panel(y, title, legend, lines, colour):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="20" y="{y+22}" font-size="13" fill="#9aa">{html.escape(legend)}</text>']
    for i, l in enumerate(lines):
        out.append(f'<text x="20" y="{y+50+i*20}" font-size="14" fill="#ddd" xml:space="preserve">{html.escape(l)}</text>')
    return out
h = 90 + 20 * len(before) + 90 + 20 * len(after)
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1100" height="{h}" font-family="DejaVu Sans Mono">', f'<rect width="1100" height="{h}" fill="#16181c"/>']
svg += panel(32, "Before: f034798 on node3 (Wolf's log)", "the old app killed and the new compositor up 93 ms apart; the new video never negotiates", before, "#ff6b6b")
y2 = 32 + 50 + 20 * len(before) + 30
svg += panel(y2, "After: the bridge's log (test of the same switch; settle 0 here, 3 s on node3)", "stop, then off the list, socket gone, app exited, settle, and only then the launch", after, "#6bdc8b")
svg.append("</svg>")
open("pr98-order.svg", "w").write("\n".join(svg))
