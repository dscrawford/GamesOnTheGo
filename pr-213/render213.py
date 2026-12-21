"""PR #213 before/after: where RetroArch's save lands, from real headless runs on env-n64's gotg.cfg."""
import re, sys
from html import escape
before_log, after_log, before_cfg, after_cfg = sys.argv[1:5]
def states(path):
    return [re.sub(r'"/workspace/exp/state/', '"', l.strip().replace("[INFO] ", "")) for l in open(path) if "[State]" in l]
def slot_lines(path):
    return [l.strip() for l in open(path) if re.match(r'(state_slot|input_(save|load)_state|input_state_slot_(in|de)crease|savestate_auto_index) ', l)]
cols = [
  ("Before (master 4403e4d): overlay slot 1 = F2", ["gotg.cfg:"] + ["  " + l for l in slot_lines(before_cfg)] + ["", "RetroArch log after the overlay's F2:"] + ["  " + l for l in states(before_log)] + ["", "Overlay lists states/{game}.state1: empty."], "#c0392b"),
  ("After (PR #213): slot N = F7 xN, F2/F4, F6 xN", ["gotg.cfg:"] + ["  " + l for l in slot_lines(after_cfg)] + ["", "RetroArch log: save 1, save 2, load 1, load 2:"] + ["  " + l for l in states(after_log)] + ["", "Each slot is the .stateN the overlay lists."], "#1e8449"),
]
W, lh, pad = 1500, 20, 20
rows = max(len(c[1]) for c in cols)
H = 90 + rows * lh + 50
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#111"/>',
       f'<text x="{pad}" y="32" fill="#fff" font-family="DejaVu Sans" font-size="20" font-weight="bold">PR #213: RetroArch save states land in the slot the overlay lists</text>']
cw = (W - 3 * pad) / 2
for i, (title, lines, color) in enumerate(cols):
    x = pad + i * (cw + pad)
    out.append(f'<rect x="{x}" y="48" width="{cw}" height="{H-80}" fill="#1b1b1b" stroke="{color}" stroke-width="2"/>')
    out.append(f'<text x="{x+10}" y="72" fill="{color}" font-family="DejaVu Sans" font-size="16" font-weight="bold">{escape(title)}</text>')
    for j, l in enumerate(lines):
        out.append(f'<text x="{x+10}" y="{98+j*lh}" fill="#ddd" font-family="DejaVu Sans Mono" font-size="12.5">{escape(l)}</text>')
out.append(f'<text x="{pad}" y="{H-10}" fill="#aaa" font-family="DejaVu Sans" font-size="13">Real RetroArch 1.22 headless on env-n64 gotg.cfg (2048 core). After: the overlay key steps sent as RetroArch commands; the uinput run is test_save_states.py.</text>')
out.append('</svg>')
open("pr213.svg", "w").write("\n".join(out))
