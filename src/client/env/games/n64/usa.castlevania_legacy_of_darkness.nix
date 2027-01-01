# Castlevania: Legacy of Darkness on LodRecomp, the N64Recomp/RT64 static recompilation (an early work in progress), in place of ares.
#
# It accepts the US ROM alone (SHA-1 879ead98f197fd05edda867655da5b1ce25aa5b8),
# which is this catalog entry; it travels zipped, so data/overrides.json marks
# it unzip. Its command line takes the ROM as its one argument; it checks it
# before its window opens, so its launcher comes up on "Start game", which
# the launch presses for it. It opens no network connection of its own.
{
  helpers,
  gotgPkgs,
  pkgs,
  ...
}:
let
  # Its settings, saves, log and ROM copy, where recomp-quit.sh watches.
  dir = "LodRecomp";
  base = helpers.recompPort {
    emulator = gotgPkgs.lodrecomp;
    bin = "LodRecomp";
    inherit dir;
  };
  # Its launcher is silent, and its own skip (LOD_ZELDA_WAIT_FOR_START=0)
  # starts the game behind the launcher without closing it, which holds it.
  autostart = import ../../mods/recomp-launcher-autostart.nix { inherit pkgs; };
  # A Controller Pak holding the game's empty CASTLEVANIA2 note, made by the
  # game itself ("Create CASTLEVANIA2 Note Now"). Without one it opens on a
  # silent prompt whose default is to play without saving.
  pak = pkgs.runCommand "castlevania2-pak" { } ''
    echo H4sIAAAAAAACA+3Yu0oDQRTG8W+zuWdzT4yuMS5CsFGTjSmSSoPGJiBWYucFtRMh2Nmsj+HjCLa+T7o1YrKgBIKChfr/DcPAXM7MganOgxEyw5FoLJ5Ipqx0JpvLF4ql8kJlcclerq7UVv2xiH1a1IQfMPzr+uOL5ph3/qfjzzuvisxJiyqmuBJKKiVLaWWUVU55FVRUSWUZwc6/1P55/of77X6vrUjIfP8OVXtjs15r2OtrdkEAAAAAAAD4/b5ZNxrs9QfOwe3w5vzOOb4aulvNpuN2u52G22o03Vl1pF77rdY0udWQ8uMhLC9r73rWydn0OV6qcylZwVow37p4Hvcjb8f3vemc8TT6mMz97By3nWmM0edYfAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAICveQW+8wDRAIAAAA== | base64 -d | gunzip >$out
  '';
in
base
// {
  # Its controls.json is its own format, not RecompFrontend's; the first
  # controller drives player 1 alongside the keyboard.
  controlDefaults = false;
  args = [ "{target}" ];
  env = {
    HOME = "{state}";
    # With 1 (upstream's default) it checks the ROM before the launcher is
    # drawn, so the launcher's focus is on "Start game", not "Select ROM".
    LOD_ZELDA_WAIT_FOR_START = "1";
  };
  path = base.path ++ [ pkgs.jq ];
  # Otherwise it keeps all of it in ~/.lodrecomp. A portable.txt in the
  # working directory makes that directory its folder, so the launch runs
  # from .config/LodRecomp like the other recomps. It has no window-mode
  # flag; graphics.json's window_mode decides, so the launch sets it.
  preLaunch = ''
    config="$state/.config/${dir}"
    mkdir -p "$config"
    : >"$config/portable.txt"
    target="$(realpath "$target")"
    graphics="$config/graphics.json"
    if ! jq -e 'type == "object"' "$graphics" >/dev/null 2>&1; then
      echo '{}' >"$graphics"
    fi
    jq --arg wm "$([ -n "''${gotg_fullscreen:-}" ] && echo Fullscreen || echo Windowed)" \
      '. + {window_mode: $wm}' "$graphics" >"$graphics.gotg" && mv "$graphics.gotg" "$graphics"
    if [ ! -e "$config/saves/castlevania2.n64.us.bin" ]; then
      mkdir -p "$config/saves"
      install -m 644 ${pak} "$config/saves/castlevania2.n64.us.bin"
    fi
    cd "$config"
    export LD_PRELOAD="${autostart}/lib/libgotg-autostart.so''${LD_PRELOAD:+:$LD_PRELOAD}"
  '';
  saves = [
    ".config/${dir}/saves/**"
    ".config/${dir}/mod_config/**"
  ];
  saveSettings = [
    ".config/${dir}/*.json"
    ".config/${dir}/cheats.cfg"
  ];
}
