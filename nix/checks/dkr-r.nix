# DKR-R as the launcher runs it, with a stand-in ROM: the real binary links,
# the preLaunch turns the update check off and sets the window mode, and the
# built launcher starts the real binary through the offline wrapper with
# --config and --rom (it then refuses the stand-in). Where this builder allows
# no user namespace, the wrapper must refuse to start it instead.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_diddy_kong_racing_rev1;
  port = packages.dkr-r;
  bin = "${port}/share/dkr-r/bin/DKR-R";
  game = import ../../src/client/env/games/n64/usa.diddy_kong_racing_rev1.nix {
    inherit pkgs;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.dkr-r = port;
  };
in
pkgs.runCommand "check-dkr-r"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.strace
      pkgs.jq
      pkgs.util-linux
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    for f in ${bin} ${port}/share/dkr-r/libexec/dkr-r/*; do
      missing="$(ldd "$f" | grep 'not found' || true)"
      [ -z "$missing" ] || fail "$f: $missing"
    done
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"
    # docs/ports.md says it can reach the network by itself; that is why the wrapper exists.
    nm -D --undefined-only ${bin} >"$TMPDIR/imports"
    grep -qE ' (connect|getaddrinfo)@' "$TMPDIR/imports" || fail "the binary no longer imports connect"

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"

    # $1: gotg_fullscreen; $2: the window_mode it must leave.
    probe() {
      st="$TMPDIR/probe$2"
      mkdir -p "$st"
      for _ in 1 2; do
        (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; gotg_fullscreen="$1"; source "$preLaunchPath") \
          2>"$TMPDIR/err" || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
      done
      jq -e '.automatic == false' "$st/dkr-r/updates/preferences.json" >/dev/null || fail "update check left on"
      [ "$(grep -c '^window_mode=' "$st/dkr-r/dkr-port-settings.ini")" = 1 ] || fail "window_mode not written once"
      grep -qx "window_mode=$2" "$st/dkr-r/dkr-port-settings.ini" || fail "window_mode is not $2"
      cmp -s "$st/dkr-r/dkr.us.v77.z64" "$TMPDIR/standin.z64" || fail "the ROM was not stored"
    }
    probe "" 0
    probe 1 1

    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    state=$TMPDIR/real
    GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    grep -qF '${port}/bin/dkr-r-offline' "$TMPDIR/trace" || fail "the offline wrapper did not start"
    if unshare --user --map-root-user --net true 2>/dev/null; then
      echo "user namespaces here: the real binary is started"
      grep -qF "execve(\"${bin}\", [\"${bin}\", \"--config\", \"$state/dkr-r\", \"--rom\", \"$TMPDIR/standin.z64\"]" "$TMPDIR/trace" \
        || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "DKR-R did not start with --config and --rom"; }
      ! grep -q 'Unknown DKR-R option' "$TMPDIR/err" || fail "DKR-R refused an option"
      [ -d "$state/dkr-r/updates" ] || fail "--config not honoured"
    else
      echo "no user namespaces here: the wrapper must refuse"
      ! grep -qF 'execve("${bin}"' "$TMPDIR/trace" || fail "DKR-R started although it could not be cut off"
      grep -q 'cannot be started without network' "$TMPDIR/err" || fail "the wrapper did not say why"
    fi
    touch $out
  ''
