"""Two terminal captures side by side, titled, as one PNG.

    python3 render.py out.png "Before: ..." before.txt "After: ..." after.txt [legend]

The captures are the real pytest output of tests/e2e/test_returning.py on
the cluster (k8s/controllers), one per danstick pin; nothing in them is typed.
"""

from __future__ import annotations

import html
import subprocess
import sys
import textwrap

COLS, LINE_H, CHAR_W, PAD = 92, 17, 7.3, 18
FONT = "DejaVu Sans Mono"
RED, GREEN, FG, BG, DIM = "#ff6b6b", "#7ee787", "#d8dee9", "#1e2229", "#8b949e"


def colour(line: str) -> str:
    low = line.lower()
    if "passed" in low and "failed" not in low or " ok" in low or line.startswith("+"):
        return GREEN
    if "failed" in low or "error" in low or "assert" in low or line.startswith("E "):
        return RED
    return FG


def panel(title: str, text: str, x: int, y: int, width: int, height: int) -> str:
    lines: list[str] = []
    for raw in text.rstrip("\n").splitlines():
        lines.extend(textwrap.wrap(raw, COLS, subsequent_indent="    ") or [""])
    out = [f'<rect x="{x}" y="{y}" width="{width}" height="{height}" rx="8" fill="{BG}" stroke="#444c56"/>']
    out.append(
        f'<text x="{x + PAD}" y="{y + 30}" font-family="DejaVu Sans" font-size="18" font-weight="bold" fill="#f0f6fc">{html.escape(title)}</text>'
    )
    for at, line in enumerate(lines):
        yy = y + 58 + at * LINE_H
        out.append(
            f'<text x="{x + PAD}" y="{yy}" font-family="{FONT}" font-size="12" fill="{colour(line)}" xml:space="preserve">{html.escape(line)}</text>'
        )
    return "\n".join(out)


def main(argv: list[str]) -> int:
    out, before_title, before_path, after_title, after_path = argv[1:6]
    legend = argv[6] if len(argv) > 6 else ""
    before = open(before_path).read()
    after = open(after_path).read()
    rows = max(
        sum(len(textwrap.wrap(l, COLS) or [""]) for l in t.rstrip("\n").splitlines()) for t in (before, after)
    )
    width = int(COLS * CHAR_W + 2 * PAD)
    height = 70 + rows * LINE_H
    total_w = width * 2 + 3 * PAD
    total_h = height + 2 * PAD + (34 if legend else 0)
    svg = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{total_w}" height="{total_h}" viewBox="0 0 {total_w} {total_h}">',
        f'<rect width="100%" height="100%" fill="#0d1117"/>',
        panel(before_title, before, PAD, PAD, width, height),
        panel(after_title, after, width + 2 * PAD, PAD, width, height),
    ]
    if legend:
        svg.append(
            f'<text x="{PAD}" y="{total_h - 12}" font-family="DejaVu Sans" font-size="13" fill="{DIM}">{html.escape(legend)}</text>'
        )
    svg.append("</svg>")
    svg_path = out.rsplit(".", 1)[0] + ".svg"
    open(svg_path, "w").write("\n".join(svg))
    subprocess.run(["rsvg-convert", "-o", out, svg_path], check=True)
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
