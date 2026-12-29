# Mario Golf on Mario Golf: Recompiled, n64hub's AI-written N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (the 32 MiB cartridge, SHA-1 e2c4e7a9...,
# XXH3 c44360a904011b02), which is this catalog entry. It travels zipped, so
# data/overrides.json marks it unzip.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "MarioGolfRecompiled";
  # What the port writes on its own first run (0.1.81), seeded whole: a
  # graphics.json holding wm_option alone aborts this frontend.
  graphicsDefaults = pkgs.writeText "mariogolf-graphics.json" (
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
  port = helpers.recompPort {
    emulator = gotgPkgs.mariogolfrecomp;
    bin = "MarioGolfRecompiled";
    inherit dir;
  };
in
port
// {
  # Upstream's switch past its launcher (src/main/main.cpp): Start Game on the
  # first frame, from the stored ROM. Settings stay on Esc / Back.
  args = [ "--boot" ];
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    ${helpers.recompControls dir}
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`mariogolf64.n64.us.1.0`), which --boot needs.
    # A copy, because the port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/mariogolf64.n64.us.1.0.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/mariogolf64.n64.us.1.0.z64"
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
