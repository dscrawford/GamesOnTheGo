# The co-op session a Super Mario 64 launch writes is one SplitScreenWrapper
# will accept — run, not grepped, and validated by the wrapper's own loader.
#
# The first version of that generator produced nothing at all: `jq --args`
# reads a positional beginning with a dash as an option. Every launcher still
# built. Only running it says so.
{ pkgs }:
let
  envs = import ../../src/client/env { inherit pkgs; };
  lib = pkgs.lib;

  # The generator, lifted out of the built launcher: from the first line it
  # writes to the jq that saves the session. The compile step above it wants a
  # ROM and several minutes, and has nothing to do with the shape of the file.
  check =
    players:
    let
      name = "env-n64-usa_super_mario_64-pc-${toString players}p";
      env = envs.${name};
    in
    ''
      echo "== ${name}"
      sed -n '/^gotg_coop=/,/splitscreen\/session.json"$/p' \
        ${env}/bin/gotg-play >"$TMPDIR/gen-${toString players}.sh"

      # A generator that stopped starting with that line would extract to
      # nothing, and nothing is a file that passes every assertion below.
      grep -q 'session.json' "$TMPDIR/gen-${toString players}.sh" ||
        { echo "${name}: found no session generator in the launcher" >&2; exit 1; }

      state="$TMPDIR/state-${toString players}"
      mkdir -p "$state"
      ( set -euo pipefail
        export state GOTG_USER_CONFIG="$TMPDIR/no-config"
        # shellcheck source=/dev/null
        source "$TMPDIR/gen-${toString players}.sh" )

      python3 ${./sm64-coop-session.py} "$state/splitscreen/session.json" ${toString players}

      # Twice, because it runs on every launch: the controller lines are
      # rewritten rather than appended, or a config gathers a new pair every
      # time somebody plays.
      ( set -euo pipefail
        export state GOTG_USER_CONFIG="$TMPDIR/no-config"
        # shellcheck source=/dev/null
        source "$TMPDIR/gen-${toString players}.sh" )
      for player in $(seq 1 ${toString players}); do
        lines="$(grep -c '^gamepad_number ' "$state/coop/p$player/sm64config.txt")"
        [ "$lines" = 1 ] ||
          { echo "${name}: p$player has $lines gamepad_number lines, not 1" >&2; exit 1; }
      done

      # Only player one's copy plays music; every other volume, and a host's own choice, stays.
      cfgs=()
      for player in $(seq 1 ${toString players}); do cfgs+=("$state/coop/p$player/sm64config.txt"); done
      python3 ${./split-music.py} check sm64 "''${cfgs[@]}"
      python3 ${./split-music.py} seed sm64 "''${cfgs[@]}"
      ( set -euo pipefail
        export state GOTG_USER_CONFIG="$TMPDIR/no-config"
        source "$TMPDIR/gen-${toString players}.sh" )
      python3 ${./split-music.py} check-seeded sm64 "''${cfgs[@]}"

      # Every copy is sandboxed to its own player's pad, or to none: a copy
      # that saw everyone's pads let one controller drive two players. With
      # danstick seating only player one, player one gets its clone and the
      # rest get nothing; with no danstick, copy one sees the room and the rest
      # get nothing.
      sys="$TMPDIR/sys-${toString players}"
      mkdir -p "$sys/event7/device" "$sys/event9/device"
      printf 'Some Physical Pad\n' >"$sys/event7/device/name"
      printf 'danstick Player 1\n' >"$sys/event9/device/name"
      ( set -euo pipefail
        export state GOTG_USER_CONFIG="$TMPDIR/no-config" GOTG_INPUT_SYS="$sys"
        source "$TMPDIR/gen-${toString players}.sh" )
      jq -e '.instances[0] | .devices == ["/dev/input/event9"] and .isolate_input == true' \
        "$state/splitscreen/session.json" >/dev/null ||
        { echo "${name}: player one did not get its own clone alone" >&2; exit 1; }
      jq -e '[.instances[1:][] | .devices == [] and .isolate_input == true] | all' \
        "$state/splitscreen/session.json" >/dev/null ||
        { echo "${name}: a copy with no clone saw somebody else's pad" >&2; exit 1; }
      ( set -euo pipefail
        export state GOTG_USER_CONFIG="$TMPDIR/no-config" GOTG_INPUT_SYS="$TMPDIR/no-sys"
        source "$TMPDIR/gen-${toString players}.sh" )
      jq -e '.instances[0].isolate_input == false and ([.instances[1:][] | .isolate_input == true] | all)' \
        "$state/splitscreen/session.json" >/dev/null ||
        { echo "${name}: without danstick, copy one should see the room and the rest nothing" >&2; exit 1; }
    '';
  # Every variant is the same port, compiled once. A directory per environment
  # would be the same five-minute build four times over, and nothing about a
  # launcher that still works would say so. And the one directory is keyed by
  # the builder: a binary compiled under one glibc and run under another's
  # libraries was a black screen, and nothing about a launcher that still
  # works would say that either.
  sharedPort = ''
    echo "== one compiled port, keyed by its builder"
    ports=""
    for name in pc pc-2p pc-3p pc-4p; do
      env="${envDir}/env-n64-usa_super_mario_64-$name"
      found="$(grep -oE 'gotg/ports[^/]*/[a-z0-9]+-gotg-build-sm64coopdx' "$env/bin/gotg-play" | head -1)"
      [ -n "$found" ] ||
        { echo "$name: names no shared port directory keyed by the builder" >&2; exit 1; }
      builder="$(grep -oE '/nix/store/[a-z0-9]+-gotg-build-sm64coopdx' "$env/bin/gotg-play" | head -1)"
      [ "$(basename "$found")" = "$(basename "$builder")" ] ||
        { echo "$name: the port directory $found is not keyed by the builder $builder" >&2; exit 1; }
      ports="$ports$found\n"
    done
    [ "$(printf '%b' "$ports" | sort -u | grep -c .)" = 1 ] ||
      { echo "the variants compile into different directories:" >&2
        printf '%b' "$ports" >&2; exit 1; }
  '';

  # The four environments, in one directory, so the loop above can walk them by
  # name rather than by four interpolations.
  envDir = pkgs.linkFarm "sm64-coop-envs" (
    map
      (name: {
        name = "env-n64-usa_super_mario_64-${name}";
        path = envs."env-n64-usa_super_mario_64-${name}";
      })
      [
        "pc"
        "pc-2p"
        "pc-3p"
        "pc-4p"
      ]
  );
in
pkgs.runCommand "check-sm64-coop"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.gnused
      pkgs.gnugrep
      (pkgs.python3.withPackages (ps: [ ps.i3ipc ]))
    ];
    # The wrapper's config module is the schema this has to satisfy; borrowing
    # it beats writing down a copy that can drift.
    PYTHONPATH = "${(pkgs.callPackage ../../pkgs/splitscreen { })}/share/splitscreen";
  }
  ''
    ${lib.concatMapStringsSep "\n" check [
      2
      3
      4
    ]}
    ${sharedPort}
    touch $out
  ''
