# Project Midas as the launcher runs it, with a stand-in ROM: the real binary
# links, still has no network code (docs/ports.md says so), the preLaunch sets
# the display mode, and the built launcher starts the real binary with
# --rom-file and its root under {state} (it then refuses the stand-in).
{ pkgs, packages }:
let
  env = packages.env-n64-usa_goldeneye_007;
  port = packages.project-midas;
  bin = "${port}/bin/project-midas";
  elf = "${port}/share/project-midas/ProjectMidas";
  game = import ../../src/client/env/games/n64/usa.goldeneye_007.nix {
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs.project-midas = port;
  };
in
pkgs.runCommand "check-project-midas"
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

    ldd -r ${elf} >"$TMPDIR/ldd" 2>&1
    ! grep -qE 'not found|undefined symbol' "$TMPDIR/ldd" || { cat "$TMPDIR/ldd"; fail "${elf} does not link"; }
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"
    # It is shipped without an offline wrapper because it cannot reach the network.
    nm -D --undefined-only ${elf} >"$TMPDIR/imports"
    ! grep -qE ' (socket|connect|getaddrinfo|gethostbyname|dlopen|curl_[a-z_]+)@' "$TMPDIR/imports" \
      || fail "the binary now imports network calls or dlopen; re-check docs/ports.md"

    # $1: gotg_fullscreen; $2: a midas.ini to start from ("" for none); $3: the mode it must leave ("" for no ini).
    n=0
    probe() {
      n=$((n + 1))
      st="$TMPDIR/probe$n"
      mkdir -p "$st/midas"
      [ -z "$2" ] || printf '%b' "$2" >"$st/midas/midas.ini"
      for _ in 1 2; do
        (set -euo pipefail; state="$st"; gotg_fullscreen="$1"; source "$preLaunchPath") \
          2>"$TMPDIR/err" || { cat "$TMPDIR/err"; fail "the preLaunch failed"; }
      done
      ini="$st/midas/midas.ini"
      [ -e "$st/midas/Data/shaders_base.txt" ] || fail "shaders_base.txt not linked into the root"
      if [ -z "$3" ]; then
        [ ! -e "$ini" ] || fail "a fresh full-screen start must leave midas.ini to the game"
        return
      fi
      [ "$(grep -c '^fullscreen=' "$ini")" = 1 ] || fail "fullscreen not written once"
      grep -qx "fullscreen=$3" "$ini" || fail "fullscreen is not $3"
    }
    probe "" "" windowed
    probe --fullscreen "" ""
    probe "" '[video]\nmaxfps=60\n[display]\nfullscreen=fullscreen\nwidescreen=1\n' windowed
    probe --fullscreen '[display]\nwidescreen=1\n' fullscreen
    probe --fullscreen '[data]\nrom=x\n' fullscreen

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    state=$TMPDIR/real
    GOTG_ENV_STATE=$state timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err" || true
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    grep -qF "execve(\"${bin}\", [\"${bin}\", \"--rom-file\", \"$TMPDIR/standin.z64\"]" "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "Project Midas did not start with --rom-file"; }
    cat "$TMPDIR/out" "$TMPDIR/err" >"$TMPDIR/all"
    grep -qF "ge: root: $state/midas/ (GE_ROOT)" "$TMPDIR/all" || { cat "$TMPDIR/all"; fail "GE_ROOT not honoured"; }
    grep -qF "not a ROM (--rom-file)" "$TMPDIR/all" || { cat "$TMPDIR/all"; fail "--rom-file not read"; }
    touch $out
  ''
