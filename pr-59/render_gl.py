"""Before / after for #59's second round: the picker in a pixman cage with the node's GL, then with mesa in software."""
import base64, html
def t(x, y, s, fill="#222", size=13, mono=True, bold=False):
    f = ' font-family="DejaVu Sans Mono"' if mono else ""
    w = ' font-weight="bold"' if bold else ""
    return f'<text x="{x}" y="{y}" font-size="{size}"{f}{w} fill="{fill}">{html.escape(s)}</text>'
def lines(path):
    return [l for l in open(path).read().splitlines() if l.startswith(("gotg-ui:", "picker exit", "RuntimeError"))]
red, green = "#b3261e", "#1b7f3b"
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1320" height="560" font-family="DejaVu Sans">', '<rect width="100%" height="100%" fill="#fff"/>']
svg.append(t(10, 28, "Before: the node's GL (an empty /run/opengl-driver here)", red, 17, False, True))
svg.append(t(670, 28, "After: GOTG_FOREIGN_GL=1 LIBGL_ALWAYS_SOFTWARE=1", green, 17, False, True))
svg.append(t(10, 58, "The picker's stderr, as Wolf logs it:", "#444", 13, False))
for i, l in enumerate(lines("nest/nogl.png.picker.log")):
    svg.append(t(10, 82 + i * 20, l, red))
svg.append(t(10, 82 + 6 * 20, "node3, the TEST of cc37900: pygame._sdl2.sdl2.error: Parameter 'renderer' is invalid", red, 12.5))
svg.append(t(670, 58, "The picker's stderr, as Wolf logs it:", "#444", 13, False))
for i, l in enumerate(lines("nest/soft.png.picker.log")):
    svg.append(t(670, 82 + i * 20, l, green))
img = base64.b64encode(open("nest/soft.png", "rb").read()).decode()
svg.append(t(670, 140, "What cage showed (grim of the sway standing in for Wolf):", "#444", 13, False))
svg.append(f'<image x="670" y="150" width="512" height="320" href="data:image/png;base64,{img}"/>')
svg.append('<rect x="670" y="150" width="512" height="320" fill="none" stroke="#888"/>')
svg.append(t(10, 520, "Legend: this branch's picker in the session's nested cage (cage -d, WLR_RENDERER=pixman) under a headless sway. Before, /run/opengl-driver exists but holds no GL", "#444", 12, False))
svg.append(t(10, 538, "usable there, as on node3: every renderer and the plain window fail with node3's own error. After, the session's software mesa: driver=wayland, the grid drawn.", "#444", 12, False))
open("gl.svg", "w").write("\n".join(svg + ["</svg>"]))
