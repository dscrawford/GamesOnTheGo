"""Before/after: the ways to play BOTW and TOTK, from the flake's env list and each variant's file."""

import html
import re
import subprocess
import sys
from pathlib import Path

repo = Path(sys.argv[1])
viz = Path(__file__).parent
GAMES = [
    ("world.legend_of_zelda_breath_of_the_wild", "Breath of the Wild"),
    ("world.legend_of_zelda_tears_of_the_kingdom", "Tears of the Kingdom"),
]


def runner(game: str, variant: str) -> str:
    text = (repo / "src/client/env/games/switch" / f"{game}.{variant}.nix").read_text()
    if "gotgPkgs.savagewind" in text:
        return "Savage Wind: native PC port, Switch 1.9.0"
    if "gotgPkgs.ultratears" in text:
        return "UltraTears: native PC port, Switch 1.4.3"
    m = re.search(r"fps = (\d+);", text)
    extra = ", 1440p" if "2560" in text else ""
    return f"Ryujinx + UltraCam mod, {m.group(1)} fps{extra}" if m else "Ryujinx + UltraCam mod"


def rows(listing: str, game: str) -> list[tuple[str, str]]:
    out = [("plain", "Ryujinx emulator (the default)")]
    names = [n for n in listing.split() if game.replace(".", "_") in n.replace(".", "_")]
    for name in sorted(names, key=lambda n: (n.rsplit("-", 1)[1] != "pc", n)):
        variant = name.rsplit("-", 1)[1]
        out.append((variant, runner(game, variant)))
    return out


W, ROW, TOP = 1400, 60, 110


def panel(y, title, items, new):
    h = TOP + ROW * len(items) + 24
    s = [f'<rect x="20" y="{y}" width="{W - 40}" height="{h}" rx="16" fill="#1f2430"/>',
         f'<text x="50" y="{y + 66}" font-size="40" font-weight="bold" fill="#ffffff">{html.escape(title)}</text>']
    for i, (variant, what) in enumerate(items):
        ry = y + TOP + i * ROW
        fresh = variant in new
        if fresh:
            s.append(f'<rect x="36" y="{ry - 4}" width="{W - 72}" height="{ROW - 6}" rx="10" fill="#2e7d32"/>')
        colour = "#ffffff" if fresh else "#c9d1d9"
        label = f"{variant}  (new)" if fresh else variant
        s.append(f'<text x="60" y="{ry + 38}" font-size="32" font-family="DejaVu Sans Mono" fill="{colour}">'
                 f"{html.escape(label)}</text>")
        s.append(f'<text x="430" y="{ry + 38}" font-size="30" fill="{colour}">{html.escape(what)}</text>')
    return "\n".join(s), h


parts, y = [], 100
for game, name in GAMES:
    before = rows((viz / "before.txt").read_text(), game)
    after = rows((viz / "after.txt").read_text(), game)
    new = {v for v, _ in after} - {v for v, _ in before}
    for title, items, fresh in ((f"Before: {name}", before, set()), (f"After: {name}", after, new)):
        p, h = panel(y, title, items, fresh)
        parts.append(p)
        y += h + 26
    y += 20
height = y + 50
legend = "Each row is one way to launch the game in GOTG. Green: added by this PR."
svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{height}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#0d1117"/>
<text x="30" y="62" font-size="40" font-weight="bold" fill="#ffffff">BOTW and TOTK get native PC versions</text>
{chr(10).join(parts)}
<text x="30" y="{height - 30}" font-size="26" fill="#8b949e">{html.escape(legend)}</text>
</svg>"""
(viz / "zelda.svg").write_text(svg)
subprocess.run(["rsvg-convert", str(viz / "zelda.svg"), "-o", str(viz / "zelda-variants.png")], check=True)
