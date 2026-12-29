# BM64U2Recompiled: the port links, the preLaunch seeds the controls,
# stores the ROM under the name the port looks for and sets the window mode,
# and the built launcher starts the real binary with `--game bm64u2`, which
# looks up that stored ROM. No ROM here, so a stand-in, which the port rejects.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_bomberman_64_the_second_attack;
  port = packages.bm64u2recomp;
  bin = "${port}/share/bm64u2recomp/BM64U2Recompiled";
  game = import ../../src/client/env/games/n64/usa.bomberman_64_the_second_attack.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.bm64u2recomp = port;
  };
in
pkgs.runCommand "check-bm64u2-recomp"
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
    config=.config/bm64u2
    stored=$config/bm64u2_us.z64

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
    [ "$(jq -r .ar_option "$st/$config/graphics.json")" = Expand ] || fail "graphics.json not seeded whole"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA4X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    gotg_fullscreen=1 run
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(wm)" = Fullscreen ] || fail "full-screen launch wrote $(wm)"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA4X ] || fail "the player's graphics were lost"
    echo broken >"$st/$config/graphics.json"
    run
    [ "$(jq -r .rr_option "$st/$config/graphics.json")" = Display ] || fail "an unreadable graphics.json was not replaced"

    # The built launcher: the real binary starts with --game, from the ROM the
    # launcher stored in its state.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}", "--game", "bm64u2"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "BM64U2Recompiled did not start with --game bm64u2"; }
    # --game is read: the port checked the stored stand-in, deleted it for its
    # hash and said so, so a real ROM there would have started the game.
    [ ! -e "$TMPDIR/real/$stored" ] || fail "the port did not check the stored ROM"
    grep -qF 'Game "bm64u2" does not have a valid ROM' "$TMPDIR/out" "$TMPDIR/err" \
      || { cat "$TMPDIR/out" "$TMPDIR/err"; fail "the real binary did not take --game bm64u2"; }
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
