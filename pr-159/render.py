import html, sys
def col(title, path, x):
    lines = open(path).read().splitlines()
    out = [f'<text x="{x}" y="30" font-size="18" font-weight="bold" fill="#fff">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        c = "#8bd" if l.startswith("$") else "#ddd"
        out.append(f'<text x="{x}" y="{60+i*18}" font-size="13" fill="{c}" xml:space="preserve">{html.escape(l)}</text>')
    return out, len(lines)
a, n1 = col("Before: master, no combo variant", "/workspace/viz/before.txt", 20)
b, n2 = col("After: combo and combo-mp2 exist, missing/wrong ROM named", "/workspace/viz/after.txt", 580)
h = 90 + 18 * max(n1, n2)
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="1300" height="{h}"><rect width="100%" height="100%" fill="#1e1e1e"/><line x1="560" x2="560" y1="10" y2="{h-10}" stroke="#555"/><g font-family="DejaVu Sans Mono">{"".join(a+b)}</g><text x="20" y="{h-12}" font-size="12" fill="#999" font-family="DejaVu Sans">Real output from the PR branch build; the left is master.</text></svg>'
open("/workspace/viz/v.svg", "w").write(svg)
