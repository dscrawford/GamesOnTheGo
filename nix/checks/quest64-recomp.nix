# Quest64Tale Recompiled: the port links, the preLaunch stores the ROM under
# the name the port looks for and sets the window mode, and the built launcher
# starts the real binary with no arguments. No ROM here, so a stand-in; the
# sandbox has no sound card, so the binary stops at its audio init, which it
# reports.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_quest_64;
  port = packages.quest64recomp;
  bin = "${port}/share/quest64recomp/Quest64Recompiled";
  game = import ../../src/client/env/games/n64/usa.quest_64.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.quest64recomp = port;
  };
in
pkgs.runCommand "check-quest64-recomp"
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

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    config=.config/Quest64Recompiled
    stored=$config/quest64_us.z64

    run() {
      (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>"$TMPDIR/err" \
        || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
    }
    wm() { jq -r .wm_option "$st/$config/graphics.json"; }

    # The preLaunch alone: the ROM is stored once, the controls are the port's
    # own, and only the window mode follows the launch.
    st="$TMPDIR/alone"
    mkdir -p "$st"
    run
    cmp -s "$st/$stored" "$TMPDIR/standin.z64" || fail "the ROM was not stored as $stored"
    [ ! -e "$st/$config/controls.json" ] || fail "RecompFrontend controls were seeded"
    [ "$(wm)" = Windowed ] || fail "windowed launch wrote $(wm)"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA4X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    gotg_fullscreen=1 run
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(wm)" = Fullscreen ] || fail "full-screen launch wrote $(wm)"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA4X ] || fail "the player's graphics were lost"
    echo broken >"$st/$config/graphics.json"
    run
    [ "$(wm)" = Windowed ] || fail "an unreadable graphics.json was not replaced"

    # The built launcher: the real binary starts bare, from the ROM the
    # launcher stored in its state, and runs until it needs an audio device.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "Quest64Recompiled did not start bare"; }
    cmp -s "$TMPDIR/real/$stored" "$TMPDIR/standin.z64" || fail "the launcher did not store the ROM in its state"
    cat "$TMPDIR/out" "$TMPDIR/err" | grep -qF 'SDL error opening audio device' \
      || { cat "$TMPDIR/out" "$TMPDIR/err"; fail "the real binary did not reach its audio init"; }
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
