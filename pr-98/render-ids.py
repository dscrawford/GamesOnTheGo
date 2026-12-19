"""Before/after: the Wolf client id each launch of picker -> game -> game -> game gets, from the bridge's own code."""
import html, sys, time
sys.path.insert(0, sys.argv[1])
import gotg_stream_bridge as b
ids = {u: str(100 + n) for n, u in enumerate(b.GAME_USERS, 1)}
PICKER_ID = "9353898261845063318"
steps = ["picker", "game A", "game B", "game C"]
before = [(s, PICKER_ID) for s in steps]
after, live, used = [], {PICKER_ID}, {}
for n, s in enumerate(steps):
    if s == "picker":
        after.append((s, PICKER_ID)); continue
    user, _ = b.choose_identity(list(b.GAME_USERS), ids, used, live)
    used[user] = n
    live = {ids[user]}  # the bridge ends its other sessions on a game launch
    after.append((f"{s} ({user})", ids[user]))
def col(x, title, legend, rows, colour):
    out = [f'<text x="{x}" y="34" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>',
           f'<text x="{x}" y="58" font-size="13" fill="#9aa">{html.escape(legend)}</text>']
    seen = set()
    for i, (s, cid) in enumerate(rows):
        y = 95 + i * 40
        clash = cid in seen
        seen.add(cid)
        fill = "#5a2a2a" if clash else "#23303a"
        out.append(f'<rect x="{x}" y="{y-22}" width="600" height="32" rx="5" fill="{fill}"/>')
        out.append(f'<text x="{x+12}" y="{y}" font-size="15" fill="#eee">{i+1}. {html.escape(s)}</text>')
        out.append(f'<text x="{x+588}" y="{y}" font-size="15" fill="#eee" text-anchor="end">Wolf id {cid}{"  (reused)" if clash else ""}</text>')
    return out
svg = ['<svg xmlns="http://www.w3.org/2000/svg" width="1300" height="290" font-family="DejaVu Sans Mono">', '<rect width="1300" height="290" fill="#16181c"/>']
svg += col(20, "Before: one Moonlight client", "every launch reuses the id whose old session Wolf is tearing down (red)", before, "#ff6b6b")
svg += col(680, "After: clients of its own for games", "each game launch takes a free client: a new id, nothing inherited", after, "#6bdc8b")
svg.append("</svg>")
open("pr98-ids.svg", "w").write("\n".join(svg))
