"""PR #108: E4/E5 rows on master (Deck tables, empty) vs the generic-run tables this branch adds."""
import re, sys, html
before_md, after_md, out = sys.argv[1:4]
B, A = open(before_md).read(), open(after_md).read()
clean = lambda s: re.sub(r"[*`]", "", s).strip()
def table(md, head):
    m = re.search(rf"^### {re.escape(head)}\n(.*?)\n---", md, re.S | re.M)
    if not m: return None
    rows = [r.strip("|").split("|") for r in m.group(1).splitlines() if r.startswith("| ") and not r.startswith("| Item")]
    return [(clean(c[0]), clean(c[1])) for c in rows]
def color(r):
    r = r.lower()
    if r.startswith("pass") or r == "confirmed": return "#1a7f37"
    if r.startswith("not "): return "#9a6700"
    if r == "no" or r == "409": return "#cf222e"
    if not r: return "#8c959f"
    return "#9a6700"
cols = [("E5 on master (Deck table)", table(B, "E5 verdict")), ("E5 generic run (this PR)", table(A, "E5 generic run (sandbox, no GPU)")),
        ("E4 on master (Deck table)", table(B, "E4 verdict")), ("E4 generic run (this PR)", table(A, "E4 generic run (sandbox, no GPU)"))]
assert table(B, "E5 generic run (sandbox, no GPU)") is None and cols[1][1] and cols[3][1]
rowh, W = 30, 1280
H = 120 + rowh * max(len(c[1]) for c in cols[:2]) + 80 + rowh * max(len(c[1]) for c in cols[2:]) + 60
t = lambda x, y, s, size=15, w="normal", fill="#1f2328": f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="{w}" fill="{fill}">{html.escape(s)}</text>'
p = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>',
     t(30, 40, "PR #108: E4 and E5 generic runs (sandbox, no GPU), before and after", 24, "bold"),
     t(30, 66, "from docs/stream-experiments.md on master and on the branch; green pass, red a finding, amber not testable here, grey empty", 14, fill="#57606a")]
y0 = 110
for pair in (cols[:2], cols[2:]):
    n = max(len(c[1]) for c in pair)
    for i, (title, rows) in enumerate(pair):
        x = 30 + i * 620
        p.append(t(x, y0, title, 17, "bold"))
        for j, (item, res) in enumerate(rows):
            y = y0 + 28 + j * rowh
            p.append(f'<rect x="{x}" y="{y-19}" width="{600 if i else 590}" height="{rowh-4}" fill="#f6f8fa"/>')
            p.append(t(x + 8, y, item[:62], 13))
            p.append(t(x + (440 if i else 470), y, res or "(empty)", 13, "bold", color(res)))
    y0 += 28 + n * rowh + 50
p.append("</svg>")
open(out, "w").write("\n".join(p))
