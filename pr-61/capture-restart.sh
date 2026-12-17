#!/usr/bin/env bash
# The desktop after dotfiles#78: a backend running libx264 since 11:37, then
# `gotg stream host` again, now that the NVENC build is cached. Tools recorded;
# the sunshine stand-in rotates its log_path on every start, as Sunshine does.
#   capture-restart.sh <checkout> <outfile>
set -euo pipefail
checkout="$1" out="$2"
BATS_TEST_TMPDIR="$(mktemp -d)"; export BATS_TEST_TMPDIR
# shellcheck source=/dev/null
source /workspace/GamesOnTheGo/tests/client/helper.bash
setup_env
export PATH=/tmp/proxy/bin:$PATH GOTG_BIN="$checkout/src/client/bin/gotg"
start_saves_service >/dev/null; trap stop_saves_service EXIT
code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite daniel 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
token="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
write_api_config "$token"
GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin stream grant daniel >/dev/null 2>&1
B="$TEST_TMP/bin"
export GOTG_SYSTEMCTL="$B/systemctl" GOTG_IP="$B/ip" GOTG_LSPCI="$B/lspci" GOTG_NIX="$B/nix" GOTG_SWAYMSG="$B/no-swaymsg"
make_stub "$GOTG_SYSTEMCTL" 'echo "systemctl $*" >>"'"$TEST_TMP"'/calls"' 'case "$*" in *--quiet*) ;; *is-active*) echo active ;; esac'
make_stub "$GOTG_IP" 'echo "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.42 uid 1000"'
make_stub "$GOTG_LSPCI" 'echo "01:00.0 VGA compatible controller: NVIDIA Corporation GA102 [GeForce RTX 3080 Ti]"'
mk() { make_stub "$1/bin/sunshine" 'echo "sunshine ${*:2}" >>"'"$TEST_TMP"'/calls"' \
  'l="$(sed -n "s/^log_path = //p" "$1")"; [ -z "$l" ] || { mv -f "$l" "$l.old" 2>/dev/null; : >"$l"; }' \
  'case "$*" in *--creds*) touch "$(sed -n "s/^credentials_file = //p" "$1")" ;; esac'
  make_stub "$1/bin/gotg-stream-session" 'true'; make_stub "$1/bin/openssl" 'true'; }
OLD="$TEST_TMP/x264-sunshine" NEW="$TEST_TMP/nvenc-sunshine"; mk "$OLD"; mk "$NEW"
make_stub "$GOTG_NIX" 'case "$*" in *--dry-run*) exit 0;; esac; while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "$(cat "'"$TEST_TMP"'/target")" "$2"; shift; done'
export GOTG_LIBRARY="$TEST_TMP/library"; mkdir -p "$GOTG_LIBRARY"
echo "$OLD" >"$TEST_TMP/target"
"$GOTG_BIN" stream host --name desktop --encoder default >/dev/null 2>&1
mkdir -p "$TEST_TMP/run"; python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TEST_TMP/run/wayland-1"
XDG_RUNTIME_DIR="$TEST_TMP/run" "$GOTG_BIN" stream run >/dev/null 2>&1 || true
pkill -f "tail -n 0 -F $GOTG_STATE_DIR" 2>/dev/null || true
echo "[11:37:02]: Info: Found H.264 encoder: libx264 [software]" >>"$GOTG_STATE_DIR/stream-sunshine.log"
echo "$NEW" >"$TEST_TMP/target"; : >"$TEST_TMP/calls"
short() { sed -e "s|$TEST_TMP/||g" -e "s|$checkout/src/client/bin/gotg|gotg|g"; }
{
  echo '# backend unit running x264-sunshine since 11:37; NVENC now cached'
  echo '$ gotg stream host --name desktop'
  "$GOTG_BIN" stream host --name desktop 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -v "^pair a client\|sound plays"
  echo
  echo "--- what host ran ---"
  grep -v "is-active\|daemon-reload" "$TEST_TMP/calls" | sed 's|/[^ ]*/sunshine.conf|sunshine.conf|; s|--creds gotg .*|--creds gotg <password>|'
  echo "--- the running backend's log ---"
  if grep -q libx264 "$GOTG_STATE_DIR/stream-sunshine.log"; then echo "kept: Found H.264 encoder: libx264 [software]"; else echo "empty: host's own sunshine run rotated it away"; fi
} | short >"$out"
cat "$out"
