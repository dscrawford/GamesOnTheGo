"""Before/after of tests/e2e under `-k stream`, read from the two trees."""
import ast, glob, os, sys
from xml.sax.saxutils import escape

def cases(tree):
    out = []
    for path in sorted(glob.glob(os.path.join(tree, "tests/e2e/test_*.py"))):
        mod = ast.parse(open(path).read())
        for node in mod.body:
            if isinstance(node, ast.FunctionDef) and node.name.startswith("test_"):
                marks = [d.id for d in node.decorator_list if isinstance(d, ast.Name)]
                out.append((os.path.basename(path), node.name, marks))
    return out

def stream(cs):
    return [c for c in cs if "stream" in c[0] or "stream" in c[1]]

before, after = cases(sys.argv[1]), cases(sys.argv[2])
sb, sa = stream(before), stream(after)
W, rowh = 1180, 26
H = 180 + rowh * max(len(sa), 1) + 260
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="14">',
     f'<rect width="{W}" height="{H}" fill="#fff"/>']
def t(x, y, txt, size=14, w="normal", fill="#222", mono=False):
    fam = ' font-family="DejaVu Sans Mono"' if mono else ""
    s.append(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{w}" fill="{fill}"{fam}>{escape(txt)}</text>')
t(20, 34, "tests/e2e under `nix run .#controllers-cluster -- -k stream`", 20, "bold")
t(20, 72, f"Before (master): {len(before)} e2e tests, {len(sb)} selected by -k stream.", 16, "bold", "#b00")
t(20, 108, f"After (PR #41): {len(after)} e2e tests, {len(sa)} selected by -k stream (test_stream.py).", 16, "bold", "#070")
legend = {"needs_launcher": ("strict xfail until gotg-stream-session is on PATH", "#c80"),
          "waits_on_isolation": ("strict xfail until the session is handed only its client's nodes", "#b00")}
y = 140
for f, name, marks in sa:
    m = next((m for m in marks if m in legend), None)
    txt, col = legend.get(m, ("runs", "#070"))
    s.append(f'<circle cx="30" cy="{y-5}" r="6" fill="{col}"/>')
    t(44, y, name, 13, mono=True); t(820, y, txt, 12, fill=col)
    y += rowh
# Diagram of the rule.
y += 30
t(20, y, "What the isolation case checks (docs/streaming-plan.md: a session sees only its own client's input nodes)", 14, "bold")
y += 30
def box(x, yy, w, h, label, fill):
    s.append(f'<rect x="{x}" y="{yy}" width="{w}" height="{h}" rx="8" fill="{fill}" stroke="#444"/>')
    t(x + 10, yy + h/2 + 5, label, 13)
for i, (who, col) in enumerate((("A", "#e6f0ff"), ("B", "#fff0e0"))):
    yy = y + i * 110
    box(40, yy, 220, 50, f"fake pad 'Stream Client {who} Pad'", col)
    box(420, yy, 330, 50, f"gotg-stream-session --id stream-{who.lower()}", col)
    box(860, yy, 260, 50, f"its danstick (own runtime dir)", col)
    s.append(f'<line x1="260" y1="{yy+25}" x2="420" y2="{yy+25}" stroke="#070" stroke-width="3"/>')
    s.append(f'<line x1="750" y1="{yy+25}" x2="860" y2="{yy+25}" stroke="#444" stroke-width="2"/>')
    t(285, yy + 18 if i == 0 else yy + 45, "seated: must", 12, fill="#070")
s.append(f'<line x1="260" y1="{y+35}" x2="860" y2="{y+130}" stroke="#b00" stroke-width="2" stroke-dasharray="7 5"/>')
s.append(f'<line x1="260" y1="{y+135}" x2="860" y2="{y+40}" stroke="#b00" stroke-width="2" stroke-dasharray="7 5"/>')
t(40, y + 200, "Dashed red: the other client's pad offered to this daemon. Must not happen; fails today, so that case is strict xfail.", 13, "bold", "#b00")
s.append("</svg>")
open(sys.argv[3], "w").write("\n".join(s))
