# Excitebike 64: Recompiled: the port links, the preLaunch seeds the controls,
# stores the ROM under the name the port looks for and sets the window mode,
# and the built launcher starts the real binary with `--boot`. No ROM here, so
# a stand-in; no display or sound card, so the binary stops at SDL's init,
# which it prints.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_excitebike_64_rev1;
  port = packages.excitebike64recomp;
  bin = "${port}/share/excitebike64recomp/Excitebike64Recompiled";
  game = import ../../src/client/env/games/n64/usa.excitebike_64_rev1.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.excitebike64recomp = port;
  };
in
pkgs.runCommand "check-excitebike64-recomp"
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
    nm -D --undefined-only ${bin} >"$TMPDIR/imports"
    net="$(grep -E ' (socket|connect|getaddrinfo|gethostbyname|curl_easy_perform)(@|$)' "$TMPDIR/imports" || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"
    # The launcher passes --boot; a bump that drops it would leave the game on its launcher.
    grep -qaF -- '--boot: no valid stored ROM' ${bin} || fail "the binary no longer knows --boot"

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    config=.config/Excitebike64Recompiled
    stored=$config/excitebike64.n64.us.1.1.z64

    run() {
      (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>"$TMPDIR/err" \
        || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
    }
    wm() { jq -r .wm_option "$st/$config/graphics.json"; }

    # The preLaunch alone: controls are seeded, the ROM is stored once, the
    # whole graphics.json is seeded, and only the window mode follows the launch.
    st="$TMPDIR/alone"
    mkdir -p "$st"
    run
    [ "$(jq -r .version "$st/$config/controls.json")" = 3 ] || fail "no controls seeded"
    cmp -s "$st/$stored" "$TMPDIR/standin.z64" || fail "the ROM was not stored as $stored"
    [ "$(wm)" = Windowed ] || fail "windowed launch wrote $(wm)"
    [ "$(jq -r .rr_option "$st/$config/graphics.json")" = Display ] || fail "graphics.json not seeded whole"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA4X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    gotg_fullscreen=1 run
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(wm)" = Fullscreen ] || fail "full-screen launch wrote $(wm)"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA4X ] || fail "the player's graphics were lost"
    echo broken >"$st/$config/graphics.json"
    run
    [ "$(jq -r .hr_option "$st/$config/graphics.json")" = Clamp16x9 ] || fail "an unreadable graphics.json was not replaced"

    # The built launcher: the real binary starts with --boot, from the ROM the
    # launcher stored in its state, and runs until it needs a sound card.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}", "--boot"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "Excitebike64Recompiled did not start with --boot"; }
    cmp -s "$TMPDIR/real/$stored" "$TMPDIR/standin.z64" || fail "the launcher did not store the ROM in its state"
    grep -qE 'SDL error opening audio device|Failed to initialize SDL2' "$TMPDIR/err" \
      || { cat "$TMPDIR/err"; fail "the real binary stopped somewhere unexpected"; }
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
