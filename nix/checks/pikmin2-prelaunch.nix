# Pikmin 2's first-run extraction, run with a fake dolphin-tool: a failed or
# short one must exit, say so and leave nothing the next launch trusts. Then
# the real binary reads the display mode it was given, and dolphin-tool takes
# every option passed to it.
{ pkgs, port }:
let
  envOf =
    open-nectar:
    import ../../src/client/env/games/gamecube/usa.pikmin_2.pc.nix {
      inherit pkgs;
      gotgPkgs = { inherit open-nectar; };
    };
  env = envOf { version = "0.0.1"; };
  real = pkgs.writeText "pikmin2-prelaunch-real.sh" (envOf port).preLaunch;
  # Fails while $FAKE_FAIL is set, leaves out the audio while $FAKE_SHORT is;
  # counts its runs in $FAKE_RUNS.
  fake = pkgs.writeShellScriptBin "dolphin-tool" ''
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    mkdir -p "$out/files/user" "$out/files/message" "$out/files/AudioRes" "$out/sys"
    touch "$out/files/message/font_foreign.szs"
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error: no space left on device" >&2
      exit 1
    fi
    [ -n "''${FAKE_SHORT:-}" ] || touch "$out/files/AudioRes/Conductor.arc"
  '';
  launch = pkgs.writeText "pikmin2-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-pikmin2-prelaunch" { } ''
  set -u
  export PATH=${fake}/bin:$PATH
  export state=$TMPDIR/state target=$TMPDIR/game.rvz FAKE_RUNS=$TMPDIR/runs
  mkdir -p "$state"
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }
  nothing_left() {
    [ ! -e "$state/assets" ] && [ ! -e "$state/assets.partial" ] || { echo "$1 left a tree behind"; exit 1; }
  }

  if FAKE_FAIL=1 run; then echo "a failed extraction launched the game"; exit 1; fi
  grep -q "could not extract Pikmin 2" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "no space left" "$TMPDIR/err" || { echo "dolphin-tool's own reason was lost"; exit 1; }
  nothing_left "a failed extraction"

  if FAKE_SHORT=1 run; then echo "a disc missing files launched the game"; exit 1; fi
  nothing_left "a short extraction"

  run || { cat "$TMPDIR/err"; echo "a good extraction failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-open-nectar")" = 0.0.1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/assets/AudioRes/Conductor.arc" ] || { echo "the disc's files are not under assets/"; exit 1; }
  [ ! -e "$state/assets.partial" ] || { echo "staging was left behind"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was extracted again"; exit 1; }

  echo 0.0.0 >"$state/assets/.gotg-open-nectar"
  touch "$state/assets/stale"
  run
  [ ! -e "$state/assets/stale" ] || { echo "a moved port kept the old tree"; exit 1; }

  # The real port, past a stamped tree: the mode the launcher writes is the one it loads.
  export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run state=$TMPDIR/real
  mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$state/assets"
  echo ${port.version} >"$state/assets/.gotg-open-nectar"
  for fs in "" --fullscreen; do
    gotg_fullscreen=$fs ${pkgs.bash}/bin/bash -euo pipefail -c ". ${real}; ${port}/bin/pikmin2_pc-usa --settings-dump" \
      >"$TMPDIR/dump" 2>&1 || { cat "$TMPDIR/dump"; echo "the real port refused its settings"; exit 1; }
    want=0; [ -z "$fs" ] || want=2
    grep -q "Loaded pikmin_settings.conf: .* mode=$want " "$TMPDIR/dump" \
      || { grep "PC Settings" "$TMPDIR/dump"; echo "fullscreen '$fs' did not load as mode $want"; exit 1; }
  done
  [ "$(grep -c '^displayMode' "$state/pikmin_settings.conf")" -eq 1 ] || { echo "displayMode written twice"; exit 1; }

  help=$(${pkgs.dolphin-emu}/bin/dolphin-tool extract --help 2>&1 || true)
  for opt in -q -i -o; do
    grep -q -- "^ *$opt" <<<"$help" || { echo "dolphin-tool extract has no $opt"; exit 1; }
  done

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
