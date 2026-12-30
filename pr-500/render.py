"""Before/after of who owns danstick, from the repo's own files (run in the checkout, base ref as argv[1])."""

import subprocess
import sys
from html import escape

base = sys.argv[1] if len(sys.argv) > 1 else "origin/development"
out = sys.argv[2] if len(sys.argv) > 2 else "/workspace/viz/danstick-owner.svg"


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout


gone = [line.split("/")[-1] for line in git("diff", "--name-only", "--diff-filter=D", base, "--", "src/ui/gotg_ui").split()]
added = [line.split("/")[-1] for line in git("diff", "--name-only", "--diff-filter=A", base, "--", "tests/e2e").split()]
before_ensure = [l.strip() for l in git("show", f"{base}:src/ui/gotg_ui/app.py").splitlines() if "ensure_daemon(fresh=True" in l][0]
after_ensure = [l.strip() for l in open("src/client/lib/danstick.sh") if "ensure-daemon --fresh --follow" in l][0]
before_follow = [l.strip() for l in git("show", f"{base}:src/client/lib/danstick.sh").splitlines() if l.strip().startswith("follow=\"$(danstick_follow_pid)\"")][0]
after_follow = [l.strip() for l in open("src/client/lib/danstick.sh") if l.strip().startswith('local follow="$$"')][0]

W, H = 1400, 760
BLUE, GREY, RED, GREEN, INK = "#2a6fdb", "#9aa3ad", "#d0453a", "#2e9e5b", "#1d232b"
parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
         f'<rect width="{W}" height="{H}" fill="white"/>']


def box(x, y, w, h, title, lines, colour):
    parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="white" stroke="{colour}" stroke-width="3"/>')
    parts.append(f'<text x="{x + 14}" y="{y + 28}" font-weight="bold" fill="{colour}">{escape(title)}</text>')
    for i, line in enumerate(lines):
        parts.append(f'<text x="{x + 14}" y="{y + 54 + i * 22}" font-size="14" fill="{INK}">{escape(line)}</text>')


def arrow(x1, y1, x2, y2, label, colour):
    parts.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{colour}" stroke-width="2.5" marker-end="url(#a)"/>')
    parts.append(f'<text x="{(x1 + x2) / 2 + 8}" y="{(y1 + y2) / 2}" font-size="13" fill="{colour}">{escape(label)}</text>')


parts.append('<defs><marker id="a" markerWidth="10" markerHeight="8" refX="9" refY="4" orient="auto">'
             f'<path d="M0,0 L10,4 L0,8 z" fill="{INK}"/></marker></defs>')
parts.append(f'<text x="30" y="40" font-size="24" font-weight="bold" fill="{INK}">Before: the picker owns danstick</text>')
parts.append(f'<text x="730" y="40" font-size="24" font-weight="bold" fill="{INK}">After: each game owns its danstick</text>')
parts.append(f'<line x1="700" y1="60" x2="700" y2="{H - 90}" stroke="{GREY}" stroke-dasharray="6 6"/>')

box(30, 70, 640, 190, "gotg-ui (picker)", [
    before_ensure[:70],
    "beside.py: gotg-killswitch --overlay-only (seating)",
    "keys.py / clones.py: only clones and a seated keyboard",
    "hush.py: EVIOCGRAB on controller keyboards",
    "seats live as long as the picker",
], RED)
box(30, 330, 640, 130, "danstick daemon", ["follows the picker's pid", "seats from the picker carried into the game and back"], RED)
box(30, 530, 640, 120, "gotg play (client) + game", [before_follow, "DANSTICK_FOLLOW names the picker"], GREY)
arrow(350, 260, 350, 330, "starts, --follow picker", RED)
arrow(350, 530, 350, 460, "joins the picker's daemon", GREY)

box(730, 70, 640, 160, "gotg-ui (picker)", [
    "plain SDL: every pad, the keyboard, the mouse",
    "no daemon, no socket, no overlay, no grab",
    "removed: " + ", ".join(gone),
], GREEN)
box(730, 300, 640, 120, "gotg play (client) + game", [after_follow, after_ensure[:72]], BLUE)
box(730, 490, 640, 130, "danstick daemon (one per game)", ["fresh, nobody seated; join by holding over the game", "ends with the game; the picker is never seated"], BLUE)
arrow(1050, 230, 1050, 300, "spawns and waits", GREY)
arrow(1050, 420, 1050, 490, "starts, --follow game", BLUE)

parts.append(f'<text x="30" y="{H - 50}" font-size="14" fill="{INK}">Legend: red = what goes, blue = the game\'s danstick, green = the picker now. '
             f'Lines quoted from {escape(base)} and the branch; new e2e client: {escape(", ".join(added))}.</text>')
parts.append("</svg>")
open(out, "w").write("\n".join(parts))
print(out)
