"""Render the PR visuals: GOTG #176 terminal captures, KubeServer #182 diagram from rendered.yaml."""
import json, re, subprocess, sys
from xml.sax.saxutils import escape as e
V = "/workspace/viz"
F = "font-family='DejaVu Sans Mono' font-size='13'"

def wrap(line, n=78):
    out = []
    while len(line) > n:
        cut = line.rfind(" ", 0, n)
        cut = cut if cut > 10 else n
        out.append(line[:cut]); line = "      " + line[cut:].lstrip()
    return out + [line]

def term(x, y, w, title, legend, lines, accent):
    rows = [l for raw in lines for l in wrap(raw)]
    h = 70 + 18 * len(rows)
    s = [f"<rect x='{x}' y='{y}' width='{w}' height='{h}' rx='8' fill='#1e1e24'/>",
         f"<text x='{x+14}' y='{y+24}' font-family='DejaVu Sans' font-size='16' font-weight='bold' fill='{accent}'>{e(title)}</text>",
         f"<text x='{x+14}' y='{y+44}' font-family='DejaVu Sans' font-size='12' fill='#aaa'>{e(legend)}</text>"]
    for i, l in enumerate(rows):
        c = "#8fd18f" if l.startswith("$") else "#ff7b72" if "error" in l or "exit 1" in l \
            else "#e3b341" if "warning" in l or "null" in l else "#ddd"
        s.append(f"<text x='{x+14}' y='{y+68+18*i}' {F} fill='{c}' xml:space='preserve'>{e(l)}</text>")
    return s, h

def png(name, w, h, body):
    svg = f"<svg xmlns='http://www.w3.org/2000/svg' width='{w}' height='{h}'><rect width='100%' height='100%' fill='#fff'/>{''.join(body)}</svg>"
    open(f"{V}/{name}.svg", "w").write(svg)
    subprocess.run(["rsvg-convert", f"{V}/{name}.svg", "-o", f"{V}/{name}.png"], check=True)

def gotg():
    b = open(f"{V}/master.txt").read().splitlines()
    a = open(f"{V}/after.txt").read().splitlines()
    sb, hb = term(10, 10, 680, "Before (master): gotg qa in a Scooter sandbox",
                  "No /dev/uinput, so preflight dies and nothing is graded.", b, "#ff7b72")
    sa, ha = term(700, 10, 680, "After (feat/qa-in-sandbox): the same sandbox",
                  "Runs without a pad; controller and overlay skip and say to check on a desktop.", a, "#8fd18f")
    png("qa-sandbox", 1390, max(hb, ha) + 20, sb + sa)

def kube(rendered):
    y = open(rendered).read()
    prov = json.loads(re.search(r"TOKENPROXY_PROVIDERS\n\s+value: '(.*)'", y).group(1))
    alias = re.search(r"hostAliases:\n\s+- hostnames:\n\s+- (\S+)\n\s+ip: (\S+)", y).groups()
    def box(x, yy, w, h, t, fill, sub=()):
        s = [f"<rect x='{x}' y='{yy}' width='{w}' height='{h}' rx='8' fill='{fill}' stroke='#555'/>",
             f"<text x='{x+w/2}' y='{yy+22}' text-anchor='middle' font-family='DejaVu Sans' font-size='14' font-weight='bold'>{e(t)}</text>"]
        s += [f"<text x='{x+w/2}' y='{yy+42+16*i}' text-anchor='middle' font-family='DejaVu Sans' font-size='12'>{e(l)}</text>" for i, l in enumerate(sub)]
        return s
    def arrow(x1, y1, x2, y2, label, c="#333"):
        return [f"<line x1='{x1}' y1='{y1}' x2='{x2}' y2='{y2}' stroke='{c}' stroke-width='2' marker-end='url(#a)'/>",
                f"<text x='{(x1+x2)/2}' y='{min(y1,y2)-8}' text-anchor='middle' font-family='DejaVu Sans' font-size='12' fill='{c}'>{e(label)}</text>"]
    s = ["<defs><marker id='a' markerWidth='10' markerHeight='8' refX='9' refY='4' orient='auto'><path d='M0,0 L10,4 L0,8z' fill='#333'/></marker></defs>"]
    T = lambda yy, t, l: [f"<text x='20' y='{yy}' font-family='DejaVu Sans' font-size='17' font-weight='bold'>{e(t)}</text>",
                          f"<text x='20' y='{yy+20}' font-family='DejaVu Sans' font-size='12' fill='#666'>{e(l)}</text>"]
    s += T(30, "Before (master): sandbox -> GOTG", "No token in the sandbox and none added on the way: the catalog answers 401.")
    s += box(20, 70, 200, 60, "Scooter sandbox", "#eef", ["gotg qa <id>"])
    s += box(330, 70, 220, 60, "broker (forge proxy)", "#eee", ["passes it through"])
    s += box(660, 70, 260, 60, "gotg.dcraw.net", "#fee", ["401: no token"])
    s += arrow(220, 100, 330, 100, "GET /catalog") + arrow(550, 100, 660, 100, "no Authorization")
    s += T(190, "After (feat/gotg-qa-tokenproxy): rendered.yaml", "The broker adds the qa user's token, GET/HEAD/OPTIONS only; the token never enters a sandbox.")
    s += box(20, 240, 200, 170, "Scooter sandbox", "#eef", ["gotg qa <id>", "no GOTG token"])
    s += box(330, 240, 260, 170, "broker tokenproxy", "#efe", ["Secret gotg-qa-token", "adds Bearer <qa token>", "hostAlias:", f"{alias[0]}", f"-> {alias[1]} (ingress)"])
    for i, (name, p) in enumerate(prov.items()):
        yy = 245 + 90 * i
        s += box(700, yy, 300, 76, p["url"].removeprefix("https://"), "#efe", [f"contribs.{name}", "methods " + "/".join(p["methods"]), "200 once the Secret exists"])
        s += arrow(590, yy + 35, 700, yy + 35, "Bearer token")
    s += arrow(220, 325, 330, 325, "GET")
    png("tokenproxy", 1020, 430, s)

gotg(); kube(sys.argv[1])
