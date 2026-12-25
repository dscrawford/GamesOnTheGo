# Animal Crossing on one screen: N copies of ACGC-PC-Multiplayer in the grid,
# player one hosting on 127.0.0.1 (as sm64-coop-split.nix).
{ pkgs, lib }:
let
  seat = import ./coop-seats.nix { inherit pkgs; };
  jq = "${pkgs.jq}/bin/jq";
  # The port binds AF_INET with INADDR_ANY, so the probes are IPv4 too.
  freePort = pkgs.writers.writePython3Bin "gotg-acmp-port" { } ''
    import socket

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("0.0.0.0", 0))
    print(sock.getsockname()[1])
    sock.close()
  '';
  # UDP has no listener to connect to; the host is up once the port stops being bindable.
  waitForHost = pkgs.writers.writePython3Bin "gotg-acmp-wait" { } ''
    import socket
    import sys
    import time

    port = int(sys.argv[1])
    deadline = time.monotonic() + 90

    while time.monotonic() < deadline:
        probe = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            probe.bind(("0.0.0.0", port))
        except OSError:
            sys.exit(0)
        finally:
            probe.close()
        time.sleep(0.25)

    print(f"nothing took port {port}; starting anyway", file=sys.stderr)
  '';
in
{
  acgcMpSplit =
    {
      gotgPkgs,
      base,
      players,
    }:
    let
      run = "${base.emulator}/bin/${base.bin}";
      # The port binds INADDR_ANY with no bind option; this bind() makes it loopback
      # (wineserver owns the sockets). A network namespace cost the copies Xwayland.
      # It also drops a guest's HELLO sent before loading, which got guests dropped mid-join.
      loopback = pkgs.runCommandCC "gotg-acmp-loopback" { } ''
        mkdir -p $out/lib
        $CC -shared -fPIC -O2 -o $out/lib/libgotg-loopback.so ${./acgc-mp-loopback.c} -ldl
      '';
    in
    {
      emulator = gotgPkgs.splitscreen;
      bin = "splitscreen-session";
      # A nested sway with a gamescope per copy; see sm64-coop-split.nix.
      ownsSession = true;
      args = [
        "{state}/splitscreen/session.json"
        "--workdir"
        "{state}/splitscreen"
      ];

      # One town for every mp variant: player one plays mp's save set.
      savesOf = "env-gamecube-usa_animal_crossing-mp";
      inherit (base) saves saveSettings saveExcludes;

      preLaunch =
        "gotg_acmp_split=1\n"
        + (base.preLaunch or "")
        + ''
          mkdir -p "$state/splitscreen"
          # Per launch: a crashed session can leave the last one taken.
          gotg_port="$(${freePort}/bin/gotg-acmp-port)"

          # Player one plays mp's own town (savesOf). A town made here before the
          # variants shared one is copied over once, while mp has none.
          gotg_town="$gotg_saves/acgc-mp/save/card_a"
          gotg_has_town() { local f; for f in "$1"/*.gci; do [ -e "$f" ] && return 0; done; return 1; }
          gotg_old="$state/coop/p1/save"
          if ! gotg_has_town "$gotg_town" && gotg_has_town "$gotg_old/card_a"; then
            echo "gotg: copying this variant's town from $gotg_old to mp's, which every variant now plays; the old copy stays" >&2
            mkdir -p "$gotg_saves/acgc-mp/save"
            cp -an "$gotg_old/." "$gotg_saves/acgc-mp/save/"
          fi
          if ! gotg_has_town "$gotg_town"; then
            echo "gotg: no town yet; player one makes and saves one, and the others join after a restart" >&2
          fi

          gotg_instances='[]'
          for gotg_n in $(seq 1 ${toString players}); do
            if [ "$gotg_n" -eq 1 ]; then
              gotg_home="$gotg_saves/acgc-mp"
            else
              # One home per guest for every variant: the host's guest table is mp's, shared by them
              # all, and it refuses a PlayerN it knows when it comes with another key and no token.
              gotg_home="$gotg_saves/acgc-mp-guests/p$gotg_n"
              if [ ! -e "$gotg_home" ]; then
                # Guests used to live in each variant's own state: adopt the newest one the host gave a
                # token to (the old copies stay).
                gotg_token="save/mp/guest_token_p$gotg_n.dat"
                gotg_from=""
                for gotg_old in "$(dirname "$state")"/env-gamecube-usa_animal_crossing-mp-*p/coop/"p$gotg_n"; do
                  [ -f "$gotg_old/$gotg_token" ] || continue
                  if [ -z "$gotg_from" ] || [ "$gotg_old/$gotg_token" -nt "$gotg_from/$gotg_token" ]; then gotg_from="$gotg_old"; fi
                done
                if [ -n "$gotg_from" ]; then
                  echo "gotg: player $gotg_n now joins as one guest from every variant; copying its profile from $gotg_from" >&2
                  mkdir -p "$gotg_home/save"
                  cp -a "$gotg_from/save/mp" "$gotg_home/save/"
                  [ ! -f "$gotg_from/settings.ini" ] || cp -a "$gotg_from/settings.ini" "$gotg_home/"
                fi
              fi
            fi
            # Borderless: gamescope's monitor is the slot, so the copy fills it.
            gotg_acmp_home "$gotg_home" 2
            # A guest arrives in a copy of the host's town ("no valid town save" without one).
            if [ "$gotg_n" -gt 1 ]; then
              rm -rf "$gotg_home/save/card_a"
              [ ! -d "$gotg_town" ] || cp -a "$gotg_town" "$gotg_home/save/card_a"
              # Only player one plays music: every copy playing its own tune at once clashed.
              if grep -q '^music_volume *=' "$gotg_home/settings.ini"; then
                sed -i 's/^music_volume *=.*/music_volume = 0/' "$gotg_home/settings.ini"
              else
                echo 'music_volume = 0' >>"$gotg_home/settings.ini"
              fi
            fi

            gotg_argv=(env "LD_PRELOAD=${loopback}/lib/libgotg-loopback.so" ${lib.escapeShellArg run} "$gotg_home")
            if [ "$gotg_n" -eq 1 ]; then
              gotg_argv+=(--host "$gotg_port")
              # GOTG_ACMP_AUTOJOIN=1: player one enters the town as its first resident at boot.
              [ "''${GOTG_ACMP_AUTOJOIN:-}" != 1 ] || gotg_argv+=(--bootstrap-resident 0)
            else
              gotg_argv+=(--connect "127.0.0.1:$gotg_port")
              # Each guest joins at boot as its own profile, PlayerN: the host refuses a second guest
              # with a name it already has, so a shared default profile let only one in.
              gotg_profile="$gotg_home/save/mp/guest_p$gotg_n.ini"
              if [ ! -e "$gotg_profile" ]; then
                mkdir -p "$gotg_home/save/mp"
                printf 'name = Player%s\ngender = %s\nface = %s\nhome_town = GuestVil\nplayer_id = %s\nland_id = %s\n' \
                  "$gotg_n" $((gotg_n % 2)) $((gotg_n % 8)) $((RANDOM % 65534 + 1)) $((RANDOM % 65534 + 1)) >"$gotg_profile"
              fi
              gotg_argv+=(--guest-profile "p$gotg_n")
            fi
            # One argument per line: jq's --args reads a leading dash as an option.
            gotg_command="$(printf '%s\n' "''${gotg_argv[@]}" | ${jq} -Rsc 'split("\n")[:-1]')"
            gotg_seat="$(${seat} "$gotg_n")"
            gotg_instance="$(
              ${jq} -nc --arg id "p$gotg_n" --argjson command "$gotg_command" \
                --argjson seat "$gotg_seat" \
                '{ id: $id, command: $command, gamescope: true,
                   devices: $seat.devices, isolate_input: $seat.isolate }'
            )"
            if [ "$gotg_n" -gt 1 ]; then
              gotg_instance="$(
                ${jq} -c --arg port "$gotg_port" \
                  '.pre_launch = [["${waitForHost}/bin/gotg-acmp-wait", $port]]' <<<"$gotg_instance"
              )"
            fi
            gotg_instances="$(${jq} -nc --argjson acc "$gotg_instances" --argjson one "$gotg_instance" '$acc + [$one]')"
          done

          # Every launch: it names this launch's port and this machine's pads.
          ${jq} -n --argjson instances "$gotg_instances" \
            '{ layout: { name: "grid" }, audio: { merge: true }, instances: $instances }' \
            >"$state/splitscreen/session.json"
        '';
    };
}
