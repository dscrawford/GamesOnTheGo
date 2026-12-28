# Conker's Bad Fur Day on Conker's Bad Fur Day: Reloaded, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (sha1 4cbadd3c..., XXH3
# 23fbba2dbcf2fd8e), which is this catalog entry. It travels zipped, so
# data/overrides.json marks it unzip. It goes straight into the game, past
# its launcher. It opens no network connection of its own.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "ConkerBFDReloaded";
  # What the port writes on its own first run (1.4.12), seeded whole: this
  # frontend aborts on a graphics.json holding wm_option alone.
  graphicsDefaults = pkgs.writeText "conker-graphics.json" (
    builtins.toJSON {
      ambient_occlusion = "On";
      api_option = "Auto";
      ar_option = "Expand";
      conker_detail = "AlwaysHighest";
      conker_screen_filter = "Sharp";
      conker_shading = "Smooth";
      conker_texture_filter = "Smooth";
      conker_upscale_2d = "All";
      depth_of_field = "On";
      developer_mode = false;
      ds_option = 0;
      fur = "Off";
      hpfb_option = "Off";
      hr_option = "Clamp16x9";
      light_glow = "On";
      motion_blur = "On";
      msaa_option = "MSAA4X";
      real_sunlight = "Off";
      reflections = "On";
      res_option = "Auto";
      richer_world = "Off";
      rounded_models = "Off";
      rr_manual_value = 60;
      rr_option = "Display";
      shadows = "On";
      sharp_textures = "Off";
      show_fps = "Off";
      wm_option = "Windowed";
    }
  );
in
helpers.recompPort {
  emulator = gotgPkgs.conkerbfdreloaded;
  bin = "ConkerBFDReloaded";
  inherit dir;
}
// {
  # Its defaults are laid out for this game (twin-stick aiming, its own
  # remaps of N64-style pads in pad_mappings.cpp), so they stand.
  controlDefaults = false;
  # Its launcher menu is silent, and `--seconds N` is upstream's only way
  # past it (main.cpp). It quits after N seconds of play, so N is a year.
  args = [
    "--seconds"
    "31536000"
  ];
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`conker.n64.us.1.0`), where the port
    # keeps the ROM it validated, so its launcher never opens the picker. A
    # copy, because the port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/conker.n64.us.1.0.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/conker.n64.us.1.0.z64"
    fi

    # Full screen as launched; the rest of graphics.json is the player's.
    graphics="$config/graphics.json"
    if ! jq -e 'type == "object"' "$graphics" >/dev/null 2>&1; then
      cp --no-preserve=mode ${graphicsDefaults} "$graphics"
    fi
    jq --arg wm "$([ -n "''${gotg_fullscreen:-}" ] && echo Fullscreen || echo Windowed)" \
      '. + {wm_option: $wm}' "$graphics" >"$graphics.gotg" && mv "$graphics.gotg" "$graphics"
  '';
}
