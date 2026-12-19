#!/usr/bin/env bash
# <repo>: what a desktop with only GTA VI's larp and vodka built advertises, and what the service then answers.
set -euo pipefail
repo="$1"
export GOTG_STATE_DIR; GOTG_STATE_DIR="$(mktemp -d)"
mkdir -p "$GOTG_STATE_DIR"/games/xboxseries.world.grand_theft_auto_vi.{larp,vodka}
touch "$GOTG_STATE_DIR"/games/xboxseries.world.grand_theft_auto_vi.{larp,vodka}.by
first_line() { head -n1; }
eval "$(grep -E "^GOTG_(ID|PLATFORM)_RE=" "$repo/src/client/lib/common.sh")"
# shellcheck disable=SC1091
source "$repo/src/client/lib/library-play.sh"
# shellcheck disable=SC1091
source "$repo/src/client/lib/stream-game.sh"
echo "\$ ls ~/.local/state/gotg/games"
ls "$GOTG_STATE_DIR/games" | sed 's/^/  /'
echo "\$ stream_installed_keys   # PUT /stream/hosts/desktop/games"
keys="$(stream_installed_keys)"
sed 's/^/  /' <<<"$keys"
for q in "" vodka; do
  echo "\$ GET /stream/hosts?game=xboxseries/world.grand_theft_auto_vi${q:+&variant=$q}  → desktop's .game"
  KEYS="$keys" Q="$q" PYTHONPATH="$repo/src" python3 - <<'PY'
import json, os, tempfile, inspect
from pathlib import Path
from gotg.hosts import HostStore, parse_games, parse_host
s = HostStore(Path(tempfile.mkdtemp()) / "h.db")
h = {"name": "desktop", "backend": "sunshine", "address": "10.0.0.2", "port": 47989, "gpu": "", "capacity": 1,
     "protocol": 1, "platforms": ["xboxseries"]}
s.beat("dan", parse_host(h), v2=True)
s.put_games("dan", "desktop", parse_games({"games": os.environ["KEYS"].split()}))
kw = {"variant": os.environ["Q"]} if "variant" in inspect.signature(s.visible).parameters else {}
print("  " + json.dumps(s.visible("dan", game="xboxseries/world.grand_theft_auto_vi", **kw)[0]["game"]))
PY
done
stream_headless() { echo HEADLESS-1; }
stream_gamescope() { type -P ls; }
stream_playing_locally() { return 1; }
stream_locked() { return 1; }
for v in "" vodka; do
  echo "\$ request for ${v:-no variant}  → the desktop's claim check"
  why="$(stream_game_refusal xboxseries/world.grand_theft_auto_vi "$v" desktop)"
  echo "  ${why:-plays it}"
done
