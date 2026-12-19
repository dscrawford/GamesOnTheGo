"""Before/after grids of the website's install states, from e2e_render.py screenshots (master vs PR branch)."""
import base64, subprocess, sys
from html import escape
from pathlib import Path

W, H, PAD, TITLE = 550, 400, 16, 34

def grid(name, heading, legend, cells, cols=2):
    rows = (len(cells) + cols - 1) // cols
    width = cols * W + (cols + 1) * PAD
    height = 70 + rows * (H + TITLE + PAD) + 30
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}">',
             f'<rect width="100%" height="100%" fill="#ffffff"/>',
             f'<text x="{PAD}" y="34" font-family="DejaVu Sans" font-size="22" font-weight="bold">{escape(heading)}</text>',
             f'<text x="{PAD}" y="58" font-family="DejaVu Sans" font-size="14" fill="#444">{escape(legend)}</text>']
    for i, (title, png, colour) in enumerate(cells):
        x = PAD + (i % cols) * (W + PAD)
        y = 70 + (i // cols) * (H + TITLE + PAD)
        data = base64.b64encode(Path(png).read_bytes()).decode()
        parts += [f'<text x="{x}" y="{y + 22}" font-family="DejaVu Sans" font-size="16" font-weight="bold" fill="{colour}">{escape(title)}</text>',
                  f'<image x="{x}" y="{y + TITLE - 6}" width="{W}" height="{H}" href="data:image/png;base64,{data}"/>',
                  f'<rect x="{x}" y="{y + TITLE - 6}" width="{W}" height="{H}" fill="none" stroke="{colour}" stroke-width="3"/>']
    parts.append("</svg>")
    svg = Path(f"/tmp/{name}.svg")
    svg.write_text("\n".join(parts))
    subprocess.run(["rsvg-convert", str(svg), "-o", str(OUT / f"{name}.png")], check=True)

before, after, OUT = map(Path, sys.argv[1:4])
OUT.mkdir(parents=True, exist_ok=True)
RED, GREEN = "#b03030", "#207a35"
grid("chooser", "Stream chooser: a personal host without the game",
     "USA Game 04 is not on desk (mock server). Before: greyed. After: choosing desk installs it, follows progress, then the row is ready.",
     [("Before: desk greyed, 'not installed on desk yet'", before / "chooser.png", RED),
      ("After: desk 'installs first' is choosable", after / "12-chooser-installs-first.png", GREEN),
      ("After: progress from the host's reason", after / "13-chooser-installing.png", GREEN),
      ("After: hosts re-read, desk ready, links to stream", after / "14-chooser-ready.png", GREEN)])
grid("detail", "Game page: Install on <host>",
     "USA Game 02 (03 for refused) on the mock: one row per own host that runs it but lacks it; the cluster builds on play and gets none.",
     [("Before: no way to install from the page", before / "detail.png", RED),
      ("After: Install on <host> for each host lacking it", after / "15-detail-install-on.png", GREEN),
      ("After: installing, row disabled meanwhile", after / "16-detail-installing.png", GREEN),
      ("After: ready; Stream now shows desk ready", after / "17-detail-ready-then-stream.png", GREEN),
      ("After: refused, installer's last line, retry stays", after / "18-detail-refused.png", GREEN)])
