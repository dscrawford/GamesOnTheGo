# F-Zero GX's launch against the real packaged binary. It takes the disc as
# its one argument and FZGX_* variables, so each one the preLaunch exports
# must be in the binary. A blank GameCube RVZ goes through the binary's own
# unpack and import_disc.py, which must refuse it and leave no disc tree the
# next launch trusts; a moved release throws the old tree away.
{ pkgs, packages }:
let
  port = packages.fzero-gx-pc;
  game = import ../../src/client/env/games/gamecube/usa.f_zero_gx.pc.nix {
    inherit pkgs;
    gotgPkgs.fzero-gx-pc = port;
  };
in
pkgs.runCommand "check-fzero-gx-pc-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.python3
      pkgs.dolphin-emu
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run
    mkdir -p "$HOME" "$XDG_RUNTIME_DIR"
    share=${port}/share/fzero-gx-pc

    [ '${builtins.toJSON game.args}' = '["{target}"]' ] || fail "args are ${builtins.toJSON game.args}"
    strings -n 4 "$share/fzgx" >"$TMPDIR/strings"
    for var in $(grep -oE 'FZGX_[A-Z_]+' "$preLaunchPath" | sort -u) FZGX_HEADLESS SDL_AUDIO_DRIVER; do
      grep -qxF "$var" "$TMPDIR/strings" || fail "the binary does not read $var"
    done
    # The linker folds the settings key into the tail of a longer string.
    grep -qF fullscreen "$TMPDIR/strings" && grep -qxF smooth_edges "$TMPDIR/strings" ||
      fail "the binary has no fullscreen setting"
    grep -qxF pulseaudio "$TMPDIR/strings" || fail "the binary's SDL has no pulseaudio driver"
    # The python the wrapper puts on PATH must load the tool and its modules.
    pybin="$(grep -oE '/nix/store/[^:"]*python3-minimal[^:"/]*/bin' ${port}/bin/fzgx | head -1)"
    [ -n "$pybin" ] || fail "the wrapper puts no python3 on PATH"
    "$pybin/python3" -I -c '
    import sys
    r = sys.argv[1]
    sys.path[:0] = [r + "/extern/fzgx/tools", r + "/extern/fzgx/tools/consolidate"]
    import avlz, hostconv, hostmodel_convert, concurrent.futures, json, argparse' "$share" ||
      fail "import_disc.py's modules do not load with the wrapper's python"

    python3 -I -c '
    import struct, sys
    d = bytearray(4 << 20)
    d[0:6] = b"GFZE01"
    d[0x1C:0x20] = struct.pack(">I", 0xC2339F3D)
    open(sys.argv[1], "wb").write(d)' "$TMPDIR/blank.iso"
    dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 -i "$TMPDIR/blank.iso" -o "$TMPDIR/game.rvz"
    export target=$TMPDIR/game.rvz

    for fs in "" 1; do
      root="$TMPDIR/state$fs"
      mkdir -p "$root/data/fzgx"
      printf '%s\n' "volume=7" "fullscreen=$([ -n "$fs" ] && echo 0 || echo 1)" >"$root/data/fzgx/settings.txt"
      (
        set -euo pipefail
        state="$root" XDG_DATA_HOME="$root/data" gotg_fullscreen="$fs" PULSE_SERVER=unix:/nonexistent
        source "$preLaunchPath"
        [ "$FZGX_DISC" = "$root/assets/disc" ] || fail "disc is $FZGX_DISC"
        [ "$FZGX_SAVES" = "$root/saves" ] || fail "saves are $FZGX_SAVES"
        [ "$SDL_AUDIO_DRIVER" = pulseaudio ] || fail "SDL is not told the pulse server"
        out="$(env -u DISPLAY -u WAYLAND_DISPLAY FZGX_HEADLESS=1 timeout 120 ${port}/bin/fzgx "$target" 2>&1)" &&
          fail "a blank disc launched: $out"
        echo "$out" | grep -q "Unpacking" || fail "the binary did not unpack the RVZ: $out"
        echo "$out" | grep -q "could not be prepared" || fail "no reason given for a refused disc: $out"
      ) || fail "preLaunch failed for fullscreen '$fs'"
      grep -qx "fullscreen=$([ -n "$fs" ] && echo 1 || echo 0)" "$root/data/fzgx/settings.txt" ||
        fail "fullscreen '$fs' was not written"
      [ "$(grep -c '^fullscreen=' "$root/data/fzgx/settings.txt")" -eq 1 ] || fail "fullscreen written twice"
      grep -qx "volume=7" "$root/data/fzgx/settings.txt" || fail "the player's settings were replaced"
      [ ! -e "$root/assets/disc" ] || fail "a refused disc left a tree the next launch trusts"
      [ ! -e "$root/assets/disc.unpacked.iso" ] || fail "the unpacked image was left behind"
      [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
    done

    # A moved release prepares again; the same one keeps its tree.
    root=$TMPDIR/state
    mkdir -p "$root/assets/disc/port"
    echo 2 >"$root/assets/disc/port/format"
    (state=$root XDG_DATA_HOME=$root/data; set -euo pipefail; source "$preLaunchPath")
    [ -e "$root/assets/disc/port/format" ] || fail "the same release threw its tree away"
    echo 0.0.0 >"$root/assets/.gotg-fzero-gx-pc"
    (state=$root XDG_DATA_HOME=$root/data; set -euo pipefail; source "$preLaunchPath")
    [ ! -e "$root/assets/disc" ] || fail "a moved release kept the old tree"
    [ "$(cat "$root/assets/.gotg-fzero-gx-pc")" = ${port.version} ] || fail "no release stamp"

    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
