# Yoshi's Story on DinoTale, the N64Recomp/RT64 static recompilation, in place of ares.
#
# DinoTale accepts the USA (En,Ja) ROM alone (SHA-1 b13072fef6c6df48c07d8822c01e5bc59036f6da),
# which is this catalog entry; it travels zipped, so data/overrides.json marks
# it unzip. Its own command line (`DinoTale --help`) hands it the ROM, skips
# its launcher (`--play`) and sets the window mode for that run only. It
# opens no network connection of its own.
{ helpers, gotgPkgs, ... }:
let
  # Its data folder (program id `dinotale`), where recomp-quit.sh watches.
  dir = "dinotale";
in
helpers.recompPort {
  emulator = gotgPkgs.dinotale;
  bin = "DinoTale";
  inherit dir;
}
// {
  args = [
    "--rom"
    "{target}"
    "--play"
    "{fullscreen}"
  ];
  # Otherwise "portable mode" would pick its folder: the store, or ~/.config
  # when that cannot be written.
  env = {
    HOME = "{state}";
    APP_FOLDER_PATH = "{state}/.config/${dir}";
  };
  # A full-screen choice saved in its menu wins over no flag, so the launch
  # always says which. It writes crash_log.txt to the working directory and
  # loads assets/ from it, so that is $state, with assets/ linked in.
  preLaunch = ''
    ${helpers.recompControls dir}
    mkdir -p "$state/.config/${dir}"
    [ -n "$gotg_fullscreen" ] || gotg_fullscreen=--windowed
    target="$(realpath "$target")"
    ln -sfn ${gotgPkgs.dinotale}/share/dinotale/assets "$state/assets"
    cd "$state"
  '';
}
