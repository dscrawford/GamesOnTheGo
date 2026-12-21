"""Render mutants.txt (store|bug|master|PR) as a titled before/after table: mutants_render.py IN OUT.png"""
import html, subprocess, sys
rows = [l.rstrip("\n").split("|") for l in open(sys.argv[1]) if l.strip()]
W, RH, top = 1060, 30, 128
H = top + RH * (len(rows) + 1) + 60
mark = {"caught": ("✔ caught", "#2e7d32"), "missed": ("✘ missed", "#c62828")}
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
     '<rect width="100%" height="100%" fill="#ffffff"/>',
     '<text x="24" y="40" font-size="22" font-weight="bold" fill="#1f2328">One planted bug at a time: who notices?</text>',
     '<text x="24" y="66" font-size="13.5" fill="#57606a">Each row edits one line of src/gotg, runs both suites, then restores it. Row 1 is the unmodified code (both must pass).</text>',
     f'<text x="24" y="{top-10}" font-size="14" font-weight="bold" fill="#57606a">store</text>',
     f'<text x="110" y="{top-10}" font-size="14" font-weight="bold" fill="#57606a">planted bug</text>',
     f'<text x="560" y="{top-10}" font-size="14" font-weight="bold" fill="#c62828">Before: master\'s example tests</text>',
     f'<text x="800" y="{top-10}" font-size="14" font-weight="bold" fill="#2e7d32">After: #226 state machines</text>']
for i, (store, bug, before, after) in enumerate(rows):
    y = top + i * RH
    if i % 2 == 0: s.append(f'<rect x="16" y="{y}" width="{W-32}" height="{RH}" fill="#f6f8fa"/>')
    s.append(f'<text x="24" y="{y+20}" font-size="14" fill="#1f2328">{html.escape(store.strip())}</text>')
    s.append(f'<text x="110" y="{y+20}" font-size="14" fill="#1f2328">{html.escape(bug)}</text>')
    for x, v in ((560, before), (800, after)):
        if store.strip() == "none":
            txt, col = ("✔ passes" if v == "missed" else "✘ fails", "#57606a")
        else:
            txt, col = mark.get(v, (v, "#9a6700"))
        s.append(f'<text x="{x}" y="{y+20}" font-size="14" font-weight="bold" fill="{col}">{txt}</text>')
bugs = [r for r in rows if r[0].strip() != "none"]
y = top + RH * len(rows) + 34
s.append(f'<text x="24" y="{y}" font-size="14.5" fill="#1f2328">Caught: master {sum(r[2]=="caught" for r in bugs)} of {len(bugs)}  ·  #226 {sum(r[3]=="caught" for r in bugs)} of {len(bugs)}</text>')
s.append("</svg>")
svg = sys.argv[2].rsplit(".", 1)[0] + ".svg"; open(svg, "w").write("\n".join(s))
subprocess.run(["rsvg-convert", "-o", sys.argv[2], svg], check=True)
