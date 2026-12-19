import html, sys
before = open("before.txt").read().splitlines()
after = open("after.txt").read().splitlines()
def panel(x, title, legend, lines, colour):
    out = [f'<text x="{x}" y="34" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="{x}" y="58" font-size="13" fill="#9aa">{html.escape(legend)}</text>']
    for i, l in enumerate(lines):
        out.append(f'<text x="{x}" y="{90+i*20}" font-size="13" fill="#ddd" xml:space="preserve">{html.escape(l[:100])}</text>')
    return out
cmd = "$ pytest tests/web/test_stream_play.py -k <the new tests>"
b = [cmd, ""] + before
a = [cmd + " -v", ""] + [l.replace("tests/web/test_stream_play.py::", "") for l in after]
h = 110 + 20 * max(len(a), len(b))
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1700" height="{h}" font-family="DejaVu Sans Mono">',
       f'<rect width="1700" height="{h}" fill="#16181c"/>']
svg += panel(20, "Before: master's bridge", "a game offer after the picker: the paused picker session is not ended", b, "#ff6b6b")
svg += panel(740, "After: fix/stream-game-after-picker", "the bridge ends its own session first; picker and Deck sessions kept", a, "#6bdc8b")
svg.append("</svg>")
open("pr98.svg", "w").write("\n".join(svg))
