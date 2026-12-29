# SA2B Recompiled's launch against the real packaged runtime, launcher and
# dolphin-tool. No real disc here: a blank GSNE8P image goes through the real
# RVZ -> ISO conversion and the real launcher's --build-only, which must read
# the env's launcher.ini and disc, start no curl, and refuse it; the runtime
# must take the env's options and load the module from the copy in {state}.
{ pkgs, packages }:
let
  port = packages.sa2b-recompiled;
  env = packages.env-gamecube-usa_sonic_adventure_2_battle-pc;
  game = import ../../src/client/env/games/gamecube/usa.sonic_adventure_2_battle.pc.nix {
    inherit pkgs;
    gotgPkgs.sa2b-recompiled = port;
  };
  # {fullscreen} expands to the client's default flag.
  options = builtins.filter (a: builtins.match "--.*" a != null) game.args ++ [ "--fullscreen" ];
  failing = pkgs.writeShellScriptBin "dolphin-tool" ''
    echo "No space left on device" >&2
    touch "''${@: -1}"
    exit 1
  '';
in
pkgs.runCommand "check-sa2b-recompiled"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.python3
      pkgs.dolphin-emu
      pkgs.strace
      pkgs.glibc.bin
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR
    share=${port}/share/sa2b

    for b in sa2b SA2BLauncher libSDL3.so.0 tools/llvm/clang tools/llvm/ld.lld; do
      missing="$(ldd "$share/$b" 2>/dev/null | grep 'not found' |
        grep -v 'libsteam_api\|libGLES\|libjack\|appindicator\|libgtk-3\|libgdk-3' || true)"
      [ -z "$missing" ] || fail "$b: $missing"
    done
    # The runtime has no --help and ignores what it does not know.
    strings -n 4 "$share/sa2b" >"$TMPDIR/runtime"
    for opt in ${toString options}; do
      grep -qxF -- "$opt" "$TMPDIR/runtime" || fail "the runtime does not read $opt"
    done
    strings -n 4 "$share/SA2BLauncher" >"$TMPDIR/launcher"
    for s in --build-only launcher.ini XDG_CACHE_HOME; do
      grep -qxF -- "$s" "$TMPDIR/launcher" || fail "the launcher has no $s"
    done
    grep -q -- "--iso" "$(readlink -f ${env}/bin/gotg-play)" || fail "the env does not pass --iso"

    python3 -I -c '
    import struct, sys
    d = bytearray(4 << 20)
    d[0:6] = b"GSNE8P"
    d[0x1C:0x20] = struct.pack(">I", 0xC2339F3D)
    open(sys.argv[1], "wb").write(d)' "$TMPDIR/blank.iso"
    dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 -i "$TMPDIR/blank.iso" -o "$TMPDIR/game.rvz"
    export target=$TMPDIR/game.rvz

    root=$TMPDIR/failed
    if (state=$root PATH=${failing}/bin:$PATH; set -euo pipefail; source "$preLaunchPath") 2>"$TMPDIR/err"; then
      fail "a failed conversion launched"
    fi
    grep -q "could not convert" "$TMPDIR/err" || fail "no reason given for a failed conversion"
    [ ! -e "$root/assets/disc.iso" ] && [ ! -e "$root/assets/disc.iso.part" ] || fail "a failed conversion left a disc"

    # The real launcher refuses the blank disc: nothing built is kept.
    root=$TMPDIR/state
    if (export state=$root; set -euo pipefail
      strace -f -qq -e trace=execve,openat -o "$TMPDIR/trace" bash -c 'set -euo pipefail; source "$1"' _ "$preLaunchPath"
    ) 2>"$TMPDIR/err"; then
      fail "a disc the launcher refused launched"
    fi
    grep -q "could not build" "$TMPDIR/err" || fail "no reason given for a failed build: $(cat "$TMPDIR/err")"
    cmp -s <(head -c 4194304 "$root/assets/disc.iso") "$TMPDIR/blank.iso" || fail "the ISO is not the disc"
    grep -qF "\"$root/assets/launcher.ini\"" "$TMPDIR/trace" || fail "the launcher did not read the env's launcher.ini"
    grep -qF "\"$root/assets/disc.iso\", O_RDONLY" "$TMPDIR/trace" || fail "the launcher did not open the converted disc"
    grep -qF "execve(\"$root/assets/bin/SA2BLauncher\"" "$TMPDIR/trace" || fail "the launcher did not run from the copy"
    ! grep -q 'execve("[^"]*curl"' "$TMPDIR/trace" || fail "the build ran curl"
    [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
    [ ! -e "$root/assets/bin/sa2b_game.so" ] && [ ! -e "$root/assets/bin/.gotg-built" ] && [ ! -e "$root/assets/cache" ] ||
      fail "a failed build left $(ls -A "$root/assets/bin" "$root/assets")"

    # A module in place: the preLaunch goes through to the runtime, which
    # loads it from the copy (a stand-in, so it says it is another version's).
    built="$(cat "$root/assets/disc.iso.stamp") $(stat -L -c '%s %Y' "$root/assets/disc.iso")"
    for fs in "" --fullscreen; do
      echo junk >"$root/assets/bin/sa2b_game.so"
      echo "$built" >"$root/assets/bin/.gotg-built"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$fs"
        source "$preLaunchPath"
        [ "$PWD" = "$root/user" ] || fail "the game runs in $PWD"
        [ "$SA2B_DIR" = "$root/assets/bin" ] || fail "SA2B_DIR is $SA2B_DIR"
        grep -qx "discord=0" coop.ini || fail "Discord is left on"
        [ "$SA2_CARD_FORMATTED" = 1 ] && grep -qxF SA2_CARD_FORMATTED "$TMPDIR/runtime" ||
          fail "a new card is left unformatted"
        args=(${toString (map (a: "'${a}'") game.args)})
        args=("''${args[@]//\{state\}/$state}")
        args=("''${args[@]//\{target\}/$target}")
        args=("''${args[@]//\{fullscreen\}/$fs}")
        [ -n "$fs" ] || args=("''${args[@]:0:2}")
        out="$(SDL_VIDEODRIVER=dummy timeout 30 ${port}/bin/sa2b "''${args[@]}" 2>&1 || true)"
        echo "$out" | grep -q "set up by another version" || fail "the runtime did not load the copy's module: $out"
      ) || fail "preLaunch failed for fullscreen '$fs'"
    done
    echo "discord=1" >"$root/user/coop.ini"
    (state="$root" gotg_fullscreen=""; set -euo pipefail; source "$preLaunchPath") || fail "rerun failed"
    grep -qx "discord=1" "$root/user/coop.ini" || fail "the player's coop.ini was replaced"

    # A port bump renews the copy and drops the module; a new disc converts again.
    echo /nix/store/old >"$root/assets/bin/.gotg-port"
    (state="$root"; set -euo pipefail; source "$preLaunchPath") 2>/dev/null && fail "a bump kept the old module"
    [ "$(cat "$root/assets/bin/.gotg-port")" = "$share" ] && [ ! -e "$root/assets/bin/sa2b_game.so" ] ||
      fail "a port bump did not renew the copy"
    touch -d '2001-01-01' "$target"
    if (state=$root PATH=${failing}/bin:$PATH; set -euo pipefail; source "$preLaunchPath") 2>/dev/null; then
      fail "a changed disc was not converted again"
    fi
    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
