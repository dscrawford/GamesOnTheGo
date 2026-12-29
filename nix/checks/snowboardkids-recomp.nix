# Snowboard Kids: Recompiled: the port links, the preLaunch stores the ROM
# under the name the launcher looks for and keeps graphics.json whole, and the
# built launcher starts the real binary with --resume-game (no ROM here, so a
# stand-in; no display, so it stops at SDL).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_snowboard_kids;
  port = packages.snowboardkidsrecomp;
  bin = "${port}/share/snowboardkidsrecomp/SnowboardKidsRecompiled";
  game = import ../../src/client/env/games/n64/usa.snowboard_kids.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.snowboardkidsrecomp = port;
  };
in
pkgs.runCommand "check-snowboardkids-recomp"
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
    net="$(nm -D --undefined-only ${bin} | grep -E ' (socket|connect|getaddrinfo|gethostbyname|curl_easy_perform)(@|$)' || true)"
    [ -z "$net" ] || fail "the binary now imports: $net"
    # The auto-start rides on upstream's restart argument.
    grep -qaF -- '--resume-game=' ${bin} || fail "the binary no longer knows --resume-game="

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    config=.config/SnowboardKidsRecompiled
    stored=$config/snowboardkids.n64.us.z64
    export PATH=${pkgs.jq}/bin:$PATH

    # The preLaunch alone: the ROM is stored once and kept, graphics.json is
    # seeded whole, and only wm_option follows the launch.
    st="$TMPDIR/alone"
    mkdir -p "$st"
    (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; source "$preLaunchPath") 2>"$TMPDIR/err" \
      || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
    cmp -s "$st/$stored" "$TMPDIR/standin.z64" || fail "the ROM was not stored as $stored"
    [ "$(jq -r .wm_option "$st/$config/graphics.json")" = Windowed ] || fail "not windowed by default"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA2X ] || fail "graphics.json was not seeded whole"
    [ -e "$st/$config/controls.json" ] || fail "no controls seeded"
    echo kept >"$st/$stored"
    jq '.msaa_option = "MSAA4X"' "$st/$config/graphics.json" >"$TMPDIR/g" && mv "$TMPDIR/g" "$st/$config/graphics.json"
    (set -euo pipefail; state="$st"; target="$TMPDIR/standin.z64"; gotg_fullscreen=1; source "$preLaunchPath") 2>/dev/null
    [ "$(cat "$st/$stored")" = kept ] || fail "a stored ROM was copied over"
    [ "$(jq -r .wm_option "$st/$config/graphics.json")" = Fullscreen ] || fail "full screen not set"
    [ "$(jq -r .msaa_option "$st/$config/graphics.json")" = MSAA4X ] || fail "the player's graphics setting was lost"

    # The built launcher: the real binary is what starts, with the one argument.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    GOTG_ENV_STATE=$TMPDIR/real timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    grep -qF 'execve("${bin}", ["${bin}", "--resume-game=snowboardkids.n64.us"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "SnowboardKidsRecompiled did not start as expected"; }
    grep -qF "$TMPDIR/real/$stored" "$TMPDIR/trace" || fail "the launcher did not store the ROM in its state"
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
