# The Animal Crossing co-op session, run out of the built launcher and
# validated by SplitScreenWrapper as sm64-coop.nix does, and the HD pack it links.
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
            # Wine's daemons outlived a stopped session; the launcher ends them itself.
            run="$(grep -oE '/nix/store/[a-z0-9]+-gotg-acgc-mp' ${env}/bin/gotg-play | head -1)"
            grep -q -- "wineserver -k9" "$run/bin/gotg-acgc-mp" ||
              { echo "${name}: a stopped copy leaves its Wine running" >&2; exit 1; }
            sed -n '/^gotg_saves=/,/splitscreen\/session.json"$/p' \
              ${env}/bin/gotg-play >"$TMPDIR/gen-${n}.sh"
            grep -q 'session.json' "$TMPDIR/gen-${n}.sh" ||
              { echo "${name}: found no session generator in the launcher" >&2; exit 1; }

            state="$TMPDIR/envs/${name}"
            hd="$TMPDIR/envs/env-gamecube-usa_animal_crossing-mp/acgc-mp-hd"
            # Already converted: the conversion wants the disc, not this check.
            mkdir -p "$state/acgc-mp-rom"
            touch "$state/acgc-mp-rom/animal_crossing.iso"
            gen() {
              ( set -euo pipefail
                export state target=/nonexistent GOTG_INPUT_SYS="$TMPDIR/no-sys" install="$1"
                # shellcheck source=/dev/null
                source "$TMPDIR/gen-${n}.sh" ) 2>"$TMPDIR/gen-${n}.err"
            }
            gen "$TMPDIR/install"

            python3 ${./acgc-mp-coop-session.py} "$state/splitscreen/session.json" ${n}
            # The shim really binds loopback, for v4 and v6 any-addresses.
            shim="$(jq -r '.instances[0].command[1] | ltrimstr("LD_PRELOAD=")' "$state/splitscreen/session.json")"
            LD_PRELOAD="$shim" python3 -c '
      import socket
      for fam, any_, lo in ((socket.AF_INET, "0.0.0.0", "127.0.0.1"), (socket.AF_INET6, "::", "::1")):
          s = socket.socket(fam, socket.SOCK_DGRAM)
          s.bind((any_, 0))
          assert s.getsockname()[0] == lo, s.getsockname()
      ' || { echo "${name}: the host still binds every interface" >&2; exit 1; }
            for p in $(seq 1 ${n}); do
              [ "$(readlink "$state/coop/p$p/rom")" = "$state/acgc-mp-rom" ] ||
                { echo "${name}: p$p does not read the one converted disc" >&2; exit 1; }
              grep -qx 'fullscreen = 2' "$state/coop/p$p/settings.ini" ||
                { echo "${name}: p$p is not borderless in its slot" >&2; exit 1; }
              [ -e "$state/coop/p$p/shaders/default.vert" ] ||
                { echo "${name}: p$p has no shaders/, and the port exits without them" >&2; exit 1; }
              # The HD pack: on by default, one unpacked copy for every variant and player.
              [ "$(readlink "$state/coop/p$p/texture_pack")" = "$hd" ] &&
                [ -f "$state/coop/p$p/texture_pack/GAF/tex1_32x32_0123456789abcdef_14.dds" ] ||
                { echo "${name}: p$p does not see the one unpacked HD pack" >&2; exit 1; }
            done
            unpacked="$(grep -c 'unpacking the HD texture pack' "$TMPDIR/gen-${n}.err" || true)"
            [ "$unpacked" = "${if players == 2 then "1" else "0"}" ] ||
              { echo "${name}: unpacked the HD pack $unpacked time(s); only the first variant should" >&2; exit 1; }

            # A bundle with no zip: the links and the unpacked pack are gone.
            gen "$TMPDIR/no-install"
            for p in $(seq 1 ${n}); do
              [ ! -e "$state/coop/p$p/texture_pack" ] && [ ! -L "$state/coop/p$p/texture_pack" ] ||
                { echo "${name}: p$p still links an HD pack the bundle no longer has" >&2; exit 1; }
            done
            [ ! -e "$hd" ] || { echo "${name}: the unpacked HD pack outlived its zip" >&2; exit 1; }
            # And back, for the next variant.
            gen "$TMPDIR/install"
    '';
in
pkgs.runCommand "check-acgc-mp-coop"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.gnused
      pkgs.gnugrep
      pkgs.zip
      pkgs.unzip
      (pkgs.python3.withPackages (ps: [ ps.i3ipc ]))
    ];
    PYTHONPATH = "${(pkgs.callPackage ../../pkgs/splitscreen { })}/share/splitscreen";
  }
  ''
    mkdir -p "$TMPDIR/install/extras" "$TMPDIR/pack/GAF"
    echo dds >"$TMPDIR/pack/GAF/tex1_32x32_0123456789abcdef_14.dds"
    (cd "$TMPDIR/pack" && zip -qr "$TMPDIR/install/extras/mod_v25-ACHD_V25.zip" .)
    ${lib.concatMapStringsSep "\n" check [
      2
      3
      4
    ]}
    touch $out
  ''
