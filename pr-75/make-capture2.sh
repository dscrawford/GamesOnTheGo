#!/bin/sh
# make-capture2.sh <stream.bats> <out.bats>: the desktop's evening, replayed against stream.bats' stubs.
set -e
sed -n '1,/^@test/p' "$1" | sed '$d' | sed 's|^load helper$|load /workspace/GamesOnTheGo/tests/client/helper|' >"$2"
cat >>"$2" <<'T'
@test "capture" {
  local code token api="$GOTG_CONFIG_DIR/stream-api.json" units="$XDG_CONFIG_HOME/systemd/user" u
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite web-desktop --user dscrawford 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  token="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  admin stream grant dscrawford
  jq -n --arg url "$GOTG_SERVICE_URL" --arg token "$token" '{url: $url, token: $token}' >"$api"
  chmod 600 "$api"
  for u in gotg-stream-heartbeat gotg-stream-bridge; do
    mkdir -p "$units/$u.service.d"
    printf '[Service]\nEnvironment=GOTG_API_FILE=%s\n' "$api" >"$units/$u.service.d/owner.conf"
  done
  make_stub "$TEST_TMP/path/hostname" 'echo nixos'
  export PATH="$TEST_TMP/path:$PATH"
  # The hand-made bridge: master's, with no `paired`.
  make_stub "$BRIDGE/bin/gotg-stream-bridge" '[ "$1" != paired ] || { echo "error: invalid choice: paired" >&2; exit 2; }'
  lists() {
    printf 'website (dscrawford) lists: %s\n' "$(hosts_json "$token" | jq -c '[.hosts[] | select(.shared | not) | .name]')"
    printf 'gotg login (daniel) lists:  %s\n' "$(hosts_json | jq -c '[.hosts[] | select(.shared | not) | .name]')"
  }
  gotg stream host --name desktop
  { echo '$ gotg stream host --name desktop     # owner.conf drop-ins in place'; printf '%s\n' "$stderr" | grep -v '^building\|^pair a client\|^while a client'; lists; } >"$CAPTURE_OUT"
  gotg stream host
  { echo; echo '$ gotg stream host                    # again, no flags'; printf '%s\n' "$stderr" | grep -v '^building\|^pair a client\|^while a client'; lists; } >>"$CAPTURE_OUT"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  { echo; echo '$ gotg stream status'; printf '%s\n' "$output" | grep -E '^(host|owner|bridge|browser|reach|registry|  )'; } >>"$CAPTURE_OUT"
}
T
