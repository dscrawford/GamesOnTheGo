# Rocket-R as the launcher runs it, with a stand-in ROM: the real binary links,
# still has no network code (docs/ports.md says so), the preLaunch sets the
# window mode, and the built launcher starts the real binary with --config,
# --rom and --launch (it then refuses the stand-in).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_rocket_robot_on_wheels;
  port = packages.rocket-r;
  bin = "${port}/share/rocket-r/bin/Rocket-R";
  game = import ../../src/client/env/games/n64/usa.rocket_robot_on_wheels.nix {
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.rocket-r = port;
  };
in
pkgs.runCommand "check-rocket-r"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.strace
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    missing="$(ldd ${bin} | grep 'not found' || true)"
    [ -z "$missing" ] || fail "${bin}: $missing"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"
    # It is shipped without an offline wrapper because it cannot reach the network.
    nm -D --undefined-only ${bin} >"$TMPDIR/imports"
    ! grep -qE ' (socket|connect|getaddrinfo|gethostbyname|curl_[a-z_]+)@' "$TMPDIR/imports" \
      || fail "the binary now imports network calls; re-check docs/ports.md"

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"

    # $1: gotg_fullscreen; $2: the window_mode it must leave.
    probe() {
      st="$TMPDIR/probe$2"
      mkdir -p "$st"
      for _ in 1 2; do
        (set -euo pipefail; state="$st"; gotg_fullscreen="$1"; source "$preLaunchPath") \
          2>"$TMPDIR/err" || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
      done
      ini="$st/rocket-r/rocket-r-settings.ini"
      [ "$(grep -c '^window_mode=' "$ini")" = 1 ] || fail "window_mode not written once"
      grep -qx "window_mode=$2" "$ini" || fail "window_mode is not $2"
    }
    probe "" 0
    probe --fullscreen 1

    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    state=$TMPDIR/real
    GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    grep -qF "execve(\"${bin}\", [\"${bin}\", \"--config\", \"$state/rocket-r\", \"--rom\", \"$TMPDIR/standin.z64\", \"--launch\"]" "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "Rocket-R did not start with --config, --rom and --launch"; }
    cat "$TMPDIR/out" "$TMPDIR/err" >"$TMPDIR/all"
    ! grep -q 'Unknown or incomplete argument' "$TMPDIR/all" || fail "Rocket-R refused an option"
    [ -d "$state/rocket-r/logs" ] || fail "--config not honoured"
    touch $out
  ''
