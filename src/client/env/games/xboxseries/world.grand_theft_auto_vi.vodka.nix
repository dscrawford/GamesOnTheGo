{ base, gotgPkgs, ... }:

base
// {
  title = "Grand Theft Auto VI (Vodka)";
  emulator = gotgPkgs.vodka;
  bin = "vodka";
  args = [
    "{target}"
    "--"
    "--console"
    "series-s"
  ];
  env = base.env // {
    LARP_HOME = "{state}/vodka";
    LARP_LINUX_DATA = "{state}/vodka-data";
    LARP_LINUX_CACHE = "{state}/vodka-cache";
    WINEPREFIX = "{state}/vodka-pfx";
    LARP_UPSCALER = "dlss";
    LARP_UPSCALER_SCALE = "performance";
    LARP_FRAME_RATE = "60";
    LARP_FRAME_GENERATION = "2x";
    # DLSS FG's NGX init fails under Wine; FSR FG works (larp docs confirm).
    LARP_FRAME_GENERATOR = "fsr";
    # Vodka doesn't ship FSR DLLs; borrow larp's.
    LARP_FSR_PATH = "${gotgPkgs.larp}/share/larp/bin/fsr";
    LARP_REFLEX = "boost";
    LARP_TEXTURE_DETAIL = "2 levels down";
    # GPU hangs on the async compute queue (vodka #165); disable it.
    LARP_ASYNC_COMPUTE = "0";
    LARP_CARD_WAIT_BOUND_S = "120";
    VKD3D_CONFIG = "pipeline_library_app_cache";
    LARP_TITLE_WATCHDOG = "lock-retry";
    # Diagnostic: GPU breadcrumbs on hang (upstream #2897).
    LARP_D3D12_DRED = "1";
    LARP_ONE_QUEUE = "1";
    LARP_COALESCE_LIST_BARRIERS = "0";
    LARP_TRANSITION_RUNS = "0";
    LARP_PROMOTE_BINDINGS = "0";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
  saves = [ "vodka-data/**" ];
}
