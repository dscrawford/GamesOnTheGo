"""Before/after of `systemd-analyze verify` on the units each tree's `gotg stream host` writes."""
import sys
from xml.sax.saxutils import escape


def keyed(lines):
    """Each line paired with the unit it belongs to."""
    unit, out = "", []
    for line in lines:
        if line.startswith("# "):
            unit = line
        out.append((unit, line))
    return out


def wrap(pairs, width=88):
    res = []
    for unit, line in pairs:
        first = True
        while len(line) > width:
            res.append((unit, line[:width], first))
            line, first = "    " + line[width:], False
        res.append((unit, line, first))
    return res


before, after = (keyed(open(p).read().splitlines()) for p in sys.argv[1:3])
out = sys.argv[3]
old, new = set(before), set(after)
W, LH, CW, PAD, col = 1500, 19, 7.8, 16, 750
B, A = wrap(before), wrap(after)
H = 90 + max(len(B), len(A)) * LH + 50
s = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
    f'<rect width="{W}" height="{H}" fill="#1e1f24"/>',
]


def panel(x, title, lines, other, hi):
    s.append(f'<text x="{x + PAD}" y="32" fill="#fff" font-family="DejaVu Sans" font-size="20" font-weight="bold">{escape(title)}</text>')
    for i, (unit, line, first) in enumerate(lines):
        y = 70 + i * LH
        color = "#d0d0d0"
        if line.startswith("#"):
            color = "#8ab4f8"
        elif line.startswith("$"):
            color = "#fdd663"
        elif "cycle" in line or "deleted" in line or (not first and "graphical" in line and "$" not in line):
            color = "#ff6b6b"
        if first and "=" in line and (unit, line) not in other:
            s.append(f'<rect x="{x + PAD - 4}" y="{y - 14}" width="{len(line) * CW + 8}" height="{LH - 1}" fill="{hi[0]}"/>')
            color = hi[1]
        s.append(f'<text x="{x + PAD}" y="{y}" fill="{color}" xml:space="preserve">{escape(line)}</text>')


def cycles(pairs):
    return sum(line.split(": ", 1)[-1].startswith("Found ordering cycle") for _, line in pairs)


nb, na = cycles(before), cycles(after)
panel(0, f"Before (development): {nb} ordering cycle{'s' * (nb != 1)}", B, new, ("#5a1f24", "#ff9b9b"))
panel(col, f"After (#530): {na} ordering cycle{'s' * (na != 1)}", A, old, ("#1f5130", "#81e29b"))
s.append(f'<line x1="{col}" y1="10" x2="{col}" y2="{H - 40}" stroke="#555"/>')
s.append(
    f'<text x="{PAD}" y="{H - 16}" fill="#aaa" font-family="DejaVu Sans" font-size="14">Units written by `gotg stream host --name desk` '
    "(stream.bats setup), enabled beside systemd 262's user targets. Red: the cycle and the line removed. Green: lines added.</text>"
)
s.append("</svg>")
open(out, "w").write("\n".join(s))
