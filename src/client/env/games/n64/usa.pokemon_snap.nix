# Pokémon Snap on Snap64 Recomp, the N64Recomp/RT64 static recompilation, in
# place of ares: upstream's Linux build patched onto nixpkgs' libraries in
# pkgs/snap64recomp.
#
# Unlike its siblings it reads no controls.json (its bindings live in
# snapsettings.json) and keeps everything in SNAP_DATA_DIR, which is pointed
# at the directory recompPort's saves already name.
{
  pkgs,
  lib,
  helpers,
  gotgPkgs,
  ...
}:
let
  port = helpers.recompPort {
    emulator = gotgPkgs.snap64recomp;
    bin = "Snap64Recomp";
    dir = "Snap64Recomp";
  };
in
port
// {
  controlDefaults = false;
  path = port.path ++ [ pkgs.jq ];
  env = port.env // {
    SNAP_DATA_DIR = "{state}/.config/Snap64Recomp";
  };
  # The album the game exports is the player's too.
  saves = port.saves ++ [ ".config/Snap64Recomp/photos/**" ];
  preLaunch = ''
    export HOME="$state"
    data="$state/.config/Snap64Recomp"
    mkdir -p "$data"

    # The port has no flag for it: snapsettings.json's "fullscreen" is read at
    # boot and applied once the window is up. A missing key keeps its default.
    settings="$data/snapsettings.json"
    [ -s "$settings" ] || echo '{}' >"$settings"
    jq --argjson fs "$([ -n "$gotg_fullscreen" ] && echo true || echo false)" \
      '.fullscreen = $fs' "$settings" >"$settings.gotg" && mv -f "$settings.gotg" "$settings"

    # Where the port looks before its chooser opens (rom_picker.cpp). A copy,
    # not a link: the port owns that file, and the player's dump stays out of
    # its reach.
    if [ ! -f "$data/pokemonsnap.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$data/pokemonsnap.z64"
    fi
  '';
}
