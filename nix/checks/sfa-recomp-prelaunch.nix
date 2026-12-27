# sfa-recomp's first-run conversion and launch. With a fake dolphin-tool: a
# failed conversion exits, says so and leaves nothing behind; a stamped one is
# not converted again. With the real launcher, dolphin-tool and game, on an
# RVZ made here: windowed and full screen, every option the game is given is
# in its own --help, and the game opens the converted ISO with user/ in {state}.
{ pkgs, packages }:
let
  game = import ../../src/client/env/games/gamecube/usa.star_fox_assault.pc.nix {
    inherit pkgs;
    gotgPkgs.sfa-recomp = port;
  };
  port = packages.sfa-recomp;
  real = packages.env-gamecube-usa_star_fox_assault-pc;
  launch = pkgs.writeText "sfa-recomp-prelaunch.sh" game.preLaunch;
  # dolphin-tool fails while $FAKE_FAIL is set and counts its runs in $FAKE_RUNS.
  fakeTool = pkgs.writeShellScriptBin "dolphin-tool" ''
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do
      case "$1" in -o) out="$2" ;; -u) mkdir -p "$2" ;; esac
      shift
    done
    printf '%s' "''${FAKE_ID:-GF7E01}" >"$out"
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
  '';
  # A GameCube header (the USA id, the magic at 0x1C) and nothing else: the
  # game stops at the disc's main.dol, after its options and the disc path.
  discs =
    pkgs.runCommand "sfa-recomp-discs"
      {
        nativeBuildInputs = [ pkgs.dolphin-emu ];
      }
      ''
        mkdir -p $out
        { printf GF7E01; head -c 22 /dev/zero; printf '\xc2\x33\x9f\x3d'; head -c 4194272 /dev/zero; } >disc.iso
        dolphin-tool convert -u "$TMPDIR/u" -f rvz -b 131072 -c zstd -l 5 -i disc.iso -o $out/game.rvz
        cp disc.iso $out/game.iso
      '';
in
pkgs.runCommand "check-sfa-recomp-prelaunch"
  {
    nativeBuildInputs = [ pkgs.strace ];
  }
  ''
    set -u
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export state=$TMPDIR/state FAKE_RUNS=$TMPDIR/runs
    mkdir -p "$state"
    printf 'RVZ\001not a disc' >"$TMPDIR/game.rvz"
    export target=$TMPDIR/game.rvz
    run() { (cd "$TMPDIR" && PATH=${fakeTool}/bin:$PATH ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

    if FAKE_FAIL=1 run; then fail "a failed conversion launched the game"; fi
    grep -q "could not convert" "$TMPDIR/err" || { cat "$TMPDIR/err"; fail "no reason given"; }
    grep -q "out of space" "$TMPDIR/err" || fail "dolphin-tool's own reason was lost"
    [ -z "$(ls "$state/assets" | grep -v '^\.gotg-derived$' || true)" ] || { ls -a "$state/assets"; fail "a failed conversion left files"; }

    if FAKE_ID=GF7P01 run; then fail "the European disc launched"; fi
    grep -q "only the USA disc" "$TMPDIR/err" || fail "no reason for the wrong disc"
    [ ! -e "$state/assets/disc.iso" ] || fail "the wrong disc's ISO was kept"

    mkdir -p "$state/user/GF7E01/card_a" && echo save >"$state/user/GF7E01/card_a/a.gci"
    printf 'fps60=1\ncheck_updates=1\n' >"$state/user/launcher.cfg"
    run || { cat "$TMPDIR/err"; fail "a good conversion failed"; }
    [ "$(cat "$state/assets/disc.iso.stamp")" = "$(stat -c '%s %Y' "$target")" ] || fail "no stamp after success"
    [ -f "$state/assets/.gotg-derived" ] || fail "no uninstall marker"
    [ ! -e "$state/assets/tool" ] || fail "dolphin-tool's scratch folder was kept"
    [ "$(cat "$state/user/GF7E01/card_a/a.gci")" = save ] || fail "the save was touched"
    run
    [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || fail "a stamped ISO was converted again"
    [ "$(grep -c . "$state/user/launcher.cfg")" -eq 2 ] && grep -qx check_updates=0 "$state/user/launcher.cfg" &&
      grep -qx fps60=1 "$state/user/launcher.cfg" || { cat "$state/user/launcher.cfg"; fail "launcher.cfg"; }

    # An ISO is played where it is.
    target=${discs}/game.iso run || { cat "$TMPDIR/err"; fail "an ISO did not launch"; }
    [ "$(readlink "$state/assets/disc.iso")" = ${discs}/game.iso ] || fail "the ISO was not linked"
    [ ! -e "$state/assets/disc.iso.stamp" ] || fail "a stamp for a linked ISO"

    unset state
    if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then fail "an empty state ran"; fi

    # The real launcher, dolphin-tool and game. HOME is the build's.
    export HOME=$TMPDIR/home SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy
    mkdir -p "$HOME"
    ${port}/bin/sfa --help >"$TMPDIR/help"
    for fs in 0 1; do
      st=$TMPDIR/real$fs
      GOTG_ENV_STATE=$st GOTG_FULLSCREEN=$fs strace -f -qq -s 4096 -e trace=execve -e signal=none \
        -o "$TMPDIR/trace" timeout -k 2 60 ${real}/bin/gotg-play ${discs}/game.rvz >"$TMPDIR/out" 2>&1 || true
      sed -n 's|.*execve("${port}/bin/sfa", \[\(.*\)\], .*|\1|p' "$TMPDIR/trace" |
        sed 's/^"//; s/"$//; s/", "/\n/g' >"$TMPDIR/argv"
      [ "$(tail -n 1 "$TMPDIR/argv")" = "$st/assets/disc.iso" ] || { cat "$TMPDIR/out" "$TMPDIR/argv"; fail "$fs: not the ISO last"; }
      tail -n +2 "$TMPDIR/argv" | head -n -1 | while read -r a; do
        grep -q -- "^  $a " "$TMPDIR/help" || fail "$fs: $a is not in sfa --help"
      done || exit 1
      [ "$(grep -c -- '^--fullscreen$' "$TMPDIR/argv")" -eq "$fs" ] || { cat "$TMPDIR/argv"; fail "$fs: full screen"; }
      # It verifies the disc's main.dol: reaching that is the options taken and the ISO read.
      grep -qF "dvd: disc image $st/assets/disc.iso" "$st/user/sfa.log" || { cat "$TMPDIR/out"; fail "$fs: no sfa.log in {state}/user"; }
      grep -qF "isn't the one this program was built from" "$st/user/crash.log" || fail "$fs: never reached the disc"
      grep -qx check_updates=0 "$st/user/launcher.cfg" || fail "$fs: update check not off"
      [ "$(cat "$st/assets/disc.iso.stamp")" = "$(stat -c '%s %Y' ${discs}/game.rvz)" ] || fail "$fs: not converted"
      [ ! -e "$st/data/dolphin-emu" ] || fail "$fs: dolphin-tool wrote into XDG_DATA_HOME"
    done
    grep -qx 'export SFA_NO_UPDATE_CHECK=1' "$(readlink -f ${real}/bin/gotg-play)" || fail "no SFA_NO_UPDATE_CHECK"
    touch $out
  ''
