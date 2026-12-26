# Dusklight as the launcher runs it. No disc and no GPU here, so the real
# binary is checked for unresolved libraries, given the env's exact options
# (it ignores unknown ones, so each is checked against its --help and by its
# effect), and the preLaunch is run for both window modes.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_legend_of_zelda_twilight_princess-pc;
  game = import ../../src/client/env/games/gamecube/usa.legend_of_zelda_twilight_princess.pc.nix {
    inherit pkgs;
    gotgPkgs.dusklight = port;
  };
  port = packages.dusklight;
  options = builtins.filter (a: builtins.match "--.*" a != null) game.args;
in
pkgs.runCommand "check-dusklight"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.glibc.bin
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    missing="$(ldd ${port}/share/dusklight/dusklight 2>/dev/null | grep 'not found' |
      grep -v 'libsteam_api\|libGLES_CM' || true)"
    [ -z "$missing" ] || fail "$missing"

    ${port}/bin/dusklight --help >help 2>&1 || true
    for opt in ${toString options}; do
      grep -q -- "^ *\(-[a-zA-Z], \)\?$opt " help || fail "$opt is not in --help"
    done
    grep -q '<dvd-image>' help || fail "the disc is not its positional argument"
    grep -q -- '--user-dir' "$(readlink -f ${env}/bin/gotg-play)" || fail "the env does not pass --user-dir"

    # The launcher's argv with {state} and {target} filled in; it dies at the
    # window, after reading its config from the user dir.
    state=$TMPDIR/run
    args=(${toString (map (a: "'${a}'") game.args)})
    args=("''${args[@]//\{state\}/$state}")
    args=("''${args[@]//\{target\}/$TMPDIR/game.rvz}")
    HOME=$TMPDIR SDL_VIDEODRIVER=dummy BOREALIS_SENTRY_ENABLED=0 \
      timeout -k 2 30 ${port}/bin/dusklight "''${args[@]}" >run.log 2>&1 || true
    grep -qF "Loading config from '$state/dusklight/config.json'" run.log ||
      fail "--user-dir not honoured: $(head -20 run.log)"

    # $1: gotg_fullscreen; $2: what video.enableFullscreen must be.
    probe() {
      root="$TMPDIR/probe$2"
      mkdir -p "$root"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$1"
        source "$preLaunchPath"
        source "$preLaunchPath"
      ) || fail "$2: preLaunch failed"
      jq -e --argjson fs "$2" '."video.enableFullscreen" == $fs
        and ."backend.skipPreLaunchUI" and ."backend.wasPresetChosen"
        and (."backend.checkForUpdates" | not) and (."backend.checkForModUpdates" | not)
        and (."game.enableDiscordPresence" | not)
        and (."mod.dev_twilitrealm_randomizer.enabled" | not)' "$root/dusklight/config.json" >/dev/null ||
        fail "$2: config.json $(cat "$root/dusklight/config.json")"
    }
    probe --fullscreen true
    probe "" false

    # A randomizer the player turned on stays on.
    jq '."mod.dev_twilitrealm_randomizer.enabled" = true' "$TMPDIR/probefalse/dusklight/config.json" >c
    mv c "$TMPDIR/probefalse/dusklight/config.json"
    (state="$TMPDIR/probefalse" gotg_fullscreen=""; source "$preLaunchPath") || fail "rerun failed"
    jq -e '."mod.dev_twilitrealm_randomizer.enabled"' "$TMPDIR/probefalse/dusklight/config.json" >/dev/null ||
      fail "the player's randomizer was turned off"

    grep -qx 'export BOREALIS_SENTRY_ENABLED=0' "$(readlink -f ${env}/bin/gotg-play)" ||
      fail "no Sentry opt-out for a release that compiles it in"
    touch $out
  ''
