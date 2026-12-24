# Game Boy Color on ares, as before RetroArch: `gotg play <id> ares`.
# ares names the save directory for the cartridge: "Game Boy", not "Game Boy Color".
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
    platform = "gbc";
    aresSystem = "Game Boy Color";
    system = "Game Boy";
    console = "GameBoyColor";
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
}
