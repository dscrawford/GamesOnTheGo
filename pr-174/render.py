"""Before/after of how the host seats Sunshine's pads, read from each danstick pin."""
import re, subprocess, sys
from xml.sax.saxutils import escape

gotg, danstick, base = sys.argv[1], sys.argv[2], sys.argv[3]
def at(repo, rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True, check=True).stdout

def pin(rev):
    return re.search(r"github:dscrawford/danstick/([0-9a-f]{40})", at(gotg, rev, "flake.nix")).group(1)

prefixes = re.findall(r'"([^"]+)"', re.search(r"STREAMED_PADS[^=]*=\s*\[(.*?)\]", at(gotg, "HEAD", "rust/crates/gotg-killswitch/src/seating.rs"), re.S).group(1))
sides = []
for title, rev, colour in (("Before", base, "#c0392b"), ("After", "HEAD", "#1e8449")):
    p = pin(rev)
    command = at(danstick, p, "rust/crates/danstick-core/src/command.rs")
    knows = bool(re.search(r"^\s*arrive:", command, re.M))
    tests = re.findall(r"#\[test\]\s*fn (\w*(?:arriv\w*|named_pads\w*))\(", at(danstick, p, "rust/crates/danstick-daemon/src/seating.rs")) if knows else []
    if knows:
        result = ["seated as they appear, in node order", "no join hold, no host capture:", "the client's mapping is played"]
    else:
        result = ["`arrive` is not a field it parses: ignored", "each pad waits for a join hold;", "whoever presses first is player 1"]
    sides.append((title, colour, p, knows, tests, result))

W, H = 1200, 520
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="15">',
       f'<rect width="{W}" height="{H}" fill="white"/>',
       '<text x="30" y="38" font-size="22" font-weight="bold">How the host seats a streamed game\'s pads, by danstick pin</text>']
for i, (title, colour, p, knows, tests, result) in enumerate(sides):
    x = 30 + i * 585
    out.append(f'<rect x="{x}" y="60" width="555" height="415" rx="10" fill="none" stroke="{colour}" stroke-width="3"/>')
    out.append(f'<text x="{x+20}" y="92" font-size="19" font-weight="bold" fill="{colour}">{title}: danstick {p[:7]}</text>')
    lines = [("gotg-killswitch --relay sends seating:", True),
             ("  arrive: " + escape(str(prefixes)), False),
             (f"danstick command.rs parses arrive: {'yes' if knows else 'no'}", True)]
    y = 130
    for text, bold in lines:
        out.append(f'<text x="{x+20}" y="{y}" font-family="DejaVu Sans Mono" font-size="14"{" font-weight=\"bold\"" if bold else ""}>{escape(text)}</text>')
        y += 26
    y += 10
    out.append(f'<text x="{x+20}" y="{y}" font-weight="bold">Sunshine/Wolf pads:</text>'); y += 26
    for r in result:
        out.append(f'<text x="{x+30}" y="{y}" fill="{colour}">{escape(r)}</text>'); y += 24
    y += 12
    out.append(f'<text x="{x+20}" y="{y}" font-size="13" fill="#555">daemon seating tests for arrive: {len(tests)}</text>'); y += 20
    for t in tests:
        out.append(f'<text x="{x+30}" y="{y}" font-size="12" font-family="DejaVu Sans Mono" fill="#555">{escape(t)}</text>'); y += 18
out.append(f'<text x="30" y="{H-15}" font-size="13" fill="#555">Legend: red is master\'s pin, green is this PR\'s. Pins from flake.nix, prefixes from seating.rs, parsing and tests from danstick at each pin.</text>')
out.append("</svg>")
open("flow.svg", "w").write("\n".join(out))
