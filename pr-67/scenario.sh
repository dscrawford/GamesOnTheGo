#!/usr/bin/env bash
# Real runs of the client against a real local service: <repo> <out.txt>
set -uo pipefail
repo="$1" out="$2"
T="$(mktemp -d)"
export HOME="$T/home" GOTG_CONFIG_DIR="$T/config" GOTG_STATE_DIR="$T/state" XDG_CONFIG_HOME="$T/xdg"
export GOTG_CONFIG_FILE="$GOTG_CONFIG_DIR/config.json" GOTG_GAMES_DIR="$T/Games" GOTG_LIBRARY="$T/library"
export GOTG_INHIBIT_BIN="$T/none" GOTG_BUSCTL="$T/none"
mkdir -p "$HOME" "$GOTG_CONFIG_DIR" "$GOTG_LIBRARY" "$GOTG_GAMES_DIR"; chmod 700 "$GOTG_CONFIG_DIR"
port=$((20000 + RANDOM % 20000))
env PYTHONPATH="$repo/src" GOTG_PROXY_TOKEN=t GOTG_ADMIN_TOKEN=admin-token GOTG_TOKENS_DB="$T/tokens.db" \
  GOTG_HOSTS_DB="$T/hosts.db" GOTG_MACHINES_DB="$T/machines.db" GOTG_STREAM_TOKEN=stream-token PORT=$port \
  python3 -m gotg.service.cli >"$T/service.log" 2>&1 &
svc=$!; trap 'kill $svc' EXIT
export GOTG_SERVICE_URL="http://127.0.0.1:$port"
for _ in $(seq 50); do curl -s -o /dev/null "$GOTG_SERVICE_URL/healthz" && break; sleep 0.1; done
G="$repo/src/client/bin/gotg"
claim() { local c; c="$(GOTG_ADMIN_TOKEN=admin-token "$G" admin invite "$1" 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$c\"}" | jq -r .token; }
as() { export GOTG_LIBRARY="$T/lib-$1"; mkdir -p "$GOTG_LIBRARY"; [[ -f "$GOTG_LIBRARY/flake.lock" ]] || pin "$OLD"; jq -n --arg u "$GOTG_SERVICE_URL" --arg t "$1" '{url:$u, token:$t}' >"$GOTG_CONFIG_DIR/api.json"; chmod 600 "$GOTG_CONFIG_DIR/api.json"; }
pin() { jq -n --arg r "$1" '{nodes:{gotg:{locked:{rev:$r},original:{type:"github",owner:"dscrawford",repo:"GamesOnTheGo"}}}}' >"$GOTG_LIBRARY/flake.lock"; }
show() { printf '%s $ gotg %s\n' "$1" "${*:2}"; "$G" "${@:2}" 2>&1 | sed 's/\x1b\[[0-9;]*m//g'; echo; }
OLD=8be41d7c0aa1e2f3b4c5d6e7f8091a2b3c4d5e6f NEW=3f9c2a1e5b7d9f0a1c3e5a7b9d1f3a5c7e9b1d3f
DESK="$(claim daniel-desktop)" DECK="$(claim daniel-deck)"
export GOTG_MACHINES_GOTG="$T/self"
printf '#!/usr/bin/env bash\njq ".nodes.gotg.locked.rev = \\"%s\\"" "$GOTG_LIBRARY/flake.lock" >"$GOTG_LIBRARY/l" && mv "$GOTG_LIBRARY/l" "$GOTG_LIBRARY/flake.lock"\necho "picker\t/nix/store/x-gotg-ui"\n' "$NEW" >"$T/self"; chmod +x "$T/self"
{
as "$DECK"; pin "$OLD"; "$G" machines sync >/dev/null 2>&1
as "$DESK"; pin "$NEW"; "$G" machines sync >/dev/null 2>&1
show "desktop" machines
show "desktop" machines ask daniel-deck
as "$DECK"
mkdir -p "$GOTG_STATE_DIR/locks"
( exec 9>"$GOTG_STATE_DIR/locks/playing.lock"; flock -s 9; exec sleep 5 ) & g=$!; sleep 0.3
show "deck (in a game)" machines sync
as "$DESK"; show "desktop" machines
kill $g; wait $g 2>/dev/null; as "$DECK"
show "deck (game over)" machines sync
as "$DESK"; show "desktop" machines
} >"$out"
