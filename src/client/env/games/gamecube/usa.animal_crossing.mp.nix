# Animal Crossing online -- `gotg play usa.animal_crossing online`: ACGC-PC-Multiplayer
# under Wine, joining towns (mp-host hosts one). Its saves are its own, never Nookery's GCI.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  # Every PE in the release is x86-64; wineWow is uncached and buys nothing.
  wine = pkgs.wine64Packages.stagingFull;
  # gotg-wine-sweep [--after <pid>] <prefix>: end every process of a Wine prefix,
  # once <pid> is gone. winedevice.exe ignores TERM and outlived a session that
  # killed the launcher, so it is matched by WINEPREFIX and KILLed after a grace.
  # Run it with WINEPREFIX unset, or it matches itself.
  sweep = pkgs.writeShellApplication {
    name = "gotg-wine-sweep";
    runtimeInputs = [
      wine
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = ''
      # A subreaper TERMs what it still holds when gamescope goes; this must outlast that.
      trap "" TERM INT HUP
      after=""
      if [ "''${1:-}" = --after ]; then
        after="$2"
        shift 2
      fi
      prefix="''${1:?Wine prefix required}"
      ours() {
        local e p
        for e in /proc/[0-9]*/environ; do
          p="''${e#/proc/}"
          p="''${p%/environ}"
          [ "$p" != $$ ] && [ "$p" != "$PPID" ] || continue
          grep -qzxF "WINEPREFIX=$prefix" "$e" 2>/dev/null && echo "$p"
        done
        return 0
      }
      if [ -n "$after" ]; then
        while kill -0 "$after" 2>/dev/null; do sleep 1; done
      fi
      WINEPREFIX="$prefix" wineserver -k 2>/dev/null || true
      for _ in $(seq 12); do
        [ -n "$(ours)" ] || exit 0
        sleep 0.25
      done
      # shellcheck disable=SC2046 # one pid per word
      kill -KILL $(ours) 2>/dev/null || true
    '';
  };
  # gotg-acmp-jail <dir> <cmd...>: run <cmd> in a bwrap jail for a prebuilt Windows
  # binary. The filesystem is read-only; $HOME, /tmp and the runtime dir are empty
  # but for <dir>, the disc and pack (read-only), the display and sound sockets
  # and Wine's server dir, so no session bus, agent or other socket is in reach.
  jail = pkgs.writeShellApplication {
    name = "gotg-acmp-jail";
    runtimeInputs = [
      pkgs.bubblewrap
      pkgs.coreutils
    ];
    text = ''
      dir="''${1:?player directory required}"
      shift
      jail=(bwrap --die-with-parent --ro-bind / / --dev-bind /dev /dev --tmpfs /tmp)
      for var in DBUS_SESSION_BUS_ADDRESS DBUS_SYSTEM_BUS_ADDRESS SSH_AUTH_SOCK SSH_AGENT_PID \
        GPG_AGENT_INFO GNOME_KEYRING_CONTROL KRB5CCNAME; do
        jail+=(--unsetenv "$var")
      done
      if [ -n "''${HOME:-}" ] && [ "$HOME" != / ]; then
        jail+=(--tmpfs "$HOME")
      fi
      run="''${XDG_RUNTIME_DIR:-}"
      [ -z "$run" ] || jail+=(--tmpfs "$run")
      socket() { [ ! -S "$1" ] || jail+=(--bind "$1" "$1"); }
      if [ -n "$run" ]; then
        case "''${WAYLAND_DISPLAY:-}" in
          "") ;;
          /*) socket "$WAYLAND_DISPLAY" ;;
          *) socket "$run/$WAYLAND_DISPLAY" ;;
        esac
        socket "$run/pulse/native"
        socket "$run/pipewire-0"
      fi
      # A sound server named by path, as gotg qa's is, may sit outside the runtime dir.
      pulse="''${PULSE_SERVER:-}"
      pulse="''${pulse#unix:}"
      case "$pulse" in /*) socket "$pulse" ;; esac
      [ ! -d /tmp/.X11-unix ] || jail+=(--ro-bind /tmp/.X11-unix /tmp/.X11-unix)
      # Wine's server socket, shared so the sweep's wineserver -k reaches it.
      wine_tmp="/tmp/.wine-$(id -u)"
      [ -d "$wine_tmp" ] || mkdir -m 700 "$wine_tmp"
      jail+=(--bind "$wine_tmp" "$wine_tmp" --bind "$dir" "$dir")
      disc="$(readlink -f "$dir/rom")"
      [ ! -e "$disc" ] || jail+=(--ro-bind "$disc" "$disc")
      if [ -L "$dir/texture_pack" ]; then
        pack="$(readlink -f "$dir/texture_pack")"
        [ ! -e "$pack" ] || jail+=(--ro-bind "$pack" "$pack")
      fi
      # X11 auth, which a desktop session keeps in $HOME or the runtime dir.
      xauth="''${XAUTHORITY:-''${HOME:-/nonexistent}/.Xauthority}"
      [ ! -f "$xauth" ] || jail+=(--ro-bind "$xauth" "$xauth")
      exec "''${jail[@]}" --chdir "$dir" "$@"
    '';
  };
  # gotg-acgc-mp <dir> [args]: the port, from <dir>, with a Wine prefix of its own, jailed.
  run = pkgs.writeShellApplication {
    name = "gotg-acgc-mp";
    runtimeInputs = [
      wine
      pkgs.coreutils
      pkgs.util-linux
    ];
    text = ''
      dir="''${1:?player directory required}"
      shift
      export WINEPREFIX="$dir/prefix"
      # No Mono or Gecko dialogs: one nobody can see from Steam looks like a hang.
      export WINEDLLOVERRIDES="mscoree,mshtml="
      export WINEDEBUG="''${WINEDEBUG:--all}"
      jail=(${jail}/bin/gotg-acmp-jail "$dir")
      if [ ! -d "$WINEPREFIX/drive_c" ]; then
        echo "first run: preparing the Wine prefix in $WINEPREFIX" >&2
        "''${jail[@]}" wineboot --init >/dev/null 2>&1 || true
      fi
      # Not exec: Wine's daemons outlive the game. The sweep runs when the game
      # ends and, in a session of its own, when this launcher is killed outright.
      # (A pid namespace would do it, but the game renders black under one.)
      setsid -f env -u WINEPREFIX ${sweep}/bin/gotg-wine-sweep --after $$ "$WINEPREFIX" </dev/null >/dev/null 2>&1
      # Run from <dir>: the port writes client_log.txt (its stdout, with the texture
      # pack's "[TexturePack] Loaded N" line) beside the exe, not in the store.
      ln -sfn ${gotgPkgs.acgc-mp}/share/acgc-mp/AnimalCrossing.exe "$dir/AnimalCrossing.exe"
      for dll in SDL2 libmcfgthread-2 libssp-0; do ln -sfn ${gotgPkgs.acgc-mp}/share/acgc-mp/$dll.dll "$dir/$dll.dll"; done
      export AC_CLIENT_LOG=1
      # One launch per log: the last one is kept as client_log.old.txt.
      [ ! -f "$dir/client_log.txt" ] || mv -f "$dir/client_log.txt" "$dir/client_log.old.txt"
      "''${jail[@]}" wine "$dir/AnimalCrossing.exe" "$@" &
      game=$!
      # shellcheck disable=SC2329 # run from the traps
      end_wine() {
        trap - EXIT TERM INT HUP
        kill -TERM "$game" 2>/dev/null || true
        env -u WINEPREFIX ${sweep}/bin/gotg-wine-sweep "$WINEPREFIX"
      }
      trap end_wine EXIT
      trap 'end_wine; exit 143' TERM INT HUP
      status=0
      wait "$game" || status=$?
      exit "$status"
    '';
  };
in
{
  emulator = run;
  bin = "gotg-acgc-mp";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Not Dolphin: no Dolphin pad config, save states or memory cards to adopt.
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  # Under Wine its title is up about 40 s after launch, the Wine prefix included.
  qaBootWait = 45;
  # Joining only, so nothing listens: Play Online on the title joins a town, and
  # the title offers it only with no --host (mp-host opens this town to others).
  args = [ "{saves}/acgc-mp" ];

  path = [
    pkgs.dolphin-emu
    pkgs.jq
    pkgs.unzip
  ];

  preLaunch = ''
    # mp-host plays mp's town (savesOf), so both work in mp's state.
    gotg_saves="''${saves_state:-$state}"
    # The port reads ISO, not the RVZ gotg keeps: converted once, shared by every player.
    gotg_disc="$gotg_saves/acgc-mp-rom"
    if [ ! -f "$gotg_disc/animal_crossing.iso" ]; then
      echo "first run: converting the disc to ISO for the multiplayer port (about 1.4GB, once)" >&2
      mkdir -p "$gotg_disc"
      dolphin-tool convert -u "$state/.dolphin-tool" -i "$target" \
        -o "$gotg_disc/animal_crossing.iso.part" -f iso
      mv "$gotg_disc/animal_crossing.iso.part" "$gotg_disc/animal_crossing.iso"
    fi

    # The HD pack, unpacked once in mp's state for every mp launch and player.
    ${helpers.acHdPack}
    gotg_hd="$(dirname "$state")/env-gamecube-usa_animal_crossing-mp/acgc-mp-hd"
    gotg_hd_pack "$gotg_hd" "$gotg_hd.stamp"

    # gotg_acmp_home <dir> <fullscreen 0|1|2>: a player's working directory, which
    # is where the port looks for rom/, shaders/, save/ and settings.ini.
    gotg_acmp_home() {
      mkdir -p "$1/save"
      ln -sfn "$gotg_disc" "$1/rom"
      # Its shaders are read from the working directory too, not beside the exe.
      ln -sfn ${gotgPkgs.acgc-mp}/share/acgc-mp/shaders "$1/shaders"
      # A texture_pack/ somebody filled by hand is theirs; only the link is ours.
      if [ -d "$gotg_hd" ] && { [ -L "$1/texture_pack" ] || [ ! -e "$1/texture_pack" ]; }; then
        ln -sfn "$gotg_hd" "$1/texture_pack"
      elif [ -L "$1/texture_pack" ]; then
        rm -f "$1/texture_pack"
      fi
      if [ -f "$1/settings.ini" ]; then
        sed -i "s/^fullscreen *=.*/fullscreen = $2/" "$1/settings.ini"
      else
        printf '[Graphics]\nfullscreen = %s\n' "$2" >"$1/settings.ini"
      fi
    }
    gotg_acmp_home "$gotg_saves/acgc-mp" "$([ -n "''${gotg_fullscreen:-}" ] && echo 2 || echo 0)"

    # Play Online adds a server only from a keyboard, so a pad gets one per stream
    # host this client knows (`gotg stream hosts`), read here: never in the repo.
    # The player's own entries stay. The port takes IPv4 or hostnames, not IPv6.
    # Split screen joins by --connect, so has no use for it.
    if [ -z "''${gotg_acmp_split:-}" ]; then
      gotg_servers="$gotg_saves/acgc-mp/save/mp/servers.ini"
      mkdir -p "$(dirname "$gotg_servers")"
      gotg_hosts="$(timeout 20 "''${GOTG_BIN:-gotg}" stream hosts --json 2>/dev/null |
        jq -r '.hosts[]? | select((.shared | not) and (.self | not))
          | [(.name | gsub("[^A-Za-z0-9 _.-]"; "") | gsub("^ +| +$"; "") | .[:32]),
             ((.addresses // [.address]) | map(select(test("^[0-9.]+$"))) | first // empty)]
          | select(.[0] != "" and length == 2) | @tsv' 2>/dev/null || true)"
      if [ -z "$gotg_hosts" ]; then
        echo "gotg: this client knows no stream host, so Play Online starts with no saved server" >&2
      fi
      # An entry appended to a last line with no newline would break the file.
      if [ -s "$gotg_servers" ] && [ -n "$(tail -c 1 "$gotg_servers")" ]; then echo >>"$gotg_servers"; fi
      while IFS=$'\t' read -r gotg_sname gotg_saddr; do
        [ -n "$gotg_sname" ] || continue
        grep -qixF "name = $gotg_sname" "$gotg_servers" 2>/dev/null ||
          printf '[server]\nname = %s\naddress = %s\nport = 7777\n' \
            "$gotg_sname" "$gotg_saddr" >>"$gotg_servers"
      done <<<"$gotg_hosts"
    fi
  '';

  saves = [ "acgc-mp/save/**" ];
  saveSettings = [ "acgc-mp/settings.ini" ];
  saveExcludes = [
    "acgc-mp/rom/**"
    "acgc-mp/prefix/**"
  ];
}
