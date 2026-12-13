{ base, ... }:

base
// {
  title = "Grand Theft Auto VI (Larp)";
  env = base.env // {
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "balanced";
    LARP_FRAME_RATE = "60";
    LARP_REFLEX = "boost";
  };
}
