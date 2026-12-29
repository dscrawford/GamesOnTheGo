# TSSM Dehydrated's first-run extraction and launch. With a fake dolphin-tool: a
# failed or wrong-disc extraction exits, says so and keeps nothing; a good one is
# stamped and redone only for a new install or port version. Then the real binary,
# with exactly the launch's environment and config, windowed and full screen: it
# reads the window mode set here and gets as far as the extracted files.
{ pkgs, packages }:
let
  port = packages.tssm-dehydrated;
  game =
    import
      ../../src/client/env/games/gamecube/usa.nickelodeon_spongebob_squarepants_the_movie_rev1.pc.nix
      {
        inherit pkgs;
        gotgPkgs.tssm-dehydrated = port;
      };
  env = packages.env-gamecube-usa_nickelodeon_spongebob_squarepants_the_movie_rev1-pc;
  # Fails while $FAKE_FAIL is set, names another disc while $FAKE_EU is, counts extractions.
  dolphinTool = pkgs.writeShellScriptBin "dolphin-tool" ''
    case "$1" in
      header) [ -n "''${FAKE_EU:-}" ] && echo "Game ID: GGVP78" || echo "Game ID: GGVE78"; exit 0 ;;
    esac
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    mkdir -p "$out/files" "$out/sys"
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Disk full" >&2
      exit 1
    fi
    echo hip >"$out/files/boot.HIP"
    printf GGVE78 >"$out/sys/boot.bin"
  '';
in
pkgs.runCommand "check-tssm-prelaunch"
  {
    nativeBuildInputs = [
      dolphinTool
      pkgs.crudini
      pkgs.binutils
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    set -u
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home FAKE_RUNS=$TMPDIR/runs target=$TMPDIR/game.rvz
    echo disc >"$target"
    run() { # in a subshell, as the launcher's preLaunch: the environment it leaves in $TMPDIR/env
      (
        set -euo pipefail
        state=$TMPDIR/state XDG_CONFIG_HOME=$TMPDIR/state/config XDG_DATA_HOME=$TMPDIR/state/data
        source "$preLaunchPath"
        env | grep '^TSSM_' >"$TMPDIR/env"
        pwd >>"$TMPDIR/env"
      ) 2>"$TMPDIR/err"
    }
    st=$TMPDIR/state

    if FAKE_FAIL=1 run; then fail "a failed extraction launched the game"; fi
    grep -q "could not extract" "$TMPDIR/err" || { cat "$TMPDIR/err"; fail "no reason given"; }
    grep -q "Disk full" "$TMPDIR/err" || fail "dolphin-tool's own reason was lost"
    [ ! -e "$st/assets" ] || fail "a failed extraction left assets/ behind"

    if FAKE_EU=1 run; then fail "a PAL disc launched"; fi
    [ ! -e "$st/assets" ] || fail "the wrong disc left assets/ behind"
    [ "$(wc -l <"$FAKE_RUNS")" -eq 1 ] || fail "the wrong disc was extracted"

    mkdir -p "$st/data/tssm/saves" && echo save >"$st/data/tssm/saves/slot"
    run || { cat "$TMPDIR/err"; fail "a good extraction failed"; }
    [ -f "$st/assets/.gotg-derived" ] || fail "no uninstall marker"
    grep -q "^${port.version} " "$st/assets/.gotg-tssm" || fail "no stamp naming the port version"
    [ -s "$st/assets/disc/files/boot.HIP" ] || fail "no files/boot.HIP"
    [ ! -e "$st/assets/disc.part" ] || fail "the partial extraction was kept"
    grep -qxF "TSSM_ASSETS=$st/assets/disc/files" "$TMPDIR/env" || fail "TSSM_ASSETS is not the files folder"
    grep -qxF "$st/data/tssm" "$TMPDIR/env" || fail "not started in the data folder"
    [ "$(cat "$st/data/tssm/saves/slot")" = save ] || fail "the save was touched"

    run
    [ "$(wc -l <"$FAKE_RUNS")" -eq 2 ] || fail "a stamped copy was extracted again"
    sed -i 's/^${port.version} /0.0.1 /' "$st/assets/.gotg-tssm"
    run
    [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || fail "a new port version kept the old extraction"
    touch -d @1 "$target"
    run
    [ "$(wc -l <"$FAKE_RUNS")" -eq 4 ] || fail "a new install kept the old extraction"

    (unset state; source "$preLaunchPath") 2>/dev/null && fail "an empty state ran"

    # The launch runs the wrapper with no arguments.
    grep -qE "^ *exec ${port}/bin/tssm +\"\\\$@\"" "$(readlink -f ${env}/bin/gotg-play)" || fail "the launch is not tssm with no arguments"
    strings -n 4 ${port}/share/tssm-dehydrated/tssm >"$TMPDIR/strings"
    for var in $(grep -oE 'TSSM_[A-Z_]+' "$preLaunchPath" | sort -u); do
      grep -qxF "$var" "$TMPDIR/strings" || fail "the binary does not read $var"
    done
    # Every section/key the launch sets is in the defaults the binary writes.
    TSSM_CONFIG=$TMPDIR/defaults.ini ${port}/bin/tssm >/dev/null 2>&1 || true
    grep -oE 'crudini --set "\$TSSM_CONFIG" [a-z_]+ [a-z_]+' "$preLaunchPath" | while read -r _ _ _ sec key; do
      crudini --get "$TMPDIR/defaults.ini" "$sec" "$key" >/dev/null || fail "config.ini has no [$sec] $key"
    done || exit 1
    rm -rf "$st"
    for fs in "" --fullscreen; do
      (
        set -euo pipefail
        state=$st XDG_CONFIG_HOME=$st/config XDG_DATA_HOME=$st/data gotg_fullscreen="$fs"
        source "$preLaunchPath"
        exec ${port}/bin/tssm
      ) >"$TMPDIR/out" 2>&1 || true
      want=windowed; [ -z "$fs" ] || want=borderless
      grep -qF "$st/config/tssm/config.ini -- 640x480 $want," "$TMPDIR/out" || { cat "$TMPDIR/out"; fail "the game did not read video.mode=$want"; }
      grep -qF "looked for: $st/assets/disc/files/" "$TMPDIR/out" || { cat "$TMPDIR/out"; fail "the game never got to the extracted files"; }
      grep -q "gui: launcher" "$TMPDIR/out" && fail "the launcher window was asked for"
      [ "$(crudini --get "$st/config/tssm/config.ini" update enabled)" = off ] || fail "update checks left on"
      [ -z "$(find ${port} -name 'tssm-update*')" ] || fail "the updater's helper or marker is installed"
    done
    touch $out
  ''
