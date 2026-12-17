#!/usr/bin/env bash
# Runs `gotg stream host` from one checkout against a real GOTG service, with
# the machine's tools recorded, and prints what a person sees plus the files written.
#   capture.sh <checkout> <outfile>
set -euo pipefail
checkout="$1" out="$2"
BATS_TEST_TMPDIR="$(mktemp -d)"
export BATS_TEST_TMPDIR
# shellcheck source=/dev/null
source /workspace/GamesOnTheGo/tests/client/helper.bash
setup_env
export PATH=/tmp/proxy/bin:$PATH GOTG_BIN="$checkout/src/client/bin/gotg"
start_saves_service >/dev/null
trap stop_saves_service EXIT
code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite daniel 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
token="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
write_api_config "$token"
GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin stream grant daniel >/dev/null 2>&1
B="$TEST_TMP/bin"
export GOTG_SYSTEMCTL="$B/systemctl" GOTG_IP="$B/ip" GOTG_LSPCI="$B/lspci" GOTG_NIX="$B/nix" GOTG_SWAYMSG="$B/swaymsg"
make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *--quiet*) ;; *is-active*) echo active ;; esac'
make_stub "$GOTG_IP" 'echo "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.42 uid 1000"'
make_stub "$GOTG_LSPCI" 'echo "01:00.0 VGA compatible controller: NVIDIA Corporation AD103 [GeForce RTX 4080]"'
make_stub "$GOTG_SWAYMSG" 'echo "[{\"name\": \"DP-2\", \"focused\": true}]"'
BACKEND="$TEST_TMP/backend"
make_stub "$GOTG_NIX" 'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "'"$BACKEND"'" "$2"; shift; done'
make_stub "$BACKEND/bin/sunshine" 'true'
make_stub "$BACKEND/bin/gotg-stream-session" 'true'
make_stub "$BACKEND/bin/openssl" 'true'
export GOTG_LIBRARY="$TEST_TMP/library"
mkdir -p "$GOTG_LIBRARY"
export SWAYSOCK=/run/user/1000/sway-ipc.sock
units="$XDG_CONFIG_HOME/systemd/user"
short() { sed -e "s|$TEST_TMP/state|~/.local/state/gotg|g" -e "s|$TEST_TMP/config|~/.config/gotg|g" \
  -e "s|$XDG_CONFIG_HOME|~/.config|g" -e "s|$TEST_TMP|/tmp|g" -e "s|$checkout/src/client/bin/gotg|gotg|g"; }
{
  echo '$ gotg stream host --name desktop'
  "$GOTG_BIN" stream host --name desktop 2>&1 | sed 's/\x1b\[[0-9;]*m//g' || echo "[exit $?]"
  echo
  echo "--- gotg-stream-backend.service ---"
  grep -E '^(PartOf|After|ExecStart|WantedBy)=' "$units/gotg-stream-backend.service"
  if [[ -f "$XDG_CONFIG_HOME/sunshine/apps.json" ]]; then
    echo "--- ~/.config/sunshine/apps.json (the person's own) ---"
    jq -c '.apps[]' "$XDG_CONFIG_HOME/sunshine/apps.json"
  fi
  if [[ -f "$GOTG_CONFIG_DIR/stream/sunshine/apps.json" ]]; then
    echo "--- GOTG's Sunshine app ---"
    jq -r '.apps[] | "cmd:  \(.cmd)", "undo: \(.["prep-cmd"][0].undo)"' "$GOTG_CONFIG_DIR/stream/sunshine/apps.json"
    echo
    echo '$ gotg stream status'
    "$GOTG_BIN" stream status 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
  fi
} | short >"$out"
