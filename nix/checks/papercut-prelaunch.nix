# Paper Cut's launch against the real packaged binary. No disc or display
# here, so: the binary starts (--version), every option and TTYD_SET_ key the
# launch passes is one the binary itself carries (it has no --help), and the
# preLaunch, run twice, keeps derived data under assets/ only.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_paper_mario_the_thousand_year_door-pc;
  port = packages.papercut;
  game = import ../../src/client/env/games/gamecube/usa.paper_mario_the_thousand_year_door.pc.nix {
    gotgPkgs.papercut = port;
  };
in
pkgs.runCommand "check-papercut-prelaunch"
  {
    nativeBuildInputs = [ pkgs.binutils ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    bin=${port}/share/papercut/ttyd-us

    out_v="$(HOME=$TMPDIR TTYD_USER_DIR=$TMPDIR/v ${port}/bin/papercut --version)" || fail "--version: $out_v"
    [ "$out_v" = "Paper Cut ${port.version}" ] || fail "--version said: $out_v"

    strings -n 4 "$bin" >"$TMPDIR/strings"
    launch="$(readlink -f ${env}/bin/gotg-play)"
    grep -qF -- "${port}/bin/papercut '--game='\"\$target\"" "$launch" || fail "the launch does not pass --game=<disc>"
    grep -qxF -- --game= "$TMPDIR/strings" || fail "the binary has no --game="
    grep -qxF TTYD_SET_%s "$TMPDIR/strings" || fail "the binary reads no TTYD_SET_ keys"
    for var in TTYD_USER_DIR TTYD_CACHE_DIR TTYD_WHATS_NEW; do
      grep -qxF "$var" "$TMPDIR/strings" || fail "the binary does not read $var"
    done
    keys="$(grep -oE 'TTYD_SET_[a-z_]+' "$preLaunchPath" | sort -u)"
    [ -n "$keys" ] || fail "no TTYD_SET_ keys found in the preLaunch"
    for key in $keys; do
      # The linker shares string tails, so a key may end a longer string.
      grep -qE -- "(^|_)''${key#TTYD_SET_}\$" "$TMPDIR/strings" || fail "the binary has no setting ''${key#TTYD_SET_}"
    done

    for fs in "" 1; do
      root="$TMPDIR/state$fs"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$fs"
        source "$preLaunchPath"
        [ "$TTYD_SET_fullscreen" = "$([ -n "$fs" ] && echo 1 || echo 0)" ] || fail "fullscreen=$TTYD_SET_fullscreen for '$fs'"
        [ "$TTYD_SET_update_check" = 0 ] && [ "$TTYD_SET_paper_notes" = 0 ] && [ "$TTYD_SET_discord_status" = 0 ] ||
          fail "an update check, paper notes or Discord status is left on"
        # The port turned the link into a folder: the next launch puts it back.
        rm "$root/user/art_cache"
        mkdir -p "$root/user/art_cache/G8ME01"
        source "$preLaunchPath"
      ) || fail "preLaunch failed for fullscreen '$fs'"
      [ "$(readlink "$root/user/art_cache")" = ../assets/art_cache ] || fail "art_cache is not a link into assets/"
      [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
      [ -d "$root/assets/cache" ] || fail "no cache dir"
    done

    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
