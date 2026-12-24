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
      run="$(grep -oE '/nix/store/[a-z0-9]+-gotg-acgc-mp' ${env}/bin/gotg-play | head -1)"
      # The jail shows the game its display and sound, and no bus, agent or host /tmp.
      jail="$(grep -oE '/nix/store/[a-z0-9]+-gotg-acmp-jail' "$run/bin/gotg-acgc-mp" | head -1)"
      rt="$TMPDIR/run-${n}"
      fakehome="$TMPDIR/home-${n}"
      mkdir -p "$rt/pulse" "$rt/gnupg" "$fakehome/.ssh" "$TMPDIR/player-${n}"
      touch /tmp/host-secret "$fakehome/.ssh/id"
      for s in pulse/native wayland-1 bus ssh-agent gnupg/S.gpg-agent; do
        python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$rt/$s"
      done
      # GitHub's runners allow no user namespace inside a build; bwrap cannot run there.
      if bwrap --ro-bind / / true 2>/dev/null; then
        HOME="$fakehome" XDG_RUNTIME_DIR="$rt" WAYLAND_DISPLAY=wayland-1 \
          DBUS_SESSION_BUS_ADDRESS="unix:path=$rt/bus" SSH_AUTH_SOCK="$rt/ssh-agent" GPG_AGENT_INFO="$rt/gnupg/S.gpg-agent" \
          "$jail/bin/gotg-acmp-jail" "$TMPDIR/player-${n}" python3 -I ${./acgc-mp-jail-probe.py} "$rt" "$fakehome" ||
          { echo "${name}: the jail shows the game more than it needs" >&2; exit 1; }
      else
        echo "${name}: no user namespaces in this build, so the jail probe is skipped" >&2
      fi
      # Nothing of a copy survives a launcher killed outright, not even what ignores TERM.
      sweep="$(grep -oE '/nix/store/[a-z0-9]+-gotg-wine-sweep' "$run/bin/gotg-acgc-mp" | head -1)"
      pfx="$TMPDIR/prefix-${n}"
      WINEPREFIX="$pfx" setsid sh -c 'trap "" TERM; exec sleep 1000' &
      WINEPREFIX="$pfx" sleep 1000 &
      launcher=$!
      env -u WINEPREFIX setsid -f "$sweep/bin/gotg-wine-sweep" --after "$launcher" "$pfx"
      # gamescope's reaper TERMs what it holds, the reparented sweep included.
      sleep 0.5
      pkill -TERM -f "gotg-wine-sweep --after $launcher " || true
      kill -KILL "$launcher"
      left() { grep -lzxF "WINEPREFIX=$pfx" /proc/[0-9]*/environ 2>/dev/null || true; }
      for _ in $(seq 40); do [ -n "$(left)" ] || break; sleep 0.25; done
      [ -z "$(left)" ] ||
        { echo "${name}: a stopped copy leaves $(left | wc -l) process(es) running" >&2; exit 1; }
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
      LD_PRELOAD="$shim" python3 ${./acgc-mp-loopback-probe.py} || { echo "${name}: the host still binds every interface" >&2; exit 1; }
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
      pkgs.util-linux
      pkgs.procps
      pkgs.bubblewrap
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
