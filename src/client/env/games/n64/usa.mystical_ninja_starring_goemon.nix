# Mystical Ninja Starring Goemon on Goemon 64: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (XXH3 db1bc7ee0e6beba1), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "Goemon64Recompiled";
  # What the port writes on its own first run (v0.2.0-dev), seeded whole so
  # only wm_option is ours; a partial file aborted Blast Corps' port.
  graphicsDefaults = pkgs.writeText "goemon64-graphics.json" (
    builtins.toJSON {
      api_option = "Auto";
      ar_option = "Expand";
      developer_mode = false;
      ds_option = 1;
      hpfb_option = "Auto";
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
  emulator = gotgPkgs.goemon64recomp;
  bin = "Goemon64Recompiled";
  inherit dir;
}
// {
  # Its controls.json is the older Zelda64Recomp shape, not the RecompFrontend
  # profiles recompControls writes, so the port's own default mapping stands.
  controlDefaults = false;
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`mnsg.us`), not the mod id `mnsg`, so the
    # launcher finds it and never opens its picker. A copy, because the port
    # deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/mnsg.us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/mnsg.us.z64"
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
