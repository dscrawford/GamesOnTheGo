"""Before/after flow of who warms the art cache; the After labels come from KubeServer's art-warm.yaml."""
import html, sys
from pathlib import Path
import yaml
job = next(d for d in yaml.safe_load_all(open(sys.argv[1])) if d and d["kind"] == "CronJob")
out = Path(sys.argv[2])
imp = next(d for d in yaml.safe_load_all(open(sys.argv[3])) if d and d["kind"] == "CronJob")
c = job["spec"]["jobTemplate"]["spec"]["template"]["spec"]["containers"][0]
args = c["args"]; arg = lambda k: args[args.index(k) + 1]
secret = next(e for e in c["env"] if e["name"] == "GOTG_INDEX_TOKEN")["valueFrom"]["secretKeyRef"]
INK, INK2, LINE, BOX, HI = "#1F2328", "#59636E", "#8C959F", "#F6F8FA", "#2F6FDE"
W, H = 760, 330

def box(x, y, w, h, title, sub="", color=LINE):
    t = html.escape
    return (f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="8" fill="{BOX}" stroke="{color}" stroke-width="2"/>'
            f'<text x="{x+w/2}" y="{y+24}" font-size="14" font-weight="bold" fill="{INK}" text-anchor="middle">{t(title)}</text>'
            + "".join(f'<text x="{x+w/2}" y="{y+44+16*i}" font-size="11" fill="{INK2}" text-anchor="middle">{t(s)}</text>'
                      for i, s in enumerate(sub.split("\n") if sub else [])))

def arrow(x1, y1, x2, y2, label=""):
    mid = f'<text x="{(x1+x2)/2}" y="{(y1+y2)/2-6}" font-size="11" fill="{INK2}" text-anchor="middle">{html.escape(label)}</text>' if label else ""
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{LINE}" stroke-width="2" marker-end="url(#a)"/>' + mid

def svg(title, legend, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">'
            f'<defs><marker id="a" markerWidth="10" markerHeight="10" refX="9" refY="5" orient="auto"><path d="M0,0 L10,5 L0,10 z" fill="{LINE}"/></marker></defs>'
            f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>'
            f'<text x="20" y="30" font-size="18" font-weight="bold" fill="{INK}">{html.escape(title)}</text>'
            f'<text x="20" y="52" font-size="12" fill="{INK2}">{html.escape(legend)}</text>{body}</svg>')

importer = f'{imp["metadata"]["name"]} CronJob "{imp["spec"]["schedule"]}"\nadds games to /catalog'
before = (box(20, 80, 220, 80, "gotg-importer", importer) + arrow(240, 120, 300, 120)
          + box(300, 80, 200, 80, "gotg-library", "/catalog grows") 
          + box(300, 210, 200, 80, "gotg-api", "/art: nothing new") 
          + box(540, 210, 200, 80, "a person, sometimes", "gotg admin art warm\nby hand, index token", color="#CF222E")
          + arrow(540, 250, 500, 250, ""))
after = (box(20, 80, 220, 80, "gotg-importer", importer) + arrow(240, 120, 300, 120)
         + box(300, 80, 200, 80, "gotg-library", "GET /catalog\n" + arg("--catalog-service").split("//")[1])
         + box(300, 210, 200, 80, "gotg-api", "PUT /art, /steamgriddb\n" + arg("--service").split("//")[1])
         + box(540, 120, 200, 110, job["metadata"]["name"], f'CronJob "{job["spec"]["schedule"]}"\n{job["spec"]["timeZone"]}\n--limit {arg("--limit")}, concurrency {job["spec"]["concurrencyPolicy"]}\ntoken: secret {secret["name"]}/{secret["key"]}', color=HI)
         + arrow(540, 150, 500, 125) + arrow(540, 200, 500, 245))
(out / "flow-before.svg").write_text(svg("Before (master): nothing warms art after an import", "Art only arrived when someone remembered to run the warm; nds/ps2/psx/3ds waited months.", before))
(out / "flow-after.svg").write_text(svg("After (this PR): a daily CronJob warms what the import added", "Boxes and labels read from config/GOTG/art-warm.yaml on the PR branch. Blue: new.", after))
