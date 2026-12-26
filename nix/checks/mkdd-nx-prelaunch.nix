# MKDD-NX's launch against the real packaged binary. No disc or display here,
# so: the preLaunch, run twice per screen mode, leaves the layout the game
# expects; the binary, started as the launcher starts it, writes its logs beside
# $APPIMAGE (not in the store) and stops at the missing display; every key the
# preLaunch writes is one the binary carries (it has no --help).
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_mario_kart_double_dash-pc;
  port = packages.mkdd-nx;
  game = import ../../src/client/env/games/gamecube/usa.mario_kart_double_dash.pc.nix {
    inherit pkgs;
    gotgPkgs.mkdd-nx = port;
  };
in
pkgs.runCommand "check-mkdd-nx-prelaunch"
  {
    nativeBuildInputs = [ pkgs.binutils ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    strings -n 4 ${port}/share/mkdd-nx/mkdd-nx >"$TMPDIR/strings"
    for s in APPIMAGE config/windows.ini fullscreen auto_update '%s=%d,%d' 'save/card_a/01-GM4E-MarioKart Double Dash!!.gci'; do
      grep -qxF -- "$s" "$TMPDIR/strings" || fail "the binary has no '$s'"
    done
    grep -qF '(command line)' "$TMPDIR/strings" || fail "the binary takes no disc on its command line"
    launch="$(readlink -f ${env}/bin/gotg-play)"
    grep -qF -- "exec ${port}/bin/mkdd-nx '''\"\$target\"''' \"\$@\"" "$launch" ||
      fail "the launch does not pass the disc alone"

    for fs in "" --fullscreen; do
      root="$TMPDIR/state''${fs:+fs}"
      # A real mods folder (from before the link) and the game's own windows.ini.
      mkdir -p "$root/user/mods/coins" "$root/user/config"
      echo theirs >"$root/user/mods/coins/mine.txt"
      printf 'launcher=1\nfullscreen=1\nkey_a=88,0\n' >"$root/user/config/windows.ini"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$fs"
        source "$preLaunchPath"
        source "$preLaunchPath"
        [ "$APPIMAGE" = "$root/user/MKDD-NX.AppImage" ] || fail "APPIMAGE=$APPIMAGE"
      ) || fail "preLaunch failed for fullscreen '$fs'"
      ini="$root/user/config/windows.ini"
      want=0; [ -z "$fs" ] || want=1
      [ "$(grep -c '^fullscreen=' "$ini")" = 1 ] && grep -qx "fullscreen=$want" "$ini" || fail "fullscreen for '$fs': $(cat "$ini")"
      grep -qx auto_update=0 "$ini" || fail "auto_update is not off"
      grep -qx key_a=88,0 "$ini" || fail "the player's keys were dropped"
      [ "$(readlink "$root/user/mods")" = ../assets/mods ] || fail "mods is not a link into assets/"
      [ "$(cat "$root/assets/mods/coins/mine.txt")" = theirs ] || fail "a mods folder from before was lost"
      [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
      [ "$(readlink -f "$root/user/MKDD-NX.AppImage")" = "$(readlink -f ${port}/bin/mkdd-nx)" ] || fail "\$APPIMAGE is not the game"
    done

    # The real binary as launched: no display, so it stops there, but only
    # after chdir to $APPIMAGE's folder and its first log lines.
    root="$TMPDIR/state"
    rc=0
    (cd / && env -u DISPLAY -u WAYLAND_DISPLAY HOME="$TMPDIR" APPIMAGE="$root/user/MKDD-NX.AppImage" \
      SDL_AUDIODRIVER=dummy ${port}/bin/mkdd-nx "$TMPDIR/none.rvz") || rc=$?
    [ "$rc" = 1 ] || fail "the binary exited $rc without a display"
    grep -q '^main() reached' "$root/user/logs/boot.txt" || fail "no boot.txt beside \$APPIMAGE"
    grep -qF 'MKDD-NX ${port.version} (Linux x64)' "$root/user/logs/mkdd.log" || fail "mkdd.log: $(head -3 "$root/user/logs/mkdd.log")"

    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"
    touch $out
  ''
