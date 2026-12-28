# Harvest Moon 64 on Harvest Moon 64: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
# CI dry run (#465): a port-only change. Not for merging.
#
# The port accepts the USA ROM alone (XXH3 68b2c3755c527305), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip.
# Its controls are RecompFrontend's controls.json, so recompControls applies.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  # What the port writes on its own first run (1.2.3), seeded whole so the
  # first launch already has the window mode asked for.
  graphicsDefaults = pkgs.writeText "hm64-graphics.json" (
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
  emulator = gotgPkgs.hm64recomp;
  bin = "HarvestMoon64Recompiled";
  dir = "HarvestMoon64Recompiled";
}
// {
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls "HarvestMoon64Recompiled"}
    config="$state/.config/HarvestMoon64Recompiled"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`harvest_moon_64`), not the mod id
    # `hm64`, so the launcher finds it and never opens its picker. A copy,
    # because the port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/harvest_moon_64.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/harvest_moon_64.z64"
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
