"""Render before/after captures of capture.sh into one PNG."""
import html, sys
before, after, out = sys.argv[1:4]
def rows(path): return [l.rstrip("\n") for l in open(path) if l.strip()]
blocks = [("Before: development — plain env-xboxseries has no Wine audio driver", rows(before), "#c0392b"),
          ("After: PR #505 — plain gets ALSA + WINEALSA_SPATIAL; larp/vodka drvs unchanged", rows(after), "#1e8449")]
W, lh, y, parts = 1240, 22, 40, []
for title, lines, col in blocks:
    parts.append(f'<text x="20" y="{y}" fill="{col}" font-size="17" font-weight="bold">{html.escape(title)}</text>'); y += 10
    parts.append(f'<rect x="20" y="{y}" width="{W-40}" height="{lh*len(lines)+30}" fill="#1e1e1e" rx="6"/>'); y += 26
    parts.append(f'<text x="34" y="{y}" fill="#9cdcfe">$ capture.sh   # drv hash + WINE audio exports in each env\'s gotg-play</text>'); y += lh
    for l in lines:
        c = "#ff7b72" if "winepulse" in l else ("#7ee787" if l.startswith("env-xboxseries ") else "#d4d4d4")
        parts.append(f'<text x="34" y="{y}" fill="{c}" xml:space="preserve">{html.escape(l)}</text>'); y += lh
    y += 40
parts.append(f'<text x="20" y="{y-16}" fill="#555" font-size="13">Legend: red = plain on winepulse (crashes at +0x4dcbc9d); green = the line this PR changes. Same hash = same derivation.</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono" font-size="14"><rect width="100%" height="100%" fill="#fff"/>{"".join(parts)}</svg>'
open(out, "w").write(svg)
