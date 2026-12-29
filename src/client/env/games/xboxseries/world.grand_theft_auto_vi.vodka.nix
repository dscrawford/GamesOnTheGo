{ base, gotgPkgs, helpers, ... }:

let
  linuxEnv = base.env // {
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
in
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
  env = linuxEnv;
  # The compiler belongs in the prefix vodka runs in, not larp's.
  preLaunch = builtins.replaceStrings [ "$LARP_HOME/pfx" ] [ "$WINEPREFIX" ] base.preLaunch;
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
  # Native on Windows (docs/windows.md, "vodka"): the same LARP_* choices,
  # none of Wine's, and DLSS frame generation, which works there.
  windows =
    let
      play = "{tool:vodka-play}";
    in
    {
      emulator = helpers.windowsEmulators.vodka;
      exe = "${play}/vodka.exe";
      tools = [
        # Not redistributable: fetched and checked (pinned SHA-256s,
        # Authenticode) by vodka's own script, once, into the store.
        {
          name = "vodka-runtimes";
          version = "1";
          kind = "script";
          exe = "powershell.exe";
          args = [
            "-NoProfile"
            "-ExecutionPolicy"
            "Bypass"
            "-File"
            "{tool:vodka}/scripts/get-runtimes.ps1"
            "-Destination"
            "{out}"
            "-Components"
            "D3D12,DLSS,Streamline,MFG,FSR,SDL3"
          ];
        }
        # vodka.exe loads the Agility SDK from .\D3D12\ beside itself.
        {
          name = "vodka-play";
          version = "1";
          kind = "view";
          from = [
            "vodka"
            "vodka-runtimes"
          ];
        }
        # For a dump that arrives as rar volumes (scene_archive).
        {
          name = "unrar";
          inherit (helpers.windowsEmulators.unrar) version;
          kind = "zip";
          dir = helpers.windowsEmulators.unrar;
        }
      ];
      args = [
        "run"
        "{target}/game/game_scarlett_master.exe"
        "--execute"
        "--console"
        "series-s"
      ];
      env = {
        LARP_DATA_DIR = "{saves}/larp/data";
        LARP_CACHE_DIR = "{state}/vodka-cache";
        LARP_SHADER_REPLACE = "${play}/shader-replace";
        LARP_DLSS_PATH = "${play}/dlss";
        LARP_STREAMLINE_DIR = "${play}/streamline";
        LARP_MFG_UNLOCKER = "${play}/mfg/MFGUnlocker.dll";
        LARP_FSR_PATH = "${play}/fsr";
        LARP_FRAME_GENERATOR = "dlss";
      }
      // removeAttrs linuxEnv [
        "LARP_HOME"
        "LARP_LINUX_DATA"
        "LARP_LINUX_CACHE"
        "WINEPREFIX"
        "LARP_FSR_PATH"
        "LARP_FRAME_GENERATOR"
        "VKD3D_CONFIG"
        "LARP_TITLE_WATCHDOG"
        "WINE_AUDIO_DRIVER"
        "WINEALSA_SPATIAL"
        "LARP_LINUX_DLSS_DIR"
        "PROTONPATH"
      ];
    };
}
