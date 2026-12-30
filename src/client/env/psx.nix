# PlayStation — RetroArch with SwanStation on Vulkan, PGXP on. ares is one
# launch away: alternatives/psx/ares.nix, and the memory card stays ares'
# file, "{state}/saves/PlayStation/<disc>.card": the same 128 KiB as
# SwanStation's Libretro card, so no conversion.
{ pkgs, helpers, ... }:
let
  base = helpers.retroarchPlatform {
    platform = "psx";
    core = pkgs.libretro.swanstation;
    coreLib = "swanstation_libretro.so";
    # A Redump disc is a .cue and the tracks it names, one 7z per disc. A .chd
    # arrives as a single file and needs no recipe.
    recipe.single_archive = [
      helpers.steps.extract7z
      helpers.steps.placeCueTree
    ];
    coreOptions = {
      swanstation_GPU_Renderer = "Vulkan";
      swanstation_GPU_ResolutionScale = "4";
      swanstation_GPU_TrueColor = "true";
      swanstation_GPU_PGXPEnable = "true";
      swanstation_GPU_PGXPTextureCorrection = "true";
      swanstation_MemoryCards_Card1Type = "Libretro";
      swanstation_BIOS_PathNTSCU = "scph5501.bin";
      swanstation_BIOS_PathNTSCJ = "scph5500.bin";
      swanstation_BIOS_PathPAL = "scph5502.bin";
    };
    # 3x is 720 lines, the nearest to the Deck panel's 800.
    machineCoreOptions.deck.swanstation_GPU_ResolutionScale = "3";
    # DualShocks (261): the digital pad has no motors. ForceAnalog stays off,
    # so digital-only games still see a digital pad.
    library = "SwanStation";
    remap = {
      input_libretro_device_p1 = "261";
      input_libretro_device_p2 = "261";
      input_libretro_device_p3 = "261";
      input_libretro_device_p4 = "261";
    };
    aresSaves = {
      dir = "PlayStation";
      format = "card";
    };
  };
in
base
// {
  # The console's BIOS for each region, placed by hand on the server as
  # /Games/psx/<file> and fetched on demand, linked in by the names
  # SwanStation looks for.
  keys = {
    into = "bios";
    files = [
      "bios-us.bin"
      "bios-japan.bin"
      "bios-europe.bin"
    ];
  };
  setup = base.setup + ''
    for pair in us:scph5501 japan:scph5500 europe:scph5502; do
      [ ! -f "$state/bios/bios-''${pair%%:*}.bin" ] ||
        ln -sfn "$state/bios/bios-''${pair%%:*}.bin" "$state/system/''${pair#*:}.bin"
    done
  '';
  saveExcludes = [ "saves/*.bs[0-9]" ];
}
