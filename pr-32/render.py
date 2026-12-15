"""Before/after of the Xbox Series pad, drawn from the repo's own SVGs."""
import re, sys
root = sys.argv[1]
NEW = {"leftstick": "L3", "rightstick": "R3", "guide": "Xbox", "misc1": "Share"}
BG, INK, MUTED, OLD, HOT = "#16161c", "#ececf2", "#9a9aad", "#5fb3d9", "#ff9f43"

def pad(name, x, y, title, sub, highlight):
    s = open(f"{root}/src/ui/assets/controllers/{name}.svg").read()
    vb = re.search(r'viewBox="([^"]+)"', s).group(1)
    body = s[s.index(">", s.index("<svg")) + 1 : s.rindex("</svg>")]
    body = re.sub(r"<!--.*?-->", "", body, flags=re.S)
    cfg = open(f"{root}/config/controllers/{name}.yaml").read()
    controls, _, aliases = cfg.split("controls:")[1].partition("anchors:")
    walked = set(re.findall(r"^  ([a-z_0-9]+):", controls, flags=re.M))
    alias = dict(re.findall(r"^  ([a-z_0-9]+): (\S+)", aliases, flags=re.M))
    n = len(walked)
    walked = {alias.get(c, c) for c in walked}
    marks = []
    for cid, cx, cy in re.findall(r'id="anchor-([^"]+)" cx="([\d.]+)" cy="([\d.]+)"', s):
        cx, cy = float(cx), float(cy)
        if cid not in walked:
            continue
        if highlight and cid in NEW:
            marks.append(f'<circle cx="{cx}" cy="{cy}" r="11" fill="{HOT}" stroke="{BG}" stroke-width="3"/>')
            dy = {"guide": -34, "misc1": 40, "leftstick": 0, "rightstick": 0}[cid]
            dx = {"leftstick": -78, "rightstick": 80}.get(cid, 0)
            ly = cy + dy if dy else cy + 6
            marks.append(f'<rect x="{cx+dx-34}" y="{ly-19}" width="68" height="28" rx="8" fill="{HOT}"/>'
                         f'<text x="{cx+dx}" y="{ly+1}" fill="{BG}" font-size="18" font-weight="700" text-anchor="middle">{NEW[cid]}</text>')
        else:
            marks.append(f'<circle cx="{cx}" cy="{cy}" r="7" fill="{OLD}" stroke="{BG}" stroke-width="2.5"/>')
    return (f'<text x="{x+20}" y="{y+34}" fill="{INK}" font-size="26" font-weight="700">{title}</text>'
            f'<text x="{x+20}" y="{y+62}" fill="{MUTED}" font-size="17">{sub.format(n=n)}</text>'
            f'<svg x="{x}" y="{y+70}" width="850" height="420" viewBox="{vb}">{body}<g>{"".join(marks)}</g></svg>')

W, H = 1760, 540
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans, sans-serif">',
       f'<rect width="{W}" height="{H}" fill="{BG}"/>',
       pad("generic", 20, 0, "Before: GTA VI used the generic pad",
           "walks {n} controls · L3, R3, Xbox, Share could not be walked or bound", False),
       pad("xboxseries", 890, 0, "After: its own Xbox Series pad",
           "all {n} controls walkable, rebindable, labelled · new ones in orange", True),
       f'<line x1="880" y1="30" x2="880" y2="{H-30}" stroke="#2e2e38" stroke-width="2"/>',
       f'<circle cx="40" cy="{H-28}" r="7" fill="{OLD}"/><text x="56" y="{H-22}" fill="{MUTED}" font-size="16">a control the overlay walks and labels</text>',
       f'<circle cx="440" cy="{H-28}" r="9" fill="{HOT}"/><text x="456" y="{H-22}" fill="{MUTED}" font-size="16">new in danstick#3 + GOTG#32</text>',
       "</svg>"]
open(sys.argv[2], "w").write("".join(out))
