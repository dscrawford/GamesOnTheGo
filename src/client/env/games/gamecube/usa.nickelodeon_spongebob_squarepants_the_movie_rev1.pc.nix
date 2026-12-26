# The SpongeBob SquarePants Movie on TSSM Dehydrated, the native port off the TSSM
# decomp (librw on OpenGL 3, SDL3), not Dolphin. It reads a Dolphin "Extract Entire
# Disc" folder, never an image, so the first launch extracts the disc into {state}/assets.
{
  pkgs,
  gotgPkgs,
  ...
}:
let
  port = gotgPkgs.tssm-dehydrated;
in
{
  emulator = port;
  bin = "tssm";
  nativePort = true;
  configurable = false;
  isolate = true;
  # SDL3's own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  # The disc is TSSM_ASSETS, set below once it is extracted.
  args = [ ];

  path = [
    pkgs.dolphin-emu
    pkgs.crudini
  ];

  preLaunch = ''
    assets="''${state:?}/assets"
    stamp="$assets/.gotg-tssm"
    want="${port.version} $(stat -c '%s %Y' "$target") $target"
    if [ "$(cat "$stamp" 2>/dev/null)" != "$want" ]; then
      echo "first run: extracting $target for TSSM Dehydrated (about 800 MB, once)" >&2
      rm -rf "''${assets:?}"
      mkdir -p "$assets"
      # `gotg uninstall` removes a tree carrying this; saves never do.
      touch "$assets/.gotg-derived"
      # Any revision of the USA disc; the port names GGVE78 the one it was made on.
      if ! dolphin-tool header -i "$target" | grep GGVE78 >/dev/null \
        || ! dolphin-tool extract -q -i "$target" -o "$assets/disc.part" \
        || [ ! -s "$assets/disc.part/files/boot.HIP" ] \
        || ! mv "$assets/disc.part" "$assets/disc"; then
        rm -rf "''${assets:?}"
        echo "gotg: could not extract $target (it needs the USA GGVE78 disc; see the reason above); nothing was kept, the next launch tries again" >&2
        exit 1
      fi
      echo "$want" >"$stamp"
    fi
    export TSSM_ASSETS="$assets/disc/files"

    # Saves, mods and logs go to $XDG_DATA_HOME/tssm; config.ini would be beside
    # the binary, in the store.
    data="$XDG_DATA_HOME/tssm"
    export TSSM_CONFIG="$XDG_CONFIG_HOME/tssm/config.ini" TSSM_MODS_DIR="$data/mods"
    mkdir -p "$data/mods" "''${TSSM_CONFIG%/*}"
    # No update checks (on its Settings button, or at start-up), no launcher
    # window, no co-op at start; the rest of config.ini is the player's.
    mode=windowed
    [ -z "''${gotg_fullscreen:-}" ] || mode=borderless
    crudini --set "$TSSM_CONFIG" video mode "$mode"
    crudini --set "$TSSM_CONFIG" update enabled off
    crudini --set "$TSSM_CONFIG" update check_at_start off
    crudini --set "$TSSM_CONFIG" gui launcher never
    crudini --set "$TSSM_CONFIG" coop mode off
    cd "$data"
  '';

  # Saves (both card folders, ghosts, challenge records; a mod's go under its own
  # folder), and beside config.ini its cheat codes; logs and mods stay on the machine.
  saves = [
    "data/tssm/saves/**"
    "data/tssm/mods/*/saves/**"
    "config/tssm/config.ini"
    "config/tssm/codes.ini"
  ];
  # Hashes of the game files for co-op, remade from this machine's copy.
  saveExcludes = [ "coop_files.cache" ];
}
