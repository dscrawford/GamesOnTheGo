"""#64: the three session shapes, drawn from the table in docs/stream-gpu.md on the PR branch."""
import html, subprocess
doc = subprocess.run(["git", "-C", "/workspace/GamesOnTheGo", "show", "docs/stream-gpu:docs/stream-gpu.md"], capture_output=True, text=True, check=True).stdout
rows = [l for l in doc.splitlines() if l.startswith("| **")]
cells = [[c.strip().replace("**", "").replace("`", "") for c in r.strip("|").split("|")] for r in rows]
header = ["", "GPU for the game", "X11 games (Azahar)", "Overlay"]
W, colw, rowh = 1320, [230, 330, 250, 480], 92
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{90 + rowh * len(cells) + 50}" font-family="DejaVu Sans">', '<rect width="100%" height="100%" fill="#fff"/>',
       '<text x="10" y="28" font-size="17" font-weight="bold" fill="#222">A game on the GPU in a cluster session: three shapes (docs/stream-gpu.md)</text>']
def wrap(text, width):
    words, lines, line = text.split(), [], ""
    for w in words:
        if len(line) + len(w) + 1 > width: lines.append(line); line = w
        else: line = (line + " " + w).strip()
    return lines + [line]
x = 10
for i, h in enumerate(header):
    svg.append(f'<text x="{x + 6}" y="62" font-size="13" font-weight="bold" fill="#444">{html.escape(h)}</text>'); x += colw[i]
for r, row in enumerate(cells):
    y = 72 + r * rowh
    good = r == 0
    svg.append(f'<rect x="10" y="{y}" width="{sum(colw)}" height="{rowh - 6}" rx="6" fill="{"#e8f5e9" if good else "#f5f5f5"}" stroke="{"#1b7f3b" if good else "#bbb"}"/>')
    x = 10
    for i in range(4):
        text = row[i]
        for k, line in enumerate(wrap(text, colw[i] // 7.4)[:4]):
            weight = ' font-weight="bold"' if i == 0 else ""
            svg.append(f'<text x="{x + 8}" y="{y + 22 + k * 17}" font-size="12.5"{weight} fill="#222">{html.escape(line)}</text>')
        x += colw[i]
svg.append(f'<text x="10" y="{90 + rowh * len(cells) + 25}" font-size="12" fill="#444">Legend: rows and cells are read from the table on the PR branch; green is the recommended shape. Nothing here is measured on node3 yet except as the doc marks it.</text>')
open("shapes.svg", "w").write("\n".join(svg + ["</svg>"]))
