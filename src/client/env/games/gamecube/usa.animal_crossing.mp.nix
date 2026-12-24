# Animal Crossing online -- `gotg play usa.animal_crossing mp`: ACGC-PC-Multiplayer
# under Wine, hosting on UDP 7777. Its saves are its own, never Nookery's GCI.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  # Every PE in the release is x86-64; wineWow is uncached and buys nothing.
  wine = pkgs.wine64Packages.stagingFull;
  # gotg-acgc-mp <dir> [args]: run from <dir> with a Wine prefix of its own, in
  # a bwrap jail: the filesystem read-only, $HOME empty but for <dir> and the
  # disc (read-only), so a prebuilt Windows binary cannot read the rest of home.
  run = pkgs.writeShellApplication {
    name = "gotg-acgc-mp";
    runtimeInputs = [
      wine
      pkgs.bubblewrap
      pkgs.coreutils
    ];
    text = ''
      dir="''${1:?player directory required}"
      shift
      export WINEPREFIX="$dir/prefix"
      # No Mono or Gecko dialogs: one nobody can see from Steam looks like a hang.
      export WINEDLLOVERRIDES="mscoree,mshtml="
      export WINEDEBUG="''${WINEDEBUG:--all}"
      jail=(bwrap --die-with-parent --ro-bind / / --dev-bind /dev /dev --bind /tmp /tmp)
      if [ -n "''${HOME:-}" ] && [ "$HOME" != / ]; then
        jail+=(--tmpfs "$HOME")
      fi
      for keep in "''${XDG_RUNTIME_DIR:-}" "$dir"; do
        [ -z "$keep" ] || jail+=(--bind "$keep" "$keep")
      done
      # A sound server named by path, as gotg qa's is, may sit outside the runtime dir.
      pulse="''${PULSE_SERVER:-}"
      pulse="''${pulse#unix:}"
      case "$pulse" in /*) jail+=(--bind "$(dirname "$pulse")" "$(dirname "$pulse")") ;; esac
      disc="$(readlink -f "$dir/rom")"
      jail+=(--ro-bind "$disc" "$disc")
      if [ -L "$dir/texture_pack" ]; then
        pack="$(readlink -f "$dir/texture_pack")"
        jail+=(--ro-bind "$pack" "$pack")
      fi
      # X11 auth, which a desktop session keeps in $HOME.
      xauth="''${XAUTHORITY:-$HOME/.Xauthority}"
      [ ! -e "$xauth" ] || jail+=(--ro-bind "$xauth" "$xauth")
      if [ ! -d "$WINEPREFIX/drive_c" ]; then
        echo "first run: preparing the Wine prefix in $WINEPREFIX" >&2
        "''${jail[@]}" wineboot --init >/dev/null 2>&1 || true
      fi
      # Not exec: Wine's daemons outlived a stopped session, holding gamescope's
      # reaper, so end them however the game ends. (A pid namespace renders black.)
      "''${jail[@]}" --chdir "$dir" wine ${gotgPkgs.acgc-mp}/share/acgc-mp/AnimalCrossing.exe "$@" &
      game=$!
      # shellcheck disable=SC2329 # run from the traps
      end_wine() {
        trap - EXIT TERM INT HUP
        kill -TERM "$game" 2>/dev/null || true
        wineserver -k 2>/dev/null || true
        timeout 5 wineserver -w 2>/dev/null || wineserver -k9 2>/dev/null || true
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
  '';

  saves = [ "acgc-mp/save/**" ];
  saveSettings = [ "acgc-mp/settings.ini" ];
  saveExcludes = [
    "acgc-mp/rom/**"
    "acgc-mp/prefix/**"
  ];
}
