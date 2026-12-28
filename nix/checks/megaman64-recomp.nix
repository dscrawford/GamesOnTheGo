# Mega Man 64: Recompiled: the port links, the preLaunch stores the ROM under
# the name the port's launcher looks for and sets the window mode, and the
# built launcher starts the real binary with no arguments (no ROM here, so a
# stand-in; no display, so it stops at SDL).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_mega_man_64;
  port = packages.megaman64recomp;
  bin = "${port}/share/megaman64recomp/MegaMan64Recompiled";
  game = import ../../src/client/env/games/n64/usa.mega_man_64.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.megaman64recomp = port;
  };
in
pkgs.runCommand "check-megaman64-recomp"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.binutils
      pkgs.strace
      pkgs.jq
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
    config=.config/MegaMan64Recompiled
    stored=$config/megaman.n64.us.1.0.z64

    run() {
      (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>"$TMPDIR/err" \
        || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
    }
    wm() { jq -r .wm_option "$st/$config/graphics.json"; }

    # The preLaunch alone: the ROM is stored once, a stored one is kept, the
    # whole graphics.json is seeded, and only the window mode follows the launch.
    st="$TMPDIR/alone"
    mkdir -p "$st"
    run
    cmp -s "$st/$stored" "$TMPDIR/standin.z64" || fail "the ROM was not stored as $stored"
    [ "$(wm)" = Windowed ] || fail "windowed launch wrote $(wm)"
    [ "$(jq -r .rr_option "$st/$config/graphics.json")" = Display ] || fail "graphics.json not seeded whole"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA4X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    gotg_fullscreen=1 run
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(wm)" = Fullscreen ] || fail "full-screen launch wrote $(wm)"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA4X ] || fail "the player's graphics were lost"

    # The built launcher: the real binary is what starts, with no arguments.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "MegaMan64Recompiled did not start bare"; }
    grep -qF "$TMPDIR/real/$stored" "$TMPDIR/trace" || fail "the launcher did not store the ROM in its state"
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
