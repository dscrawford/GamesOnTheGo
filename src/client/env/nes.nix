# NES — RetroArch with Nestopia, one frame of run-ahead. ares is one launch
# away: alternatives/nes/ares.nix, and the save set stays in its files.
{ pkgs, helpers, ... }:
helpers.retroarchPlatform {
  platform = "nes";
  core = pkgs.libretro.nestopia;
  coreLib = "nestopia_libretro.so";
  platformSettings = helpers.retroarchRunAhead;
  library = "Nestopia";
  remap = helpers.retroarchAresAB;
  aresSaves = {
    dir = "Famicom";
    format = "raw";
  };
}
// {
  saveExcludes = [ "saves/*.bs[0-9]" ];
}
