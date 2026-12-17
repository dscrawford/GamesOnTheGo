"""Render before/after terminal captures (the *.txt beside this file) to one PNG."""
import html, subprocess, sys, textwrap
from pathlib import Path

here = Path(__file__).parent
ROWS = [
    ("1. gotg-killswitch tests, under load (loop-*.txt)", "loop-before.txt", "loop-after.txt"),
    ("2. A held inhibitor while install.sh runs (awake-*.txt)", "awake-before.txt", "awake-after.txt"),
    ("3. install.sh --dry-run with Steam open and no terminal (steam-*.txt)", "steam-before.txt", "steam-after.txt"),
    ("4. install.sh --dry-run where /dev/uinput is writable and /dev/uhid is not (udev-*.txt)", "udev-before.txt", "udev-after.txt"),
]
CW, LH, PAD, COLW = 7.8, 17, 14, 880
out, y = [], 68
out.append('<text x="20" y="32" font-size="20" font-weight="bold" fill="#eee">'
           'fix/deck-install: before (master f56a07b) / after (this branch)</text>')
out.append('<text x="20" y="54" font-size="13" fill="#aaa">Every panel is a real capture, from the file named in its row; red = master f56a07b, green = fix/deck-install c4b0d67.</text>')
for title, b, a in ROWS:
    width = int((COLW - 2 * PAD) / CW)
    lines = {k: [w for line in (here / f).read_text().rstrip("\n").splitlines()
                 for w in (textwrap.wrap(line, width, subsequent_indent="      ", drop_whitespace=False) or [""])]
             for k, f in (("b", b), ("a", a))}
    h = max(len(lines["b"]), len(lines["a"])) * LH + 2 * PAD + 24
    out.append(f'<text x="20" y="{y + 18}" font-size="15" fill="#9cf">{html.escape(title)}</text>')
    y += 28
    for i, (k, label, colour) in enumerate((("b", "Before", "#f88"), ("a", "After", "#8e8"))):
        x = 20 + i * (COLW + 20)
        out.append(f'<rect x="{x}" y="{y}" width="{COLW}" height="{h}" rx="6" fill="#1b1d22" stroke="{colour}"/>')
        out.append(f'<text x="{x + PAD}" y="{y + 20}" font-size="14" font-weight="bold" fill="{colour}">{label}</text>')
        for j, line in enumerate(lines[k]):
            out.append(f'<text x="{x + PAD}" y="{y + 44 + j * LH}" font-size="13" fill="#ddd" '
                       f'xml:space="preserve">{html.escape(line)}</text>')
    y += h + 24
W = 20 + 2 * COLW + 40
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono">'
       f'<rect width="100%" height="100%" fill="#0e0f12"/>{"".join(out)}</svg>')
(here / "deck-install.svg").write_text(svg)
subprocess.run(["rsvg-convert", "-o", str(here / "deck-install.png"), str(here / "deck-install.svg")], check=True)
print("wrote", here / "deck-install.png", file=sys.stderr)
