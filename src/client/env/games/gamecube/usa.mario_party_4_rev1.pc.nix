# Mario Party 4 on Party Board, the native port off the marioparty4 decomp
# (aurora: GX on Vulkan, SDL3 pads), not Dolphin; widescreen HUD, up to 240 fps.
# It plays Dolphin's own memory card, so one save set serves both.
{
  pkgs,
  gotgPkgs,
  ...
}:
{
  emulator = gotgPkgs.partyboard;
  bin = "partyboard";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Its own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  # The plain game's set: the card Dolphin writes is the one played here.
  savesOf = "env-gamecube";
  # The USA title takes only Start and is up about 22 s after the pad is made
  # on a Deck; QA's three opening Starts at 15 s were lost to the logos.
  qaBootWait = 25;

  args = [
    "--disc-image"
    "{target}"
  ];

  path = [
    pkgs.jq
    pkgs.gnused
  ];

  preLaunch = ''
    # L, R and Z where the overlay draws them; danstick exec set the variable.
    # Once: a save loaded from the overlay runs this again in the same
    # environment, and the swap done twice is no swap.
    if [ -n "''${SDL_GAMECONTROLLERCONFIG:-}" ] && [ "$SDL_GAMECONTROLLERCONFIG" != "''${GOTG_PARTYBOARD_PADS:-}" ]; then
      SDL_GAMECONTROLLERCONFIG="$(printf '%s\n' "$SDL_GAMECONTROLLERCONFIG" | sed -E -f ${../../emulators/partyboard-pads.sed})"
      export SDL_GAMECONTROLLERCONFIG GOTG_PARTYBOARD_PADS="$SDL_GAMECONTROLLERCONFIG"
    fi

    # SDL_GetPrefPath: config.json, logs and the card live here.
    pb="$XDG_DATA_HOME/MarioPartyRD/Party Board"
    gc="$saves_state/data/dolphin-emu/GC"
    mkdir -p "$pb" "$gc"

    # Aurora names its card exactly as Dolphin does, relative to $pb, so the
    # card is a link into the save set. Dolphin 2509+ writes a GCI folder.
    card=1
    if [ ! -d "$gc/USA/Card A" ] && [ -f "$gc/MemoryCardA.USA.raw" ]; then
      card=0
      ln -sfn "$gc/MemoryCardA.USA.raw" "$pb/MemoryCardA.USA.raw"
    else
      mkdir -p "$gc/USA/Card A"
      rm -rf "$pb/USA"
      ln -sfn "$gc/USA" "$pb/USA"
    fi

    # Straight into the game, past the first-run preset modal (it blocks the
    # pads while open), full screen as launched, nothing phoning home;
    # the rest of config.json is the player's. Background input is already on
    # when gotg play exported SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS (danstick.sh),
    # and asking aurora for it then is fatal: SDL refuses a hint its
    # environment overrides, and aurora aborts with "Error initializing window".
    config="$pb/config.json"
    [ -f "$config" ] && jq -e 'type == "object"' "$config" >/dev/null 2>&1 || echo '{}' >"$config"
    jq --argjson fs "$([ -n "''${gotg_fullscreen:-}" ] && echo true || echo false)" \
      --argjson card "$card" \
      --argjson bg "$([ -z "''${SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS+set}" ] && echo true || echo false)" '. + {
        "video.enableFullscreen": $fs,
        "backend.skipPreLaunchUI": true,
        "backend.wasPresetChosen": true,
        "backend.cardFileType": $card,
        "backend.checkForUpdates": false,
        "backend.enableCrashReporting": false,
        "game.allowBackgroundInput": $bg
      }' "$config" >"$config.gotg" && mv "$config.gotg" "$config"
  '';
}
