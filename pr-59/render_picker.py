"""Before / after for #59: the picker's own trace and environment, each from that commit's build."""
import base64, html, json
def first(path, kind):
    for line in open(path):
        row = json.loads(line)
        if row.get("kind") == kind:
            return row
def t(x, y, s, fill="#222", size=13, mono=True, bold=False):
    f = ' font-family="DejaVu Sans Mono"' if mono else ""
    w = ' font-weight="bold"' if bold else ""
    return f'<text x="{x}" y="{y}" font-size="{size}"{f}{w} fill="{fill}">{html.escape(s)}</text>'
mx, bx = first("nest/noglx-master.out.trace", "display"), first("nest/noglx.out.trace", "display")
mw, bw = first("nest/pick-x11.png.trace", "display"), first("nest/pick-wl.png.trace", "display")
menv, benv = open("nest/pick-x11.png.env").read().strip(), open("nest/pick-wl.png.env").read().strip()
red, green = "#b3261e", "#1b7f3b"
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1320" height="660" font-family="DejaVu Sans">', '<rect width="100%" height="100%" fill="#fff"/>']
svg.append(t(10, 28, "Before: master (5acb6fe, #57)", red, 17, False, True))
svg.append(t(670, 28, "After: fix/stream-host-picker-renderer (#59)", green, 17, False, True))
rows = [
    ("Inside the nested cage, the picker's environment:", menv, benv),
    ("...and the SDL driver it took:", f'driver: {mw["driver"]}', f'driver: {bw["driver"]}'),
    ("On an X server with no GLX (Xvfb -extension GLX):", f'renderer: {mx["renderer"]}  (accelerated asked for)', f'renderer: {bx["renderer"]}'),
]
y = 64
for label, before, after in rows:
    svg.append(t(10, y, label, "#444", 13, False)); svg.append(t(670, y, label, "#444", 13, False))
    svg.append(t(10, y + 20, before, red)); svg.append(t(670, y + 20, after, green))
    y += 56
svg.append(t(10, y, "On node3 (Wolf's log, 20:06 UTC), that ended every stream:", "#444", 13, False))
for i, l in enumerate(['Xlib:  extension "GLX" missing on display ":0".', "Fatal Python error: pygame_parachute: Segmentation Fault", '  File ".../gotg_ui/display.py", line 199 in _renderer', "WARN | Process exited with code: 134"]):
    svg.append(t(10, y + 20 + i * 18, l, red, 12.5))
img = base64.b64encode(open("nest/pick-wl.png", "rb").read()).decode()
svg.append(t(670, y, "The real picker on Wayland in the nested cage, the overlay over it:", "#444", 13, False))
svg.append(f'<image x="670" y="{y + 10}" width="400" height="250" href="data:image/png;base64,{img}"/>')
svg.append(f'<rect x="670" y="{y + 10}" width="400" height="250" fill="none" stroke="#888"/>')
svg.append(t(10, 645, "Legend: each line is read from that build's own GOTG_UI_TRACE and environment; red = what crashed or would on node3, green = the fix. Screenshot: grim of the sway standing in for Wolf.", "#444", 12, False))
open("picker.svg", "w").write("\n".join(svg + ["</svg>"]))
