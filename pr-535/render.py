"""Before/after PNG of what a Steam-launched game sees (PR 535), from capture.sh's output."""
import html, subprocess, sys

BAD, GOOD, DIM = "#ff7b72", "#7ee787", "#9da5b4"


def colour(line):
    if "no Steam virtual pad" in line or "0x28de/0x11ff" in line or "HIDRAW=1" in line or "=(unset)" in line and "IGNORE" not in line and "HIDRAW" not in line:
        return GOOD
    if line.startswith("#"):
        return DIM
    return BAD


def lines(path):
    out = []
    for l in open(path).read().splitlines():
        if l.startswith("$ #"):
            out += ["", "# 30 s in" + (": gotg checks the game's /dev" if "reads" in l else ": nothing is checked")]
        elif l.startswith("game sees "):
            out.append(l.removeprefix("game sees "))
        elif l.startswith("gotg: "):
            out.append(l.removeprefix("gotg: ").split("; Valve")[0])
    return out


def panel(y, title, sub, body, tint):
    out = [f'<text x="24" y="{y+36}" font-size="26" font-weight="bold" fill="{tint}">{html.escape(title)}</text>',
           f'<text x="24" y="{y+64}" font-size="17" fill="#ccc">{html.escape(sub)}</text>']
    for i, l in enumerate(body):
        out.append(f'<text x="24" y="{y+104+i*28}" font-size="18" font-family="DejaVu Sans Mono" fill="{colour(l)}">{html.escape(l)}</text>')
    return out, y + 104 + len(body) * 28 + 8


before, after = lines("before.txt"), lines("after.txt")
w = 900
svg_b, y = panel(0, "Before", "The game is told to use Steam Input's pad, and may open the raw device", before, BAD)
svg_a, y2 = panel(y + 20, "After", "Steam Input's pad and raw devices are hidden; only danstick's pads remain", after, GOOD)
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{y2+12}" font-family="DejaVu Sans">',
       f'<rect width="100%" height="100%" fill="#1e1e1e"/><rect y="{y+4}" width="100%" height="4" fill="#111"/>'] + svg_b + svg_a + ["</svg>"]
open("steam-env.svg", "w").write("\n".join(svg))
subprocess.run(["rsvg-convert", "steam-env.svg", "-o", sys.argv[1]], check=True)
