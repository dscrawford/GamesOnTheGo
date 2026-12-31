# Super Mario Sunshine's first launch. With a fake builder and converter: a
# failed compile or conversion must exit, say so and keep nothing; a good one
# is stamped and not redone. Then the real builder compiles the real port and
# the result is started with the environment's own arguments, on a disc that
# is not one: it must get as far as reading that path.
{ pkgs }:
let
  inherit (pkgs) lib;
  fake =
    (pkgs.writeShellScriptBin "gotg-build-sms" ''
      echo run >>"$FAKE_RUNS"
      if [ -n "''${FAKE_FAIL:-}" ]; then echo "c++: fatal error: Killed" >&2; exit 1; fi
      mkdir -p "$1/assets/maps"
      printf '#!${pkgs.runtimeShell}\necho "sms $*"\n' >"$1/sms"
      chmod +x "$1/sms"
      touch "$1/settings.txt" "$1/bindings.txt"
    '')
    // {
      version = "0.0.1";
    };
  fakeDolphin = pkgs.writeShellScriptBin "dolphin-tool" ''
    [ -z "''${FAKE_CONVERT_FAIL:-}" ] || { echo "Failed to convert" >&2; exit 1; }
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    head -c 4096 /dev/zero >"$out"
  '';
  real = pkgs.callPackage ../../pkgs/sms-pc-port { };
  envOf =
    builder:
    import ../../src/client/env/games/gamecube/usa.super_mario_sunshine.pc.nix {
      inherit pkgs;
      gotgPkgs.sms-pc-port = builder;
    };
  fakeEnv = envOf fake;
  # The launcher's helpers a preLaunch calls (lib.nix embeds the file before it).
  starting = builtins.readFile ../../src/client/env/starting.sh;
  realEnv = envOf real;
  launch = pkgs.writeText "sms-prelaunch.sh" (starting + fakeEnv.preLaunch);
  realLaunch = pkgs.writeText "sms-real-prelaunch.sh" (starting + realEnv.preLaunch);
  # The launcher's own arguments and variables, {state} filled in as it would be.
  fill = lib.replaceStrings [ "{state}" ] [ "$state" ];
  realGame = pkgs.writeText "sms-real-game.sh" (
    lib.concatStrings (lib.mapAttrsToList (k: v: "export ${k}=\"${fill v}\"\n") realEnv.env)
    + "exec \"$GOTG_SMS_PORT/sms\" ${lib.concatMapStringsSep " " (a: "\"${fill a}\"") realEnv.args}\n"
  );
in
pkgs.runCommand "check-sms-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.rvz FAKE_RUNS=$TMPDIR/runs
  echo rvz >"$target"
  run() { (cd "$TMPDIR" && PATH=${fake}/bin:${fakeDolphin}/bin:$PATH ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed compile launched the game"; exit 1; fi
  grep -q "could not compile" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  [ ! -e "$state/assets/port" ] && [ ! -e "$state/assets/port.new" ] || { echo "a failed compile left a tree"; exit 1; }

  if FAKE_CONVERT_FAIL=1 run; then echo "a failed conversion launched the game"; exit 1; fi
  [ ! -e "$state/assets/disc.iso" ] && [ ! -e "$state/assets/disc.iso.new" ] || { echo "a failed conversion left a disc"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good first run failed"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/port/.gotg-sms" ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/disc.iso" ] && [ -f "$state/settings.txt" ] || { echo "no disc or settings"; exit 1; }
  runs=$(wc -l <"$FAKE_RUNS")
  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq "$runs" ] || { echo "a stamped port was compiled again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && PATH=${fake}/bin:${fakeDolphin}/bin:$PATH ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  export state=$TMPDIR/real HOME=$TMPDIR/home GOTG_BUILD_JOBS=$NIX_BUILD_CORES
  mkdir -p "$state" "$HOME"
  (cd "$TMPDIR" && PATH=${real}/bin:${fakeDolphin}/bin:$PATH ${pkgs.bash}/bin/bash -euo pipefail \
    -c "export SMS_HEADLESS=1 SMS_AUDIO=0; . ${realLaunch}; . ${realGame}") \
    >"$TMPDIR/game" 2>&1 || true
  grep -q "$state/assets/disc.iso: not a GameCube disc" "$TMPDIR/game" ||
    { tail -40 "$TMPDIR/game"; echo "the real port never read the disc it was given"; exit 1; }
  touch $out
''
