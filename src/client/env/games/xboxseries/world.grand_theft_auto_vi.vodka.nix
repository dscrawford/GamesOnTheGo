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
    LARP_UPSCALER_SCALE = "performance";
    LARP_FRAME_RATE = "60";
    LARP_FRAME_GENERATION = "2x";
    LARP_FRAME_GENERATOR = "dlss";
    LARP_REFLEX = "boost";
    LARP_TEXTURE_DETAIL = "1 level down";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
  saves = [ "vodka/data/**" ];
}
