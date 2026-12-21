"""Before/after: which Deck controls reach the picker with the Deck's 3-control walk stored.

Inputs are the outputs of probe/ run against danstick-core at 6ab6c0d (old) and the
PR branch (new): `cargo run -- walk` / `cargo run -- own`.
"""
import html
import sys

old = [line.split("\t") for line in open(sys.argv[1]).read().splitlines()]
new = [line.split("\t") for line in open(sys.argv[2]).read().splitlines()]
assert [r[0] for r in old] == [r[0] for r in new]
live_old = sum(r[1] != "-" for r in old)
live_new = sum(r[1] != "-" for r in new)

ROW, W = 30, 980
H = 150 + ROW * len(old) + 60
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">',
       f'<rect width="{W}" height="{H}" fill="#1e1e1e"/>',
       '<style>text{font-family:"DejaVu Sans"}</style>']
cols = [(30, "Deck control"), (260, f"Before: main 6ab6c0d ({live_old}/{len(old)} live)"),
        (620, f"After: danstick#20 ({live_new}/{len(new)} live)")]
out.append('<text x="30" y="40" font-size="22" font-weight="bold" fill="#fff">'
           'The picker with the Deck\'s 3-control walk stored (A, B, X)</text>')
for x, label in cols:
    out.append(f'<text x="{x}" y="100" font-size="15" font-weight="bold" fill="#9cdcfe">{html.escape(label)}</text>')
for i, ((name, before), (_, after)) in enumerate(zip(old, new)):
    y = 135 + i * ROW
    if i % 2 == 0:
        out.append(f'<rect x="20" y="{y - 20}" width="{W - 40}" height="{ROW}" fill="#252526"/>')
    out.append(f'<text x="30" y="{y}" font-size="15" fill="#d4d4d4">{html.escape(name)}</text>')
    for x, value in ((260, before), (620, after)):
        dead = value == "-"
        colour = "#ff6b6b" if dead else "#7ee787"
        text = "dead" if dead else value
        out.append(f'<circle cx="{x + 6}" cy="{y - 5}" r="6" fill="{colour}"/>')
        out.append(f'<text x="{x + 20}" y="{y}" font-size="15" fill="{colour}">{html.escape(text)}</text>')
for k, line in enumerate([
    "Legend: what danstick-core's Translator sends the picker's clone for each Deck control, run at each revision.",
    "Before, the picker read the walk (the owner's symptom: only the stick moved it); after, the pad's own controls.",
]):
    out.append(f'<text x="30" y="{H - 40 + k * 18}" font-size="13" fill="#aaa">{html.escape(line)}</text>')
out.append("</svg>")
print("\n".join(out))
