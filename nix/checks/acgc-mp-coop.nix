# The Animal Crossing co-op session, run out of the built launcher and
# validated by SplitScreenWrapper, as sm64-coop.nix does.
{ pkgs }:
let
  envs = import ../../src/client/env { inherit pkgs; };
  inherit (pkgs) lib;

  check =
    players:
    let
      n = toString players;
      name = "env-gamecube-usa_animal_crossing-mp-${n}p";
      env = envs.${name};
    in
    ''
      echo "== ${name}"
      sed -n '/^gotg_saves=/,/splitscreen\/session.json"$/p' \
        ${env}/bin/gotg-play >"$TMPDIR/gen-${n}.sh"
      grep -q 'session.json' "$TMPDIR/gen-${n}.sh" ||
        { echo "${name}: found no session generator in the launcher" >&2; exit 1; }

      state="$TMPDIR/state-${n}"
      # Already converted: the conversion wants the disc, not this check.
      mkdir -p "$state/acgc-mp-rom"
      touch "$state/acgc-mp-rom/animal_crossing.iso"
      ( set -euo pipefail
        export state target=/nonexistent GOTG_INPUT_SYS="$TMPDIR/no-sys"
        # shellcheck source=/dev/null
        source "$TMPDIR/gen-${n}.sh" )

      python3 ${./acgc-mp-coop-session.py} "$state/splitscreen/session.json" ${n}
      for p in $(seq 1 ${n}); do
        [ "$(readlink "$state/coop/p$p/rom")" = "$state/acgc-mp-rom" ] ||
          { echo "${name}: p$p does not read the one converted disc" >&2; exit 1; }
        grep -qx 'fullscreen = 2' "$state/coop/p$p/settings.ini" ||
          { echo "${name}: p$p is not borderless in its slot" >&2; exit 1; }
        [ -e "$state/coop/p$p/shaders/default.vert" ] ||
          { echo "${name}: p$p has no shaders/, and the port exits without them" >&2; exit 1; }
      done
    '';
in
pkgs.runCommand "check-acgc-mp-coop"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.gnused
      pkgs.gnugrep
      (pkgs.python3.withPackages (ps: [ ps.i3ipc ]))
    ];
    PYTHONPATH = "${(pkgs.callPackage ../../pkgs/splitscreen { })}/share/splitscreen";
  }
  ''
    ${lib.concatMapStringsSep "\n" check [
      2
      3
      4
    ]}
    touch $out
  ''
