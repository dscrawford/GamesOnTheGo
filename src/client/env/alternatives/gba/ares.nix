# GBA on ares, as before RetroArch: `gotg play <id> ares` or GOTG_EMULATOR=ares.
{ helpers, ... }:
let
  twin = helpers.aresTwin {
    dir = "Game Boy Advance";
    exts = [
      "ram"
      "eeprom"
      "flash"
      "rtc"
    ];
  };
  base = helpers.aresPlatform {
    platform = "gba";
    console = "GameBoyAdvance";
  };
  bios = [
    "--setting"
    "GameBoyAdvance/Firmware/BIOS.World={state}/bios/bios.zip"
  ];
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
  # ares refuses to start a GBA game without the console's BIOS — its loader
  # reads the file and errors out before the game if it is absent or wrong.
  # Like the Switch keys it is a console's own software, placed by hand on the
  # server and fetched here on demand, never in the store. ares opens the zip
  # itself (Emulator::loadFirmware special-cases .zip), so it travels as
  # /Games/gba/bios.zip and is handed over unopened.
  keys = {
    into = "bios";
    files = [ "bios.zip" ];
  };

  # The settings key is <EmulatorName>/Firmware/<Type>.<Region>, read off
  # settings.cpp — ares restores command-line overrides before it saves, so
  # this never rewrites a path someone set by hand in its own UI.
  args = base.args ++ bios;

  # The same on Windows: gotg.exe fetches `keys` into {state}/bios too.
  windows = base.windows // {
    args = base.windows.args ++ bios;
  };
}
