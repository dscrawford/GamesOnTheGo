# Bomberman Hero on BMHeroRecompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (XXH3 89134c0e1f16e0f8), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip.
# Unlike its sibling BM64Recompiled it is on RecompFrontend (a fork of Banjo:
# Recompiled), so recompControls applies. It opens on its launcher with Start
# Game focused: upstream ignores argv and has no autostart, so one press of A
# starts the game.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "BMHeroRecompiled";
  # What the port writes on its own first run (0.7.1), seeded whole: a
  # graphics.json holding wm_option alone aborts this frontend.
  graphicsDefaults = pkgs.writeText "bmhero-graphics.json" (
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
  emulator = gotgPkgs.bmherorecomp;
  bin = "BMHeroRecompiled";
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

    # Named after upstream's game_id (`bmhero`), so the launcher finds it and
    # never opens its picker. A copy, because the port deletes a stored ROM
    # whose hash does not match.
    if [ ! -f "$config/bmhero.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bmhero.z64"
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
