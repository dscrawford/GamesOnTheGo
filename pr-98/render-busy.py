"""Before/after: the busy text a beat sends for the 3DS game node3 dropped on, judged by the registry's own _parse_v2."""
import html, re, subprocess, sys
repo = sys.argv[1]
sys.path.insert(0, f"{repo}/src")
from gotg.hosts import _parse_v2
KEY = "3ds/eur.2in1_horses_3d_vol_3_my_riding_stables_3d_jumping_for_the_team_and_my_western_horse_3d"
host = open(f"{repo}/src/stream-host/host.sh").read()
fn = re.search(r"^busy_text\(\) \{.*?^\}", host, re.S | re.M).group(0)
def new(verb, after):
    return subprocess.run(["bash", "-c", f"BUSY_MAX=64\n{fn}\nbusy_text \"$@\"", "-", verb, KEY, after],
                          capture_output=True, text=True, check=True).stdout.rstrip("\n")
def judge(busy):
    try:
        _parse_v2({"busy": busy}); return "200 listed"
    except ValueError as e:
        return f"400 {e}"
rows = {"Before: printf of the whole id": [f"streaming {KEY}", f"closing {KEY}: saving"],
        "After: busy_text, cut to fit": [new("streaming", ""), new("closing", ": saving")]}
svg, y = [], 36
for (title, texts), colour in zip(rows.items(), ["#ff6b6b", "#6bdc8b"]):
    svg.append(f'<text x="20" y="{y}" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>')
    svg.append(f'<text x="20" y="{y+22}" font-size="13" fill="#9aa">busy as the beat sends it; length; what the registry answers</text>')
    y += 52
    for t in texts:
        svg.append(f'<text x="20" y="{y}" font-size="14" fill="#ddd" xml:space="preserve">{html.escape(t)}</text>')
        svg.append(f'<text x="40" y="{y+20}" font-size="14" fill="{colour}" xml:space="preserve">{len(t)} chars  →  {html.escape(judge(t))}</text>')
        y += 52
    y += 20
H = y
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="1020" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="1020" height="{H}" fill="#16181c"/>', *svg, "</svg>"]
open("pr98-busy.svg", "w").write("\n".join(svg))
