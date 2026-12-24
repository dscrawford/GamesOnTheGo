# Mega Drive / Genesis on ares, as before RetroArch: `gotg play <id> ares`.
# Saves land in "saves/Mega Drive/", read off a real launch.
{ helpers, ... }:
let
  twin = helpers.aresTwin {
    dir = "Mega Drive";
    exts = [
      "ram"
      "eeprom"
    ];
  };
  base = helpers.aresPlatform {
    platform = "genesis";
    aresSystem = "Mega Drive";
    system = "Mega Drive";
    console = "MegaDrive";
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
}
