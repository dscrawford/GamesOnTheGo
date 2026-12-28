# Mega Man 64 on Mega Man 64: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA 1.0 ROM alone (XXH3 0c74c7489d01643b), which is
# this catalog entry. It travels zipped, so data/overrides.json marks it unzip.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "MegaMan64Recompiled";
  # What the port writes on its own first run (0.9.1), seeded whole so the
  # first launch already has the window mode asked for.
  graphicsDefaults = pkgs.writeText "megaman64-graphics.json" (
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
  emulator = gotgPkgs.megaman64recomp;
  bin = "MegaMan64Recompiled";
  inherit dir;
}
// {
  # Its controls.json is the older Zelda64Recomp shape, not the RecompFrontend
  # profiles recompControls writes, and its defaults are laid out for this
  # game (Z on LB, R on RB), so the port's own mapping stands.
  controlDefaults = false;
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`megaman.n64.us.1.0`), not the mod id
    # `mm`, so the launcher finds it and never opens its picker. A copy,
    # because the port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/megaman.n64.us.1.0.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/megaman.n64.us.1.0.z64"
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
