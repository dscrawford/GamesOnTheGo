# NES on ares, as before RetroArch: `gotg play <id> ares` or GOTG_EMULATOR=ares.
# ares reads the console off the ROM header; saves land in "saves/Famicom/".
{ helpers, ... }:
let
  twin = helpers.aresTwin {
    dir = "Famicom";
    exts = [
      "ram"
      "eeprom"
    ];
  };
  base = helpers.aresPlatform {
    platform = "nes";
    console = "Famicom";
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
}
