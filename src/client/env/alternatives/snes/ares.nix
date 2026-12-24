# SNES on ares, as before RetroArch: `gotg play <id> ares` or GOTG_EMULATOR=ares.
# Saves land in "saves/Super Famicom/", read off a real launch.
{ helpers, ... }:
let
  twin = helpers.aresTwin {
    dir = "Super Famicom";
    exts = [
      "ram"
      "rtc"
    ];
  };
  base = helpers.aresPlatform {
    platform = "snes";
    system = "Super Famicom";
    console = "SuperFamicom";
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
}
