"""Before/after: which button the clone presses for each face button on Sunshine's pad. render_pad.py <pad.svg> <faces.txt> <out.svg>"""
import re, sys
svg_path, faces_path, out = sys.argv[1:]
src = open(svg_path).read()
art = re.search(r'<g id="artwork">.*?</g>', src, re.S).group(0)
anchors = {m[0]: (float(m[1]), float(m[2])) for m in re.findall(r'id="anchor-(\w+)" cx="([\d.]+)" cy="([\d.]+)"', src)}
rows = [l.split()[1:] for l in open(faces_path) if l.startswith("VIZ")]
S, W, H = 0.62, 1100, 754
out_svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{int(W*S*2+60)}" height="{int(H*S+170)}" font-family="DejaVu Sans">',
           '<rect width="100%" height="100%" fill="#fff"/>',
           '<text x="20" y="34" font-size="24" font-weight="bold">danstick#8: Sunshine\'s X-Box Series pad, no capture, each face button pressed</text>',
           '<text x="20" y="60" font-size="15" fill="#555">Arrow: pressed button -&gt; the button danstick\'s clone presses (xbox::Translator, printed by a test run on the branch; before = Faces::Positional, the old reading)</text>']
for i, phase in enumerate(["before", "after"]):
    ox, oy = 20 + i * (W * S + 20), 90
    colour = "#b42318" if phase == "before" else "#067647"
    out_svg.append(f'<text x="{ox}" y="{oy+10}" font-size="20" font-weight="bold" fill="{colour}">{"Before: main" if phase == "before" else "After: fix/xpad-faces"}</text>')
    out_svg.append(f'<g transform="translate({ox},{oy+20}) scale({S})" opacity="0.35">{art}</g>')
    for _, name, code, outcode, clone in (r for r in rows if r[0] == phase):
        sx, sy = anchors[name.lower()]
        tx, ty = anchors[clone]
        px = lambda x, y: (ox + x * S, oy + 20 + y * S)
        (a, b), (c, d) = px(sx, sy), px(tx, ty)
        ok = name.lower() == clone
        col = "#067647" if ok else "#b42318"
        out_svg.append(f'<circle cx="{a}" cy="{b}" r="15" fill="none" stroke="{col}" stroke-width="3"/>')
        out_svg.append(f'<text x="{a-6}" y="{b+6}" font-size="17" font-weight="bold" fill="{col}">{name}</text>')
        if not ok:
            dx, dy = c - a, d - b
            n = (dx * dx + dy * dy) ** 0.5
            qx, qy = (a + c) / 2 - dy / n * 45, (b + d) / 2 + dx / n * 45
            out_svg.append(f'<path d="M{a} {b} Q {qx} {qy} {c} {d}" fill="none" stroke="{col}" stroke-width="3" marker-end="url(#arr)"/>')
    lines = [f"{name} ({code}) -> clone {clone.upper()} ({outcode})" for ph, name, code, outcode, clone in rows if ph == phase]
    for j, l in enumerate(lines):
        out_svg.append(f'<text x="{ox + (j%2)*320}" y="{oy+H*S+45+(j//2)*22}" font-family="DejaVu Sans Mono" font-size="15" fill="{"#067647" if l.split()[0].lower()==l.split()[4].lower() else "#b42318"}">{l}</text>')
out_svg.insert(1, '<defs><marker id="arr" markerWidth="10" markerHeight="10" refX="14" refY="3" orient="auto"><path d="M0,0 L6,3 L0,6 z" fill="#b42318"/></marker></defs>')
out_svg.append("</svg>")
open(out, "w").write("\n".join(out_svg))
