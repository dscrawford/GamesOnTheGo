"""render.py <dir> <title> <legend>: before.txt and after.txt in <dir> as one titled before/after SVG."""

import sys
import textwrap
from html import escape
from pathlib import Path

WIDTH_CHARS = 118
CHAR_W, LINE_H, PAD = 7.8, 17, 16


def lines_of(path: Path) -> list[str]:
    out = []
    for raw in path.read_text().splitlines():
        out += textwrap.wrap(raw, WIDTH_CHARS, subsequent_indent="        ", drop_whitespace=False) or [""]
    return out


def colour(line: str) -> str:
    if line.startswith("not ok") or "FAIL" in line:
        return "#ff7b72"
    if line.startswith("ok") or line.startswith("test ") and line.endswith(" ok"):
        return "#7ee787"
    if line.startswith("$"):
        return "#79c0ff"
    return "#c9d1d9"


def main() -> None:
    d, title, legend = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
    panels = [
        ("Before: " + (d / "before.title").read_text().strip(), lines_of(d / "before.txt"), "#f85149"),
        ("After: " + (d / "after.title").read_text().strip(), lines_of(d / "after.txt"), "#3fb950"),
    ]
    width = int(WIDTH_CHARS * CHAR_W + 2 * PAD)
    y = PAD + 22
    body = [f'<text x="{PAD}" y="{y}" font-size="18" font-weight="bold" fill="#f0f6fc">{escape(title)}</text>']
    y += 22
    body.append(f'<text x="{PAD}" y="{y}" font-size="13" fill="#8b949e">{escape(legend)}</text>')
    y += 16
    for head, lines, accent in panels:
        y += 14
        h = 30 + LINE_H * len(lines) + 8
        body.append(f'<rect x="{PAD}" y="{y}" width="{width - 2 * PAD}" height="{h}" rx="6" fill="#161b22" stroke="{accent}"/>')
        body.append(f'<text x="{PAD + 10}" y="{y + 21}" font-size="14" font-weight="bold" fill="{accent}">{escape(head)}</text>')
        ly = y + 30 + LINE_H - 4
        for line in lines:
            body.append(
                f'<text x="{PAD + 10}" y="{ly}" font-family="DejaVu Sans Mono" font-size="12.5" '
                f'fill="{colour(line)}" xml:space="preserve">{escape(line)}</text>'
            )
            ly += LINE_H
        y += h
    height = y + PAD
    svg = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" font-family="DejaVu Sans">'
        f'<rect width="100%" height="100%" fill="#0d1117"/>{"".join(body)}</svg>'
    )
    (d / "before-after.svg").write_text(svg)


if __name__ == "__main__":
    main()
