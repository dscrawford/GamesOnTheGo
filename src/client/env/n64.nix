# Nintendo 64 — ares, which works out the console from the ROM header, with its saves
# redirected into this environment's own directory. RetroArch is one launch
# away: alternatives/n64/retroarch.nix.
#
# No `system` yet: ares files saves under a directory named for the console, and
# nobody has read this one's name off "{state}/saves/" after a launch. Until
# then this platform adopts nothing -- a guess would copy old saves somewhere
# ares never reads, which looks exactly like losing them.
{ helpers, ... }:
helpers.aresPlatform {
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
}
// {
  # ares' Expansion Pak is a setting a person's settings.bml can turn off.
  expansionPakArgs = [
    "--setting"
    "Nintendo64/ExpansionPak=true"
  ];
}
