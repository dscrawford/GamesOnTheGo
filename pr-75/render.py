"""Render before/after terminal captures of `gotg stream host` and `status` side by side."""
import html
import re
import sys
import textwrap

before_path, after_path, out = sys.argv[1:4]
WRAP = 92


def lines(path):
    text = open(path).read()
    text = re.sub(r"/tmp/bats-run-[^ ]*/library-flake", "<library>", text)
    rows = []
    for line in text.rstrip("\n").split("\n"):
        wrapped = textwrap.wrap(line, WRAP, subsequent_indent="           ") or [""]
        rows.extend((w, line) for w in wrapped)
    return rows


before, after = lines(before_path), lines(after_path)
old = {full for _, full in before}
CH, LH, PAD, TOP = 7.8, 17, 16, 70
width = WRAP * CH + 2 * PAD
height = TOP + max(len(before), len(after)) * LH + PAD + 30
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2 * width + 20}" height="{height}">',
       f'<rect width="100%" height="100%" fill="#f4f4f2"/>']


def panel(x, title, rows, mark):
    svg.append(f'<rect x="{x}" y="50" width="{width}" height="{height - 80}" rx="6" fill="#1e1f22"/>')
    svg.append(f'<text x="{x}" y="34" font-family="DejaVu Sans" font-size="17" font-weight="bold" fill="#222">'
               f'{html.escape(title)}</text>')
    for i, (text, full) in enumerate(rows):
        y = TOP + 8 + i * LH
        new = mark and full not in old and full.strip()
        if new:
            svg.append(f'<rect x="{x + 4}" y="{y - 13}" width="{width - 8}" height="{LH}" fill="#1f3d2a"/>')
        colour = "#7fe0a0" if new else ("#e6c07b" if text.startswith("$") else "#d8d8d8")
        svg.append(f'<text x="{x + PAD}" y="{y}" font-family="DejaVu Sans Mono" font-size="13" fill="{colour}" '
                   f'xml:space="preserve">{html.escape(text)}</text>')


panel(0, "Before (master): host sets up Moonlight only", before, False)
panel(width + 20, "After (this PR): host builds, starts and pairs the browser bridge", after, True)
svg.append(f'<text x="0" y="{height - 10}" font-family="DejaVu Sans" font-size="13" fill="#444">'
           'Legend: real output of the PR\'s client against tests/client/stream.bats\' stubs (an unpaired bridge, '
           'GOTG\'s Sunshine); green = lines new in this PR. The second host finds the bridge paired and does nothing.</text>')
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
