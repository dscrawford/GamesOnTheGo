"""Render KubeServer's config/GOTG/stream.yaml image lines on master vs the PR branch as kube.svg."""
import html, subprocess
def lines(ref):
    text = subprocess.run(["git", "-C", "/workspace/KubeServer", "show", f"{ref}:config/GOTG/stream.yaml"],
                          capture_output=True, text=True, check=True).stdout
    return [f"{n:>4}  {l.strip()}" for n, l in enumerate(text.splitlines(), 1) if "gotg-stream-host@sha256" in l]
before, after = lines("master"), lines("gotg/stream-host-first-run")
LH, CW, PAD = 18, 7.2, 16
w = max(len(l) for l in before + after) * CW + 2 * PAD
H = 40 + 2 * (len(before) * LH + 60) + 30
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w + 2*PAD}" height="{H}" font-family="DejaVu Sans Mono">',
       '<rect width="100%" height="100%" fill="#fff"/>']
y = 30
for title, ls, colour, fg in (("Before: master pins the image of the 2026-12-17 run", before, "#b3261e", "#f48771"),
                              ("After: GamesOnTheGo #52's image (0.1.1-ee72ad5)", after, "#1b7f3b", "#89d185")):
    svg.append(f'<text x="{PAD}" y="{y}" font-size="15" font-weight="bold" fill="{colour}">{html.escape(title)} ({len(ls)} lines)</text>')
    svg.append(f'<rect x="{PAD}" y="{y+10}" width="{w}" height="{len(ls)*LH+16}" rx="6" fill="#1e1e1e"/>')
    for i, l in enumerate(ls):
        svg.append(f'<text x="{2*PAD}" y="{y+30+i*LH}" font-size="12.5" fill="{fg}" xml:space="preserve">{html.escape(l)}</text>')
    y += len(ls) * LH + 70
svg.append(f'<text x="{PAD}" y="{H-12}" font-size="12" fill="#444">Legend: every line of config/GOTG/stream.yaml naming gotg-stream-host (seed, inputs, beat), with its line number, read from each branch.</text>')
open("kube.svg", "w").write("\n".join(svg + ["</svg>"]))
