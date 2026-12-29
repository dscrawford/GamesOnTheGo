# Rocket: Robot on Wheels on Rocket-R, ThatGuyMcd's N64Recomp/RT64 port, in
# place of RetroArch. `--rom` with `--launch` starts the game straight away,
# past the port's launcher; settings, logs and saves go to {state}/rocket-r
# through `--config`.
#
# Unlike DKR-R it has no network code at all (no socket imports, no URLs, no
# updater; its Mods tab browses a bundled list), so it runs plainly.
{ helpers, gotgPkgs, ... }:
let
  unpacked = [
    helpers.steps.unzip
    helpers.steps.placeTree
  ];
in
{
  emulator = gotgPkgs.rocket-r;
  bin = "rocket-r";
  nativePort = true;
  configurable = false;
  isolate = true;
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  args = [
    "--config"
    "{state}/rocket-r"
    "--rom"
    "{target}"
    "--launch"
  ];
  recipes = {
    single_file = unpacked;
    no_intro_set = unpacked;
  };
  env.HOME = "{state}";

  preLaunch = ''
    # window_mode: 0 windowed, 1 full screen (runtime_ui.cpp); the rest is the player's.
    ini="$state/rocket-r/rocket-r-settings.ini"
    mode="$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)"
    mkdir -p "$state/rocket-r"
    touch "$ini"
    if grep -q '^window_mode=' "$ini"; then
      sed -i "s/^window_mode=.*/window_mode=$mode/" "$ini"
    else
      echo "window_mode=$mode" >>"$ini"
    fi
  '';

  # EEPROM of Original Game, and of each mod profile (mod_library.cpp).
  saves = [
    "rocket-r/saves/**"
    "rocket-r/mod-saves/**"
  ];
  saveSettings = [ "rocket-r/rocket-r-settings.ini" ];
}
