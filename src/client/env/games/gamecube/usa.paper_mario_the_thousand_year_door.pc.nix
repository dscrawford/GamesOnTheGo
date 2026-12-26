# Paper Mario: The Thousand-Year Door on Paper Cut, the native port off the TTYD
# decomp (aurora: GX on Vulkan, SDL3 pads), not Dolphin. It reads the RVZ itself.
{ gotgPkgs, ... }:
{
  emulator = gotgPkgs.papercut;
  bin = "papercut";
  nativePort = true;
  configurable = false;
  isolate = true;
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Straight to the disc, past the launcher's library.
  args = [ "--game={target}" ];

  preLaunch = ''
    user="''${state:?}/user"
    assets="$state/assets"
    export TTYD_USER_DIR="$user" TTYD_CACHE_DIR="$assets/cache"
    # Made from the disc on the first start (its own "Preparing graphics"),
    # and the pipeline cache: `gotg uninstall` removes a tree carrying the
    # marker, and saves never take it. The port keeps art_cache in the user
    # folder, so it is a link there.
    mkdir -p "$user" "$assets/cache" "$assets/art_cache"
    touch "$assets/.gotg-derived"
    if [ ! -L "$user/art_cache" ]; then
      rm -rf "''${user:?}/art_cache"
      ln -s ../assets/art_cache "$user/art_cache"
    fi

    # For this run only, never written to settings.txt. Nothing asks GitHub
    # for updates (the store cannot take one), fetches paper notes from the
    # relay on every map, or tells a running Discord what is being played.
    export TTYD_SET_update_check=0 TTYD_SET_update_auto=0 TTYD_WHATS_NEW=0
    export TTYD_SET_paper_notes=0 TTYD_SET_discord_status=0
    # Past the first-run wizard and the launcher: the disc is already chosen.
    export TTYD_SET_preset_picker_seen=1 TTYD_SET_launcher_skip=1
    TTYD_SET_fullscreen=0
    [ -z "''${gotg_fullscreen:-}" ] || TTYD_SET_fullscreen=1
    export TTYD_SET_fullscreen
  '';

  saves = [ "user/**" ];
  # The player's own packs and the run logs stay on the machine.
  saveExcludes = [
    "user/art_cache/**"
    "user/mods/**"
    "user/music/**"
    "user/skins/**"
    "user/textures/**"
    "user/flight_record_*.txt"
    "user/start_linux.txt"
  ];
}
