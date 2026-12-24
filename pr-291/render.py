"""Before/after of PR #291 from the two e2e logs beside this file: render.py > e2e.svg."""
import re
import sys
import textwrap
from html import escape

W, COL, PAD, LH = 1640, 800, 20, 19


def before(path):
    lines = open(path, errors="replace").read().splitlines()
    keep = [l for l in lines if re.search(r'sending = _until|assert sending|^stream-pad: client seat|^FAILED|\d+ failed', l)]
    return [re.sub(r"\s+", " ", l).strip() for l in keep]


def after(path):
    lines = open(path, errors="replace").read().splitlines()
    keep = [l for l in lines if re.match(r"stream-pad: (client: sending|sunshine pads|settled|host danstick)", l) or re.search(r"\d+ passed", l)]
    out = []
    for l in keep:
        l = re.sub(r"; late: .*", "", l)
        out.append(l)
    n = len(re.findall(r"#\d+", next(x for x in lines if x.startswith("stream-pad: settled"))))
    out.insert(-1, f"stream-pad: settled: {n} of 60 presses over a frame (16.7 ms)")
    return out


def column(x, title, legend, lines, colour):
    y = PAD + 24
    out = [f'<text x="{x}" y="{y}" class="t" fill="{colour}">{escape(title)}</text>']
    y += 24
    out.append(f'<text x="{x}" y="{y}" class="l">{escape(legend)}</text>')
    y += 16
    for line in lines:
        y += 8
        for part in textwrap.wrap(line, 92, subsequent_indent="    "):
            y += LH
            fill = "#ff8a80" if re.search(r"FAILED|\b\d+ failed|assert sending", line) else "#9be28f" if re.search(r"^\d+ passed|client: sending 1 pad", line) else "#d6d6d6"
            out.append(f'<text x="{x}" y="{y}" class="m" fill="{fill}">{escape(part)}</text>')
    return out, y


a, ya = column(PAD, "Before: e2e at 4b2facfb (the test alone, no fix)", "Moonlight is never shown the seat's clone, so the host gets 0 pads. Lines from the run's log.", before(sys.argv[1]), "#ff8a80")
b, yb = column(PAD + COL + 20, "After: e2e at 551dcc2d (this PR)", "1 pad sent, Sunshine makes it, all 60 presses reach the host's clone. Lines from the run's log.", after(sys.argv[2]), "#9be28f")
H = max(ya, yb) + PAD
print(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><style>.t{{font:bold 19px DejaVu Sans}}.l{{font:13px DejaVu Sans;fill:#aaa}}.m{{font:13px DejaVu Sans Mono}}</style>'
      f'<rect width="{W}" height="{H}" fill="#161616"/><line x1="{PAD + COL + 8}" y1="{PAD}" x2="{PAD + COL + 8}" y2="{H - PAD}" stroke="#444"/>' + "".join(a + b) + "</svg>")
