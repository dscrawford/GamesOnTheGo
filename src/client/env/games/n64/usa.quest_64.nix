# Quest 64 on Quest64Tale Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# The port accepts the USA ROM alone (XXH3 35335bf69fc6515c), which is this
# catalog entry. It travels zipped, so data/overrides.json marks it unzip. It
# keeps the older Zelda64Recomp controls.json (keyboard/controller maps per
# binding profile), not RecompFrontend's, so recompControls does not apply and
# the port writes its own defaults. It opens on its launcher with Start Game
# focused; upstream ignores argv and has no autostart, so the launch presses
# it (mods/recomp-launcher-autostart.c).
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "Quest64Recompiled";
  port = helpers.recompPort {
    emulator = gotgPkgs.quest64recomp;
    bin = "Quest64Recompiled";
    inherit dir;
  };
  autostart = import ../../mods/recomp-launcher-autostart.nix { inherit pkgs; };
in
port
// {
  controlDefaults = false;
  # NEW GAME, LOAD and DELETE sit in a row, so QA's 0.4 s stick wiggle (left,
  # then right) left the cursor on LOAD every cycle, and with no save its A
  # never started a game. A zero hold sends the wiggle as one burst that the
  # game reads as centred.
  qaStickHold = 0;
  # Its pak storage keeps a header beside the settings, outside saves/.
  saves = port.saves ++ [ ".config/${dir}/*.sav" ];
  path = [
    pkgs.unzip
    pkgs.jq
  ];
  preLaunch = ''
    export HOME="$state"
    config="$state/.config/${dir}"
    mkdir -p "$config/mods"

    # Named after upstream's game_id (`quest64_us`), not the mod id `qs64`, so
    # the launcher finds it and never opens its picker. A copy, because the
    # port deletes a stored ROM whose hash does not match.
    if [ ! -f "$config/quest64_us.z64" ]; then
      echo "first run: handing the port its copy of the ROM" >&2
      cp -f "$target" "$config/quest64_us.z64"
    fi

    # Full screen as launched; this port fills any other missing key with its
    # default, so the rest of graphics.json is the player's.
    graphics="$config/graphics.json"
    if ! jq -e 'type == "object"' "$graphics" >/dev/null 2>&1; then
      echo '{}' >"$graphics"
    fi
    jq --arg wm "$([ -n "''${gotg_fullscreen:-}" ] && echo Fullscreen || echo Windowed)" \
      '. + {wm_option: $wm}' "$graphics" >"$graphics.gotg" && mv "$graphics.gotg" "$graphics"
    export LD_PRELOAD="${autostart}/lib/libgotg-autostart.so''${LD_PRELOAD:+:$LD_PRELOAD}"
  '';
}
