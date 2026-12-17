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
make_stub "$GOTG_LSPCI" 'exit 127'
export GOTG_SYS="$TEST_TMP/sys" GOTG_PROC="$TEST_TMP/proc"
mkdir -p "$GOTG_SYS/class/drm/card1/device" "$GOTG_PROC/driver/nvidia/gpus/0"
echo 0x10de >"$GOTG_SYS/class/drm/card1/device/vendor"
printf "Model: \t NVIDIA GeForce RTX 3080 Ti\n" >"$GOTG_PROC/driver/nvidia/gpus/0/information"
make_stub "$GOTG_SWAYMSG" 'echo "[{\"name\": \"DP-2\", \"focused\": true}]"'
BACKEND="$TEST_TMP/backend"
make_stub "$GOTG_NIX" 'case "$*" in *--dry-run*) printf "these 13 derivations will be built:\n  /nix/store/aaaa-sunshine-2026.914.233613.drv\nthese 129 paths will be fetched (973.6 MiB download, 3.9 GiB unpacked):\n" >&2; exit 0;; esac; echo "nix $*" >>"'"$TEST_TMP"'/nixcalls"; while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "'"$BACKEND"'" "$2"; shift; done'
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
  echo '# RTX 3080 Ti, no lspci on PATH, only cache.nixos.org'
  echo '$ gotg stream host --name desktop'
  "$GOTG_BIN" stream host --name desktop 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -v "^pair a client\|sound plays" || echo "[exit $?]"
  echo
  echo "--- what was built ---"
  grep -o 'build [^ ]*#[a-z-]*' "$TEST_TMP/nixcalls" | sed 's|.*#|#|'
  echo "--- the GPU the registry has ---"
  curl -fsS -H "Authorization: Bearer $token" "$GOTG_SERVICE_URL/stream/hosts" | jq -r '.hosts[0].gpu | if . == "" then "(empty)" else . end'
  echo
  echo "Info: Found H.264 encoder: libx264 [software]" >"$GOTG_STATE_DIR/stream-sunshine.log"
  echo '$ gotg stream status | grep encoder'
  "$GOTG_BIN" stream status 2>&1 | grep encoder
} | short >"$out"
