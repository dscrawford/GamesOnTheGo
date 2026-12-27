# Snowboard Kids on Snowboard Kids: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM (XXH3 f384619787b78d4b), which is this catalog
# entry, zipped, so data/overrides.json marks it unzip. Its controls are
# RecompFrontend's controls.json, so recompControls applies.
#
# Unlike its siblings it starts without a press on the launcher: upstream's
# own restart path (src/main/game_regions.cpp) relaunches itself with
# --resume-game=<game_id>, and the launcher starts that game as soon as it is
# up.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  # What the port writes on its own first run (1.0.10), seeded whole: a
  # graphics.json holding wm_option alone aborts this frontend.
  graphicsDefaults = pkgs.writeText "sbk-graphics.json" (
    builtins.toJSON {
      api_option = "Auto";
      ar_option = "Expand";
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
  emulator = gotgPkgs.snowboardkidsrecomp;
  bin = "SnowboardKidsRecompiled";
  dir = "SnowboardKidsRecompiled";
}
// {
  args = [ "--resume-game=snowboardkids.n64.us" ];
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls "SnowboardKidsRecompiled"}
    config="$state/.config/SnowboardKidsRecompiled"
    mkdir -p "$config/mods"

    # Named after upstream's game_id, not the mod id `snowboardkids`, so the
    # launcher finds it. A copy, because the port deletes a stored ROM whose
    # hash does not match.
    if [ ! -f "$config/snowboardkids.n64.us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/snowboardkids.n64.us.z64"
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
