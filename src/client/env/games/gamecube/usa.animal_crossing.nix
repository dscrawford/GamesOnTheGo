# Animal Crossing on Nookery 1.0 (native, reads the RVZ). 1.0 writes a GCI
# 0.9.3 misreads, so its data lives in nookery/, copied once from acgc/save,
# which stays as the 0.9.3 copy; a 0.9.3 machine refuses the new bundle.
{
  pkgs,
  gotgPkgs,
  helpers,
  ...
}:
let
  port = gotgPkgs.nookery;
in
{
  emulator = port;
  bin = "nookery";
  # `gotg play <id> emulate` is the way back to Dolphin.
  nativePort = true;
  # Settings are the in-game menus; there is no separate program to open.
  configurable = false;
  isolate = true;
  # Never the prelaunch menu: --disc goes straight to the game.
  args = [
    "--user-dir"
    "{state}/nookery"
    "--disc"
    "{target}"
  ];

  # The HD texture pack is a mod release on the server: a zip that travels
  # beside the RVZ (`/Games/gamecube/mods/usa.animal_crossing/<release>/`).
  recipes = helpers.discBundleRecipe [ "*.zip" ];

  path = [
    pkgs.jq
    pkgs.unzip
  ];

  preLaunch = ''
    data="$state/nookery"
    old="$state/acgc"
    mkdir -p "$data"

    # Once, while 1.0 has no town: copied, never over what 1.0 wrote.
    if [ -d "$old/save" ] && [ -z "$(find "$data/save/card_a" -name "*.gci" -print -quit 2>/dev/null)" ]; then
      echo "first 1.0 run: copying the 0.9.3 saves to nookery/save; acgc/save is kept as it was" >&2
      mkdir -p "$data/save"
      cp -rn "$old/save/." "$data/save/"
      # 1.0 imports these once, while it has no input.json or config.json.
      for f in keybindings.ini settings.ini; do
        [ ! -f "$old/$f" ] || cp -n "$old/$f" "$data/$f"
      done
      if [ -d "$old/texture_pack" ] && [ ! -e "$data/texture_pack" ]; then
        mv "$old/texture_pack" "$data/texture_pack"
      fi
    fi

    # 0.9.3's 1.4GB ISO and its Wine prefix; nothing 1.0 reads.
    rm -rf "$old/rom" "$state/prefix"

    # A folder of its own, so a player's own textures stay. Newest release wins:
    # a top-up adds one beside the last and removes none.
    hd="$data/texture_pack/gotg-hd"
    hd_stamp="$data/.gotg-hd-pack"
    hd_zip=""
    if [ -d "$install/extras" ]; then
      hd_zip="$(find "$install/extras" -maxdepth 1 -type f -name '*.zip' | sort -V | tail -n 1)"
    fi
    if [ -n "$hd_zip" ]; then
      hd_want="$(basename "$hd_zip") $(stat -c %s "$hd_zip")"
      if [ "$(cat "$hd_stamp" 2>/dev/null)" != "$hd_want" ] || [ ! -d "$hd" ]; then
        echo "unpacking the HD texture pack $(basename "$hd_zip"), once" >&2
        rm -rf "$hd" "$hd.new" "$hd_stamp"
        mkdir -p "$hd.new"
        if unzip -q -o "$hd_zip" -d "$hd.new"; then
          mv "$hd.new" "$hd"
          printf '%s' "$hd_want" >"$hd_stamp"
        else
          rm -rf "$hd.new"
          echo "could not unpack $hd_zip; playing with the original textures" >&2
        fi
      fi
    elif [ -e "$hd_stamp" ]; then
      rm -rf "$hd" "$hd_stamp"
    fi

    # Full screen follows the launch; the rest of config.json is the player's.
    # Background input is already on when gotg play exported
    # SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS (danstick.sh), and asking aurora for
    # it then is fatal: SDL refuses a hint its environment overrides, and
    # aurora aborts with "Error initializing window" (usa.mario_party_4_rev1.pc.nix).
    config="$data/config.json"
    mode="$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)"
    bg="$([ -z "''${SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS+set}" ] && echo true || echo false)"
    if [ -f "$config" ] && jq -e 'type == "object"' "$config" >/dev/null 2>&1; then
      jq --argjson m "$mode" --argjson bg "$bg" \
        '.["video.windowMode"] = $m | .["input.allowBackgroundInput"] = $bg' "$config" >"$config.gotg" &&
        mv "$config.gotg" "$config"
    elif [ ! -e "$config" ]; then
      printf '{"video.windowMode": %s, "input.allowBackgroundInput": %s}\n' "$mode" "$bg" >"$config"
    fi
  '';

  # acgc/save: the 0.9.3 copy, so a bundle pushed before 1.0 still extracts.
  saves = [
    "nookery/save/**"
    "acgc/save/**"
  ];
  saveSettings = [
    "nookery/input.json"
    "acgc/keybindings.ini"
  ];
  saveExcludes = [
    "nookery/texture_pack/**"
    "nookery/nes_roms/**"
    "acgc/rom/**"
    "acgc/nes_roms/**"
    "acgc/texture_pack/**"
  ];
}
