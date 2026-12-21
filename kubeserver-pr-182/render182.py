"""Before/after of how a sandbox reaches GOTG, read from KubeServer's rendered.yaml."""
import json, re, sys, html
src, out = sys.argv[1:3]
y = open(src).read()
prov = json.loads(re.search(r"name: TOKENPROXY_PROVIDERS\n\s+value: '(.*)'", y).group(1))
gotg = {k: v for k, v in prov.items() if k.startswith("gotg")}
alias = re.search(r"hostAliases:\n\s+- hostnames:\n\s+- (\S+)\n\s+ip: (\S+)", y)
secret = sorted(set(re.findall(r"secretName: (gotg-\S+)", y)))
W, H = 1400, 600
o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>',
     '<defs><marker id="a" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto"><path d="M0,0 L10,4 L0,8z" fill="#333"/></marker></defs>',
     '<text x="20" y="36" font-size="24" font-weight="bold">KubeServer PR #182: how a sandbox reaches GOTG</text>',
     '<text x="20" y="62" fill="#555">Hosts, methods, Secret and alias are read from config/scooter/rendered.yaml on feat/gotg-qa-tokenproxy. Nothing in the UI changes.</text>']
def box(x, y, w, h, t, fill, sub=()):
    o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{fill}" stroke="#666"/>')
    o.append(f'<text x="{x+w/2}" y="{y+26}" text-anchor="middle" font-weight="bold">{html.escape(t)}</text>')
    for i, s in enumerate(sub):
        o.append(f'<text x="{x+w/2}" y="{y+48+i*19}" text-anchor="middle" font-size="13" fill="#333">{html.escape(s)}</text>')
def arrow(x1, y1, x2, y2, label="", col="#333", dash=""):
    o.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{col}" stroke-width="2" {dash} marker-end="url(#a)"/>')
    if label: o.append(f'<text x="{(x1+x2)/2}" y="{(y1+y2)/2-8}" text-anchor="middle" font-size="13" fill="{col}">{html.escape(label)}</text>')
# Before
o.append('<text x="20" y="110" font-size="19" font-weight="bold">Before: master</text>')
box(20, 130, 230, 90, "sandbox", "#eee", ["gotg qa", "no GOTG token"])
box(520, 130, 280, 90, "forge proxy (443 only)", "#eee", ["no GOTG provider", "request passes with no auth"])
box(1050, 120, 320, 50, "gotg.dcraw.net", "#fde2e2"); box(1050, 185, 320, 50, "gotg-files.dcraw.net", "#fde2e2")
arrow(250, 175, 520, 175, "GET catalog / ROM")
arrow(800, 150, 1050, 145, "401: not logged in", "#b00")
arrow(800, 200, 1050, 210, "VPN exit, 443 closed", "#b00")
# After
o.append('<text x="20" y="300" font-size="19" font-weight="bold">After: feat/gotg-qa-tokenproxy</text>')
box(20, 320, 230, 90, "sandbox", "#eee", ["gotg qa", "still no GOTG token"])
box(470, 310, 380, 140, "broker tokenproxy", "#ddf5e0",
    [f"{k}: {', '.join(v['methods'])} only" for k, v in sorted(gotg.items())] + [f"Bearer from Secret {', '.join(secret)}"])
ys = [325, 400]
for (k, v), yy in zip(sorted(gotg.items()), ys):
    host = v["url"].split("//")[1]
    sub = [f"via hostAlias {alias.group(2)} (ingress)"] if alias and alias.group(1) == host else ["public"]
    box(1050, yy, 320, 62, host, "#ddf5e0", sub)
    arrow(850, 380, 1050, yy + 31, "GET + token" if yy == ys[0] else "", "#070")
arrow(250, 365, 470, 365, "GET catalog / ROM")
o.append(f'<text x="20" y="{H-60}" fill="#555">Legend: red = the request fails; green = it succeeds. Only GET, HEAD and OPTIONS carry the token, and the token stays in the broker.</text>')
o.append(f'<text x="20" y="{H-35}" fill="#555">gotg tokenproxies read from the file: {len(gotg)}. Until Secret {", ".join(secret)} exists the broker adds nothing, as on master.</text></svg>')
open(out, "w").write("\n".join(o))
