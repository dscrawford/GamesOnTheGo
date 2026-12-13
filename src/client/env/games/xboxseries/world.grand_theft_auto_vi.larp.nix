{ base, ... }:

base
// {
  title = "Grand Theft Auto VI (Larp)";
  env = base.env // {
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "performance";
    LARP_FRAME_RATE = "60";
    LARP_FRAME_GENERATION = "2x";
    # DLSS FG's NGX init fails under Wine; FSR FG works (larp docs confirm).
    LARP_FRAME_GENERATOR = "fsr";
    LARP_REFLEX = "boost";
    LARP_TEXTURE_DETAIL = "2 levels down";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
}
