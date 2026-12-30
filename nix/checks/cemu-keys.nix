# The Wii U keys the client fetched reach Cemu's own keys.txt, once, beside what was there.
{ pkgs }:
let
  platform = import ../../src/client/env/wiiu.nix { inherit pkgs; };
  launch = pkgs.writeText "wiiu-prelaunch.sh" platform.preLaunch;
  fetched = pkgs.writeText "keys.txt" ''
    # Wii U keys for Cemu
    0123456789abcdef0123456789abcdef # Wii U common key
    fedcba9876543210fedcba9876543210 # A Disc (USA)
  '';
in
pkgs.runCommand "check-cemu-keys" { } ''
  set -u
  export HOME=$TMPDIR/home state=$TMPDIR/state
  unset XDG_DATA_HOME
  cemu=$HOME/.local/share/Cemu/keys.txt
  fail() { echo "FAIL: $*" >&2; [ -f "$cemu" ] && cat "$cemu" >&2; exit 1; }
  run() { ${pkgs.bash}/bin/bash -euo pipefail ${launch} || fail "the preLaunch failed"; }
  count() { grep -c "$1" "$cemu" || true; }

  # Nothing fetched: Cemu's directory is not touched.
  run
  [ ! -e "$cemu" ] || fail "a keys.txt with nothing to put in it"

  # A first launch: both keys, and not world-readable.
  mkdir -p "$state/keys" && cp ${fetched} "$state/keys/keys.txt"
  run
  [ "$(count 0123456789abcdef0123456789abcdef)" -eq 1 ] || fail "no common key"
  [ "$(count fedcba9876543210fedcba9876543210)" -eq 1 ] || fail "no disc key"
  [ "$(stat -c %a "$cemu")" = 600 ] || fail "mode $(stat -c %a "$cemu")"
  ! grep -q "^# Wii U keys" "$cemu" || fail "a comment line was copied"

  # Again: nothing doubled.
  run
  [ "$(count fedcba9876543210fedcba9876543210)" -eq 1 ] || fail "a key added twice"

  # Cemu's own file, with a key somebody typed in their own spelling: kept, not repeated.
  printf '%s\r\n' "# this file contains keys" "541b9889519b27d363cd21604b97c67a # example key" \
    "01234567-89AB-CDEF-0123-456789ABCDEF # typed by hand" >"$cemu"
  run
  [ "$(count 541b9889519b27d363cd21604b97c67a)" -eq 1 ] || fail "Cemu's example went"
  [ "$(count "typed by hand")" -eq 1 ] || fail "the hand-typed key went"
  [ "$(count 0123456789abcdef0123456789abcdef)" -eq 0 ] || fail "the common key was added beside its other spelling"
  [ "$(count fedcba9876543210fedcba9876543210)" -eq 1 ] || fail "the disc key was not added"

  # XDG_DATA_HOME, when the person has one, is where Cemu looks.
  export XDG_DATA_HOME=$TMPDIR/xdg
  run
  [ "$(grep -c fedcba9876543210fedcba9876543210 "$XDG_DATA_HOME/Cemu/keys.txt")" -eq 1 ] || fail "not under XDG_DATA_HOME"
  touch $out
''
