# Luigi's Mansion on Luigi's Mansion Recompiled, a static recompilation (aurora:
# GX on Vulkan, SDL3 pads), not Dolphin. Its first start recompiles the disc's
# main.dol into a native module with its bundled clang, about a minute.
{ pkgs, gotgPkgs, ... }:
{
  emulator = gotgPkgs.lmrecomp;
  bin = "lmrecomp";
  nativePort = true;
  configurable = false;
  isolate = true;
  saveStates = null;
  legacyPaths = [ ];
  path = [ pkgs.gnugrep ];

  args = [
    "--us-disc"
    "{target}"
    "{fullscreen}"
  ];

  preLaunch = ''
    data="''${state:?}/data/Luigi's Mansion Recompiled"
    assets="$state/assets"
    # Cards and the pad bindings go to user/, outside the folders with spaces.
    export LM_CARD_DIR="$state/user" LM_CACHE_DIR="$assets/cache"
    # Nothing asks GitHub for an update at start: the store could not take one.
    export LM_UPDATE_CHECK=0
    # Made from the disc (the game module and Hidden Mansion overlays) and the
    # GPU caches: `gotg uninstall` removes a tree carrying the marker, and saves
    # never take it. The program keeps them in its data folder, so links.
    mkdir -p "$data" "$LM_CARD_DIR" "$LM_CACHE_DIR"
    touch "$assets/.gotg-derived"
    for d in game hidden_mansion mods_cache; do
      mkdir -p "$assets/$d"
      if [ ! -L "$data/$d" ]; then
        rm -rf "''${data:?}/$d"
        ln -s "../../assets/$d" "$data/$d"
      fi
    done
    # Until install.ini names this disc, --setup-auto: it builds without a click
    # and plays past the disc check an NKit image may fail. Later starts skip
    # setup, and rebuild by themselves when the program's version moved.
    if ! grep -qxF "us_disc=$target" "$state/config/Luigi's Mansion Recompiled/install.ini" 2>/dev/null; then
      set -- --setup-auto "$@"
    fi
    cd "$state"
  '';

  saves = [ "user/USA/**" ];
  saveSettings = [
    "config/*/settings.ini"
    "user/*.dat"
  ];
}
