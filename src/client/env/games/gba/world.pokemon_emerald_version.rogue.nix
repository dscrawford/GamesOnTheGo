# Pokémon Emerald Rogue — `gotg play world.pokemon_emerald_version rogue`.
#
# A roguelike overhaul built on the pokeemerald decompilation, compiled by Nix
# from source (../../roms/gba/world.pokemon_emerald_version.rogue.nix), so a
# substituter hands over the finished ROM and the browser player serves the
# same one. It needs no base ROM; the plain `world.pokemon_emerald_version`
# under ares is untouched.
{
  pkgs,
  base,
  ...
}:
let
  rom = pkgs.callPackage ../../roms/gba/world.pokemon_emerald_version.rogue.nix { };
in
{
  # Its own state directory: a roguelike's saves have nothing to say to a
  # vanilla Emerald playthrough.
  isolate = true;

  title = "Pokémon Emerald (rogue)";

  path = [ pkgs.diffutils ];

  # Copied, not pointed at: ares writes the battery save beside the ROM, and the
  # store is read-only. Replaced when the build moves, leaving the save alone.
  preLaunch = ''
    mkdir -p "$state/rogue"
    if ! cmp -s ${rom} "$state/rogue/pokeemerald.gba"; then
      install -m644 ${rom} "$state/rogue/pokeemerald.gba"
    fi
  '';

  # The platform's own arguments with only the target swapped, so this variant
  # follows whatever gba.nix grows (it once missed the BIOS --setting).
  args = map (a: if a == "{target}" then "{state}/rogue/pokeemerald.gba" else a) base.args;

  inherit (base) saves saveExcludes;

  windows.reason = "the ROM is compiled from source on the first launch, with a Linux toolchain a Windows machine does not have";
}
