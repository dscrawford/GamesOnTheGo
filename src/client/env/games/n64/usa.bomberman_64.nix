# Bomberman 64 on BM64Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (XXH3 c4c0b74bbb696426), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip.
#
# It is on the older Zelda64Recomp template, whose controls.json is
# {keyboard, controller} rather than RecompFrontend's version 3, so
# recompControls' file would be ignored. Its own defaults already are GOTG's
# mapping (LB/RB as L/R, both triggers as Z, right stick as C), so the
# overlay's reset just removes the file and the port writes its defaults back.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  # What the port writes on its own first run (1.0.0), seeded whole so the
  # first launch already has the window mode asked for.
  graphicsDefaults = pkgs.writeText "bm64-graphics.json" (
    builtins.toJSON {
      api_option = "Auto";
      ar_option = "Original";
      developer_mode = true;
      ds_option = 1;
      hpfb_option = "Auto";
      hr_option = "Clamp16x9";
      msaa_option = "MSAA2X";
      res_option = "Auto";
      rr_manual_value = 60;
      rr_option = "Manual";
      wm_option = "Windowed";
    }
  );
in
helpers.recompPort {
  emulator = gotgPkgs.bm64recomp;
  bin = "BM64Recompiled";
  dir = "BM64Recompiled";
}
// {
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/BM64Recompiled"
    mkdir -p "$config/mods"
    if [ -n "''${GOTG_CONTROL_DEFAULTS:-}" ]; then
      rm -f "''${state:?}/.config/BM64Recompiled/controls.json"
    fi

    # Named after upstream's game_id (`bm64_us`), not the mod id `bm64`, so
    # the launcher finds it and never opens its picker. A copy, because the
    # port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/bm64_us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/bm64_us.z64"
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
