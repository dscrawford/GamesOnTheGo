"""Before/after of the PS4 pad: master walks the generic layout, this PR walks danstick's ps4 layout."""
import json, re, sys
svg, before_yaml, after_yaml, out = sys.argv[1:5]
NEW = {"leftstick": "L3", "rightstick": "R3", "guide": "PS", "touchpad": "Touchpad", "misc1": "Mute"}
LABEL_AT = {"leftstick": (-62, 0), "rightstick": (62, 0), "guide": (0, -30), "touchpad": (0, -30), "misc1": (0, 34)}
BG, INK, MUTED, OLD, HOT, GHOST = "#16161c", "#ececf2", "#9a9aad", "#5fb3d9", "#ff9f43", "#8a8a9c"
PW, PH = 860, 470

def walked_of(yaml_text):
    controls, _, aliases = yaml_text.split("controls:")[1].partition("anchors:")
    names = re.findall(r"^  ([a-z_0-9]+):", controls, flags=re.M)
    alias = dict(re.findall(r"^  ([a-z_0-9]+): (\S+)", aliases, flags=re.M))
    return len(names), {alias.get(c, c) for c in names}

def panel(x, svg_path, title, sub, walked, mode):
    s = open(svg_path).read()
    vb = re.search(r'viewBox="([^"]+)"', s).group(1)
    body = s[s.index(">", s.index("<svg")) + 1 : s.rindex("</svg>")]
    body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
    marks = []
    for cid, cx, cy in re.findall(r'id="anchor-([^"]+)" cx="([\d.]+)" cy="([\d.]+)"', s):
        cx, cy = float(cx), float(cy)
        if cid in NEW and mode != "before":
            hot = mode == "danstick" and cid in walked
            col = HOT if hot else GHOST
            if hot:
                marks.append(f'<circle cx="{cx}" cy="{cy}" r="10" fill="{HOT}" stroke="{BG}" stroke-width="3"/>')
            else:
                marks.append(f'<circle cx="{cx}" cy="{cy}" r="9" fill="none" stroke="{GHOST}" stroke-width="3" stroke-dasharray="4 3"/>')
            dx, dy = LABEL_AT[cid]
            w = 16 + 11 * len(NEW[cid])
            lx, ly = cx + dx, cy + dy
            fill = HOT if hot else "none"
            marks.append(f'<rect x="{lx-w/2}" y="{ly-15}" width="{w}" height="26" rx="7" fill="{fill}" stroke="{col}" stroke-width="2"/>'
                         f'<text x="{lx}" y="{ly+4}" fill="{BG if hot else GHOST}" font-size="16" font-weight="700" text-anchor="middle">{NEW[cid]}</text>')
        elif cid in walked:
            marks.append(f'<circle cx="{cx}" cy="{cy}" r="7" fill="{OLD}" stroke="{BG}" stroke-width="2.5"/>')
    return (f'<text x="{x+20}" y="36" fill="{INK}" font-size="24" font-weight="700">{title}</text>'
            f'<text x="{x+20}" y="62" fill="{MUTED}" font-size="16">{sub}</text>'
            f'<svg x="{x}" y="76" width="{PW}" height="{PH-90}" viewBox="{vb}">{body}<g>{"".join(marks)}</g></svg>')

nb, wb = walked_of(open(before_yaml).read())
na, wa = walked_of(open(after_yaml).read())
layout = lambda y: re.search(r"^layout: (\S+)", open(y).read(), flags=re.M).group(1)
new = sorted(set(NEW) & (wa - wb))
W, H = PW * 2 + 30, PH + 40
out_svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans, sans-serif">',
    f'<rect width="{W}" height="{H}" fill="{BG}"/>',
    panel(10, svg, f"Before: layout: {layout(before_yaml)}", f"{nb} controls walked · {len(set(NEW) - wb)} drawn but not walked (dashed)", wb, "gotg"),
    panel(PW + 20, svg, f"After: layout: {layout(after_yaml)}", f"{na} controls walked · {len(new)} new in orange", wa, "danstick"),
    f'<line x1="{PW+15}" y1="20" x2="{PW+15}" y2="{H-50}" stroke="#2e2e38" stroke-width="2"/>',
    f'<circle cx="40" cy="{H-24}" r="7" fill="{OLD}"/><text x="56" y="{H-18}" fill="{MUTED}" font-size="16">walked and labelled by the overlay</text>',
    f'<circle cx="400" cy="{H-24}" r="8" fill="none" stroke="{GHOST}" stroke-width="3" stroke-dasharray="4 3"/><text x="416" y="{H-18}" fill="{MUTED}" font-size="16">drawn, not walked</text>',
    f'<circle cx="640" cy="{H-24}" r="9" fill="{HOT}"/><text x="656" y="{H-18}" fill="{MUTED}" font-size="16">newly walked with this PR</text>',
    "</svg>"]
open(out, "w").write("".join(out_svg))
