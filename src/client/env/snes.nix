# SNES — RetroArch with Snes9x, one frame of run-ahead. ares is one launch
# away: alternatives/snes/ares.nix, and the save set stays in its files.
#
# ares' directory, read off a launch: a Super Mario World save landed in
# "{state}/saves/Super Famicom/". Its older saves beside the ROMs are adopted
# into it.
{
  pkgs,
  helpers,
  ...
}:
helpers.retroarchPlatform {
  platform = "snes";
  core = pkgs.libretro.snes9x;
  coreLib = "snes9x_libretro.so";
  platformSettings = helpers.retroarchRunAhead;
  aresSaves = {
    dir = "Super Famicom";
    format = "raw";
  };
}
// {
  saveExcludes = [ "saves/*.bs[0-9]" ];
  legacyPaths = helpers.aresLegacyPaths "snes" "Super Famicom";
}
