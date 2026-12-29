# GoldenEye 007 on Project Midas, murkantor's native PC port off the N64
# decompilation, in place of RetroArch. It reads the stock USA cart as it is,
# with no asset extraction, and starts on the game's own intro.
#
# Its root (midas.ini, Data/ with saves, profiles and logs) is the binary's
# folder, the store, unless GE_ROOT names another: here {state}/midas. It has
# no network code (no socket imports, no URLs, no update check), so it runs
# plainly.
{ helpers, gotgPkgs, ... }:
let
  unpacked = [
    helpers.steps.unzip
    helpers.steps.placeTree
  ];
in
{
  emulator = gotgPkgs.project-midas;
  bin = "project-midas";
  nativePort = true;
  configurable = false;
  isolate = true;
  # Its SDL mapping is the stock gamecontrollerdb.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  args = [
    "--rom-file"
    "{target}"
  ];
  recipes = {
    single_file = unpacked;
    no_intro_set = unpacked;
  };
  env = {
    GE_ROOT = "{state}/midas";
    HOME = "{state}";
  };

  preLaunch = ''
    root="$state/midas"
    share="${gotgPkgs.project-midas}/share/project-midas"
    mkdir -p "$root/Data/Textures/Base/Font" "$root/Data/Textures/Options"
    # Read from the root; the shader list it writes is Data/shaders.txt.
    for f in gamecontrollerdb.txt gamecontrollerdefault.txt ProjectMidas.syms Data/shaders_base.txt; do
      ln -sfn "$share/$f" "$root/$f"
    done

    # No command-line switch: full screen is midas.ini's [display] fullscreen,
    # and full screen is its default. With no midas.ini yet it writes its own
    # defaults (a fresh install's), so one is started only to ask for a window.
    ini="$root/midas.ini"
    mode="$([ -n "''${gotg_fullscreen:-}" ] && echo fullscreen || echo windowed)"
    if [ -f "$ini" ] && grep -q '^fullscreen=' "$ini"; then
      sed -i "s/^fullscreen=.*/fullscreen=$mode/" "$ini"
    elif [ -f "$ini" ] && grep -q '^\[display\]' "$ini"; then
      sed -i "s/^\[display\]$/&\nfullscreen=$mode/" "$ini"
    elif [ -f "$ini" ] || [ "$mode" = windowed ]; then
      printf '\n[display]\nfullscreen=%s\n' "$mode" >>"$ini"
    fi
  '';

  saves = [
    "midas/Data/Saves/**"
    "midas/Data/Profiles/**"
    "midas/Data/WeaponSets/**"
    "midas/Data/MatchSettings/**"
  ];
  saveSettings = [
    "midas/midas.ini"
    "midas/Data/Devices/**"
  ];
}
