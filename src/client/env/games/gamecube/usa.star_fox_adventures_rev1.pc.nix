# Star Fox Adventures on Foxhollow, the native port off SFA-Decomp (aurora:
# GX on Vulkan, SDL3 pads), not Dolphin. It reads the RVZ through nod and
# plays Dolphin's own GCI card, so one save set serves both.
{ gotgPkgs, ... }:
{
  emulator = gotgPkgs.foxhollow;
  bin = "foxhollow";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Its own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  # GAME SELECT repeats a held stick every 6 frames: QA's 0.4 s push walked
  # from the first slot to Exit To Desktop, and its next A quit the game.
  qaStickHold = 0.08;
  legacyPaths = [ ];
  savesOf = "env-gamecube";

  args = [ "{target}" ];

  preLaunch = ''
    fh="''${state:?}/foxhollow"
    gc="''${saves_state:?}/data/dolphin-emu/GC"
    mkdir -p "$fh" "$gc/USA/Card A"
    # aurora's card is <user>/USA/Card A, Dolphin's GCI layout: a link into the save set.
    rm -rf "''${fh:?}/USA"
    ln -sfn "$gc/USA" "$fh/USA"

    export FOXHOLLOW_USER_DIR="$fh"
    export FOXHOLLOW_CACHE_DIR="$state/cache"
    # USA 1.1 code for the Rev 1 disc; the default is 1.0.
    export FOXHOLLOW_REV=1
    FOXHOLLOW_FULLSCREEN=0
    [ -z "''${gotg_fullscreen:-}" ] || FOXHOLLOW_FULLSCREEN=1
    export FOXHOLLOW_FULLSCREEN
    # Multiplayer is a relay file only the launcher writes; never set, nothing connects.
    unset FOXHOLLOW_MULTIPLAYER FOXHOLLOW_TEXTURE_DUMPS
  '';
}
