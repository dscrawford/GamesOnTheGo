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
    # Larp's data directory, so both variants play one save set (savesOf).
    LARP_LINUX_DATA = "{saves}/larp/data";
    LARP_LINUX_CACHE = "{state}/vodka-cache";
    WINEPREFIX = "{state}/vodka-pfx";
    # No LARP_DLSS_PATH: DLSS at half resolution under FSR frame generation
    # is one of three suspects for the glitches of 2026-12-16.
    LARP_UPSCALER = "dlss";
    # A size the title does not list starts VI-Ultrawide's patches by itself.
    # Not LARP_ULTRAWIDE: only "1" turns it on, and it writes its options
    # beside vodka.exe, which is in the store.
    LARP_RESOLUTION = "3440x1440";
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
    # Breadcrumbs in a GPU crash's report, for upstream #2897.
    LARP_D3D12_DRED = "1";
    # The four a nine-hour session ran with, no hang and no lock spin. Take
    # them out one at a time: each change rebuilds the pipeline cache.
    LARP_ONE_QUEUE = "1";
    LARP_COALESCE_LIST_BARRIERS = "0";
    LARP_TRANSITION_RUNS = "0";
    LARP_PROMOTE_BINDINGS = "0";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
  # The compiler belongs in the prefix vodka runs in, not larp's.
  preLaunch = builtins.replaceStrings [ "$LARP_HOME/pfx" ] [ "$WINEPREFIX" ] base.preLaunch;
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
}
