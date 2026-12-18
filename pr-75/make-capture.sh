#!/bin/sh
# make-capture.sh <stream.bats> <out.bats>: stream.bats' setup plus one capture test.
set -e
sed -n '1,/^@test/p' "$1" | sed '$d' | sed 's|^load helper$|load /workspace/GamesOnTheGo/tests/client/helper|' >"$2"
cat >>"$2" <<'T'
@test "capture" {
  if type unpaired_bridge >/dev/null 2>&1; then unpaired_bridge; else fake_sunshine_api; fi
  gotg stream host --name desk
  { echo '$ gotg stream host --name desk'; printf '%s\n' "$stderr"; } >"$CAPTURE_OUT"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  { echo; echo '$ gotg stream status'; printf '%s\n' "$output"; } >>"$CAPTURE_OUT"
  gotg stream host --name desk
  { echo; echo '$ gotg stream host --name desk   # again'; printf '%s\n' "$stderr"; } >>"$CAPTURE_OUT"
}
T
