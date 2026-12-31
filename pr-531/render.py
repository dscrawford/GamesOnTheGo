"""Before/after PUT for nds/eur.bakugan_battle_brawlers as one PNG."""
import html
def block(title, lines, y):
    out = [f'<text x="20" y="{y}" font-size="20" font-weight="bold">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        c = "#b3261e" if "409" in l else "#1b5e20" if "200" in l else "#222"
        out.append(f'<text x="40" y="{y+30+i*24}" font-size="15" fill="{c}" font-family="DejaVu Sans Mono" xml:space="preserve">{html.escape(l)}</text>')
    return "\n".join(out)
b = open("before.txt").read().split("\n")[:3]; a = open("after.txt").read().split("\n")[:3]
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="1250" height="330" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#fff"/>
{block("Before: development 51c51ca2 — torrent pass re-points a games-root row", b, 40)}
{block("After: fix/publish-same-inode — the same inode keeps the stored path", a, 170)}
<text x="20" y="310" font-size="13" fill="#444">The stored path and the torrent are hardlinks of one inode (as in the live catalog.db). Red: refused. Green: accepted.</text>
</svg>'''
open("put.svg", "w").write(svg)
