# Hybrid Heaven on Hybrid Heaven: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the retail USA ROM alone (sha1 16dbc216..., XXH3
# 0f6a72f2c36a216d), which is this catalog entry. It travels zipped, so
# data/overrides.json marks it unzip.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "HybridHeavenRecompiled";
  port = helpers.recompPort {
    emulator = gotgPkgs.hybridheavenrecomp;
    bin = "HybridHeavenRecompiled";
    inherit dir;
  };
in
port
// {
  # Its controls.json is the older Zelda64Recomp shape (from Goemon64Recomp),
  # not the RecompFrontend profiles recompControls writes, and its defaults are
  # laid out for this game (the D-pad drives the C-buttons), so they stand.
  controlDefaults = false;
  # Upstream's own switch past its launcher, straight into the game; it needs
  # the stored ROM the preLaunch puts in place. Settings stay on Esc / Back.
  env = port.env // {
    HH_AUTOSTART = "1";
  };
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`hybridheaven.us`), where the port keeps
    # the ROM it validated. A copy, because the port deletes a stored ROM whose
    # hash does not match.
    if [ ! -f "$config/hybridheaven.us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/hybridheaven.us.z64"
    fi

    # Full screen as launched. The port fills in any graphics key left out
    # (from_or_default), so a file holding only this one is enough.
    graphics="$config/graphics.json"
    jq -e 'type == "object"' "$graphics" >/dev/null 2>&1 || echo '{}' >"$graphics"
    jq --arg wm "$([ -n "''${gotg_fullscreen:-}" ] && echo Fullscreen || echo Windowed)" \
      '. + {wm_option: $wm}' "$graphics" >"$graphics.gotg" && mv "$graphics.gotg" "$graphics"
  '';
}
