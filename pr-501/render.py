"""Before/after of the mGBA remap the real GBA launcher writes (PR #501)."""
import html, sys
before, after, out = sys.argv[1:4]
b = open(before).read().splitlines(); a = open(after).read().splitlines()
new = set(a) - set(b)
lh, pad, colw = 22, 20, 520
rows = max(len(b), len(a))
H = 110 + rows * lh + 50
def panel(x, title, lines):
    s = [f'<text x="{x}" y="70" font-size="20" font-weight="bold" fill="#eee">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        y = 105 + i * lh
        if l in new:
            s.append(f'<rect x="{x-6}" y="{y-16}" width="{colw-10}" height="{lh}" fill="#1f5f2f"/>')
        s.append(f'<text x="{x}" y="{y}" font-family="DejaVu Sans Mono" font-size="15" fill="{"#9f9" if l in new else "#ccc"}">{html.escape(l)}</text>')
    return "\n".join(s)
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{2*colw+3*pad}" height="{H}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#1b1b1f"/>
<text x="{pad}" y="34" font-size="22" font-weight="bold" fill="#fff">remaps/mGBA/mGBA.rmp, written by the GBA launcher</text>
{panel(pad, f"Before: development ({len(b)} lines)", b)}
{panel(2*pad+colw, f"After: this PR ({len(a)} lines, {len(new)} new)", a)}
<text x="{pad}" y="{H-18}" font-size="15" fill="#aaa">Green: the left stick presses the D-pad (analog_dpad_mode 1 = Left Analog) for players 1-4. ares' A/B swap is unchanged.</text>
</svg>'''
open(out, "w").write(svg)
