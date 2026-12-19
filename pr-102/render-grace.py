"""Before (b52fb9a) / after (dbbc5ea): each heartbeat's busy as the stub registry got it, from scenario.sh's runs."""
import html
def rows(f):
    return [(float(t), b) for t, _, b in (l.partition("\t") for l in open(f).read().splitlines())]
W, X0, S = 1100, 60, 120
def panel(y, title, legend, beats, colour):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="20" y="{y+22}" font-size="13" fill="#9aa">{html.escape(legend)}</text>']
    base = y + 75
    out.append(f'<line x1="{X0}" y1="{base}" x2="{X0+8*S}" y2="{base}" stroke="#556"/>')
    for s in range(9):
        out.append(f'<text x="{X0+s*S}" y="{base+20}" font-size="12" fill="#889" text-anchor="middle">{s}s</text>')
    px = X0 + 2 * S
    out.append(f'<line x1="{px}" y1="{base-30}" x2="{px}" y2="{base+6}" stroke="#e0b050" stroke-dasharray="4,3"/>')
    out.append(f'<text x="{px+4}" y="{base-34}" font-size="12" fill="#e0b050">client leaves (Wolf pauses session 8)</text>')
    for i, (t, b) in enumerate(beats):
        x = X0 + t * S
        out.append(f'<circle cx="{x}" cy="{base}" r="7" fill="{"#ff6b6b" if b else "#6bdc8b"}"/>')
        out.append(f'<text x="{x}" y="{base+40+(i%2)*16}" font-size="12" fill="#ddd" text-anchor="middle">{html.escape(b or "busy empty")}</text>')
    return out
svg = panel(32, "Before: b52fb9a", 'busy stays "streaming" through the 30 s grace: the owner\'s next request gets 409 "cluster is busy"', rows("before.txt"), "#ff6b6b")
svg += panel(200, "After: dbbc5ea (#102)", "every Wolf session has lost its client, so busy goes empty; the owner's launch ends the paused session", rows("after.txt"), "#6bdc8b")
H = 370
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">', f'<rect width="{W}" height="{H}" fill="#16181c"/>', *svg,
       f'<text x="20" y="{H-12}" font-size="11" fill="#778">heartbeat 1 s here (60 s on node3); each dot is one POST /stream/hosts the stub registry recorded (scenario.sh)</text>', "</svg>"]
open("pr102-grace.svg", "w").write("\n".join(svg))
