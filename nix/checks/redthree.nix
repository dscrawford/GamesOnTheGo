# Red Three as the launcher runs it: the real binary, the env's exact argv and
# variables, on a blank GLRE64 RVZ. It has no --help, so each option must be
# in the binary and --disc must be the one it reads. Red Three needs AVX2; a
# builder without it runs the same binary under qemu-user -cpu max.
{ pkgs, packages }:
let
  port = packages.redthree;
  env = packages.env-gamecube-usa_star_wars_rogue_squadron_iii_rebel_strike-pc;
  game = import ../../src/client/env/games/gamecube/usa.star_wars_rogue_squadron_iii_rebel_strike.pc.nix {
    gotgPkgs.redthree = port;
  };
  options = builtins.filter (a: builtins.match "--.*" a != null) game.args;
  preLaunch = pkgs.writeText "redthree-prelaunch.sh" game.preLaunch;
  exports = pkgs.lib.concatStrings (
    pkgs.lib.mapAttrsToList (k: v: "export ${k}=${pkgs.lib.escapeShellArg v}\n") game.env
  );
in
pkgs.runCommand "check-redthree"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.glibc.bin
      pkgs.python3
      pkgs.dolphin-emu
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    bin=${port}/share/redthree/bin/red_three

    ldd "$bin" >ldd.txt 2>&1 || true
    missing="$(grep 'not found' ldd.txt | grep -v 'libsteam_api\|libGLES_CM' || true)"
    [ -z "$missing" ] || fail "$missing"
    strings -n 4 "$bin" >strings.txt
    for opt in ${toString options} --fullscreen; do
      grep -qxF -- "$opt" strings.txt || fail "$opt is not in the binary"
    done
    for var in ${toString (builtins.attrNames game.env)}; do
      grep -qxF "$var" strings.txt || fail "the binary does not read $var"
    done
    grep -qF -- '--no-launcher $gotg_fullscreen' "$(readlink -f ${env}/bin/gotg-play)" ||
      fail "the env does not pass {fullscreen}"
    grep -qx "export R2_SET='${game.env.R2_SET}'" "$(readlink -f ${env}/bin/gotg-play)" ||
      fail "the env does not export R2_SET"

    # $1: the disc's revision byte. Writes $TMPDIR/rev$1.rvz.
    disc() {
      python3 -I -c '
    import struct, sys
    d = bytearray(4 << 20)
    d[0:6] = b"GLRE64"
    d[7] = int(sys.argv[2])
    d[0x1C:0x20] = struct.pack(">I", 0xC2339F3D)
    open(sys.argv[1], "wb").write(d)' "$TMPDIR/rev$1.iso" "$1"
      dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 -i "$TMPDIR/rev$1.iso" -o "$TMPDIR/rev$1.rvz"
    }
    disc 0
    disc 1

    run=()
    if ! grep -qw avx2 /proc/cpuinfo; then
      sed '$d' ${port}/bin/red_three >wrapenv.sh
      echo 'echo "$LD_LIBRARY_PATH"' >>wrapenv.sh
      export LD_LIBRARY_PATH="$(bash wrapenv.sh)"
      run=(${pkgs.qemu-user}/bin/qemu-x86_64 -cpu max)
    fi

    # $1: the disc; $2: {fullscreen}. The launcher's argv and variables; it
    # dies at the window (there is none here), after the disc and settings.
    launch() {
      state=$TMPDIR/state$2
      target=$1
      ${exports}
      for v in ${toString (builtins.attrNames game.env)}; do
        export "$v=${"$"}{!v//\{state\}/$state}"
      done
      args=(${toString (map (a: "'${a}'") game.args)})
      args=("''${args[@]//\{state\}/$state}")
      args=("''${args[@]//\{target\}/$target}")
      args=("''${args[@]//\{fullscreen\}/$2}")
      [ -n "$2" ] || args=("''${args[@]:0:''${#args[@]}-1}")
      ( set -euo pipefail; source ${preLaunch} )
      env -u DISPLAY -u WAYLAND_DISPLAY SDL_VIDEODRIVER=dummy \
        timeout -k 2 60 "''${run[@]}" "$bin" "''${args[@]}" >run.log 2>&1 || true
      log="$(ls "$state"/redthree/logs/redthree_*.log 2>/dev/null | tail -1)"
      [ -n "$log" ] || fail "no session log under RECOMPLAUNCHER_DATA: $(head -20 run.log)"
    }

    launch "$TMPDIR/rev1.rvz" ""
    grep -qF -- "--disc $TMPDIR/rev1.rvz: This is revision 1 of the disc" "$log" ||
      fail "--disc not read as the disc: $(head -30 "$log")"

    for fs in "" --fullscreen; do
      launch "$TMPDIR/rev0.rvz" "$fs"
      if grep -F -- "--disc $TMPDIR/rev0.rvz:" "$log"; then fail "the blank GLRE64 RVZ was refused"; fi
      grep -qE -- "--no-launcher''${fs:+ $fs}\$" "$log" || fail "argv not as launched: $(head -3 "$log")"
      grep -qE 'settings: .* launcher=0 check_updates=0 fullscreen=0 ' "$log" ||
        fail "R2_SET not applied: $(grep settings "$log")"
      if grep -E " update *\]" "$log"; then fail "an update check ran"; fi
    done
    [ ! -e "$HOME/.local/share/Red Three" ] || fail "it wrote to ~/.local/share/Red Three"

    # The game is handed a formatted card, not the unformatted one Red Three
    # makes (the game stops there asking to format), and a card is never replaced.
    card=$TMPDIR/state/redthree/saves/GLRE64_A.raw
    [ "$(stat -c %s "$card")" = 524288 ] || fail "the card is not a Memory Card 59"
    [ "$(od -An -tx1 -j32 -N4 "$card" | tr -d " ")" = 00000004 ] || fail "the card is not formatted"
    if grep -F "(unformatted)" "$TMPDIR"/state*/redthree/logs/*.log; then fail "Red Three made its own card"; fi
    grep -hF "GLRE64_A.raw (4 Mbit, 59 blocks)" "$TMPDIR"/state*/redthree/logs/*.log >/dev/null ||
      echo "note: no card line in the logs; the binary did not get as far as the card here"
    echo mine >"$card"
    ( state=$TMPDIR/state; set -euo pipefail; source ${preLaunch} )
    [ "$(cat "$card")" = mine ] || fail "an existing card was replaced"
    touch $out
  ''
