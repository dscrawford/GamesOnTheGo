"""PR #84 before/after: which crops the overlay grader reads, from qa_overlay_signature."""
import subprocess, sys
W, H, S = 1280, 720, 0.5
crops = subprocess.run(["./regions.sh", sys.argv[1], str(W), str(H)], capture_output=True, text=True).stderr.split()
def rect(g):
    wh, x, y = g.split("+"); w, h = wh.split("x"); return int(x), int(y), int(w), int(h)
card, left, right = map(rect, crops)
def panel(ox, title, boxes, lines, verdict, colour):
    fw, fh = W*S, H*S
    out = [f'<text x="{ox}" y="40" font-size="22" font-weight="bold">{title}</text>',
           f'<rect x="{ox}" y="60" width="{fw}" height="{fh}" fill="url(#game)"/>',
           f'<text x="{ox+fw/2}" y="{60+fh/2}" font-size="14" fill="#fff" text-anchor="middle" opacity=".7">recorded game frame ({W}x{H})</text>']
    for (x, y, w, h), name, c in boxes:
        out.append(f'<rect x="{ox+x*S}" y="{60+y*S}" width="{w*S}" height="{h*S}" fill="none" stroke="{c}" stroke-width="3"/>')
        out.append(f'<text x="{ox+(x+w/2)*S}" y="{60+(y+h)*S+16}" font-size="13" fill="#fff" text-anchor="middle">{name}</text>')
    for i, l in enumerate(lines):
        out.append(f'<text x="{ox}" y="{60+fh+30+i*22}" font-size="15" font-family="DejaVu Sans Mono">{l}</text>')
    out.append(f'<text x="{ox}" y="{60+fh+30+len(lines)*22+10}" font-size="20" font-weight="bold" fill="{colour}">{verdict}</text>')
    return "\n".join(out)
before = panel(20, "Before: card's absolute darkness only", [(card, "card", "#ff4d4d")],
    ["card dark before 0.49, after 0.44", "translucent card never reads dark enough"], "overlay FAIL on the owner\'s capture", "#c62828")
after = panel(20+W*S+60, "After: card change vs. its flanks", [(left, "left", "#4da3ff"), (card, "card", "#ff4d4d"), (right, "right", "#4da3ff")],
    ["ring   = red gained(card) - max gained(flanks)", "dimmed = green fell(card) - mean fell(flanks)", "owner's run on 15af328: ring 0.07, dimmed 0.235"], "overlay PASS (both >= 0.02)", "#2e7d32")
tw = 40 + 2*W*S + 60
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{tw}" height="560" font-family="DejaVu Sans">
<defs><linearGradient id="game" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3a5a7a"/><stop offset="1" stop-color="#2d4a2a"/></linearGradient></defs>
<rect width="100%" height="100%" fill="#fff"/>{before}{after}
<text x="20" y="545" font-size="13" fill="#555">Legend: boxes are the crops qa_overlay_signature reads at {W}x{H} ({crops[0]} card), taken by running qa-analyze.sh; frame is a stand-in.</text>
</svg>'''
open("overlay-grader.svg", "w").write(svg)
