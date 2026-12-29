# Animal Crossing for 4 -- `gotg play usa.animal_crossing online-4p`; see mods/acgc-mp-split.nix.
# Composed over `mp`, not the Nookery base a variant gets.
{
  pkgs,
  helpers,
  gotgPkgs,
  base,
  ...
}:
let
  mp = base // import ./usa.animal_crossing.mp.nix { inherit pkgs helpers gotgPkgs; };
in
helpers.coopVariant {
  split = helpers.acgcMpSplit;
  players = 4;
  inherit gotgPkgs;
  base = mp;
}
