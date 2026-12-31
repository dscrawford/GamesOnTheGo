# The Wind Waker HD on one screen: N copies in SplitScreenWrapper's grid, one
# hosting the port's direct-play co-op and the rest joining it, as for SM64.
{ pkgs, lib }:
let
  seat = import ./coop-seats.nix { inherit pkgs; };
  controls = "${import ../emulators/wwhd-controls.nix { inherit pkgs; }}/bin/gotg-wwhd-controls";
  # A UDP port nobody is using; the game binds AF_INET on INADDR_ANY.
  freePort = pkgs.writers.writePython3Bin "gotg-wwhd-coop-port" { } ''
    import socket

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.bind(("0.0.0.0", 0))
    print(sock.getsockname()[1])
    sock.close()
  '';
  # The port's join-code alphabet (coop_access.h), so the code is one it accepts.
  newCode = pkgs.writers.writePython3Bin "gotg-wwhd-coop-code" { } ''
    import secrets

    letters = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
    print("".join(secrets.choice(letters) for _ in range(6)))
  '';
in
{
  wwhdCoopSplit =
    {
      gotgPkgs,
      base,
      players,
    }:
    {
      emulator = gotgPkgs.splitscreen;
      bin = "splitscreen-session";
      # A nested sway with a gamescope per copy; see ownsSession in lib.nix.
      ownsSession = true;
      args = [
        "{state}/splitscreen/session.json"
        "--workdir"
        "{state}/splitscreen"
      ];

      saves = [ "coop/**" ];
      # Caches older launches kept under user/: fontconfig links in cache/, which a push refuses.
      saveExcludes = [
        "coop/*/user/states/**"
        "coop/*/user/cache/**"
        "coop/*/user/shader-prebuild/**"
      ];

      preLaunch =
        # The base's extracts and compiles the game the copies share.
        (base.preLaunch or "") + ''
          gotg_coop="$state/coop"
          mkdir -p "$gotg_coop" "$state/splitscreen"
          gotg_port="$(${freePort}/bin/gotg-wwhd-coop-port)"
          # Per launch: nobody types it, and a stale one is a guest refused.
          gotg_code="$(${newCode}/bin/gotg-wwhd-coop-code)"

          gotg_instances='[]'
          for gotg_n in $(seq 1 ${toString players}); do
            gotg_dir="$gotg_coop/p$gotg_n"
            mkdir -p "$gotg_dir/save" "$gotg_dir/user"
            # Background: of the copies' windows at most one has the focus, and the port reads
            # no pad without it (window_focus.h); each copy sees only its own pad.
            ${controls} "$gotg_dir/user/controls.json" --background
            gotg_seat="$(${seat} "$gotg_n")"
            if [ "$gotg_n" -eq 1 ]; then
              gotg_role="host:$gotg_port"
            else
              gotg_role="join:127.0.0.1:$gotg_port"
              # Only player one plays music: every copy playing its own tune at once clashed.
              # --user-dir is where the port keeps settings.ini (Sound > Music, a percent).
              gotg_ini="$gotg_dir/user/settings.ini"
              touch "$gotg_ini"
              ${pkgs.gnused}/bin/sed -i '/^audioMusicVolume=/d' "$gotg_ini"
              printf 'audioMusicVolume=0\n' >>"$gotg_ini"
            fi
            gotg_instance="$(
              ${pkgs.jq}/bin/jq -nc --arg id "p$gotg_n" --arg exe ${lib.escapeShellArg "${base.emulator}/bin/${base.bin}"} \
                --arg save "$gotg_dir/save" --arg user "$gotg_dir/user" \
                --arg cache "$state/cache/p$gotg_n" \
                --arg role "$gotg_role" --arg code "$gotg_code" --arg n "$gotg_n" \
                --argjson seat "$gotg_seat" \
                '{ id: $id,
                   command: [$exe, "--save", $save, "--user-dir", $user, "--windowed"],
                   env: { WWHD_COOP: $role, WWHD_COOP_CODE: $code, WWHD_COOP_NOTICE_OK: "1",
                          WWHD_COOP_NAME: ("P" + $n), WWHD_COOP_TUNIC: (($n | tonumber) - 1 | tostring),
                          WWHD_COOP_VOICE: "0", WWHD_COOP_STAY_TOGETHER: "0",
                          XDG_CACHE_HOME: $cache, GOTG_WWHD_LIVE: ($cache + "/shader-live") },
                   gamescope: true,
                   devices: $seat.devices, isolate_input: $seat.isolate }'
            )"
            gotg_instances="$(
              ${pkgs.jq}/bin/jq -nc --argjson acc "$gotg_instances" \
                --argjson one "$gotg_instance" '$acc + [$one]'
            )"
          done

          # Every launch: it names this launch's port, code and controllers.
          ${pkgs.jq}/bin/jq -n --argjson instances "$gotg_instances" \
            '{ layout: { name: "grid" }, audio: { merge: true }, instances: $instances }' \
            >"$state/splitscreen/session.json"
        '';
    };
}
