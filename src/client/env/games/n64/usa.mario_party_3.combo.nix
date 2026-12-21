# Mario Party N64 Combo (Mp3-Combination v0.4.8): the minigames and boards of
# Mario Party 3, 2 and 1 in one ROM. `gotg play usa.mario_party_3 combo`.
# Built at launch from the library's copies of all three games.
{ pkgs, base, ... }:
import ../../mods/mario-party-combo.nix {
  inherit pkgs base;
  variant = "combo";
  title = "Mario Party 3 (Combo: MP3 + MP2 + MP1)";
  patch = (pkgs.callPackage ../../mods/mario-party-combo-patch.nix { }).combo;
  extra = [
    "mp2"
    "mp1"
  ];
  # mupen64plus refuses ROMs over 64 MiB (memory.h, CART_ROM_MAX_SIZE).
  prefers.ares = "its 96 MiB ROM is over mupen64plus' 64 MiB limit";
}
