"""Side by side: /play/ on a touch screen with a pad connected, before and after PR #92 (shots by shots.py)."""
import base64, sys
from pathlib import Path

out = Path(sys.argv[1])
panels = [
    ("before-pad.png", "Before: controller connected", "touch buttons still cover the game"),
    ("after-pad.png", "After: controller connected", "touch buttons hidden"),
    ("after-pad-gone.png", "After: controller disconnected", "touch buttons back; setting unchanged"),
]
W, H, PAD, TOP = 560, 259, 20, 70
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
       f'width="{PAD + len(panels) * (W + PAD)}" height="{TOP + H + 60}" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="#1b1b1b"/>']
for i, (name, title, legend) in enumerate(panels):
    x = PAD + i * (W + PAD)
    data = base64.b64encode((out / name).read_bytes()).decode()
    colour = "#ff8a80" if name.startswith("before") else "#8bd17c"
    svg += [f'<text x="{x}" y="34" fill="{colour}" font-size="20" font-weight="bold">{title}</text>',
            f'<image x="{x}" y="{TOP - 20}" width="{W}" height="{H}" xlink:href="data:image/png;base64,{data}"/>',
            f'<rect x="{x}" y="{TOP - 20}" width="{W}" height="{H}" fill="none" stroke="{colour}" stroke-width="3"/>',
            f'<text x="{x}" y="{TOP + H + 15}" fill="#ddd" font-size="16">{legend}</text>']
svg += [f'<text x="{PAD}" y="{TOP + H + 45}" fill="#999" font-size="13">'
        'Real /play/ page, EmulatorJS 4.2.3 (nestopia), headless Chromium as an 844x390 touch phone; pad via the Gamepad API.</text>',
        '</svg>']
(out / "play-touch-buttons.svg").write_text("\n".join(svg))
