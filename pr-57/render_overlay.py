"""Side by side: the killswitch on a Wolf-shaped compositor (before) and in the session's nested cage (after), with each run's own log."""
import base64, html
def panel(x, title, colour, png, log):
    img = base64.b64encode(open(png, "rb").read()).decode()
    lines = [l for l in open(log).read().splitlines() if "overlay" in l][:2]
    out = [f'<text x="{x}" y="30" font-size="17" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<image x="{x}" y="42" width="640" height="400" href="data:image/png;base64,{img}"/>',
           f'<rect x="{x}" y="42" width="640" height="400" fill="none" stroke="#888"/>']
    for i, l in enumerate(lines):
        out.append(f'<text x="{x}" y="{466 + i*18}" font-size="12.5" font-family="DejaVu Sans Mono" fill="{colour}">{html.escape(l)}</text>')
    return out
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1320" height="550" font-family="DejaVu Sans">', '<rect width="100%" height="100%" fill="#fff"/>']
svg += panel(10, "Before: killswitch on Wolf's kind of compositor", "#b3261e", "nest/before.png", "nest/before.png.overlay.log")
svg += panel(670, "After: the session inside cage, on that compositor", "#1b7f3b", "nest/after.png", "nest/after.png.overlay.log")
svg.append('<text x="10" y="522" font-size="12" fill="#444">Legend: headless (before 1280x720, cage\'s own; after 1280x800), a stand-in picker; QA\'s stand-in danstick has a pad join at 2 s, shot at 3.4 s. Before: cage without Xwayland (no layer-shell, no X11, like Wolf).</text>')
svg.append('<text x="10" y="540" font-size="12" fill="#444">After: sway (pixman) standing in for Wolf, the branch\'s cage nested in it, and this branch\'s gotg-killswitch, drawing its join badge over the picker.</text>')
open("overlay.svg", "w").write("\n".join(svg + ["</svg>"]))
