"""The KubeServer pin for PR 175, from its real api.yaml diff (pin.txt)."""
import sys
from html import escape
from pathlib import Path

here = Path(sys.argv[1])
old, new = [l[2:] for l in (here / "pin.txt").read_text().splitlines()]
rows = [("Before: gotg-api runs gotg-web 0.1.0-65c8ded", old, "#c0392b"),
        ("After: gotg-api runs gotg-web 0.1.0-4c1e8df (GOTG #143)", new, "#27ae60")]
W, H = 1180, 250
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-size="13">',
       f'<rect width="{W}" height="{H}" fill="#fff"/>',
       '<text x="16" y="28" font-family="DejaVu Sans" font-size="17" font-weight="bold">config/GOTG/api.yaml, container "proxy" of gotg-api</text>']
for i, (title, line, c) in enumerate(rows):
    y = 50 + i * 80
    out.append(f'<rect x="16" y="{y}" width="{W-32}" height="66" rx="6" fill="#1e1e1e" stroke="{c}" stroke-width="3"/>')
    out.append(f'<text x="30" y="{y+24}" fill="{c}" font-family="DejaVu Sans" font-weight="bold" font-size="14">{escape(title)}</text>')
    out.append(f'<text x="30" y="{y+50}" fill="#e0e0e0" font-family="DejaVu Sans Mono">{escape(line)}</text>')
out.append(f'<text x="16" y="{H-20}" font-family="DejaVu Sans" fill="#333">Legend: the one changed line. The new image adds the hosts registry\'s addresses list (and its column migration); what clients do with it is in GOTG #143\'s image.</text>')
out.append("</svg>")
(here / "pin.svg").write_text("\n".join(out))
