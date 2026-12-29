# Banjo: Recompiled: the port links, the preLaunch stores the ROM under the
# name the port's launcher looks for, and the built launcher starts the real
# binary with no arguments (no ROM here, so a stand-in; no display, so it
# stops at SDL).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_banjo_kazooie;
  port = packages.banjorecomp;
  bin = "${port}/share/banjorecomp/BanjoRecompiled";
  game = import ../../src/client/env/games/n64/usa.banjo_kazooie.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.banjorecomp = port;
  };
in
pkgs.runCommand "check-banjo-recomp"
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
    [ -z "$missing" ] || fail "unresolved: $missing"
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"

    # docs/ports.md says it opens no connection: it must import none of these.
    net="$(nm -D --undefined-only ${bin} | grep -E ' (socket|connect|getaddrinfo|gethostbyname)(@|$)' || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    stored=.config/BanjoRecompiled/bk.n64.us.1.0.z64

    # The preLaunch alone: the ROM is stored once, and a stored one is kept.
    st="$TMPDIR/alone"
    mkdir -p "$st"
    (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>"$TMPDIR/err" \
      || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
    cmp -s "$st/$stored" "$TMPDIR/standin.z64" || fail "the ROM was not stored as $stored"
    echo kept >"$st/$stored"
    (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>/dev/null
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"

    # The built launcher: the real binary is what starts, with no arguments.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "BanjoRecompiled did not start bare"; }
    grep -qF "$TMPDIR/real/$stored" "$TMPDIR/trace" || fail "the launcher did not store the ROM in its state"
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
