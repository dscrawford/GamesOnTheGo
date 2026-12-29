# Banjo-Tooie on Banjo-Tooie: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (XXH3 00f70de5f2d70ea2), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip. Its
# controls are RecompFrontend's controls.json, so recompControls applies.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "BanjoTooieRecompiled";
  # What the port writes on its own first run (1.0.2), seeded whole: a
  # graphics.json holding wm_option alone aborts this frontend.
  graphicsDefaults = pkgs.writeText "banjotooie-graphics.json" (
    builtins.toJSON {
      api_option = "Auto";
      ar_option = "Expand";
      bt_char_seam_bleed = true;
      bt_improved_shadows = true;
      bt_shadow_blur = true;
      bt_sky_seams = true;
      bt_smooth_faces = true;
      bt_tex_seams = true;
      bt_upscale_2d = false;
      developer_mode = false;
      ds_option = 0;
      hpfb_option = "Off";
      hr_option = "Clamp16x9";
      msaa_option = "MSAA2X";
      res_option = "Auto";
      rr_manual_value = 60;
      rr_option = "Display";
      wm_option = "Windowed";
    }
  );
in
helpers.recompPort {
  emulator = gotgPkgs.banjotooierecomp;
  bin = "BanjoTooieRecompiled";
  inherit dir;
}
// {
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls dir}
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`bt.n64.us.1.0`), not the mod id `bt`, so
    # the launcher finds it and never opens its picker. A copy, because the
    # port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/bt.n64.us.1.0.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bt.n64.us.1.0.z64"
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
