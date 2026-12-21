# Nintendo 64 — RetroArch with mupen64plus-next, drawing through paraLLEl-RDP
# (the renderer ares uses too). ares stays one launch away:
# alternatives/n64/ares.nix.
{
  pkgs,
  lib,
  helpers,
  ...
}:
let
  python = pkgs.python3.withPackages (_: [ ]);
in
helpers.retroarchPlatform {
  platform = "n64";
  core = pkgs.libretro.mupen64plus;
  coreLib = "mupen64plus_next_libretro.so";
  # PaperBoat's HD pack is the first mod to travel as an extra: a .o2r beside
  # the ROM, which the game's launcher links in (gotg_extra).
  recipe = helpers.bundleRecipe [ "*.o2r" ];
  coreOptions = {
    mupen64plus-rdp-plugin = "parallel";
    mupen64plus-rsp-plugin = "hle";
    # The Expansion Pak, which Smash Remix and the Mario Party combos need.
    mupen64plus-ForceDisableExtraMem = "False";
    # The table nix/checks/retroarch-n64-pads.nix walks: A on RetroPad B, B
    # on Y, L and R on L and R, Z on L2, C on the right stick.
    mupen64plus-alt-map = "False";
  };
  # The clone's B is N64 B. danstick's N64 walk sends it to RetroPad Y, which
  # the core reads as B; a pad walked only generically sends it to RetroPad
  # A, which the core reads as nothing. A is delivered as Y for every player.
  library = "Mupen64Plus-Next";
  remap = lib.genAttrs (map (n: "input_player${toString n}_btn_a") [
    1
    2
    3
    4
  ]) (_: "1");
  # The Deck at 2x with the VI filter (anti-aliasing, divot, dither) off: it
  # blurs the upscaled picture back down. A desktop keeps the core's 1x.
  machineCoreOptions.deck = {
    mupen64plus-parallel-rdp-upscaling = "2x";
    mupen64plus-parallel-rdp-vi-aa = "False";
    mupen64plus-parallel-rdp-divot-filter = "False";
    mupen64plus-parallel-rdp-gamma-dither = "False";
  };
  # This environment's state is where ares kept its saves. Each game's are
  # converted once, the first time RetroArch has none for it.
  importSaves = ''
    for f in "$state/saves/Nintendo 64"/*.eeprom "$state/saves/Nintendo 64"/*.ram \
      "$state/saves/Nintendo 64"/*.flash "$state/saves/Nintendo 64"/*.pak; do
      [ -f "$f" ] || continue
      stem="$(basename "$f")"; stem="''${stem%.*}"; stem="''${stem%.[234]}"
      srm="$state/saves/retroarch/$stem.srm"
      [ -e "$srm" ] && continue
      ${python}/bin/python3 -I ${./emulators/n64-srm.py} "$state/saves/Nintendo 64" "$stem" "$srm" \
        && echo "carried ares' save for $stem over to RetroArch" >&2
    done
  '';
}
// {
  expansionPakArgs = [ ];
}
