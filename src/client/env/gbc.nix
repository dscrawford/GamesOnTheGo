# Game Boy Color — RetroArch with Gambatte pinned to the colour console, one
# frame of run-ahead. ares is one launch away: alternatives/gbc/ares.nix, and
# the save set stays in its files: "Game Boy", not "Game Boy Color", since
# ares names the directory for the cartridge (measured on v148). gb and gbc
# each get their own {state}, so sharing that name collides with nothing.
{ pkgs, helpers, ... }:
helpers.retroarchPlatform {
  platform = "gbc";
  core = pkgs.libretro.gambatte;
  coreLib = "gambatte_libretro.so";
  platformSettings = helpers.retroarchRunAhead;
  coreOptions.gambatte_gb_hwmode = "GBC";
  library = "Gambatte";
  remap = helpers.retroarchAresAB;
  aresSaves = {
    dir = "Game Boy";
    format = "raw";
  };
}
// {
  saveExcludes = [ "saves/*.bs[0-9]" ];
  legacyPaths = helpers.aresLegacyPaths "gbc" "Game Boy";
}
