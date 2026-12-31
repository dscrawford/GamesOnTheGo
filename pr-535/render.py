"""Before/after PNG of what a Steam-launched game's environment holds (PR 535)."""
import html, subprocess, sys
def panel(title, legend, lines, x, w, colour):
    out = [f'<rect x="{x}" y="0" width="{w}" height="100%" fill="#1e1e1e"/>',
           f'<text x="{x+16}" y="34" font-size="22" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="{x+16}" y="60" font-size="14" fill="#aaa">{html.escape(legend)}</text>']
    for i, line in enumerate(lines):
        fill = "#e6e6e6"
        if line.startswith("$"):
            out.append(f'<text x="{x+16}" y="{100+i*24}" font-size="15" font-family="DejaVu Sans Mono" fill="#9da5b4">{html.escape(line)}</text>')
            continue
        if "(unset)" in line and "IGNORE" in line or "PROTON" in line and "unset" in line or "=1" in line and "ALLOW" in line or "/tmp/vgp" in line:
            fill = "#ff7b72"
        if "0x28de/0x11ff" in line or "PROTON_DISABLE_HIDRAW=1" in line or "no Steam virtual pad" in line or ("ALLOW" in line and "(unset)" in line) or ("Info=(unset)" in line):
            fill = "#7ee787"
        out.append(f'<text x="{x+16}" y="{100+i*24}" font-size="15" font-family="DejaVu Sans Mono" fill="{fill}">{html.escape(line)}</text>')
    return out
before = open("before.txt").read().splitlines(); after = open("after.txt").read().splitlines()
import textwrap
wrap = lambda ls: [s for l in ls for s in (textwrap.wrap(l, 95, subsequent_indent="      ") or [""])]
before, after = wrap(before), wrap(after)
w, h = 980, 100 + 24 * max(len(before), len(after)) + 20
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*w+10}" height="{h}" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="#111"/>']
svg += panel("Before: development", "A game from Steam keeps Steam's 11ff hint; winebus may open hidraw", before, 0, w, "#ff7b72")
svg += panel("After: this PR", "Red: lets Steam Input's pad or hidraw in. Green: keeps them out", after, w + 10, w, "#7ee787")
svg.append("</svg>")
open("steam-env.svg", "w").write("\n".join(svg))
subprocess.run(["rsvg-convert", "steam-env.svg", "-o", sys.argv[1]], check=True)
