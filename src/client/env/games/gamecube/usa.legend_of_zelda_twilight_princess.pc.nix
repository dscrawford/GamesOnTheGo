# Twilight Princess on Dusklight, the native port off the zeldaret/tp decomp
# (aurora: GX on Vulkan, SDL3 pads), not Dolphin. It reads the RVZ directly.
# Saves are its own: its card has not been checked against Dolphin's.
{
  pkgs,
  gotgPkgs,
  ...
}:
{
  emulator = gotgPkgs.dusklight;
  bin = "dusklight";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Its own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Upstream's Sentry switch; 2.0.4 has no Sentry compiled in, a later release may.
  env.BOREALIS_SENTRY_ENABLED = "0";

  args = [
    "--user-dir"
    "{state}/dusklight"
    "{target}"
  ];

  path = [ pkgs.jq ];

  preLaunch = ''
    data="$state/dusklight"
    mkdir -p "$data"
    # Straight into the game, past the first-run preset modal, full screen as
    # launched, no update or mod-update checks and no Discord presence; the
    # rest of config.json is the player's. The bundled randomizer starts off
    # (the player may turn it on): its second game mode forces the launcher. Background input is already on when
    # gotg play exported SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS (danstick.sh), and
    # asking aurora for it then is fatal (usa.mario_party_4_rev1.pc.nix).
    config="$data/config.json"
    [ -f "$config" ] && jq -e 'type == "object"' "$config" >/dev/null 2>&1 || echo '{}' >"$config"
    jq --argjson fs "$([ -n "''${gotg_fullscreen:-}" ] && echo true || echo false)" \
      --argjson bg "$([ -z "''${SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS+set}" ] && echo true || echo false)" '. + {
        "video.enableFullscreen": $fs,
        "backend.skipPreLaunchUI": true,
        "backend.wasPresetChosen": true,
        "backend.checkForUpdates": false,
        "backend.checkForModUpdates": false,
        "game.enableDiscordPresence": false,
        "game.allowBackgroundInput": $bg
      } | {"mod.dev_twilitrealm_randomizer.enabled": false} + .' "$config" >"$config.gotg" && mv "$config.gotg" "$config"
  '';

  # The card is a GCI folder (USA/Card A) unless the player picks a raw image.
  saves = [
    "dusklight/GC/**"
    "dusklight/USA/**"
    "dusklight/MemoryCard*.USA.raw"
    "dusklight/MemoryCard*.USA.raw.mods/**"
    "dusklight/achievements.json"
  ];
  saveSettings = [ "dusklight/config.json" ];
  saveExcludes = [ "dusklight/cache/**" ];
}
