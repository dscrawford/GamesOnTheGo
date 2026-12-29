# BlueWake's launch against the real packaged binary. It needs AVX2 even for
# --help, so where the builder has none it runs under qemu-user (-cpu max).
# No disc or display here: the binary is given the launcher's exact argv and
# environment with a stand-in disc and gets as far as its disc check. The
# preLaunch runs with a stand-in dolphin-tool and a stand-in /proc/cpuinfo.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_legend_of_zelda_the_wind_waker-pc;
  port = packages.bluewake;
  game = import ../../src/client/env/games/gamecube/usa.legend_of_zelda_the_wind_waker.pc.nix {
    inherit pkgs;
    gotgPkgs.bluewake = port;
  };
in
pkgs.runCommand "check-bluewake-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.qemu-user
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    launch="$(readlink -f ${env}/bin/gotg-play)"

    bw=${port}/bin/bluewake
    if grep -qw avx2 /proc/cpuinfo; then
      echo "running bluewake natively"
    else
      echo "no AVX2 on this builder: running bluewake under qemu-user"
      sed "s|^exec |exec qemu-x86_64 -cpu max |" ${port}/bin/bluewake >bluewake
      chmod +x bluewake
      bw=$PWD/bluewake
    fi
    export HOME=$TMPDIR/home
    mkdir -p "$HOME" cwd

    "$bw" --help >help 2>&1 || fail "--help: $(cat help)"
    grep -q -- '^  --disc FILE ' help || fail "--disc is not in --help"
    grep -qF -- "${port}/bin/bluewake --disc '''\"\$state\"'/assets/disc.iso' \"\$@\"" "$launch" ||
      fail "the launch does not pass --disc {state}/assets/disc.iso"

    strings -n 4 ${port}/share/bluewake/bluewake >strings
    vars="$( (grep -oE '^export (BLUEWAKE|DOL_AURORA)_[A-Z_]+=' "$launch"; grep -oE '(BLUEWAKE|DOL_AURORA)_[A-Z_]+' "$preLaunchPath") |
      sed 's/^export //; s/=$//' | sort -u)"
    [ "$(echo "$vars" | wc -l)" -ge 7 ] || fail "found only: $vars"
    for var in $vars; do
      grep -qxF "$var" strings || fail "the binary does not read $var"
    done

    # The launcher's argv and environment; it stops at the disc check, after
    # option parsing, having written only under {state}.
    run() {
      state=$TMPDIR/run$1
      mkdir -p "$state/assets"
      cp "$2" "$state/assets/disc.iso"
      (
        eval "$(grep -E '^export (BLUEWAKE|DOL_AURORA)_' "$launch")"
        export DOL_AURORA_FULLSCREEN=0 SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy
        cd "$TMPDIR/cwd" && timeout -k 5 120 "$bw" --disc "$state/assets/disc.iso"
      ) >"run$1.log" 2>&1 && fail "a stand-in disc started: $(cat "run$1.log")"
      ! grep -q 'unknown option' "run$1.log" || fail "$(cat "run$1.log")"
    }
    truncate -s 2M gc.iso
    printf GZLE01 | dd of=gc.iso conv=notrunc status=none
    printf '\xc2\x33\x9f\x3d' | dd of=gc.iso bs=1 seek=28 conv=notrunc status=none
    run 1 gc.iso
    grep -qF "[disc] preparing $state/assets/disc.iso" run1.log || fail "--disc not read: $(cat run1.log)"
    grep -qF "written to $state/assets/data/" run1.log || fail "BLUEWAKE_DATA_DIR not honoured: $(cat run1.log)"
    ls "$state"/assets/data/logs/session-*.log >/dev/null || fail "no session log under {state}/assets/data"
    [ -z "$(find "$HOME" cwd -mindepth 1)" ] || fail "wrote outside {state}: $(find "$HOME" cwd -mindepth 1)"
    # What the library keeps is refused as it is: hence the conversion.
    : >game.rvz
    (eval "$(grep -E '^export (BLUEWAKE|DOL_AURORA)_' "$launch")"
      SDL_VIDEODRIVER=dummy timeout -k 5 120 "$bw" --disc "$TMPDIR/game.rvz") >rvz.log 2>&1 &&
      fail "an RVZ was taken"
    grep -q 'compressed Dolphin image' rvz.log || fail "RVZ: $(cat rvz.log)"

    # The built launcher carries the preLaunch as it is tested here.
    grep -vxF -f "$launch" "$preLaunchPath" | grep . && fail "these preLaunch lines are not in the launcher"

    # Every rm in the preLaunch is guarded.
    grep -oE '\brm [^;]*' "$preLaunchPath" >rms
    [ -s rms ] || fail "no rm found"
    while read -r line; do
      [[ $line =~ ^rm\ -[a-z]+(\ \"\$\{[a-z_]+:\?\}[^\"\ ]*\")+\ *$ ]] || fail "unguarded: $line"
    done <rms

    # Stand-ins: dolphin-tool counts its calls and fails on request, leaving a
    # partial file as a real failure would; cpuinfo with and without AVX2.
    mkdir -p fake
    cat >fake/dolphin-tool <<EOF
    #!${pkgs.runtimeShell}
    echo "\$*" >>$TMPDIR/converted
    out=; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && out=\$2; shift; done
    echo partial >"\$out"
    [ -z "\''${FAKE_FAIL:-}" ] || exit 1
    echo iso >"\$out"
    EOF
    chmod +x fake/dolphin-tool
    echo 'flags : fpu sse4_2 avx avx2 fma' >cpuinfo
    echo 'flags : fpu sse4_2 avx' >cpuinfo-old
    sed "s|/proc/cpuinfo|$TMPDIR/cpuinfo|" "$preLaunchPath" >pre
    calls() { wc -l <"$TMPDIR/converted" 2>/dev/null || echo 0; }

    # $1: gotg_fullscreen, $2: what DOL_AURORA_FULLSCREEN must be.
    probe() {
      root=$TMPDIR/state$2
      mkdir -p "$root"
      echo rvz >"$TMPDIR/game$2.rvz"
      (
        set -euo pipefail
        PATH=$TMPDIR/fake:$PATH state=$root target=$TMPDIR/game$2.rvz gotg_fullscreen=$1
        source "$TMPDIR/pre"
        [ "$DOL_AURORA_FULLSCREEN" = "$2" ] || fail "fullscreen '$1' gave $DOL_AURORA_FULLSCREEN"
        [ "$PWD" = "$root" ] || fail "cwd is $PWD"
      ) || fail "preLaunch failed for '$1'"
      [ "$(cat "$root/assets/disc.iso")" = iso ] || fail "no converted disc"
      [ -f "$root/assets/disc.iso.gotg" ] && [ -f "$root/assets/.gotg-derived" ] || fail "no stamp or marker"
      [ ! -e "$root/assets/disc.iso.new" ] || fail "disc.iso.new left"
    }
    probe --fullscreen 1
    probe "" 0
    [ "$(calls)" = 2 ] || fail "$(calls) conversions for two first runs"

    root=$TMPDIR/state0 target=$TMPDIR/game0.rvz
    again() { (PATH=$TMPDIR/fake:$PATH state=$root target=$target gotg_fullscreen=""; set -euo pipefail; source "$TMPDIR/pre"); }
    again || fail "second run failed"
    [ "$(calls)" = 2 ] || fail "a stamped disc was converted again"
    touch -d '2001-01-01' "$target"
    again || fail "run after a disc change failed"
    [ "$(calls)" = 3 ] || fail "a changed disc was not converted again"

    # A failed conversion keeps nothing and is retried.
    echo rvz2 >"$target"
    FAKE_FAIL=1 again 2>/dev/null && fail "a failed conversion went on"
    [ -z "$(ls "$root/assets" | grep disc)" ] || fail "a failed conversion left: $(ls "$root/assets")"
    again || fail "the retry failed"
    [ "$(calls)" = 5 ] && [ "$(cat "$root/assets/disc.iso")" = iso ] || fail "no retry after a failure"

    # Only the import the game recorded in game.txt stays.
    mkdir -p "$root/assets/data/disc-import-1-1-0" "$root/assets/data/disc-import-2-2-0"
    echo "$root/assets/data/disc-import-2-2-0" >"$root/assets/data/game.txt"
    again || fail "run with old imports failed"
    [ ! -e "$root/assets/data/disc-import-1-1-0" ] && [ -d "$root/assets/data/disc-import-2-2-0" ] || fail "imports: $(ls "$root/assets/data")"

    (unset state; source "$TMPDIR/pre") 2>/dev/null && fail "an empty state ran"

    sed -i "s|$TMPDIR/cpuinfo|$TMPDIR/cpuinfo-old|" pre
    again 2>avx.log && fail "ran without AVX2"
    grep -q 'needs a CPU with AVX2' avx.log || fail "AVX2: $(cat avx.log)"
    [ "$(calls)" = 5 ] || fail "converted on a CPU it refuses"

    touch $out
  ''
