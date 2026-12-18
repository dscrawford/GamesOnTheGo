"""Render PR #73's diagram from the repo's docs: E1-E5 before (design) and after (runs)."""
import re, sys, html
repo = sys.argv[1]; out = sys.argv[2]
design = open(f"{repo}/docs/streaming-per-game.md").read()
exp = open(f"{repo}/docs/stream-experiments.md").read()
before = {m.group(1): m.group(2) for m in re.finditer(r"^- \*\*(E[1-5])\. ([^*]+)\*\*", design, re.M)}
summary = {m.group(1): (m.group(2).strip(), m.group(3).strip()) for m in
           re.finditer(r"^\| (E[1-5]) \| (.+?) \| .+? \| (.+?) \|$", exp, re.M)}
sections = re.split(r"^## (?=E[1-5]\. )", exp, flags=re.M)[1:]
stats = {}
for s in sections:
    e = s[:2]
    pf = re.search(r"\| Observation \| Pass \| Fail \|\n\|[-|]+\|\n((?:\|.*\n)+)", s)
    vd = re.search(r"### E\d verdict\n\n\|.*\n\|[-|]+\|\n((?:\|.*\n)+)", s)
    stats[e] = (len(pf.group(1).strip().splitlines()) if pf else 0,
                len(vd.group(1).strip().splitlines()) - 1 if vd else 0,
                s.count("```bash"))
preds = len(re.findall(r"^\d+\. \*\*", exp.split("## What the sources already say")[1].split("---")[0], re.M))
W, rowh, top = 1500, 96, 150
H = top + rowh * 5 + 90
def t(x, y, s, size=17, w="normal", fill="#1f2328", anchor="start"):
    return f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="{w}" fill="{fill}" text-anchor="{anchor}">{html.escape(s)}</text>'
def wrap(s, n):
    words, lines, cur = s.split(), [], ""
    for wd in words:
        if len(cur) + len(wd) + 1 > n: lines.append(cur); cur = wd
        else: cur = (cur + " " + wd).strip()
    return lines + [cur]
p = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#ffffff"/>',
     t(30, 42, "PR #73: the experiments E1-E5, before and after", 26, "bold"),
     t(30, 72, f"Legend: left, the design's one-line \"not sure\" (docs/streaming-per-game.md); right, what docs/stream-experiments.md now gives each. {preds} source-read predictions up front.", 15, fill="#57606a"),
     t(30, 120, "Before: a line in the design", 19, "bold", "#9a6700"),
     t(640, 120, "After: a run to paste", 19, "bold", "#1a7f37"),
     t(1180, 120, "Cards waiting", 19, "bold")]
for i, e in enumerate(["E1", "E2", "E3", "E4", "E5"]):
    y = top + i * rowh
    p.append(f'<rect x="20" y="{y}" width="{W-40}" height="{rowh-10}" rx="8" fill="{"#f6f8fa" if i % 2 == 0 else "#ffffff"}" stroke="#d0d7de"/>')
    p.append(t(36, y + 34, e, 24, "bold"))
    for j, line in enumerate(wrap(before.get(e, "?"), 52)[:3]):
        p.append(t(90, y + 28 + j * 22, line, 16))
    pf, vd, blocks = stats[e]
    p.append(t(640, y + 30, f"{blocks} script blocks · {pf} pass/fail rows · undo", 17))
    p.append(t(640, y + 56, f"verdict table: {vd} items + overall, empty", 17, fill="#57606a"))
    p.append(t(1180, y + 44, summary[e][1], 20, "bold"))
p.append(t(30, H - 30, "Counts parsed from the merged files at the commit below; nothing typed by hand. Docs only: no code or image changes.", 14, fill="#57606a"))
p.append("</svg>")
open(out, "w").write("\n".join(p))
print(stats, summary, preds)
