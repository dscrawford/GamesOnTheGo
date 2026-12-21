"""Before/after terminal captures for this card's PRs, from probe outputs run on each PR's real files."""
import html, json, subprocess, sys
from pathlib import Path

OUT = Path(sys.argv[1]); PNG = Path(sys.argv[2])
SPECS = json.loads(Path(sys.argv[3]).read_text())
CW, LH, PAD = 8.4, 19, 18  # DejaVu Sans Mono 14px


def panel(y, title, cmd, lines, other, accent, width):
    h = 40 + LH * (len(lines) + 1) + PAD
    s = [f'<rect x="20" y="{y}" width="{width-40}" height="{h}" rx="8" fill="#111827" stroke="{accent}" stroke-width="2"/>',
         f'<text x="36" y="{y+26}" fill="{accent}" font-family="DejaVu Sans" font-weight="bold" font-size="16">{html.escape(title)}</text>',
         f'<text x="36" y="{y+52}" fill="#9ca3af" font-family="DejaVu Sans Mono" font-size="14">$ {html.escape(cmd)}</text>']
    for i, line in enumerate(lines):
        changed = line not in other
        if changed:
            s.append(f'<rect x="30" y="{y+57+LH*i}" width="{width-60}" height="{LH}" fill="{accent}" fill-opacity="0.18"/>')
        s.append(f'<text x="36" y="{y+71+LH*i}" fill="{"#f9fafb" if changed else "#d1d5db"}" font-family="DejaVu Sans Mono" font-size="14" xml:space="preserve">{html.escape(line)}</text>')
    return s, h


for spec in SPECS:
    before = (OUT / f"{spec['n']}b.txt").read_text().rstrip("\n").split("\n")
    after = (OUT / f"{spec['n']}a.txt").read_text().rstrip("\n").split("\n")
    width = int(max(map(len, before + after + [spec["cmd"] + "  "])) * CW + 100)
    width = int(max(width, 900, len(spec["title"]) * 12.6 + 60, len(spec["legend"]) * 8.2 + 60,
                    max(len(spec["before"]), len(spec["after"])) * 10.4 + 90))
    body = [f'<text x="20" y="34" fill="#f9fafb" font-family="DejaVu Sans" font-weight="bold" font-size="20">{html.escape(spec["title"])}</text>',
            f'<text x="20" y="58" fill="#9ca3af" font-family="DejaVu Sans" font-size="14">{html.escape(spec["legend"])}</text>']
    y = 76
    for title, lines, other, accent in [(spec["before"], before, after, "#f87171"), (spec["after"], after, before, "#34d399")]:
        part, h = panel(y, title, spec["cmd"], lines, other, accent, width)
        body += part; y += h + 16
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y+4}"><rect width="100%" height="100%" fill="#030712"/>{"".join(body)}</svg>'
    src = PNG / f"{spec['name']}.svg"; src.write_text(svg)
    subprocess.run(["rsvg-convert", "-z", "1.5", "-o", str(PNG / f"{spec['name']}.png"), str(src)], check=True)
    print(PNG / f"{spec['name']}.png")
