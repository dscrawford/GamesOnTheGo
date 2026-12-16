"""Before/after of /stream/play/desk for PR 44: master vs feat/stream-browser, real service runs."""
import base64, html, json, sys, textwrap
from pathlib import Path
here = Path(__file__).parent
before, after = (here / "shot-18001.png").read_bytes(), (here / "shot-18002.png").read_bytes()
relay = (here / "relay.txt").read_text().splitlines()
err, code = json.loads(relay[0])["error"], relay[1]
b64 = lambda b: base64.b64encode(b).decode()
W, H, S = 1280, 720, 0.5
w, h = int(W * S), int(H * S)
lines = textwrap.wrap(err, 110)
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{2*w+60}" height="{h+190+18*len(lines)}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#fff"/>
<text x="20" y="32" font-size="20" font-weight="bold">Before: GET /stream/play/desk on master</text>
<text x="{w+40}" y="32" font-size="20" font-weight="bold">After: the same URL on feat/stream-browser</text>
<image x="20" y="48" width="{w}" height="{h}" href="data:image/png;base64,{b64(before)}"/>
<image x="{w+40}" y="48" width="{w}" height="{h}" href="data:image/png;base64,{b64(after)}"/>
<rect x="20" y="48" width="{w}" height="{h}" fill="none" stroke="#999"/>
<rect x="{w+40}" y="48" width="{w}" height="{h}" fill="none" stroke="#999"/>
<text x="20" y="{h+76}" font-size="14" fill="#444">Legend: left, no page (the service wants a token); right, the play page for alice's registered host "desk", served without a token.</text>
<text x="20" y="{h+108}" font-size="15" font-weight="bold">After, pressing Play while the desktop's gate is closed: POST /stream/play/desk/webrtc → {html.escape(code)}</text>
''' + "".join(f'<text x="20" y="{h+132+18*i}" font-size="13" font-family="DejaVu Sans Mono" fill="#a22">{html.escape(l)}</text>' for i, l in enumerate(lines)) + "</svg>"
(here / "stream-play.svg").write_text(svg)
