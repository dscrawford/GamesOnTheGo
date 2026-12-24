# Game Boy on ares, as before RetroArch: `gotg play <id> ares` or GOTG_EMULATOR=ares.
# Pinned to the mono console, so a CGB-enhanced cart stays mono like its save.
{ helpers, ... }:
let
  twin = helpers.aresTwin {
    dir = "Game Boy";
    exts = [
      "ram"
      "rtc"
    ];
  };
  base = helpers.aresPlatform {
    platform = "gb";
    aresSystem = "Game Boy";
    system = "Game Boy";
    console = "GameBoy";
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
}
