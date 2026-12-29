# Wave Race 64 (Rev A) on Wave Race 64: Recompiled, the N64Recomp/RT64 static
# recompilation, in place of ares: upstream's Linux build patched onto nixpkgs'
# libraries in pkgs/waverace64recomp.
#
# Unlike its siblings it takes the ROM on its command line, which validates
# it, stores its copy and skips the launcher straight into the game. Its
# settings directory is $XDG_DATA_HOME/WaveRace64Recomp, pointed at the
# directory recompPort's saves and recompControls already name.
{
  pkgs,
  lib,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "WaveRace64Recomp";
  # What the port writes on a first run. One missing a key aborts it (an
  # nlohmann type_error), so a partial file cannot be seeded.
  graphicsDefaults = pkgs.writeText "wr64-graphics.json" (
    builtins.toJSON {
      api_option = "Auto";
      ar_option = "Expand";
      developer_mode = false;
      ds_option = 0;
      fov = 45;
      hpfb_option = "Off";
      hr_option = "Clamp16x9";
      msaa_option = "MSAA2X";
      object_draw_distance = "Extended";
      res_option = "Auto";
      rr_manual_value = 60;
      rr_option = "Display";
      wm_option = "Fullscreen";
    }
  );
  port = helpers.recompPort {
    emulator = gotgPkgs.waverace64recomp;
    bin = "WaveRace64Recomp";
    inherit dir;
  };
in
port
// {
  args = [ "{target}" ];
  path = port.path ++ [ pkgs.jq ];
  env = port.env // {
    XDG_DATA_HOME = "{state}/.config";
  };
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls dir}
    config="$state/.config/${dir}"
    mkdir -p "$config"

    # No flag for it: graphics.json's wm_option.
    graphics="$config/graphics.json"
    [ -s "$graphics" ] || cp --no-preserve=mode ${graphicsDefaults} "$graphics"
    jq --arg wm "$([ -n "$gotg_fullscreen" ] && echo Fullscreen || echo Windowed)" \
      '.wm_option = $wm' "$graphics" >"$graphics.gotg" && mv -f "$graphics.gotg" "$graphics"
  '';
}
