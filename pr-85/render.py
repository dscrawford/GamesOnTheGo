"""Before/after terminal captures of the per-game host, side by side, as SVG."""
import html, sys

def load(p, cut_usage=False):
    lines = open(p).read().rstrip("\n").split("\n")
    if cut_usage and "usage: gotg stream <command>" in lines:
        i = lines.index("usage: gotg stream <command>")
        j = next(k for k in range(i, len(lines)) if lines[k].startswith("$ "))
        lines = lines[:i] + ["(the usage follows: no request, no game)"] + lines[j:]
    return [l for l in lines if l.strip() != ""]

before = load("before.txt", cut_usage=False)
after = load("after.txt")
plain_before = set(before)
W, LH, CH, PAD = 820, 17, 7.25, 18
def col(lines, x, title, mark):
    out = [f'<text x="{x}" y="58" font-size="17" font-weight="bold" fill="#e8e8e8">{html.escape(title)}</text>']
    y = 90
    for l in lines:
        colour = "#7fb4ff" if l.startswith("$ ") else "#d0d0d0"
        if mark and not l.startswith("$ ") and l not in plain_before:
            out.append(f'<rect x="{x-6}" y="{y-13}" width="{W-2*PAD+4}" height="{LH}" fill="#1f4d2b"/>')
            colour = "#b6f2c2"
        if "error" in l or "unknown stream command" in l:
            colour = "#ff9a8a"
        txt = l if len(l) * CH < W - 2 * PAD else l[: int((W - 2 * PAD) / CH) - 1] + "…"
        out.append(f'<text x="{x}" y="{y}" fill="{colour}" xml:space="preserve">{html.escape(txt)}</text>')
        y += LH
    return out, y

a, ya = col(before, PAD, "Before (master before #85): DP-2 and DP-3 off, stream-host.json naming DP-3", False)
b, yb = col(after, W + PAD, "After (#85): its own headless screen, or a refusal", True)
H = max(ya, yb) + 40
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W}" height="{H}" font-family="DejaVu Sans Mono" font-size="12.5">',
       f'<rect width="{2*W}" height="{H}" fill="#16181c"/>',
       f'<line x1="{W}" y1="30" x2="{W}" y2="{H-30}" stroke="#444"/>',
       '<text x="18" y="24" font-size="13" fill="#9aa">Real runs of the client against the real GOTG service, with sway, pactl and gamescope as recorders (tests/client/stream.bats fakes). Green: lines After has and Before does not..</text>',
       *a, *b, '</svg>']
open(sys.argv[1], "w").write("\n".join(svg))
