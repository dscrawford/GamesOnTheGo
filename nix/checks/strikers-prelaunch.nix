# Strikers' launch against the real packaged binary and dolphin-tool. It takes
# no options, only STRIKERS_* variables, so each one the preLaunch exports must
# be in the binary. A blank GameCube image goes through the real RVZ -> GCZ
# conversion and the binary must open the GCZ; a failing converter must leave
# nothing the next launch trusts.
{ pkgs, packages }:
let
  port = packages.strikers;
  game = import ../../src/client/env/games/gamecube/usa.super_mario_strikers.pc.nix {
    inherit pkgs;
    gotgPkgs.strikers = port;
  };
  failing = pkgs.writeShellScriptBin "dolphin-tool" ''
    echo "No space left on device" >&2
    touch "''${@: -1}"
    exit 1
  '';
in
pkgs.runCommand "check-strikers-prelaunch"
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
    export HOME=$TMPDIR
    bin=${port}/share/strikers/strikers

    strings -n 4 "$bin" >"$TMPDIR/strings"
    for var in $(grep -oE 'STRIKERS_[A-Z_]+' "$preLaunchPath" | sort -u) STRIKERS_ONLINE_PUBLIC STRIKERS_DISCORD; do
      grep -qxF "$var" "$TMPDIR/strings" || fail "the binary does not read $var"
    done
    dolphin-tool convert --help | grep -q -- '--block_size' || fail "dolphin-tool convert has no -b"

    python3 -I -c '
    import struct, sys
    d = bytearray(4 << 20)
    d[0:6] = b"G4QE01"
    d[0x1C:0x20] = struct.pack(">I", 0xC2339F3D)
    open(sys.argv[1], "wb").write(d)' "$TMPDIR/blank.iso"
    dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 -i "$TMPDIR/blank.iso" -o "$TMPDIR/game.rvz"
    export target=$TMPDIR/game.rvz

    root=$TMPDIR/failed
    if (state=$root PATH=${failing}/bin:$PATH; set -euo pipefail; source "$preLaunchPath") 2>"$TMPDIR/err"; then
      fail "a failed conversion launched"
    fi
    grep -q "could not convert" "$TMPDIR/err" || fail "no reason given for a failed conversion"
    [ -z "$(ls "$root/assets" | grep disc)" ] || fail "a failed conversion left $(ls "$root/assets")"

    for fs in "" 1; do
      root="$TMPDIR/state$fs"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$fs" PULSE_SERVER=unix:/nonexistent
        source "$preLaunchPath"
        [ "$STRIKERS_DATA" = "$root/assets/disc.gcz" ] || fail "data is $STRIKERS_DATA"
        [ "$STRIKERS_FULLSCREEN" = "$([ -n "$fs" ] && echo 1 || echo 0)" ] || fail "fullscreen=$STRIKERS_FULLSCREEN for '$fs'"
        [ -f "$ALSA_PLUGIN_DIR/libasound_module_pcm_pulse.so" ] || fail "no pulse plugin for ALSA"
        # `default` is the desktop's to redefine; the port is told a name of the launch's own.
        grep -q "pcm.$SDL_AUDIO_ALSA_DEFAULT_DEVICE " "''${ALSA_CONFIG_PATH##*:}" || fail "SDL is not told the pulse device"
        grep -aq SDL_AUDIO_ALSA_DEFAULT_DEVICE ${port}/share/strikers/strikers || fail "the binary has no ALSA device hint"
        grep -qx "online_public = 0" "$STRIKERS_CONFIG" && grep -qx "discord = 0" "$STRIKERS_CONFIG" ||
          fail "UPnP or Discord is left on"
        out="$(env -u DISPLAY -u WAYLAND_DISPLAY timeout 30 ${port}/bin/strikers 2>&1 || true)"
        echo "$out" | grep -q "file table is not a sane size" || fail "the binary did not open the GCZ: $out"
        echo "online_public = 1" >"$STRIKERS_CONFIG"
        PATH=${failing}/bin:$PATH source "$preLaunchPath"
      ) || fail "preLaunch failed for fullscreen '$fs'"
      [ "$(cat "$root/user/strikers.ini")" = "online_public = 1" ] || fail "the player's strikers.ini was replaced"
      [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
    done

    # A new disc file is converted again.
    touch -d '2001-01-01' "$target"
    if (state=$TMPDIR/state PATH=${failing}/bin:$PATH; set -euo pipefail; source "$preLaunchPath") 2>/dev/null; then
      fail "a changed disc was not converted again"
    fi
    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
