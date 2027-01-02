{
  base,
  pkgs,
  gotgPkgs,
  ...
}:

let
  inherit (gotgPkgs) pengvin;
  icd = "${pengvin.radv}/share/vulkan/icd.d/radeon_icd.x86_64.json";
in
base
// {
  title = "Grand Theft Auto VI (PengVIn)";
  emulator = pengvin;
  bin = "pengvin";
  # --set layers over the config for this run only, so the in-game menu's own
  # writes to config.toml survive and GOTG's paths always win.
  args = [
    "run"
    "--config"
    "{state}/pengvin/config.toml"
    "--set"
    "paths.saves=\"{state}/pengvin/saves\""
    "--set"
    "paths.deps=\"{state}/pengvin/deps\""
    "--set"
    "paths.cache=\"{state}/pengvin/cache\""
    "--set"
    "paths.logs=\"{state}/pengvin/logs\""
    # Pads go quiet while the window lacks focus, which a Game Mode launch
    # may never give it (as SDL's do; see danstick_clear_steam_env).
    "--set"
    "input.background_gamepad=true"
    "{fullscreen}"
  ];
  fullscreenFlag = "--set=display.fullscreen=true";
  # Native: none of larp's Proton, prefix or DLSS, and no GE-Proton in the closure.
  env = builtins.mapAttrs (_: _: null) (base.env or { });
  path = [ pkgs.findutils ];
  nativePort = true;
  # It reads evdev itself and lays out Sony and Nintendo ids by position; as a
  # wired 360 pad every clone is read with the Xbox layout the title prompts.
  padIdentity = "xbox360";
  # What `pengvin setup` would build or fetch at the first launch is in the
  # store: its FSR and Ray Regeneration files are linked into deps one by one
  # (the folders stay writable for the rest of setup), and its patched RADV is
  # named as driver.vulkan. Saves are larp's set, as Darner's: PengVIn's
  # xgamesave is larp's (versioned containers under <title>/saves).
  preLaunch = ''
    ${builtins.readFile ../../gpu.sh}
    _vendor=$(gotg_gpu_vendor)
    printf 'pengvin: graphics card %s\n' "$_vendor" >&2
    _pv="$state/pengvin"
    mkdir -p "$_pv/saves" "$_pv/deps" "$_pv/cache" "$_pv/logs"
    # --config names a file that must be there; the in-game menu fills it in.
    [ -e "$_pv/config.toml" ] || : >"$_pv/config.toml"
    for _part in fsr4 rr; do
      mkdir -p "$_pv/deps/$_part"
      for _f in ${pengvin.deps}/"$_part"/*; do
        ln -sfn "$_f" "$_pv/deps/$_part/''${_f##*/}"
      done
    done
    # On NVIDIA it picks NVIDIA's own driver; elsewhere ours, not one it builds.
    if [ "$_vendor" != nvidia ]; then
      set -- --set "driver.vulkan={ icd = \"${icd}\", family = \"radv\" }" "$@"
    fi
    # --game wants the folder holding the executable, which a dump may nest.
    _game=$(find -L "$target" -maxdepth 3 -name game_scarlett_master.exe -printf '%h\n' 2>/dev/null | sort | head -n 1 || true)
    set -- --game "''${_game:-$target}" "$@"
    _title="$_pv/saves/7952987A"
    mkdir -p "$_title"
    for _d in saves storage; do
      _shared="$saves_state/larp/data/7952987A/$_d"
      mkdir -p "$_shared"
      if [ -L "$_title/$_d" ] || [ ! -e "$_title/$_d" ]; then
        ln -sfn "$_shared" "$_title/$_d"
      else
        printf 'pengvin: %s is a folder, not the link to %s; move what is in it there and start again\n' "$_title/$_d" "$_shared" >&2
        exit 1
      fi
    done
  '';
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
}
