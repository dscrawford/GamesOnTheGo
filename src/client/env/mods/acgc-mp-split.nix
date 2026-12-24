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
      # The port binds INADDR_ANY and has no option to bind loopback, so the whole
      # session gets a network namespace of its own: player one's host is
      # reachable from the other copies on 127.0.0.1 and from nowhere else.
      session = pkgs.writeShellApplication {
        name = "gotg-acmp-session";
        runtimeInputs = [ pkgs.bubblewrap ];
        text = ''
          split=${gotgPkgs.splitscreen}/bin/splitscreen-session
          if bwrap --dev-bind / / --unshare-net true 2>/dev/null; then
            exec bwrap --die-with-parent --dev-bind / / --unshare-net "$split" "$@"
          fi
          echo "gotg: no network namespace here; player one hosts on every interface" >&2
          exec "$split" "$@"
        '';
      };
    in
    {
      emulator = session;
      bin = "gotg-acmp-session";
      # A nested sway with a gamescope per copy; see sm64-coop-split.nix.
      ownsSession = true;
      args = [
        "{state}/splitscreen/session.json"
        "--workdir"
        "{state}/splitscreen"
      ];

      saves = [ "coop/*/save/**" ];
      saveSettings = [ "coop/*/settings.ini" ];
      saveExcludes = [
        "coop/*/rom/**"
        "coop/*/prefix/**"
      ];

      preLaunch = (base.preLaunch or "") + ''
        mkdir -p "$state/splitscreen"
        # Per launch: a crashed session can leave the last one taken.
        gotg_port="$(${freePort}/bin/gotg-acmp-port)"

        gotg_instances='[]'
        for gotg_n in $(seq 1 ${toString players}); do
          gotg_home="$state/coop/p$gotg_n"
          # Borderless: gamescope's monitor is the slot, so the copy fills it.
          gotg_acmp_home "$gotg_home" 2

          gotg_argv=(${lib.escapeShellArg run} "$gotg_home")
          if [ "$gotg_n" -eq 1 ]; then
            gotg_argv+=(--host "$gotg_port")
          else
            gotg_argv+=(--connect "127.0.0.1:$gotg_port")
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
