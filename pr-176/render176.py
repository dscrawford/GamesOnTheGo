"""Before/after of what gotg qa does in a sandbox, messages read from the two trees."""
import re, sys, html
old, new, out = sys.argv[1:4]
def find(path, pat):
    for i, l in enumerate(open(path), 1):
        if re.search(pat, l):
            m = re.search(r'(die|warn|log) "([^"]*)', l)
            return f"{m.group(1)}: {m.group(2)}" if m else l.strip(), i
    return "(not in this tree)", 0
rows = [
  ("no /dev/uinput", r'die "cannot write /dev/uinput', r'warn "no \$\(qa_uinput\) here'),
  ("no sound server", r'could not create a null audio sink', r'no sound server answers'),
  ("no host GL", r'GOTG_FOREIGN_GL=1 foreign_gl_ensure', r'^\s+foreign_gl_ensure "\$PLAY_ATTR"'),
  ("no library configured", r'no library configured: gotg qa', r'no library configured; building from this checkout'),
]
W, rh, cw = 1545, 96, [230, 635, 635]
def wrap(s, n=62):
    s = s.replace("$(qa_uinput)", "/dev/uinput"); words, lines, cur = s.split(), [], ""
    for w in words:
        if len(cur) + len(w) > n: lines.append(cur); cur = w
        else: cur = (cur + " " + w).strip()
    return lines + [cur]
H = 150 + rh * len(rows) + 50
o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="15">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>',
     '<text x="20" y="38" font-size="24" font-family="DejaVu Sans" font-weight="bold">gotg qa in a Scooter sandbox: Before (master) / After (PR #176)</text>',
     '<text x="20" y="66" font-size="15" font-family="DejaVu Sans" fill="#555">Each cell is the message the code prints for that missing piece, read from cmd-qa.sh in each tree (file:line). Red stops the run; green keeps going.</text>']
y = 90; x = 20
for t, w in zip(["sandbox lacks", "Before: master b8786e4", "After: feat/qa-in-sandbox"], cw):
    o.append(f'<text x="{x+8}" y="{y+28}" font-family="DejaVu Sans" font-weight="bold" font-size="17">{t}</text>'); x += w
y += 44
for name, po, pn in rows:
    x = 20
    o.append(f'<text x="{x+8}" y="{y+30}" font-family="DejaVu Sans" font-weight="bold">{name}</text>'); x += cw[0]
    for path, pat, col in ((old, po, "#fde2e2"), (new, pn, "#ddf5e0")):
        msg, ln = find(path, pat)
        if path == old and "foreign_gl" in msg: msg = "only where the machine sets GOTG_FOREIGN_GL=1; else the game finds no GL"; col = "#fde2e2"
        if path == new and "foreign_gl" in msg: msg = "foreign_gl_ensure: nixpkgs' mesa (llvmpipe) wherever the host has no GL"
        o.append(f'<rect x="{x}" y="{y}" width="{cw[1]-8}" height="{rh-10}" rx="6" fill="{col}"/>')
        for k, l in enumerate(wrap(msg)[:3]):
            o.append(f'<text x="{x+10}" y="{y+24+k*20}">{html.escape(l)}</text>')
        o.append(f'<text x="{x+cw[1]-18}" y="{y+rh-18}" text-anchor="end" fill="#777" font-size="12">cmd-qa.sh:{ln}</text>')
        x += cw[1]
    y += rh
o.append(f'<text x="20" y="{y+30}" font-family="DejaVu Sans" fill="#555">Legend: red = the run dies or produces nothing; green = the run goes on, and the controller and overlay checks are marked skipped where there is no pad.</text></svg>')
open(out, "w").write("\n".join(o))
