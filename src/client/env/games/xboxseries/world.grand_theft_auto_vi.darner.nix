{
  base,
  gotgPkgs,
  helpers,
  ...
}:

let
  linuxEnv = {
    inherit (base.env) PROTONPATH;
    DARNER_LINUX_HOME = "{state}/darner";
    DARNER_CACHE_DIR = "{state}/darner/cache-next";
    WINEPREFIX = "{state}/darner-pfx";
    # Its own data directory: another port's settings.ini beside the saves
    # crashes Darner at launch (its FAQ). preLaunch links in larp's saves.
    DARNER_DATA_DIR = "{state}/darner/data";
    DARNER_UPDATE_CHECK = "0";
    # It would run nv-profile elevated, which means nothing under Proton.
    DARNER_NV_HEAP_OFFER = "0";
    # No upscaler can mean a black world on NVIDIA (darner #81).
    DARNER_UPSCALER = "dlss";
    DARNER_DLSS_PATH = "${gotgPkgs.larp}/share/larp/bin/dlss";
    # Darner fetches FSR only when asked; borrow larp's, as vodka does.
    DARNER_FSR_PATH = "${gotgPkgs.larp}/share/larp/bin/fsr";
    # Unset, this release's DLSS default is native (DLAA), every pixel drawn.
    DARNER_UPSCALER_SCALE = "performance";
    # No DARNER_RESOLUTION: Darner then fits its output to Windows' primary
    # display once. A size there isn't (3440x1440 on a 2560x1440 primary)
    # renders past the window, and one the title doesn't list draws in full.
    DARNER_DISPLAY_MODE = "borderless";
    # What vodka runs with, so the two compare.
    DARNER_FRAME_RATE = "60";
    DARNER_FRAME_GENERATION = "2x";
    DARNER_FRAME_GENERATOR = "fsr";
    DARNER_REFLEX = "boost";
    DARNER_TEXTURE_DETAIL = "2 levels down";
    # Only XInput: the HID readers would take DualSense and generic pads
    # straight from hidraw, past danstick's clones.
    DARNER_DUALSENSE = "0";
    DARNER_GENERIC_PADS = "0";
    DARNER_HID_PADS = "0";
    VKD3D_CONFIG = "pipeline_library_app_cache";
    # winepulse has no spatial audio; ALSA via PipeWire + this avoids +0x4dcbc9d.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
in
base
// {
  title = "Grand Theft Auto VI (Darner)";
  emulator = gotgPkgs.darner;
  bin = "darner";
  # Any option after the game (--console too) turns off the native engine,
  # built for this dump (BLAKE3 b99f876b...); else Darner falls back to classic.
  args = [
    "run"
    "{target}"
    "--execute"
  ];
  env = linuxEnv;
  # Darner needs no native d3dcompiler_47. A real folder where a link to
  # larp's saves belongs is a split-off set: stop rather than pick one.
  preLaunch = ''
    # Controllers only: TrueKeys reads the X server's raw keys and mouse from
    # every window and drops the pad for them. Set either to opt back in.
    export DARNER_PC_CONTROLS="''${DARNER_PC_CONTROLS:-darner}"
    export DARNER_MNK="''${DARNER_MNK:-0}"
    _title="$DARNER_DATA_DIR/7952987A"
    mkdir -p "$_title"
    for _d in saves storage; do
      _shared="$saves_state/larp/data/7952987A/$_d"
      mkdir -p "$_shared"
      if [ -L "$_title/$_d" ] || [ ! -e "$_title/$_d" ]; then
        ln -sfn "$_shared" "$_title/$_d"
      else
        printf 'darner: %s is a folder, not the link to %s; move what is in it there and start again\n' "$_title/$_d" "$_shared" >&2
        exit 1
      fi
    done
  '';
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
  # Linux's settings minus Proton, store paths, data dir and pad readers
  # (no danstick there); `download` puts it in the website's zip.
  windows = {
    emulator = helpers.windowsEmulators.darner;
    exe = "darner.exe";
    env = {
      inherit (linuxEnv)
        DARNER_UPDATE_CHECK
        DARNER_UPSCALER
        DARNER_UPSCALER_SCALE
        DARNER_DISPLAY_MODE
        DARNER_FRAME_RATE
        DARNER_FRAME_GENERATION
        DARNER_FRAME_GENERATOR
        DARNER_REFLEX
        DARNER_TEXTURE_DETAIL
        ;
    };
    download = {
      name = "Darner";
      script = "Start Darner.cmd";
    };
  };
}
