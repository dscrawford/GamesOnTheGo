{ base, gotgPkgs, ... }:

base
// {
  title = "Grand Theft Auto VI (Suspect)";
  emulator = gotgPkgs.suspect;
  bin = "suspect";
  # The wrapper adds `run <title> --execute`. No --console: the engine then
  # takes the one chosen in F10, else Series X.
  args = [
    "{target}"
    "--"
  ];
  env = {
    # Laid out as larp's (<title>/saves/<xuid>/...): one save set (savesOf).
    SUSPECT_DATA_DIR = "{saves}/larp/data";
    SUSPECT_CACHE_DIR = "{state}/suspect-cache";
    SUSPECT_MODS_DIR = "{state}/suspect-mods";
    SUSPECT_SCREENSHOTS = "{state}/suspect-screenshots";
    SUSPECT_BUG_REPORTS = "{state}/suspect-reports";
    # Its own settings (F10), not larp's settings.ini.
    SUSPECT_CONFIG = "{state}/suspect.toml";
    SUSPECT_PROGRESS_FILE = "{state}/suspect-progress.json";
    WINEPREFIX = "{state}/suspect-pfx";
    GAMEID = "umu-default";
    PROTONPATH = "${gotgPkgs.proton-ge.steamcompattool}";
    # As upstream's Linux launcher sets them (platform.rs); under Proton the
    # shader heap the engine asks the driver profile for is dxvk-nvapi's answer.
    PROTON_ENABLE_NVAPI = "1";
    WINEDLLOVERRIDES = "d3dcompiler_47=n";
    PROTON_USE_XALIA = "0";
    SUSPECT_SKIP_NV_PROFILE_PROMPT = "1";
    DXVK_NVAPI_DRS_SETTINGS = "0x001ABC0F=0x80000000";
    # GE-Proton 11-19 on drops VK_EXT_descriptor_heap on NVIDIA's driver, and
    # the engine loses the device without it.
    PROTON_VKD3D_DESCRIPTOR_HEAP = "1";
    # The game's own NVIDIA shader cache: the shared GLCache gets trimmed, and
    # each start then compiles every shader again (upstream's Linux README).
    __GL_SHADER_DISK_CACHE_PATH = "{state}/suspect-nvcache";
    __GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
    __GL_SHADER_DISK_CACHE_SIZE = "10737418240";
    # Its HID reader opens PlayStation pads by hidraw, past danstick's grab:
    # one would play unseated beside its clone.
    SUSPECT_DUALSENSE = "0";
    # Suspect unlocks the title after +0x4dcbc9d itself, but then plays
    # silent; winepulse has no spatial audio, ALSA via PipeWire with this does.
    WINE_AUDIO_DRIVER = "alsa";
    WINEALSA_SPATIAL = "1";
  };
  # The compiler goes in suspect's prefix. The driver's cache index is 32-bit,
  # so a file past 4 GiB is dead weight: start the folder again.
  preLaunch = builtins.replaceStrings [ "$LARP_HOME/pfx" ] [ "$WINEPREFIX" ] base.preLaunch + ''
    for _f in "$__GL_SHADER_DISK_CACHE_PATH"/*; do
      if [ -f "$_f" ] && [ "$(stat -c '%s' "$_f")" -ge 4294967296 ]; then
        printf 'NVIDIA shader cache is full; starting it again.\n'
        rm -rf "$__GL_SHADER_DISK_CACHE_PATH"
        break
      fi
    done
    mkdir -p "$__GL_SHADER_DISK_CACHE_PATH"
  '';
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
}
