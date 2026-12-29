# Conker's Bad Fur Day: Reloaded: the port links, the preLaunch stores the ROM
# under the name the port looks for and sets the window mode, and the built
# launcher starts the real binary past its launcher menu. No ROM here, so a
# stand-in, which the real binary must reject and delete.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_conkers_bad_fur_day;
  port = packages.conkerbfdreloaded;
  bin = "${port}/share/conkerbfdreloaded/ConkerBFDReloaded";
  game = import ../../src/client/env/games/n64/usa.conkers_bad_fur_day.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.conkerbfdreloaded = port;
  };
in
pkgs.runCommand "check-conker-recomp"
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
    net="$(grep -E ' (socket|connect|getaddrinfo|gethostbyname)(@|$)' "$TMPDIR/imports" || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    config=.config/ConkerBFDReloaded
    stored=$config/conker.n64.us.1.0.z64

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
    [ "$(jq -r .conker_detail "$st/$config/graphics.json")" = AlwaysHighest ] || fail "graphics.json not seeded whole"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA2X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    gotg_fullscreen=1 run
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(wm)" = Fullscreen ] || fail "full-screen launch wrote $(wm)"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA2X ] || fail "the player's graphics were lost"
    echo broken >"$st/$config/graphics.json"
    run
    [ "$(jq -r .rr_option "$st/$config/graphics.json")" = Display ] || fail "an unreadable graphics.json was not replaced"

    # The built launcher: the real binary skips its menu, reads the ROM the
    # launcher stored in its state, deletes the stand-in as the wrong ROM, and
    # so has no game to start.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve,unlink,unlinkat -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}", "--seconds", "31536000"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "ConkerBFDReloaded did not start past its menu"; }
    grep -E 'unlink(at)?\(.*/real/'"$stored"'"' "$TMPDIR/trace" >"$TMPDIR/rejected" \
      || { cat "$TMPDIR/err"; fail "the real binary did not check the stored ROM"; }
    [ ! -e "$TMPDIR/real/$stored" ] || fail "the stand-in was accepted as the ROM"
    grep -qF "[host] no ROM yet" "$TMPDIR/err" || { cat "$TMPDIR/err"; fail "it did not try to start the game directly"; }
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
