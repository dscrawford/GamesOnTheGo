# Rogue Squadron III: Rebel Strike on Red Three, the static recompilation of
# the USA disc (aurora: GX on Vulkan, SDL3 pads), not Dolphin. It reads the
# RVZ directly. Saves are its own: it imports Dolphin's only when asked.
{ gotgPkgs, ... }:
{
  emulator = gotgPkgs.redthree;
  bin = "red_three";
  nativePort = true;
  configurable = false;
  isolate = true;
  # The decomp ports' identity: every clone is a pad SDL's database knows.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Past its launcher page, straight into the game.
  args = [
    "--disc"
    "{target}"
    "--no-launcher"
    "{fullscreen}"
  ];

  env = {
    # Everything it writes goes here instead of ~/.local/share/Red Three.
    RECOMPLAUNCHER_DATA = "{state}/redthree";
    # Else a saves/GLRE64_A.raw in whatever folder it starts in wins.
    R2_CARD_A = "{state}/redthree/saves/GLRE64_A.raw";
    # Applied over settings.ini for the run: no GitHub update check (the store
    # cannot take one), and windowed unless --fullscreen says otherwise.
    R2_SET = "check_updates=0;launcher=0;fullscreen=0";
    # Dawn offers a CPU adapter only where there is no GPU; refused, a
    # software-Vulkan machine gets no window at all.
    R2_CPU_GPU = "1";
  };

  # Red Three makes a new card unformatted, and the game then stops at
  # "corrupted data and needs to be formatted": Format / Retry / Continue
  # without save. A first launch gets a formatted, empty card instead.
  preLaunch = ''
    card="''${state:?}/redthree/saves/GLRE64_A.raw"
    if [ ! -e "$card" ]; then
      mkdir -p "''${card%/*}"
      cp ${gotgPkgs.redthree}/share/redthree/blank-card.raw "$card.new"
      chmod u+w "$card.new"
      mv "$card.new" "$card"
    fi
  '';

  # The memory card; settings.ini also keeps the cheats tab's passcodes.
  saves = [ "redthree/saves/**" ];
  saveSettings = [
    "redthree/settings.ini"
    "redthree/input.json"
    "redthree/codes.ini"
  ];
}
