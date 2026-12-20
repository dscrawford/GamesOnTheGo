"""Before/after of the controls each pad walks, drawn on its real artwork."""
import base64, re, subprocess, sys, yaml

repo, base, out = sys.argv[1], sys.argv[2], sys.argv[3]
PADS = ["ps2", "switch", "wiiu"]


def show(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"],
                          capture_output=True, text=True, check=True).stdout


def marked(rev, pad, old):
    cfg = yaml.safe_load(show(rev, f"config/controllers/{pad}.yaml"))
    svg = show(rev, f"src/ui/assets/controllers/{cfg['artwork']}.svg")
    circles = {m[0]: (float(m[1]), float(m[2])) for m in re.findall(
        r'<circle id="anchor-([^"]+)" cx="([\d.]+)" cy="([\d.]+)"', svg)}
    vb = [float(v) for v in re.search(r'viewBox="([^"]+)"', svg)[1].split()]
    r = vb[2] / 80
    dots, drawn, new = [], 0, 0
    aliases = cfg.get("anchors") or {}
    for ctl in cfg["controls"]:
        at = circles.get(aliases.get(ctl, ctl))
        if not at:
            continue
        drawn += 1
        fresh = ctl not in old
        new += fresh
        dots.append(f'<circle cx="{at[0]}" cy="{at[1]}" r="{r * (1.3 if fresh else 1)}" '
                    f'fill="{"#e8590c" if fresh else "#1971c2"}" stroke="white" stroke-width="{r/3}"/>')
    svg = svg.replace("</svg>", "".join(dots) + "</svg>")
    return cfg, svg, vb, drawn, new


W, H, PAD = 520, 340, 30
parts, y = [], 100
for pad in PADS:
    before_cfg = yaml.safe_load(show(base, f"config/controllers/{pad}.yaml"))
    rows = []
    for col, rev in enumerate([base, "HEAD"]):
        old = set(before_cfg["controls"]) if rev == "HEAD" else set(before_cfg["controls"])
        cfg, svg, vb, drawn, new = marked(rev, pad, old)
        x = PAD + col * (W + PAD)
        uri = "data:image/svg+xml;base64," + base64.b64encode(svg.encode()).decode()
        tag = "Before" if col == 0 else "After"
        n = len(cfg["controls"])
        extra = f", {new} new (orange)" if new else ""
        parts.append(f'<text x="{x}" y="{y}" font-size="20" font-weight="bold">{tag}: {cfg["label"]} '
                     f'({cfg["artwork"]}.svg)</text>')
        parts.append(f'<text x="{x}" y="{y + 22}" font-size="15" fill="#444">walks {n} controls, '
                     f'{drawn} marked on the drawing{extra}</text>')
        parts.append(f'<image x="{x}" y="{y + 32}" width="{W}" height="{H}" href="{uri}" '
                     f'preserveAspectRatio="xMidYMid meet"/>')
        if col == 1:
            added = [c for c in cfg["controls"] if c not in old]
            for i in range(0, len(added), 5):
                parts.append(f'<text x="{x}" y="{y + H + 50 + 18 * (i // 5)}" font-size="14" '
                             f'fill="#e8590c">+ {", ".join(added[i:i + 5])}</text>')
    y += H + 100
total_w, total_h = 2 * W + 3 * PAD, y
head = (f'<text x="{PAD}" y="34" font-size="24" font-weight="bold">Bindable controls per pad, '
        f'{base[:7]} vs this PR</text><text x="{PAD}" y="56" font-size="15" fill="#444">'
        'Blue: walked and drawn before. Orange: newly walked. Counts from config/controllers/*.yaml '
        'and SVG anchors.</text>')
doc = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{total_w}" height="{total_h}" '
       f'font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>{head}{"".join(parts)}</svg>')
open(out, "w").write(doc)
