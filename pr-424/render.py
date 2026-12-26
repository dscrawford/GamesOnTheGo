"""Before/after terminal captures of the phone-to-Deck Mother 3 save, as one PNG."""
import html, sys
before, after = (open(p).read().splitlines() for p in ("before.txt", "after.txt"))
W, LH, PAD = 860, 19, 16
def panel(x, title, legend, lines, good):
    h = 70 + LH * len(lines)
    out = [f'<rect x="{x}" y="0" width="{W}" height="100%" fill="#1e1f24"/>',
           f'<text x="{x+PAD}" y="28" fill="#fff" font-size="18" font-weight="bold">{html.escape(title)}</text>',
           f'<text x="{x+PAD}" y="50" fill="#a0a4ad" font-size="13">{html.escape(legend)}</text>']
    for i, line in enumerate(lines):
        col = "#d7dae0"
        if "missing" in line or ("now" in line and not good): col = "#ff7b72"
        elif good and ("= the phone's save" in line or "for the browser" in line or "took the browser" in line or "is now" in line): col = "#7ee787"
        elif line.startswith(("deck$", "phone>")): col = "#79c0ff"
        out.append(f'<text x="{x+PAD}" y="{80 + i*LH}" fill="{col}" font-size="13" xml:space="preserve">{html.escape(line)}</text>')
    return out, h + 20
a, ha = panel(0, "Before: development", "The phone's save never reaches the Deck, and the Deck's save never reaches the phone.", before, False)
b, hb = panel(W + 10, "After: fix/web-native-saves", "The launch takes the phone's save; the push sends the Deck's back (green).", after, True)
H = max(ha, hb)
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W+10}" height="{H}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#0d0e11"/>{"".join(a+b)}</svg>'
open("saves-web.svg", "w").write(svg)
