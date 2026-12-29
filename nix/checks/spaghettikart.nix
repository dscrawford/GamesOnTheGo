# SpaghettiKart: the port and its Torch link, and the built launcher runs the
# real ones. No ROM here, so a stand-in: Torch must refuse it, say so and the
# game must not start; with an archive already made, the game is what starts,
# bare, and Torch is not run again.
{ pkgs, packages }:
let
  env = packages.env-n64-usa_mario_kart_64;
  port = packages.spaghettikart;
  torch = packages.spaghettikart-torch;
  bin = "${port}/share/spaghettikart/Spaghettify";
  game = import ../../src/client/env/games/n64/usa.mario_kart_64.nix {
    inherit pkgs;
    inherit (pkgs) lib;
    helpers = import ../../src/client/env/machinery/helpers.nix {
      inherit pkgs;
      inherit (pkgs) lib;
    };
    gotgPkgs = {
      spaghettikart = port;
      spaghettikart-torch = torch;
    };
  };
in
pkgs.runCommand "check-spaghettikart"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.strace
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    for b in ${bin} ${torch}/bin/torch; do
      missing="$(ldd $b | grep 'not found' || true)"
      [ -z "$missing" ] || fail "$b unresolved: $missing"
    done
    [ -e ${env}/share/gotg/native-port ] || fail "not marked a native port"

    # An empty state must stop the preLaunch before its rm -rf.
    if (set -eo pipefail; state=; target=x; cd "$TMPDIR"; source "$preLaunchPath") 2>"$TMPDIR/err"; then
      fail "an empty state ran"
    fi
    grep -q "state" "$TMPDIR/err" || { cat "$TMPDIR/err"; fail "an empty state was not what stopped it"; }

    printf '\x80\x37\x12\x40not-a-real-rom' >"$TMPDIR/standin.z64"
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    play() { # state dir; the run's execve trace in $TMPDIR/trace
      GOTG_ENV_STATE=$1 timeout 120 strace -f -qq -s 4096 -e trace=execve -e signal=none \
        -o "$TMPDIR/trace" ${env}/bin/gotg-play "$TMPDIR/standin.z64" >"$TMPDIR/out" 2>"$TMPDIR/err"
    }

    st=$TMPDIR/refused
    if play "$st"; then fail "a stand-in ROM played"; fi
    grep -qF 'execve("${torch}/bin/torch", ' "$TMPDIR/trace" || { cat "$TMPDIR/err"; fail "Torch was not run"; }
    grep -q "could not extract SpaghettiKart's assets" "$TMPDIR/err" || { cat "$TMPDIR/err"; fail "no reason given"; }
    ! grep -qF 'execve("${bin}"' "$TMPDIR/trace" || fail "the game started without its archive"
    [ ! -e "$st/kart/mk64.o2r" ] || fail "a refused ROM left an archive"

    st=$TMPDIR/made
    mkdir -p "$st/kart"
    echo archive >"$st/kart/mk64.o2r"
    printf '%s' "${pkgs.lib.getVersion port}" >"$st/kart/.gotg-archive-version"
    play "$st" || true
    grep -qF 'execve("${bin}", ["${bin}"], ' "$TMPDIR/trace" \
      || { cat "$TMPDIR/err"; grep execve "$TMPDIR/trace" | tail -5; fail "Spaghettify did not start bare"; }
    ! grep -qF 'execve("${torch}/bin/torch", ' "$TMPDIR/trace" || fail "a stamped archive was made again"
    [ "$(cat "$st/kart/mk64.o2r")" = archive ] || fail "a stamped archive was replaced"
    ! grep -qE 'retroarch"|/ares"' "$TMPDIR/trace" || fail "the platform's emulator started"
    touch $out
  ''
