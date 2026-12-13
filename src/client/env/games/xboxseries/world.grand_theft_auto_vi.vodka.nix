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
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "balanced";
    LARP_FRAME_RATE = "60";
    LARP_REFLEX = "boost";
  };
  saves = [ "vodka/data/**" ];
}
