# Nintendo 64 — RetroArch with mupen64plus-next, drawing through paraLLEl-RDP
# on Vulkan. ares is one launch away: alternatives/n64/ares.nix.
{
  pkgs,
  lib,
  helpers,
  ...
}:
let
  # Every game with a file in `files`, by its stem.
  srm = mode: files: ''
    for f in ${files}; do
      [ -f "$f" ] || continue
      stem="''${f##*/}"
      case "$stem" in
        *.[234].pak) stem="''${stem%.?.pak}" ;;
        *) stem="''${stem%.*}" ;;
      esac
      ${pkgs.python3}/bin/python3 -I ${./emulators/n64-srm.py} ${mode} \
        "$saves/saves/Nintendo 64" "$stem" "$state/retroarch/saves/$stem.srm" "$state/retroarch/kept" \
        || echo "gotg: could not ${mode} the N64 save for $stem" >&2
    done
  '';
in
helpers.retroarchPlatform {
  platform = "n64";
  # Up to the cart space's 252 MiB, not 64: the 3-game Mario Party combo is 96.
  core = pkgs.libretro.mupen64plus.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [
      ./emulators/mupen64plus-big-roms.patch
      ./emulators/mupen64plus-auto-pak.patch
    ];
  });
  coreLib = "mupen64plus_next_libretro.so";
  recipe = helpers.bundleRecipe [ "*.o2r" ];
  coreOptions = {
    mupen64plus-rdp-plugin = "parallel";
    # What runs anyway: with ParaLLEl-RDP the core swaps HLE for ParaLLEl-RSP
    # (libretro.c, "falling back to Parallel RSP").
    mupen64plus-rsp-plugin = "parallel";
    # The Expansion Pak, which Smash Remix and the Mario Party combos need.
    mupen64plus-ForceDisableExtraMem = "False";
    # The table nix/checks/retroarch-n64-pads.nix walks: A on RetroPad B, B
    # on Y, L and R on L and R, Z on L2 and R2, C on the right stick.
    mupen64plus-alt-map = "False";
    # Rumble where the game rumbles and keeps nothing on a Controller Pak
    # (emulators/mupen64plus-auto-pak.patch); a game here can still say memory.
    mupen64plus-pak1 = "auto";
    mupen64plus-pak2 = "auto";
    mupen64plus-pak3 = "auto";
    mupen64plus-pak4 = "auto";
  };
  # The clone's B is N64 B. danstick's N64 walk sends it to RetroPad Y, which
  # the core reads as B; a pad walked only generically sends it to RetroPad
  # A, which the core reads as nothing. A is delivered as Y for every player.
  # RT is delivered as L2, Z: R2 is the core's C-button mode, which held
  # turns A and B into C buttons.
  library = "Mupen64Plus-Next";
  remap = lib.foldl' (
    a: n:
    a
    // {
      "input_player${toString n}_btn_a" = "1";
      "input_player${toString n}_btn_r2" = "12";
    }
  ) { } [
    1
    2
    3
    4
  ];
  # The Deck at 2x with the VI filter (anti-aliasing, divot, dither) off: it
  # blurs the upscaled picture back down. A desktop keeps the core's 1x.
  machineCoreOptions.deck = {
    mupen64plus-parallel-rdp-upscaling = "2x";
    mupen64plus-parallel-rdp-vi-aa = "False";
    mupen64plus-parallel-rdp-divot-filter = "False";
    mupen64plus-parallel-rdp-gamma-dither = "False";
  };
  # The store keeps ares' files under ares' names, in the save set of the ares
  # environment this one twins, and they stay the saves: each launch builds
  # RetroArch's .srm from them and each exit splits it back (n64-srm.py),
  # only when the game wrote, keeping every file it replaces in
  # retroarch/kept.
  beforeRun = srm "pack" ''"$saves/saves/Nintendo 64"/*.eeprom "$saves/saves/Nintendo 64"/*.ram "$saves/saves/Nintendo 64"/*.flash "$saves/saves/Nintendo 64"/*.pak'';
  afterRun = srm "unpack" ''"$state/retroarch/saves"/*.srm'';
  duringRun = srm "sync" ''"$state/retroarch/saves"/*.srm'';
  inherit ((builtins.fromTOML (builtins.readFile ./n64-retroarch-games.toml))) games;
}
// {
  expansionPakArgs = [ ];
  # ares' save states, left from when env-n64 ran ares (its twin takes them):
  # never part of the save set, as they were not under ares.
  saveExcludes = [ "saves/*.bs[0-9]" ];
}
