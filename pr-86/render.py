"""PR #86 before/after: docs/diagrams/ui-design.svg on master and on docs/picker-waits."""
import base64, subprocess, sys
repo = sys.argv[1]
def png(ref, name):
    svg = subprocess.run(["git", "-C", repo, "show", f"{ref}:docs/diagrams/ui-design.svg"], capture_output=True, check=True).stdout
    open(f"{name}.svg", "wb").write(svg)
    subprocess.run(["rsvg-convert", "-w", "760", f"{name}.svg", "-o", f"{name}.png"], check=True)
    return base64.b64encode(open(f"{name}.png", "rb").read()).decode()
b, a = png("origin/master", "before"), png("origin/docs/picker-waits", "after")
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1580" height="800" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#fff"/>
<text x="20" y="36" font-size="22" font-weight="bold">Before: picker execvps into gotg (process replaced)</text>
<text x="810" y="36" font-size="22" font-weight="bold">After: picker spawns gotg and waits; back → grid</text>
<image x="20" y="50" width="760" height="700" xlink:href="data:image/png;base64,{b}"/>
<image x="810" y="50" width="760" height="700" xlink:href="data:image/png;base64,{a}"/>
<text x="20" y="785" font-size="14" fill="#555">Legend: docs/diagrams/ui-design.svg rendered from each branch. Docs only: AGENTS.md, streaming-plan.md and comments change to match; nothing visible in the app changes.</text>
</svg>'''
open("ui-design-before-after.svg", "w").write(svg)
