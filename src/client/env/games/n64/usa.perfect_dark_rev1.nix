# Perfect Dark on the Perfect Dark PC port, a native build of the n64decomp
# decompilation (nixpkgs' perfect_dark). It reads the NTSC v1.1 ROM as it is,
# with no asset extraction, and runs 1-4 players split screen on one output.
{
  pkgs,
  gotgPkgs,
  helpers,
  ...
}:
let
  unpacked = [
    helpers.steps.unzip
    helpers.steps.placeTree
  ];
in
{
  emulator = gotgPkgs.perfect_dark;
  bin = "io.github.perfect_dark_pc_port.perfect_dark";
  nativePort = true;
  # Its SDL mapping is the stock gamecontrollerdb; a Steam Controller clone is in none.
  padIdentity = "xbox360";
  configurable = false;
  isolate = true;
  # Without these it falls back to ./data and the binary's directory, the store.
  args = [
    "--basedir"
    "{state}/data"
    "--savedir"
    "{state}/save"
  ];
  # The catalog's zip holds the bare .z64 the port wants; overrides.json says unzip.
  recipes = {
    single_file = unpacked;
    no_intro_set = unpacked;
  };
  path = [
    pkgs.unzip
    pkgs.gnused
  ];

  preLaunch = ''
    mkdir -p "$state/data" "$state/save"
    # It only reads the ROM, so a link spares a 32 MiB copy.
    ln -sfn "$target" "$state/data/pd.ntsc-final.z64"
    # A crash log goes to the working directory.
    cd "$state"

    # No command-line switch: full screen is pd.ini's [Video] DefaultFullscreen.
    pd_ini="$state/save/pd.ini"
    pd_fs="$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)"
    if [ -f "$pd_ini" ] && grep -q '^DefaultFullscreen=' "$pd_ini"; then
      sed -i "s/^DefaultFullscreen=.*/DefaultFullscreen=$pd_fs/" "$pd_ini"
    else
      printf '\n[Video]\nDefaultFullscreen=%s\n' "$pd_fs" >>"$pd_ini"
    fi
  '';

  saves = [
    "save/eeprom.bin"
    "save/mpsetups*.bin"
    "save/exported/**"
  ];
  saveSettings = [ "save/pd.ini" ];
  saveExcludes = [ "data/**" ];
}
