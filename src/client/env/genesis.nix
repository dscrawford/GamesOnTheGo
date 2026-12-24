# Mega Drive / Genesis — RetroArch with Genesis Plus GX, one frame of
# run-ahead. ares is one launch away: alternatives/genesis/ares.nix, and the
# save set stays in its files ("Mega Drive", read off a launch), whose SRAM
# ares-srm.py lays out the way Genesis Plus GX reads it.
{ pkgs, helpers, ... }:
helpers.retroarchPlatform {
  platform = "genesis";
  core = pkgs.libretro.genesis-plus-gx;
  coreLib = "genesis_plus_gx_libretro.so";
  platformSettings = helpers.retroarchRunAhead;
  aresSaves = {
    dir = "Mega Drive";
    format = "md";
  };
}
// {
  saveExcludes = [ "saves/*.bs[0-9]" ];
  legacyPaths = helpers.aresLegacyPaths "genesis" "Mega Drive";
}
