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
      # Every mp variant plays mp's save set: player one's home is mp's own.
      saves="$TMPDIR/envs/env-gamecube-usa_animal_crossing-mp"
      hd="$saves/acgc-mp-hd"
      home() { if [ "$1" -eq 1 ]; then echo "$saves/acgc-mp"; else echo "$saves/acgc-mp-guests/p$1"; fi; }
      # Already converted: the conversion wants the disc, not this check.
      mkdir -p "$saves/acgc-mp-rom"
      touch "$saves/acgc-mp-rom/animal_crossing.iso"
      ${lib.optionalString (players == 2) ''
        # A town this variant made before the variants shared one: copied to mp once.
        mkdir -p "$state/coop/p1/save/card_a"
        echo town >"$state/coop/p1/save/card_a/town.gci"
        # Guests from before they were shared: player two is adopted from the variant whose
        # token is newest, which is the one the host last let in.
        for v in 3 4; do
          old="$TMPDIR/envs/env-gamecube-usa_animal_crossing-mp-''${v}p/coop/p2/save/mp"
          mkdir -p "$old"
          printf 'name = Player2\nplayer_id = %s\n' "$v" >"$old/guest_p2.ini"
          echo "token $v" >"$old/guest_token_p2.dat"
        done
        touch -d '2026-01-01' "$TMPDIR/envs/env-gamecube-usa_animal_crossing-mp-3p/coop/p2/save/mp/guest_token_p2.dat"
      ''}
      gen() {
        ( set -euo pipefail
          export state saves_state="$saves" target=/nonexistent GOTG_INPUT_SYS="$TMPDIR/no-sys" install="$1"
          # shellcheck source=/dev/null
          source "$TMPDIR/gen-${n}.sh" ) 2>"$TMPDIR/gen-${n}.err"
      }
      gen "$TMPDIR/install"

      python3 ${./acgc-mp-coop-session.py} "$state/splitscreen/session.json" ${n}
      # Every guest, and only the guests, joins at boot under its own name: the host refuses a
      # second guest named alike, which was the default path with one shared profile.
      jq -e '(.instances[0].command | index("--guest-profile") == null) and ([.instances[1:][] | .command | index("--guest-profile")] | all(. != null)) and ([.instances[].command | index("--bootstrap-resident")] | all(. == null))' "$state/splitscreen/session.json" >/dev/null ||
        { echo "${name}: without GOTG_ACMP_AUTOJOIN, the guests do not each join as a profile of their own, or player one enters by itself" >&2; exit 1; }
      # Every variant seats the same player two the host already knows.
      grep -qx 'player_id = 4' "$(home 2)/save/mp/guest_p2.ini" && grep -qx 'token 4' "$(home 2)/save/mp/guest_token_p2.dat" ||
        { echo "${name}: player two is not the one guest every variant shares, adopted from the newest token" >&2; exit 1; }
      names="$(for p in $(seq 2 ${n}); do sed -n 's/^name = //p' "$(home "$p")/save/mp/guest_p$p.ini"; done)"
      [ "$(printf '%s\n' "$names" | sort -u | grep -c .)" = "$((${n} - 1))" ] ||
        { echo "${name}: the guests' profiles are missing or share a name: $names" >&2; exit 1; }
      # The shim binds loopback (v4 and v6) and drops only the first HELLO.
      shim="$(jq -r '.instances[0].command[1] | ltrimstr("LD_PRELOAD=")' "$state/splitscreen/session.json")"
      LD_PRELOAD="$shim" python3 ${./acgc-mp-loopback-probe.py} || { echo "${name}: the shim binds every interface or lets the early HELLO out" >&2; exit 1; }
      for p in $(seq 1 ${n}); do
        [ "$(readlink "$(home "$p")/rom")" = "$saves/acgc-mp-rom" ] ||
          { echo "${name}: p$p does not read the one converted disc" >&2; exit 1; }
        grep -qx 'fullscreen = 2' "$(home "$p")/settings.ini" ||
          { echo "${name}: p$p is not borderless in its slot" >&2; exit 1; }
        # Only player one's copy plays music.
        if [ "$p" -eq 1 ]; then ! grep -q '^music_volume' "$(home "$p")/settings.ini"; else grep -qx 'music_volume = 0' "$(home "$p")/settings.ini"; fi ||
          { echo "${name}: p$p's music is wrong: only player one plays it" >&2; exit 1; }
        [ -e "$(home "$p")/shaders/default.vert" ] ||
          { echo "${name}: p$p has no shaders/, and the port exits without them" >&2; exit 1; }
        # The HD pack: on by default, one unpacked copy for every variant and player.
        [ "$(readlink "$(home "$p")/texture_pack")" = "$hd" ] &&
          [ -f "$(home "$p")/texture_pack/GAF/tex1_32x32_0123456789abcdef_14.dds" ] ||
          { echo "${name}: p$p does not see the one unpacked HD pack" >&2; exit 1; }
        # One town: player one plays mp's; each guest joins from a copy of it, not a link.
        [ -f "$(home "$p")/save/card_a/town.gci" ] && { [ "$p" -eq 1 ] || [ ! -L "$(home "$p")/save/card_a" ]; } ||
          { echo "${name}: p$p has no copy of mp's town to join from" >&2; exit 1; }
      done
      unpacked="$(grep -c 'unpacking the HD texture pack' "$TMPDIR/gen-${n}.err" || true)"
      [ "$unpacked" = "${if players == 2 then "1" else "0"}" ] ||
        { echo "${name}: unpacked the HD pack $unpacked time(s); only the first variant should" >&2; exit 1; }

      # GOTG_ACMP_AUTOJOIN=1 adds only player one entering the town by itself.
      GOTG_ACMP_AUTOJOIN=1 gen "$TMPDIR/install"
      jq -e '(.instances[0].command | index("--bootstrap-resident") != null) and ([.instances[1:][] | .command | index("--bootstrap-resident")] | all(. == null))' \
        "$state/splitscreen/session.json" >/dev/null ||
        { echo "${name}: GOTG_ACMP_AUTOJOIN does not make player one, and only player one, enter" >&2; exit 1; }

      # A bundle with no zip: the links and the unpacked pack are gone.
      gen "$TMPDIR/no-install"
      for p in $(seq 1 ${n}); do
        [ ! -e "$(home "$p")/texture_pack" ] && [ ! -L "$(home "$p")/texture_pack" ] ||
          { echo "${name}: p$p still links an HD pack the bundle no longer has" >&2; exit 1; }
      done
      [ ! -e "$hd" ] || { echo "${name}: the unpacked HD pack outlived its zip" >&2; exit 1; }
      # And back, for the next variant.
      gen "$TMPDIR/install"

      # Guests' music stays 0 once they have chosen another; other volumes, and the host's, stay.
      inis=()
      for p in $(seq 1 ${n}); do inis+=("$(home "$p")/settings.ini"); done
      python3 ${./split-music.py} seed acgc "''${inis[@]}"
      gen "$TMPDIR/install"
      python3 ${./split-music.py} check-seeded acgc "''${inis[@]}"
      # The homes are every variant's: the next starts as this one did.
      python3 ${./split-music.py} clear acgc "''${inis[@]}"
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
