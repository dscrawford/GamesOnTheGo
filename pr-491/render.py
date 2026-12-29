"""Before/after of what GOTG offers for The Wind Waker HD, from the repo's files and a generated 4p session."""
import html
import json
import subprocess
import sys
from pathlib import Path

repo_before, repo_after, session_path, ssw, out = map(Path, sys.argv[1:6])
sys.path.insert(0, str(ssw))
from splitscreen.layout import compute  # noqa: E402

PLATFORM, GAME = "wiiu", "world.legend_of_zelda_the_wind_waker_hd"


def builds(repo):
    code = (
        "import json,sys; from pathlib import Path; from gotg import ports; d=Path(sys.argv[1]);"
        f"print(json.dumps([ports.available(d,'{PLATFORM}','{GAME}'), ports.plain_runs_and_default(d,'{PLATFORM}','{GAME}')]))"
    )
    r = subprocess.run([sys.executable, "-c", code, str(repo / "src/client/env/games")],
                       env={"PYTHONPATH": str(repo / "src")}, capture_output=True, text=True, check=True)
    return json.loads(r.stdout)


before, (b_plain, b_def) = builds(repo_before)
after, (a_plain, a_def) = builds(repo_after)
session = json.loads(session_path.read_text())
W, H = 1600, 1020
e = html.escape
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>']


def text(x, y, s, size=18, weight="normal", fill="#1b1b1b"):
    svg.append(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}">{e(s)}</text>')


def panel(x, title, entries, plain, default):
    text(x, 50, title, 26, "bold")
    text(x, 80, f"{PLATFORM}/{GAME}: {len(entries)} builds besides the plain Cemu launch", 16, fill="#555")
    text(x, 104, f"plain runs: {'yes' if plain else 'no'} · offered first: {default or 'plain (Cemu)'}", 16, fill="#555")
    y = 140
    if not entries:
        svg.append(f'<rect x="{x}" y="{y}" width="720" height="60" rx="8" fill="#f3f3f3" stroke="#bbb"/>')
        text(x + 16, y + 36, "nothing: Cemu only, and the .wux needs keys it has none of", 17, fill="#8a1c1c")
    for b in entries:
        svg.append(f'<rect x="{x}" y="{y}" width="720" height="62" rx="8" fill="#eef5ff" stroke="#4a7bd0"/>')
        text(x + 16, y + 26, f"{b['label']}   ({b['variant']})", 18, "bold", "#173f87")
        desc = b["description"]
        text(x + 16, y + 50, desc if len(desc) < 88 else desc[:85] + "…", 14, fill="#333")
        y += 72


panel(40, "Before (development)", before, b_plain, b_def)
panel(840, "After (this PR)", after, a_plain, a_def)

# The 4p session as SplitScreenWrapper lays it out, from the generated session.json.
gx, gy, gw, gh = 840, 560, 720, 405
text(gx, gy - 16, f"After: native-{len(session['instances'])}p, the session.json the launch writes ({session['layout']['name']} layout)", 18, "bold")
slots = compute(session["layout"]["name"], len(session["instances"]), gw, gh)
tunics = ["#2f8f3a", "#b8312f", "#2f5fb8", "#7b3fa0"]
for inst, slot in zip(session["instances"], slots):
    sx, sy, sw, sh = (getattr(slot, k) for k in ("x", "y", "w", "h")) if hasattr(slot, "x") else slot[:4]
    env = inst["env"]
    t = int(env["WWHD_COOP_TUNIC"])
    svg.append(f'<rect x="{gx+sx+3}" y="{gy+sy+3}" width="{sw-6}" height="{sh-6}" fill="#f7f7f7" stroke="{tunics[t]}" stroke-width="5"/>')
    role = env["WWHD_COOP"]
    text(gx + sx + 18, gy + sy + 36, f"{env['WWHD_COOP_NAME']}  {'hosts' if role.startswith('host') else 'joins'}", 20, "bold", tunics[t])
    text(gx + sx + 18, gy + sy + 64, role, 15)
    text(gx + sx + 18, gy + sy + 88, f"code {env['WWHD_COOP_CODE']} · tunic {t} · voice {env['WWHD_COOP_VOICE']}", 15)
    save = inst["command"][inst["command"].index("--save") + 1]
    text(gx + sx + 18, gy + sy + 112, "save …/" + "/".join(save.split("/")[-3:]), 15)
    text(gx + sx + 18, gy + sy + 136, f"pads: {inst['devices'] or 'none'} (isolated: {inst['isolate_input']})", 15)
text(40, H - 20, "Legend: blue cards are builds GOTG offers (src/gotg/ports.py over src/client/env/games); each grid slot is one game copy, outlined in its tunic colour.", 15, fill="#555")
svg.append("</svg>")
(out.with_suffix(".svg")).write_text("\n".join(svg))
subprocess.run(["rsvg-convert", str(out.with_suffix(".svg")), "-o", str(out)], check=True)
