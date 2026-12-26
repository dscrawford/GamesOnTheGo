# Blast Corps on Blast Corps: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA v1.1 ROM alone (XXH3 d30bc8bd3ec41ee4), which is
# this catalog entry. It travels zipped, so data/overrides.json marks it unzip.
{
  pkgs,
  lib,
  helpers,
  gotgPkgs,
  ...
}:
let
  # What the port writes on its own first run (1.1.1). A graphics.json missing
  # any of these aborts it with a json type_error, so it is seeded whole.
  graphicsDefaults = pkgs.writeText "blastcorps-graphics.json" (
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
  emulator = gotgPkgs.blastcorpsrecomp;
  bin = "BlastCorpsRecompiled";
  dir = "BlastCorpsRecompiled";
}
// {
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls "BlastCorpsRecompiled"}
    config="$state/.config/BlastCorpsRecompiled"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`bc.n64.us`), not the mod id `bc`, so the
    # launcher finds it and never opens its picker. A copy, because the port
    # deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/bc.n64.us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bc.n64.us.z64"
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
