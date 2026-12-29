# Luigi's Mansion Recompiled's launch against the real packaged program. No
# disc or display here, so: every option and variable the launch passes is one
# the program carries (it has no --help), the bundled clang and ld.lld build a
# module the way setup does, the built launcher hands the program exactly its
# arguments windowed and full screen and asks GitHub nothing; the preLaunch
# keeps derived data under assets/ only.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_luigis_mansion-pc;
  port = packages.lmrecomp;
  game = import ../../src/client/env/games/gamecube/usa.luigis_mansion.pc.nix {
    inherit pkgs;
    gotgPkgs.lmrecomp = port;
  };
in
pkgs.runCommand "check-lmrecomp-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.binutils
      pkgs.gnugrep
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    dir=${port}/share/lmrecomp
    dataname="Luigi's Mansion Recompiled"

    strings -n 3 "$dir/LuigisMansionRecomp" >"$TMPDIR/strings"
    for word in --us-disc --setup-auto --fullscreen LM_CARD_DIR LM_CACHE_DIR LM_UPDATE_CHECK us_disc= "$dataname"; do
      grep -qxF -- "$word" "$TMPDIR/strings" || fail "the program has no $word"
    done
    launch="$(readlink -f ${env}/bin/gotg-play)"
    grep -qF -- "${port}/bin/lmrecomp --us-disc '''\"\$target\"''' \$gotg_fullscreen \"\$@\"" "$launch" ||
      fail "the launch does not pass --us-disc <disc>"

    # Setup's compile and link, on a stand-in source: the toolchain is whole.
    echo 'int lm_module_init(void) { return 0; }' >"$TMPDIR/m.c"
    "$dir/llvm/bin/clang" --target=x86_64-pc-linux-gnu -fPIC -ffreestanding -nostdinc -c "$TMPDIR/m.c" -o "$TMPDIR/m.o" ||
      fail "the bundled clang does not compile"
    "$dir/llvm/bin/ld.lld" -shared -nostdlib -z defs "$TMPDIR/m.o" -o "$TMPDIR/m.so" || fail "the bundled ld.lld does not link"

    # The built launcher, with a disc the program refuses and no display: it
    # gets as far as logging its arguments and whether it asks GitHub.
    echo junk >"$TMPDIR/disc.rvz"
    for fs in 0 1; do
      root="$TMPDIR/play$fs"
      mkdir -p "$root/home"
      HOME="$root/home" GOTG_ENV_STATE="$root/state" GOTG_FULLSCREEN=$fs \
        timeout 120 ${env}/bin/gotg-play "$TMPDIR/disc.rvz" >"$root/out" 2>&1 || true
      log="$root/state/data/$dataname/last_run.log"
      want="args: --us-disc $TMPDIR/disc.rvz --setup-auto"
      [ "$fs" = 1 ] && want="args: --us-disc $TMPDIR/disc.rvz --fullscreen --setup-auto"
      grep -qxF -- "$want" "$log" || { cat "$root/out" >&2; fail "fullscreen=$fs launched with: $(grep '^args:' "$log")"; }
      grep -qF "Luigi's Mansion Recompiled ${port.version}" "$root/out" || fail "the program did not start: $(cat "$root/out")"
      grep -q '^\[update\] checking' "$root/out" && fail "an update check ran"
    done

    root="$TMPDIR/state"
    data="$root/data/$dataname"
    for pass in 1 2; do
      (
        set -euo pipefail
        state="$root" target=/games/lm.rvz
        set --
        source "$preLaunchPath"
        [ "$LM_UPDATE_CHECK" = 0 ] || fail "the update check is left on"
        [ "$LM_CARD_DIR" = "$root/user" ] && [ "$LM_CACHE_DIR" = "$root/assets/cache" ] || fail "cards or caches misplaced"
        [ "$PWD" = "$root" ] || fail "cwd is $PWD"
        if [ "$pass" = 1 ]; then
          [ "$*" = --setup-auto ] || fail "first start without --setup-auto: $*"
        else
          [ -z "$*" ] || fail "a set-up start still passes: $*"
        fi
      ) || fail "preLaunch failed on pass $pass"
      for d in game hidden_mansion mods_cache; do
        [ "$(readlink "$data/$d")" = "../../assets/$d" ] || fail "$d is not a link into assets/"
        [ -d "$data/$d/" ] || fail "$d leads nowhere"
      done
      # What setup writes once the disc is installed, and a rebuild that put
      # a real folder where the link was: the next launch puts it back.
      mkdir -p "$root/config/$dataname"
      echo us_disc=/games/lm.rvz >"$root/config/$dataname/install.ini"
      rm "$data/game" "$data/mods_cache"
      mkdir -p "$data/game/GLME01"
    done
    [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"

    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
