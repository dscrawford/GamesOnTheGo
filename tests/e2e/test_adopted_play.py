"""A Play that adopts a running install starts the build its menu chose.

On a Deck in Game Mode, 2026-12-26: a mod chosen, Play Game pressed, and the
plain game started -- Mother 3 on env-gba, Paper Mario on env-n64, Sly 2 on
env-ps2 -- with the mod only on the next Play. An install or update of the game
was still running behind the grid; the Play adopted it and then started that
job's build, not the menu's.

The real picker, headless and pressed by keys, over a client that records
what it is asked.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
UI = os.path.join(HERE, "..", "..", "src", "ui")

# The image has no /usr/bin/env for a shebang.
BASH = shutil.which("bash") or "bash"

CLIENT = """\
printf '%s\\n' "$*" >>"$E2E_DIR/calls"
built="$E2E_DIR/built/${3//\\//_}.${4:-plain}"
case "$1 ${2:-}" in
  "complete ready") [[ -e "$built" ]] && echo ready || exit 1 ;;
  "complete installed") [[ ! -e "$E2E_DIR/built/n64_usa.zelda.plain" ]] || echo n64/usa.zelda ;;
  "install "*) sleep 4; touch "$E2E_DIR/built/${2//\\//_}.${3:-plain}" ;;
esac
exit 0
"""

# Install (the plain game), then the menu again: Mods, the mod, Play.
KEYS = ["RETURN", 1, "DOWN", "DOWN", "RETURN", 1, "RETURN", 1, "RETURN", "DOWN", "RETURN", "DOWN", "RETURN"]


def test_a_play_adopting_the_plain_install_plays_the_mod_chosen(tmp_path):
    env_dir = tmp_path / "env" / "games" / "n64"
    env_dir.mkdir(parents=True)
    (tmp_path / "env" / "n64.nix").write_text("")
    (env_dir / "usa.zelda.rando.nix").write_text("")
    for name in ("built", "state", "rt", "home"):
        (tmp_path / name).mkdir()
    catalog = tmp_path / "catalog.json"
    games = [{"id": i, "platform": "n64", "title": i, "handler": "file"} for i in ("usa.zelda", "usa.mario")]
    catalog.write_text(json.dumps({"version": 2, "games": games}))
    client = tmp_path / "gotg"
    client.write_text(f"#!{BASH}\n{CLIENT}")
    client.chmod(0o755)

    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(tmp_path / "home"),
        "XDG_RUNTIME_DIR": str(tmp_path / "rt"),
        "GOTG_STATE_DIR": str(tmp_path / "state"),
        "GOTG_UI_ENV": str(tmp_path / "env"),
        "GOTG_BIN": str(client),
        "E2E_DIR": str(tmp_path),
        "PYTHONPATH": UI,
        "SDL_VIDEODRIVER": "dummy",
        "SDL_AUDIODRIVER": "dummy",
        "GOTG_ANY_PAD": "1",
        "DANSTICK_SKIP_DAEMON_CHECK": "1",
    }
    ran = subprocess.run(
        [sys.executable, os.path.join(HERE, "picker_keys.py"), str(catalog), json.dumps(KEYS)],
        env=env, capture_output=True, text=True, timeout=120,
    )
    said = [json.loads(line) for line in ran.stdout.splitlines() if line.startswith("{")]
    heard = tmp_path / "calls"
    assert heard.exists(), ("the picker never ran its client", said, ran.stderr[-2000:])
    calls = heard.read_text().splitlines()
    installs = [c for c in calls if c.startswith("install ")]

    assert said and said[-1]["chosen"] == ["n64/usa.zelda", "play", "rando", None], (said, ran.stderr[-2000:])
    # The mod is built behind the picker's own screen, not by the launch.
    assert installs == ["install n64/usa.zelda plain", "install n64/usa.zelda rando"]
