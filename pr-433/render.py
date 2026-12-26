"""Before/after for PR 433: what the real picker asks the client when Play adopts a running install.

Runs tests/e2e/picker_keys.py over a recording client against two checkouts
(BEFORE = development, AFTER = the PR branch) and draws both call logs.
usage: render.py BEFORE_REPO AFTER_REPO OUT.png
"""
import json, os, subprocess, sys, tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

CLIENT = r'''#!/usr/bin/env bash
printf '%s\n' "$*" >>"$E2E_DIR/calls"
built="$E2E_DIR/built/${3//\//_}.${4:-plain}"
case "$1 ${2:-}" in
  "complete ready") [[ -e "$built" ]] && echo ready || exit 1 ;;
  "complete installed") [[ ! -e "$E2E_DIR/built/n64_usa.zelda.plain" ]] || echo n64/usa.zelda ;;
  "install "*) sleep 4; touch "$E2E_DIR/built/${2//\//_}.${3:-plain}" ;;
esac
exit 0
'''
KEYS = ["RETURN", 1, "DOWN", "DOWN", "RETURN", 1, "RETURN", 1, "RETURN", "DOWN", "RETURN", "DOWN", "RETURN"]
DRIVER = Path(sys.argv[2]) / "tests/e2e/picker_keys.py"


def run(repo):
    t = Path(tempfile.mkdtemp())
    (t / "env/games/n64").mkdir(parents=True)
    (t / "env/n64.nix").write_text("")
    (t / "env/games/n64/usa.zelda.rando.nix").write_text("")
    for n in ("built", "state", "rt", "home"):
        (t / n).mkdir()
    games = [{"id": i, "platform": "n64", "title": i, "handler": "file"} for i in ("usa.zelda", "usa.mario")]
    (t / "catalog.json").write_text(json.dumps({"version": 2, "games": games}))
    (t / "gotg").write_text(CLIENT)
    (t / "gotg").chmod(0o755)
    env = dict(PATH=os.environ["PATH"], HOME=str(t / "home"), XDG_RUNTIME_DIR=str(t / "rt"),
               GOTG_STATE_DIR=str(t / "state"), GOTG_UI_ENV=str(t / "env"), GOTG_BIN=str(t / "gotg"),
               E2E_DIR=str(t), PYTHONPATH=str(Path(repo) / "src/ui"), SDL_VIDEODRIVER="dummy",
               SDL_AUDIODRIVER="dummy", GOTG_ANY_PAD="1", DANSTICK_SKIP_DAEMON_CHECK="1")
    out = subprocess.run([sys.executable, str(DRIVER), str(t / "catalog.json"), json.dumps(KEYS)],
                         env=env, capture_output=True, text=True, timeout=120).stdout
    chosen = [json.loads(line) for line in out.splitlines() if line.startswith("{")][-1]["chosen"]
    calls = [c for c in (t / "calls").read_text().splitlines()
             if c.split()[0] in ("install", "play") or c.startswith(("complete ready", "saves check"))]
    game, verb, variant, version = chosen
    calls.append(" ".join(["gotg", verb, game, *([variant] if variant else [])]) + "    <- what the picker launches")
    return calls


def font(size, bold=False):
    name = "DejaVuSansMono-Bold.ttf" if bold else "DejaVuSansMono.ttf"
    return ImageFont.truetype(os.path.join(os.environ["FONTS"], name), size)


panels = [("Before (development): Play adopts the plain install, the mod is dropped", run(sys.argv[1]), (200, 60, 60)),
          ("After (PR 433): the adopting Play keeps the mod its menu chose", run(sys.argv[2]), (40, 140, 70))]
W, line = 1500, 30
H = 150 + sum(70 + line * len(c) for _, c, _ in panels)
img = Image.new("RGB", (W, H), (18, 18, 22))
d = ImageDraw.Draw(img)
d.text((30, 20), "Install (plain game) running behind the grid, then: Mods -> rando -> Play Game", font=font(24, True), fill="white")
d.text((30, 58), "Real picker, headless, pressed by keys; each line is a call it made to the client (recorded).",
       font=font(17), fill=(170, 170, 180))
y = 110
for title, calls, colour in panels:
    d.text((30, y), title, font=font(21, True), fill=colour)
    y += 40
    for c in calls:
        last = c.startswith("gotg ")
        d.text((50, y), c if last else "gotg " + c, font=font(19, last), fill=colour if last else (220, 220, 225))
        y += line
    y += 30
img.save(sys.argv[3])
print(json.dumps([c for _, c, _ in panels], indent=1))
