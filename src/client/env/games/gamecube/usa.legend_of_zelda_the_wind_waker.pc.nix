# The Legend of Zelda: The Wind Waker on BlueWake, a static recompilation of
# the USA disc (no CPU emulation; aurora draws), not Dolphin. It reads an ISO,
# so the first launch converts the RVZ; the game keeps its own memory card.
{
  pkgs,
  gotgPkgs,
  ...
}:
{
  emulator = gotgPkgs.bluewake;
  bin = "bluewake";
  nativePort = true;
  configurable = false;
  isolate = true;
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # --disc skips the setup window, its desktop launchers and Steam shortcut,
  # and the disc.txt it would remember.
  args = [
    "--disc"
    "{state}/assets/disc.iso"
  ];
  # Its data folder takes the main.dol and RELs it unpacks from the disc, its
  # logs and launch marker: derived, so under assets/; the card, SRAM, settings
  # and save states are named into user/.
  env = {
    BLUEWAKE_DATA_DIR = "{state}/assets/data";
    BLUEWAKE_CARD_PATH = "{state}/user/GZLE01.card";
    BLUEWAKE_SRAM = "{state}/user/sram.bin";
    BLUEWAKE_SETTINGS = "{state}/user/settings.ini";
    BLUEWAKE_STATE_DIR = "{state}/user/states";
    DOL_AURORA_USER_DIR = "{state}/user";
    DOL_AURORA_CACHE_DIR = "{state}/assets/cache";
    # Not offered a Steam library entry, nor looking for Steam's files.
    BLUEWAKE_STEAM = "0";
  };

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    if ! grep -qw avx2 /proc/cpuinfo; then
      echo "gotg: BlueWake needs a CPU with AVX2 (Intel Haswell, AMD Ryzen or newer)" >&2
      exit 1
    fi
    assets="''${state:?}/assets"
    mkdir -p "$assets/cache" "$state/user/states"
    # `gotg uninstall` removes a tree carrying this; saves never do.
    touch "$assets/.gotg-derived"

    # It reads an uncompressed ISO or GCM, not the RVZ the library keeps.
    disc="$assets/disc.iso"
    want="$(stat -Lc '%s %Y' "$target") $target"
    if [ "$(cat "$disc.gotg" 2>/dev/null)" != "$want" ] || [ ! -f "$disc" ]; then
      echo "first run: converting $target to ISO" >&2
      rm -f "''${disc:?}" "''${disc:?}.new" "''${disc:?}.gotg"
      if ! dolphin-tool convert -f iso -i "$target" -o "$disc.new"; then
        rm -f "''${disc:?}.new"
        echo "gotg: could not convert $target; nothing was kept, the next launch tries again" >&2
        exit 1
      fi
      mv "$disc.new" "$disc"
      echo "$want" >"$disc.gotg"
    fi

    # The game unpacks main.dol and its RELs from the disc into a new
    # disc-import-* folder whenever the ISO changes, and keeps the old ones.
    current="$(cat "$assets/data/game.txt" 2>/dev/null || true)"
    for old in "$assets"/data/disc-import-*; do
      if [ -d "$old" ] && [ "$old" != "$current" ]; then rm -rf "''${old:?}"; fi
    done

    # Set for the session, so it wins over the settings file.
    if [ -n "''${gotg_fullscreen:-}" ]; then
      export DOL_AURORA_FULLSCREEN=1
    else
      export DOL_AURORA_FULLSCREEN=0
    fi
    # Its own paths are all absolute; a core dump would land in the cwd.
    cd "$state"
  '';

  # The card and the console's SRAM. Save states stay on the machine: they
  # hold the whole console, tied to this build of the module.
  saves = [
    "user/GZLE01.card"
    "user/sram.bin"
  ];
  saveSettings = [
    "user/settings.ini"
    "user/*.controller"
    "user/keyboard_bindings.dat"
    "user/controller_ports.dat"
  ];
}
