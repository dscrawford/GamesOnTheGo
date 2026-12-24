"""Before/after terminal capture of Party Board under GOTG's launch env (PR #290)."""
import json, re, sys
from xml.sax.saxutils import escape
KEY = re.compile(r'FATAL|ERROR \| aurora::window|signal|GMPE01|ARAM|Aurora initializing|surface format|^exit:')
def lines(log):
    return [l.rstrip() for l in open(log) if KEY.search(l) and 'mesa_shader' not in l]
def bg(cfg):
    try: return json.load(open(cfg))["game.allowBackgroundInput"]
    except Exception: return True  # the preLaunch on development always wrote true
panels = [("Before: development — aborts at window init", "before.log", True, "#c0392b"),
          ("After: PR #290 — boots the disc, past ARAM init", "after.log", bg("after.json"), "#27ae60")]
W, LH, y = 1180, 18, 0
out = []
for title, log, b, col in panels:
    ls = ["$ SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1 partyboard --disc-image MP4.nkit.iso",
          f'  config.json: "game.allowBackgroundInput": {str(b).lower()}'] + lines(log)
    h = 40 + LH * len(ls) + 16
    out.append(f'<rect x="10" y="{y+10}" width="{W-20}" height="{h}" rx="6" fill="#1e1e1e" stroke="{col}" stroke-width="3"/>')
    out.append(f'<text x="24" y="{y+34}" fill="{col}" font-size="16" font-weight="bold">{escape(title)}</text>')
    for i, l in enumerate(ls):
        c = "#ff6b6b" if re.search('FATAL|ERROR|signal', l) else "#7ee787" if re.search('GMPE01|ARAM', l) else "#ddd"
        out.append(f'<text x="24" y="{y+58+i*LH}" fill="{c}" font-size="13" xml:space="preserve">{escape(l[:150])}</text>')
    y += h + 14
leg = "Legend: same launch env (danstick's SDL var set), qemu -cpu max + lavapipe in the sandbox; lines filtered from the real logs. exit 124 = timeout, still running."
out.append(f'<text x="14" y="{y+16}" fill="#333" font-size="13">{escape(leg)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y+30}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#f4f4f4"/>{"".join(out)}</svg>'
open("partyboard-launch.svg", "w").write(svg)
