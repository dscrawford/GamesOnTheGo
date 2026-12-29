# Sonic Adventure 2: Battle on SA2B Recompiled, a static recompilation of the
# USA disc (aurora: GX on Vulkan, SDL3 pads), not Dolphin. The first launch
# turns the RVZ back into an ISO and has the port's launcher build the game's
# code from it: 10 minutes or more of compiling, once per port version and disc.
{ pkgs, gotgPkgs, ... }:
let
  port = gotgPkgs.sa2b-recompiled;
  share = "${port}/share/sa2b";
in
{
  emulator = port;
  bin = "sa2b";
  nativePort = true;
  configurable = false;
  isolate = true;
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Bare, the runtime opens a 1280x720 window.
  args = [
    "--iso"
    "{state}/assets/disc.iso"
    "{fullscreen}"
  ];

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    assets="''${state:?}/assets"
    user="$state/user"
    disc="$assets/disc.iso"
    gamedir="$assets/bin"
    mkdir -p "$assets" "$user"
    # `gotg uninstall` removes a tree carrying the marker; saves never take it.
    touch "$assets/.gotg-derived"

    want="$(stat -L -c '%s %Y' "$target")"
    if [ "$(cat "$disc.stamp" 2>/dev/null)" != "$want" ] || [ ! -e "$disc" ]; then
      rm -f "''${disc:?}" "$disc.stamp" "$disc.part"
      if [ "$(head -c 3 "$target")" = RVZ ]; then
        echo "first run: converting $target to an ISO for SA2B Recompiled (about 1.4 GB, once)" >&2
        if ! dolphin-tool convert -f iso -i "$target" -o "$disc.part"; then
          rm -f "''${disc:?}.part"
          echo "could not convert $target for SA2B Recompiled" >&2
          exit 1
        fi
        mv "$disc.part" "$disc"
      else
        ln -s "$target" "$disc"
      fi
      echo "$want" >"$disc.stamp"
    fi

    # The runtime loads sa2b_game.so from beside itself, and the launcher
    # writes it there: a copy of the program, renewed when the port moves.
    if [ "$(cat "$gamedir/.gotg-port" 2>/dev/null)" != ${share} ]; then
      rm -rf "''${gamedir:?}"
      mkdir -p "$gamedir"
      cp ${share}/sa2b ${share}/SA2BLauncher "$gamedir/"
      chmod u+w "$gamedir/sa2b" "$gamedir/SA2BLauncher"
      ln -s ${share}/libSDL3.so.0 ${share}/tools "$gamedir/"
      echo ${share} >"$gamedir/.gotg-port"
    fi
    export SA2B_DIR="$gamedir"

    built="$(cat "$disc.stamp") $(stat -L -c '%s %Y' "$disc")"
    if [ ! -f "$gamedir/sa2b_game.so" ] || [ "$(cat "$gamedir/.gotg-built" 2>/dev/null)" != "$built" ]; then
      echo "first run: building the game's code from the disc (10 minutes or more, once per port version)" >&2
      rm -f "''${gamedir:?}/sa2b_game.so" "$gamedir/.gotg-built"
      printf 'disc=%s\n' "$disc" >"$assets/launcher.ini"
      # Its update check runs curl from PATH, so the build gets none; no
      # display either, its window is hidden anyway.
      sa2b_rc=0
      (cd "$assets" && ${pkgs.coreutils}/bin/env PATH=/var/empty SDL_VIDEODRIVER=dummy \
        XDG_CACHE_HOME="$assets/cache" ${port}/bin/SA2BLauncher --build-only) || sa2b_rc=$?
      rm -rf "''${assets:?}/cache"
      if [ "$sa2b_rc" -ne 0 ] || [ ! -f "$gamedir/sa2b_game.so" ]; then
        tail -n 15 "$assets/setup.log" >&2 || true
        rm -f "''${gamedir:?}/sa2b_game.so" "$gamedir/sa2b_game.txt"
        echo "could not build Sonic Adventure 2: Battle from $target (launcher exited $sa2b_rc); the next launch tries again" >&2
        exit 1
      fi
      echo "$built" >"$gamedir/.gotg-built"
    fi

    # Saves, coop.ini and settings land in the working directory.
    cd "$user"
    # Discord presence off unless the player turns it on (F1, Network).
    [ -f coop.ini ] || echo "discord=0" >coop.ini
    # A new card starts formatted: the game's format prompt defaults to No,
    # which plays on without saving.
    export SA2_CARD_FORMATTED=1
  '';

  # The card, co-op's own card and the saves of PC code mods (saves/pc).
  saves = [ "user/saves/**" ];
  saveSettings = [ "user/settings.ini" "user/coop.ini" ];
}
