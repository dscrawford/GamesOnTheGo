"""Before (master 84e395c) / after (#104): the chooser's and the page's first-play text, read from stream.js and game.js."""
import html, re, subprocess, sys
repo = sys.argv[1]
def texts(rev):
    js = subprocess.run(["git", "-C", repo, "show", f"{rev}:src/gotg/service/static/js/stream.js"], capture_output=True, text=True).stdout
    game = subprocess.run(["git", "-C", repo, "show", f"{rev}:src/gotg/service/static/stream/game.js"], capture_output=True, text=True).stdout
    chooser = re.search(r'"installs first", "([^"]+)"', js).group(1)
    page = re.search(r"return `\$\{host\} (is building the game first;[^`]*)`", game).group(1)
    return [f"chooser: cluster  installs first  {chooser}", f"page:    cluster {page}"]
rows = [("Before: master 84e395c (#103)", texts("origin/master"), "#ff6b6b"), ("After: #104", texts("fix/stream-build-wording"), "#6bdc8b")]
svg, y = [], 34
for title, lines, c in rows:
    svg.append(f'<text x="20" y="{y}" font-size="19" font-weight="bold" fill="{c}">{html.escape(title)}</text>'); y += 30
    for l in lines:
        svg.append(f'<text x="20" y="{y}" font-size="14" fill="#ddd" xml:space="preserve">{html.escape(l)}</text>'); y += 24
    y += 16
svg.append(f'<text x="20" y="{y}" font-size="12" fill="#889">node3, #103 test: DK64 first play, never built in the pod, was playing 60 s after the request</text>')
H = y + 18
open("pr104-wording.svg", "w").write("\n".join([f'<svg xmlns="http://www.w3.org/2000/svg" width="860" height="{H}" font-family="DejaVu Sans Mono">', f'<rect width="860" height="{H}" fill="#16181c"/>', *svg, "</svg>"]))
