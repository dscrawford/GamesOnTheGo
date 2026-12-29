# Bomberman 64: The Second Attack! on BM64U2Recompiled (pommy-recomp), the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the US 2.0 ROM alone (XXH3 af4ed5dd14ce9000, SHA-1
# 66b1fd76...), which is this catalog entry. It travels zipped, so
# data/overrides.json marks it unzip. It is on RecompFrontend, so
# recompControls applies. librecomp's `--game <mod_game_id>` starts the game
# from the stored ROM, so its launcher is never shown.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "bm64u2";
  # What the port writes on its own first run (1.0.0), seeded whole: a
  # graphics.json holding wm_option alone aborts this frontend.
  graphicsDefaults = pkgs.writeText "bm64u2-graphics.json" (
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
      widescreen = "On";
      wm_option = "Windowed";
    }
  );
in
helpers.recompPort {
  emulator = gotgPkgs.bm64u2recomp;
  bin = "BM64U2Recompiled";
  inherit dir;
}
// {
  args = [
    "--game"
    "bm64u2"
  ];
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls dir}
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`bm64u2_us`), so `--game` finds a valid
    # ROM. A copy, because the port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/bm64u2_us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bm64u2_us.z64"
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
