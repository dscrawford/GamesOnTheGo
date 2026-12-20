"""Before/after of who seats and maps a streamed game's pads, from the PR's files."""
import re, subprocess, sys
from pathlib import Path
from xml.sax.saxutils import escape

repo, base = Path(sys.argv[1]), sys.argv[2]
def at(rev, path):
    return subprocess.run(["git", "-C", repo, "show", f"{rev}:{path}"], capture_output=True, text=True).stdout

old_app, new_app = at(base, "src/ui/gotg_ui/app.py"), at("HEAD", "src/ui/gotg_ui/app.py")
new_client = at("HEAD", "src/client/lib/stream-client.sh")
new_game = at("HEAD", "src/client/lib/stream-game.sh")
seating = at("HEAD", "rust/crates/gotg-killswitch/src/seating.rs")
old_client = at(base, "src/client/lib/stream-client.sh")
stopped = "stop_own_daemon(state)" in old_app and "stop_own_daemon" not in new_app
old_hide = re.search(r"hidden=(0x[0-9a-f]{4}/0x[0-9a-f]{4})", old_client).group(1)
only = re.search(r"only=(0x[0-9a-f]{4}/0x[0-9a-f]{4})", new_client).group(1)
seats = re.search(r"STREAM_PAD_SEATS=(\d+)", new_client).group(1)
arrive = re.findall(r'"([A-Za-z]+ )"', re.search(r"STREAMED_PADS.*", seating).group(0))
relay = "GOTG_KILLSWITCH_RELAY=1" in new_game

W, H = 1400, 620
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="15">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>']
def text(x, y, s, size=15, weight="normal", fill="#222", anchor="start"):
    out.append(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}">{escape(s)}</text>')
def box(x, y, w, h, title, lines, color, stroke="#555"):
    out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="{color}" stroke="{stroke}" stroke-width="2"/>')
    text(x + 12, y + 24, title, 16, "bold")
    for i, line in enumerate(lines):
        text(x + 12, y + 48 + 21 * i, line, 14)
def arrow(x1, y1, x2, y2, label):
    out.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="#333" stroke-width="2.5" marker-end="url(#a)"/>')
    text((x1 + x2) / 2, y1 - 10, label, 13, anchor="middle", fill="#333")
out.append('<defs><marker id="a" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto"><path d="M0,0 L10,4 L0,8 z" fill="#333"/></marker></defs>')

RED, GREEN, GREY = "#fde2e1", "#dff3e3", "#f1f1f1"
text(30, 40, "Before (master): the host seats and maps the pads again", 20, "bold", "#b3261e")
box(30, 60, 400, 200, "Client (Deck)", [
    "picker stops its danstick" if stopped else "picker keeps danstick",
    "no overlay beside Moonlight",
    f"Moonlight hides {old_hide}",
    "so it sends the raw pad",
    "client's bindings: unused"], RED)
arrow(430, 160, 560, 160, "raw pad")
box(560, 60, 400, 200, "Host (Sunshine)", [
    "host danstick: hold to join",
    "host overlay drawn into the video",
    "walks Sunshine's pad again",
    "seats in press order"], RED)
box(1000, 60, 370, 200, "What you saw", [
    "the host's overlay and seats,",
    "not the client's",
    "a binding made on the client",
    "did nothing in the game"], GREY)

text(30, 330, "After (this PR): the client's setup is what the host plays", 20, "bold", "#1e6b34")
box(30, 350, 400, 230, "Client (Deck)", [
    "picker keeps danstick: seats survive",
    f"overlay beside Moonlight, --stream-seats {seats}",
    "  360 clones, one per seat",
    f"Moonlight sees only {only}",
    "joins, rebinds, Stream menu, Exit: here"], GREEN, "#1e6b34")
arrow(430, 460, 560, 460, "mapped clones")
box(560, 350, 400, 230, "Host (Sunshine)", [
    "killswitch --relay" if relay else "killswitch (overlay)",
    "  no picture, chord or walk",
    "seating arrive: " + ", ".join(repr(a) for a in arrive),
    "  seated as they appear, no hold",
    "  no capture: client's mapping kept",
    "SIGUSR1 Exit still pushes the saves"], GREEN, "#1e6b34")
box(1000, 350, 370, 230, "What you see", [
    "the client's overlay only",
    "Moonlight controller N = player N",
    "a binding made on the client",
    "works in the host's game",
    "(danstick#17 for arrive)"], GREY)
text(30, 605, f"Legend: red = before, green = after. Values read from {base[:7]}..HEAD of feat/stream-client-controllers.", 13, fill="#555")
out.append("</svg>")
Path(sys.argv[3]).write_text("\n".join(out))
