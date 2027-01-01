# GOTG_STARTING from a launcher: with firstRunSetup, the setup's steps, then
# `started` just before the game; without, nothing (the client's word stands).
{ pkgs }:
let
  inherit (pkgs) lib;
  mkEnv = import ../../src/client/env/machinery/lib.nix { inherit pkgs lib; };
  # The game: what the window was told when it started.
  game = pkgs.writeShellScriptBin "probe-game" ''
    printf 'game saw: %s\n' "$(cat "''${GOTG_STARTING:-/dev/null}" 2>/dev/null || true)" >>"$SEEN"
  '';
  envOf =
    name: args:
    mkEnv (
      {
        inherit name;
        emulator = game;
        bin = "probe-game";
        preLaunch = ''
          gotg_preparing "Compiling the game"
          printf 'setup saw: %s\n' "$(cat "''${GOTG_STARTING:-/dev/null}" 2>/dev/null || true)" >>"$SEEN"
        '';
      }
      // args
    );
  setup = envOf "env-n64-usa_probe_setup" { firstRunSetup = true; };
  plain = envOf "env-n64-usa_probe_plain" { };
  steps = pkgs.writeText "starting-steps.sh" (
    builtins.readFile ../../src/client/env/starting.sh
    + ''
      gotg_starting_say() { printf '%s\n' "$1" >>"$SAID"; }
    ''
  );
in
pkgs.runCommand "check-launcher-starting" { } ''
  fail() { echo "FAIL: $*" >&2; exit 1; }
  export HOME=$TMPDIR/home XDG_STATE_HOME=$TMPDIR/state SEEN=$TMPDIR/seen
  mkdir -p "$HOME" "$TMPDIR/picker"
  export GOTG_STARTING=$TMPDIR/picker/starting
  # A host with GL of its own, as far as the launcher asks.
  export GOTG_HOST_GL=/

  [ -e ${setup}/share/gotg/first-run-setup ] || fail "the setup environment is not marked for the client"
  [ ! -e ${plain}/share/gotg/first-run-setup ] || fail "a plain environment is marked"

  # Both routes: exec'd straight, and as `gotg play`'s child in a session.
  mkdir -p "$TMPDIR/session"
  for route in exec session; do
    if [ $route = session ]; then
      export GOTG_SESSION_DIR=$TMPDIR/session GOTG_SESSION_CLIENT=/bin/false
    fi
    : >"$SEEN"
    echo preparing >"$GOTG_STARTING"
    ${setup}/bin/gotg-play rom >/dev/null || fail "$route: setup launch"
    printf 'setup saw: preparing Compiling the game\ngame saw: started\n' | cmp -s - "$SEEN" ||
      fail "$route: with a setup: $(cat "$SEEN")"

    : >"$SEEN"
    echo started >"$GOTG_STARTING"
    ${plain}/bin/gotg-play rom >/dev/null || fail "$route: plain launch"
    # The client's word, left alone: only preLaunch's own helper wrote.
    grep -qx 'game saw: preparing Compiling the game' "$SEEN" || fail "$route: plain: $(cat "$SEEN")"
  done
  unset GOTG_SESSION_DIR GOTG_SESSION_CLIENT

  # No picker waiting: the helpers write nowhere and fail nothing.
  : >"$SEEN"
  (unset GOTG_STARTING; ${setup}/bin/gotg-play rom >/dev/null 2>&1) || fail "with no picker, the launch failed"
  GOTG_STARTING=relative ${setup}/bin/gotg-play rom >/dev/null 2>&1 || fail "a relative GOTG_STARTING failed the launch"
  [ ! -e relative ] || fail "wrote a relative GOTG_STARTING"

  # WWHD's setup.py, as it prints off a terminal (a real first launch's log).
  export SAID=$TMPDIR/said
  : >"$SAID"
  bash -euo pipefail -c "source ${steps}; gotg_setup_steps" >out.log 2>err.log <<'EOF'
  The Legend of Zelda: The Wind Waker HD - native PC port, setup 0.6.2-devel.5e8c7386
  [1/7] Checking the disc image and keys
  [3/7] Extracting the game files ... (10 s)
  [4/7] Translating the game code to C  78 source files (50 s)
  [5/7] Compiling the game code (the longest step: several minutes)
    compiling 10% 8 of 80 files
    compiling 100% 80 of 80 files
  [7/7] Preparing shaders
    Preparing shaders 40% 2 of 5
  EOF
  cat >want <<'EOF'
  preparing Checking the disc image and keys
  preparing Extracting the game files
  preparing Translating the game code to C
  preparing Compiling the game code
  preparing Compiling the game code 10%
  preparing Compiling the game code 100%
  preparing Preparing shaders
  preparing Preparing shaders 40%
  EOF
  cmp -s want "$SAID" || fail "steps: $(cat "$SAID")"
  [ "$(wc -l <err.log)" = 9 ] || fail "the log lost lines: $(cat err.log)"
  [ ! -s out.log ] || fail "the filter wrote to stdout"
  touch $out
''
