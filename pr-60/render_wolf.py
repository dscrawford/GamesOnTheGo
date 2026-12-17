"""#60: frames from Wolf's own compositor (gst-wayland-display 016b4fc, software), before/after the size fix, and the overlay at each join, timed by file mtime."""
import base64, html, os
def frame_at(d, seconds):
    frames = sorted(os.path.join(d, f) for f in os.listdir(d) if f.endswith(".png"))
    t0 = os.stat(frames[0]).st_mtime
    return min(frames, key=lambda f: abs(os.stat(f).st_mtime - t0 - seconds))
def t(x, y, s, fill="#222", size=13, bold=False):
    return f'<text x="{x}" y="{y}" font-size="{size}"{" font-weight=\"bold\"" if bold else ""} fill="{fill}">{html.escape(s)}</text>'
def img(x, y, path, w=400, h=250):
    data = base64.b64encode(open(path, "rb").read()).decode()
    return f'<image x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{data}"/><rect x="{x}" y="{y}" width="{w}" height="{h}" fill="none" stroke="#888"/>'
red, green = "#b3261e", "#1b7f3b"
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1270" height="640" font-family="DejaVu Sans">', '<rect width="100%" height="100%" fill="#fff"/>']
svg.append(t(10, 26, "Before: cage's output at wlroots' 1280x720", red, 16, True))
svg.append(t(430, 26, "After: wlr-randr to Wolf's 1280x800", green, 16, True))
svg.append(img(10, 36, frame_at("wolfrun/a", 10)))
svg.append(img(430, 36, frame_at("wolfrun/b", 10)))
svg.append(t(850, 26, "Size, as the TEST of 94db5e4 saw it on the Deck", "#444", 13))
svg.append(t(850, 50, "Before: picker pillarboxed, black band below", red, 12.5))
svg.append(t(850, 70, "After: picker fills the stream edge to edge", green, 12.5))
svg.append(t(10, 320, "Overlay in Wolf's output, keeper on (keep2): a pad joins at 4 s and another at 18 s", "#444", 14, True))
for i, (s, label) in enumerate(((3.0, "3.0 s: nothing yet"), (5.8, "5.8 s: first join's badge"), (12.0, "12 s: gone"), (19.8, "19.8 s: second join's badge"))):
    x = 10 + i * 312
    svg.append(img(x, 330, frame_at("wolfrun/keep2", s), 300, 188))
    svg.append(t(x, 536, label, green if "badge" in label else "#444", 12.5))
svg.append(t(10, 600, "Legend: every frame is what Wolf's compositor encoded, with this branch's session layout (nested cage -d, pixman, mesa in software) and QA's stand-in danstick joining twice.", "#444", 12))
svg.append(t(10, 618, "Times are seconds since the first frame, from each PNG's write time.", "#444", 12))
open("wolf.svg", "w").write("\n".join(svg + ["</svg>"]))
