# Mario Party N64 Combo (Mp3-Combination v0.4.8): the 2-game cut of Mp3-Combination,
# Mario Party 3 and 2 in one ROM. `gotg play usa.mario_party_3 combo-mp2`.
# Built at launch from the library's copies of both games.
{ pkgs, base, ... }:
import ../../mods/mario-party-combo.nix {
  inherit pkgs base;
  variant = "combo-mp2";
  title = "Mario Party 3 (Combo: MP3 + MP2)";
  patch = (pkgs.callPackage ../../mods/mario-party-combo-patch.nix { })."combo-mp2";
  extra = [
    "mp2"
  ];
}
