"""PR #76: the E1-E3 verdict tables of docs/stream-experiments.md, master vs the PR branch."""
import re, sys, html
before_md, after_md, out = sys.argv[1:4]
def tables(md):
    res = {}
    for e in ("E1", "E2", "E3"):
        sec = re.search(rf"^### {e} verdict\n(.*?)\n---", md, re.S | re.M).group(1)
        rows = [r.strip("|").split("|") for r in sec.splitlines() if r.startswith("| ") and not r.startswith("| Item")]
        res[e] = [(c[0].strip().replace("**", "").replace("`", ""), c[1].strip().replace("**", "").replace("`", "")) for c in rows]
    return res
B, A = tables(open(before_md).read()), tables(open(after_md).read())
def colour(r):
    r = r.lower()
    if not r: return "#8c959f"
    if "pending" in r or "not run" in r or "deferred" in r: return "#9a6700"
    if "pass" in r: return "#1a7f37"
    return "#0969da"
def t(x, y, s, size=15, w="normal", fill="#1f2328", anchor="start"):
    return f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="{w}" fill="{fill}" text-anchor="{anchor}">{html.escape(s)}</text>'
rowh, W = 24, 1400
n = sum(len(v) + 2 for v in A.values())
H = 150 + n * rowh + 50
p = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>',
     t(30, 40, "PR #76: E1-E3 verdict tables, before and after the desktop runs", 24, "bold"),
     t(30, 68, "Legend: green pass, amber deferred/not run, blue a measured value, grey empty. Rows parsed from docs/stream-experiments.md on master and on the PR branch.", 14, fill="#57606a"),
     t(30, 110, "Item", 17, "bold"), t(640, 110, "Before (master)", 17, "bold", "#57606a"), t(840, 110, "After (this PR)", 17, "bold", "#1a7f37")]
y = 140
for e in ("E1", "E2", "E3"):
    p.append(t(30, y, f"{e} verdict", 18, "bold")); y += rowh
    for (item, b), (_, a) in zip(B[e], A[e]):
        p.append(f'<rect x="20" y="{y-17}" width="{W-40}" height="{rowh-2}" fill="{"#f6f8fa" if (y//rowh)%2 else "#fff"}"/>')
        p.append(t(40, y, item[:80], 14, "bold" if item == e else "normal"))
        p.append(t(640, y, b or "(empty)", 14, fill=colour(b)))
        p.append(t(840, y, (a or "(empty)")[:60], 14, "bold" if item == e else "normal", colour(a)))
        y += rowh
    y += rowh
p.append(t(30, H - 20, "E4 and E5 tables stay empty: not run yet. Docs only, no code changed.", 14, fill="#57606a"))
p.append("</svg>")
open(out, "w").write("\n".join(p))
