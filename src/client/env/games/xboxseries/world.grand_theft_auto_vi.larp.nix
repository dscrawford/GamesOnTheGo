{ base, ... }:

base
// {
  title = "Grand Theft Auto VI (Larp)";
  env = base.env // {
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "balanced";
    LARP_FRAME_RATE = "60";
    LARP_REFLEX = "boost";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
}
