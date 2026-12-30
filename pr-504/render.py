"""Before/after of DKR-R's pad bindings on GOTG's generic pad, read from the ini files."""
import re, sys, subprocess
svg_path, before_ini, after_ini, out = sys.argv[1:5]
svg = open(svg_path).read()
anchors = {m[0]: (float(m[1]), float(m[2])) for m in re.findall(r'id="anchor-([a-z_]+)" cx="([\d.]+)" cy="([\d.]+)"', svg)}
BUTTONS = ["a", "b", "x", "y", "back", "guide", "start", "leftstick", "rightstick", "leftshoulder",
           "rightshoulder", "dpup", "dpdown", "dpleft", "dpright"]
AXES = ["leftstick", "leftstick", "rightstick", "rightstick", "lefttrigger", "righttrigger"]
def anchor(n):
    n = int(n)
    if 0 <= n < len(BUTTONS):
        return BUTTONS[n]
    if n >= 1000:
        return AXES[(n - 1000) // 2]
    return None
N64 = {"a": "A", "b": "B", "z": "Z", "start": "Start", "l": "L", "r": "R"}
SHORT = {"toggle_overlay": "DKR-R menu", "quick_restart": "quick restart", "recenter_gyro": "gyro recentre"}
def read(path):
    kv = dict(re.findall(r"^([^=\n]+)=(.*)$", open(path).read(), re.M))
    labels = {}
    for act, name in N64.items():
        for k in (f"player1.controller_binding.{act}", f"player1.controller_binding_secondary.{act}"):
            a = anchor(kv.get(k, "-1"))
            if a:
                labels.setdefault(a, []).append(f"N64 {name}")
    for s, name in SHORT.items():
        p, q = anchor(kv.get(f"shortcut.{s}.controller_primary", "-1")), anchor(kv.get(f"shortcut.{s}.controller_secondary", "-1"))
        if p:
            chord = name + (f" (with {q})" if q else "")
            labels.setdefault(p, []).append(chord)
            if q:
                labels.setdefault(q, []).append(f"{name} (with {p})")
    if kv.get("sdk2_tools_chord", "1") == "1":
        labels.setdefault("back", []).append("SDK tools (with y)")
        labels.setdefault("y", []).append("SDK tools (with back)")
    return labels
before, after = read(before_ini), read(after_ini)
inner = svg.split(">", 2)[2].rsplit("</svg>", 1)[0] if svg.startswith("<?xml") else svg
inner = re.sub(r"<\?xml.*?\?>|<!--.*?-->", "", svg, flags=re.S)
inner = re.sub(r"^\s*<svg[^>]*>|</svg>\s*$", "", inner.strip(), flags=re.S)
W, H = 1052, 722
def panel(labels, other, title, ox):
    parts = [f'<g transform="translate({ox},70)"><g opacity="0.35">{inner}</g>']
    cursor = {"L": -1e9, "R": -1e9}
    for a, texts in sorted(labels.items(), key=lambda kv: anchors[kv[0]][1]):
        x, y = anchors[a]
        changed = sorted(texts) != sorted(other.get(a, []))
        col = "#d1495b" if changed else "#333"
        parts.append(f'<circle cx="{x}" cy="{y}" r="16" fill="{col}"/>')
        left = x < W / 2
        side = "L" if left else "R"
        ty = max(y, cursor[side])
        cursor[side] = ty + 32 * len(texts) + 6
        tx = -20 if left else W + 20
        parts.append(f'<line x1="{x}" y1="{y}" x2="{tx + (10 if left else -10)}" y2="{ty}" stroke="{col}" stroke-width="2"/>')
        for i, t in enumerate(texts):
            parts.append(f'<text x="{tx}" y="{ty + 8 + 32*i}" font-size="24" font-family="DejaVu Sans" fill="{col}" text-anchor="{"end" if left else "start"}">{a}: {t}</text>')
    gone = sorted(set(other) - set(labels))
    parts.append(f'<text x="{W/2}" y="-25" font-size="34" font-weight="bold" font-family="DejaVu Sans" text-anchor="middle">{title}</text></g>')
    return "".join(parts)
PW = W + 1000
doc = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{PW*2}" height="{H+170}"><rect width="100%" height="100%" fill="white"/>'
       + panel(before, after, "Before: DKR-R 1.0.25's own defaults", 500)
       + panel(after, before, "After: what GOTG seeds", PW + 500)
       + f'<text x="40" y="{H+150}" font-size="24" font-family="DejaVu Sans" fill="#555">Player 1, read from dkr-port-settings.ini before and after dkr-r-controls.sh (N64 buttons and the port\'s pad shortcuts; camera extras left out). Red: changed. Shortcut chords need both buttons held.</text></svg>')
open(out + ".svg", "w").write(doc)
subprocess.run(["rsvg-convert", "-o", out, out + ".svg"], check=True)
