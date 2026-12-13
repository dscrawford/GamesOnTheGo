# RT off: cold cache (59 K pipelines) hits the title's int3 before loading finishes.
# Series S needs an upscaler; native DLAA (scale 1.0) asserts.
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
    LARP_RT = "0";
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "balanced";
    LARP_FRAME_RATE = "60";
    LARP_REFLEX = "boost";
  };
  saves = [ "vodka/data/**" ];
}
