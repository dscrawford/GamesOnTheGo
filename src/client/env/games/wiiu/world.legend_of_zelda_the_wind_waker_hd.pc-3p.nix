# The Wind Waker HD for 3 on one screen, sharing progress over the port's co-op.
# See mods/wwhd-coop-split.nix.
{
  gotgPkgs,
  helpers,
  ...
}@args:
helpers.coopVariant {
  split = helpers.wwhdCoopSplit;
  players = 3;
  inherit gotgPkgs;
  base = import ./world.legend_of_zelda_the_wind_waker_hd.pc.nix args;
}
