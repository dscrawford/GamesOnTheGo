# Grand Theft Auto VI on vodka, targeting Xbox Series S (12 GB VRAM or less).
{ base, gotgPkgs, ... }:

base
// {
  title = "Grand Theft Auto VI (Vodka)";
  emulator = gotgPkgs.vodka;
  bin = "vodka";
  args = [
    "--no-tail"
    "{target}"
    "--"
    "--console"
    "series-s"
  ];
  env = base.env // {
    LARP_HOME = "{state}/vodka";
  };
  saves = [ "vodka/data/**" ];
}
