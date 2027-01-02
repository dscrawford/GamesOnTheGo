"""Before/after: Breath of the Wild's ways to play, from the flake's env list and each variant's file."""

import html
import re
import subprocess
import sys
from pathlib import Path

repo = Path(sys.argv[1])
viz = Path(__file__).parent
GAME = "world.legend_of_zelda_breath_of_the_wild"


def runner(variant: str) -> str:
    text = (repo / "src/client/env/games/switch" / f"{GAME}.{variant}.nix").read_text()
    if "gotgPkgs.savagewind" in text:
        return "Savage Wind: native PC port (static recomp), Switch 1.9.0"
    m = re.search(r"fps = (\d+);", text)
    return f"Ryujinx emulator + UltraCam mod, {m.group(1)} fps" if m else "Ryujinx emulator"


def rows(listing: str) -> list[tuple[str, str]]:
    out = [("plain", "Ryujinx emulator (the default)")]
    for name in sorted(listing.split(), key=lambda n: (len(n), n)):
        variant = name.rsplit("-", 1)[1]
        out.append((variant, runner(variant)))
    return out


W, ROW, TOP = 1400, 64, 120


def panel(y: int, title: str, items: list[tuple[str, str]], new: set[str]) -> tuple[str, int]:
    h = TOP + ROW * len(items) + 30
    s = [f'<rect x="20" y="{y}" width="{W - 40}" height="{h}" rx="16" fill="#1f2430"/>']
    s.append(f'<text x="50" y="{y + 70}" font-size="42" font-weight="bold" fill="#ffffff">{html.escape(title)}</text>')
    for i, (variant, what) in enumerate(items):
        ry = y + TOP + i * ROW
        fresh = variant in new
        if fresh:
            s.append(f'<rect x="36" y="{ry - 4}" width="{W - 72}" height="{ROW - 6}" rx="10" fill="#2e7d32"/>')
        colour = "#ffffff" if fresh else "#c9d1d9"
        label = f"{variant}  (new)" if fresh else variant
        s.append(f'<text x="60" y="{ry + 40}" font-size="34" font-family="DejaVu Sans Mono" fill="{colour}">'
                 f"{html.escape(label)}</text>")
        s.append(f'<text x="420" y="{ry + 40}" font-size="32" fill="{colour}">{html.escape(what)}</text>')
    return "\n".join(s), h


before = rows((viz / "before.txt").read_text())
after = rows((viz / "after.txt").read_text())
new = {v for v, _ in after} - {v for v, _ in before}
p1, h1 = panel(100, "Before: ways to play Breath of the Wild", before, set())
p2, h2 = panel(100 + h1 + 30, "After: the same, plus a native PC version", after, new)
height = 100 + h1 + 30 + h2 + 80
legend = "Each row is one way to launch the game in GOTG. Green: added by this PR."
svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{height}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#0d1117"/>
<text x="30" y="62" font-size="40" font-weight="bold" fill="#ffffff">Breath of the Wild gets a native PC version</text>
{p1}
{p2}
<text x="30" y="{height - 30}" font-size="24" fill="#8b949e">{html.escape(legend)}</text>
</svg>"""
(viz / "botw.svg").write_text(svg)
subprocess.run(["rsvg-convert", str(viz / "botw.svg"), "-o", str(viz / "botw-variants.png")], check=True)
print(new)
