"""Render KubeServer#174's image-pin diff (diff.txt, from git diff) as a before/after PNG."""
import html, subprocess
rows = [l.rstrip("\n") for l in open("diff.txt")]
before = [l[1:].strip() for l in rows if l.startswith("-")]
after = [l[1:].strip() for l in rows if l.startswith("+")]
names = ["gotg-api (config/GOTG/api.yaml)", "gotg-art-warm CronJob (config/GOTG/art-warm.yaml)"]
W, y = 1120, 50
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="330"><rect width="100%" height="100%" fill="#fff"/>',
       '<text x="10" y="30" font-family="DejaVu Sans" font-size="18" font-weight="bold">KubeServer #174 — image pins: GOTG 65c8ded (art miss ageing)</text>']
for i, name in enumerate(names):
    out.append(f'<text x="10" y="{y+10}" font-family="DejaVu Sans" font-size="14" font-weight="bold">{name}</text>')
    out.append(f'<text x="20" y="{y+34}" font-family="DejaVu Sans Mono" font-size="12" fill="#b42318">Before: {html.escape(before[i])}</text>')
    out.append(f'<text x="20" y="{y+56}" font-family="DejaVu Sans Mono" font-size="12" fill="#067647">After:  {html.escape(after[i])}</text>')
    y += 90
out.append(f'<text x="10" y="{y+10}" font-family="DejaVu Sans" font-size="13">Nothing else changes: CronJob args, gotg-proxy (gotg-library) pin. Merging restarts gotg-api and gotg-library (Recreate).</text>')
out.append(f'<text x="10" y="{y+40}" font-family="DejaVu Sans" font-size="12" fill="#555">Legend: lines taken from `git diff master` on gotg/art-65c8ded; red = removed pin, green = new pin.</text></svg>')
open("pins.svg", "w").write("\n".join(out))
subprocess.run(["rsvg-convert", "-o", "pins.png", "pins.svg"], check=True)
