# Game Boy — RetroArch with Gambatte pinned to the mono console, one frame of
# run-ahead. ares is one launch away: alternatives/gb/ares.nix, and the save
# set stays in its files ("Game Boy", read off a launch).
#
# A CGB-enhanced cart here — Pokémon Yellow is one — runs in mono rather than in
# the colour mode gbc would give it. The save already sitting in
# "{state}/saves/Game Boy/" assumes that, and the colour reading of such a game
# belongs in the gbc platform beside its own save. A cartridge clock (.rtc) is
# ares' alone: Gambatte keeps its own.
{ pkgs, helpers, ... }:
helpers.retroarchPlatform {
  platform = "gb";
  core = pkgs.libretro.gambatte;
  coreLib = "gambatte_libretro.so";
  platformSettings = helpers.retroarchRunAhead;
  coreOptions.gambatte_gb_hwmode = "GB";
  library = "Gambatte";
  remap = helpers.retroarchAresAB;
  aresSaves = {
    dir = "Game Boy";
    format = "raw";
  };
}
// {
  saveExcludes = [ "saves/*.bs[0-9]" ];
  legacyPaths = helpers.aresLegacyPaths "gb" "Game Boy";
}
