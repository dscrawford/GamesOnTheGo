"""Before/after of the /stream wire, from capture.py's real output, as one PNG."""
import html, sys
from pathlib import Path
here = Path(sys.argv[1])
W, LH, PAD = 1500, 19, 18
parts, y = [], 20
def line(text, x, y, fill, size=13, weight="normal"):
    parts.append(f'<text x="{x}" y="{y}" fill="{fill}" font-size="{size}" font-weight="{weight}" font-family="DejaVu Sans Mono" xml:space="preserve">{html.escape(text)}</text>')
for name, title, legend in [
    ("before", "Before: master (registry v1 only)", "The per-game routes do not exist; ?game= is ignored and answers v1."),
    ("after", "After: feat/stream-game-service (PR #72)", "Same calls: registry v2, a request claimed by the host, a PIN through the inbox; a bare GET is still v1."),
]:
    rows = (here / f"{name}.txt").read_text().splitlines()
    h = 70 + LH * len(rows)
    parts.append(f'<rect x="10" y="{y}" width="{W-20}" height="{h}" rx="8" fill="#1e1f24"/>')
    line(title, PAD + 10, y + 26, "#ffffff", 16, "bold")
    line(legend, PAD + 10, y + 46, "#9aa0aa", 12)
    for i, r in enumerate(rows):
        ok = r.strip().startswith("200")
        fill = "#c8ccd4" if r.startswith("$") else ("#7ee08a" if ok else "#ff7b72")
        line(r[:175], PAD + 10, y + 70 + LH * i, fill)
    y += h + 16
ok = sum(1 for n in ("after",) for r in (here / f"{n}.txt").read_text().splitlines() if r.strip().startswith("200"))
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y+4}"><rect width="100%" height="100%" fill="#f4f5f7"/>{"".join(parts)}</svg>'
(here / "stream-wire.svg").write_text(svg)
