{ base, gotgPkgs, ... }:

base
// {
  title = "Grand Theft Auto VI (Vodka Continued)";
  emulator = gotgPkgs.vodka-continued;
  bin = "vodka-continued";
  # run.sh turns this into `vodka-continued.exe run <dump>\game_scarlett_master.exe
  # --execute --console series-x`. Series X: its textures are the owner's choice
  # (vodka-continued-series-s is the same build as a Series S).
  args = [
    "{target}"
    "--"
    "--console"
    "series-x"
  ];
  # No graphics choices here: a LARP_* setting pins its F10 row, and F10 is
  # where this build is set up. No card budget either; its own memory rules.
  # larp's run.sh variables go: LARP_HOME only named its prefix.
  env = removeAttrs base.env [ "LARP_HOME" "LARP_LINUX_DLSS_DIR" ] // {
    # Its own data directory, so its settings.ini is never larp's or Darner's.
    LARP_LINUX_DATA = "{state}/vodka-continued/data";
    LARP_LINUX_CACHE = "{state}/vodka-continued/cache";
    WINEPREFIX = "{state}/vodka-continued/pfx";
    # The zip carries neither; Auto then takes DLSS where there is one, else FSR.
    LARP_DLSS_PATH = "${gotgPkgs.larp}/share/larp/bin/dlss";
    LARP_FSR_PATH = "${gotgPkgs.larp}/share/larp/bin/fsr";
  };
  # The compiler goes in this build's prefix, not larp's. A real folder where
  # a link to larp's saves belongs is a split-off set: stop rather than pick one.
  preLaunch = ''
    ${builtins.replaceStrings [ "$LARP_HOME/pfx" ] [ "$WINEPREFIX" ] base.preLaunch}
    ${builtins.readFile ../../gpu.sh}
    _vendor=$(gotg_gpu_vendor)
    printf 'vodka-continued: graphics card %s\n' "$_vendor" >&2
    # DLSS needs NVAPI, which Proton leaves off unless asked.
    if [ "$_vendor" = nvidia ]; then
      export PROTON_FORCE_NVAPI="''${PROTON_FORCE_NVAPI:-1}"
    fi
    # Controllers only: its keyboard and mouse read every key the X server
    # has (GetAsyncKeyState, raw input), and its DualSense and SDL readers
    # open hidraw past danstick's clones. Set any of them to opt back in.
    export LARP_MNK="''${LARP_MNK:-0}"
    export LARP_DUALSENSE="''${LARP_DUALSENSE:-0}"
    export LARP_SDL="''${LARP_SDL:-0}"
    _title="$LARP_LINUX_DATA/7952987A"
    mkdir -p "$_title"
    for _d in saves storage; do
      _shared="$saves_state/larp/data/7952987A/$_d"
      mkdir -p "$_shared"
      if [ -L "$_title/$_d" ] || [ ! -e "$_title/$_d" ]; then
        ln -sfn "$_shared" "$_title/$_d"
      else
        printf 'vodka-continued: %s is a folder, not the link to %s; move what is in it there and start again\n' "$_title/$_d" "$_shared" >&2
        exit 1
      fi
    done
  '';
  # Its saves are larp's: the same data/7952987A/{saves,storage} tree, which
  # its Saves page uses in place ("Use this folder") for LarpCity's.
  savesOf = "env-xboxseries-world_grand_theft_auto_vi-larp";
}
