# N64 on ares, as before RetroArch: `gotg play <id> ares` or GOTG_EMULATOR=ares.
# A game that prefers it runs here by default.
{ helpers, ... }:
let
  base = helpers.aresPlatform {
    platform = "n64";
    console = "Nintendo64";
    # PaperBoat's HD pack is the first mod to travel as an extra: a .o2r beside
    # the ROM, which the game's launcher links in (gotg_extra).
    recipe = helpers.bundleRecipe [ "*.o2r" ];
    # The Deck's profile (panel and television), inherited by every ares N64
    # variant (the Mario Party combos, Smash Remix) along with the args.
    # paraLLEl-RDP at 2x ("HD"): full speed and even pacing come before
    # sharpness. The VI filter (anti-aliasing, divot, dither) is off: it blurs
    # the upscaled picture back down. A desktop keeps ares' defaults.
    # scripts/deck-n64-bench.sh measures the Deck's choice;
    # docs/research/n64-on-deck.md has the numbers.
    machineSettings.deck = {
      "Video/Quality" = "HD";
      "Video/DisableVideoInterfaceProcessing" = "true";
    };
  };
  twin = helpers.aresTwin {
    dir = "Nintendo 64";
    exts = [
      "eeprom"
      "ram"
      "flash"
      "rtc"
      "pak"
    ];
  };
in
base
// {
  inherit (twin) emulator;
  setup = base.setup + twin.setup;
  # ares' Expansion Pak is a setting a person's settings.bml can turn off.
  expansionPakArgs = [
    "--setting"
    "Nintendo64/ExpansionPak=true"
  ];
}
