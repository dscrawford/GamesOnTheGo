#!/usr/bin/env bash
# Writes the real launcher from the PR branch's cmd-steam.sh, then runs it as test 51 did before and after.
set -u
repo="$1" t="$(mktemp -d)"
GOTG_STATE_DIR="$t/state" GOTG_UI_ROOT="$t/state/picker" bash -c "
  log() { :; }; warn() { :; }; die() { exit 1; }
  source '$repo/src/client/lib/cmd-steam.sh'; cd /; steam_write_picker_launcher '$t/gotg-ui.sh'"
# What ubuntu-latest's /usr/bin:/bin gives it: mkdir among many things.
mkdir -p "$t/ubuntu-usr-bin" "$t/empty-path"
ln -s "$(command -v mkdir)" "$t/ubuntu-usr-bin/mkdir"
show() {
  local label="$1" path="$2" home="$t/home-$3"
  echo "## $label"
  echo "\$ env -i HOME=~ PATH=$4 bash gotg-ui.sh"
  out="$(env -i HOME="$home" PATH="$path" "$BASH" "$t/gotg-ui.sh" 2>&1)"; rc=$?
  echo "exit $rc, the terminal shows:"
  [[ -n "$out" ]] && sed 's/^/  /' <<<"$out" || echo "  (nothing)"
  log="$home/.local/state/gotg/logs/gotg-ui.log"
  [[ -f "$log" ]] && { echo "and the log file got it:"; sed 's/^/  /' "$log"; }
  echo
}
show "Before: PATH=/usr/bin:/bin on an Ubuntu runner (mkdir there)" "$t/ubuntu-usr-bin" a "/usr/bin:/bin"
show "After: PATH is an empty folder, on any machine" "$t/empty-path" b "<empty folder>"
