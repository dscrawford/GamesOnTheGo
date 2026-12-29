# Jet Force Gemini on Jet Force Gemini: Recompiled, the N64Recomp/RT64 static recompilation, in place of ares.
#
# It accepts the US ROM alone (SHA-1 493ced9008dbe932d6e91179b68e8630cf23a023),
# which is this catalog entry; it travels zipped, so data/overrides.json marks
# it unzip. `--rom <rom> --skip-launcher` hands it the ROM and skips its
# launcher. It keeps everything beside its executable, so the package runs it
# from a copy in its folder under $state (JFG_GAME_DIR). Its update check
# (curl to GitHub) is switched off in jfg_launcher.txt at every launch.
{
  helpers,
  gotgPkgs,
  pkgs,
  ...
}:
let
  # Its game folder: the binary's copy, settings, saves and logs.
  dir = "JetForceGeminiRecompiled";
  base = helpers.recompPort {
    emulator = gotgPkgs.jetforcegeminirecomp;
    bin = "JetForceGeminiRecompiled";
    inherit dir;
  };
  # No network by itself: no update check, no asking GitHub for the HD pack.
  # --rom wins over rom=, and skip_launcher is the flag's job.
  launcherSettings = pkgs.writeText "jfg_launcher.txt" ''
    check_for_updates=0
    rom=
    skip_launcher=0
    show_official_pack=0
  '';
in
base
// {
  # Its controls.json is its own format, not RecompFrontend's; every pad
  # drives player 1 with its own mapping.
  controlDefaults = false;
  args = [
    "--rom"
    "{target}"
    "--skip-launcher"
  ];
  env = {
    HOME = "{state}";
    JFG_GAME_DIR = "{state}/.config/${dir}";
  };
  path = base.path ++ [ pkgs.jq ];
  # It has no window-mode flag; graphics.json's wm_option decides, so the
  # launch sets it. Without a saved language it opens on a language question
  # before the game, so English is saved unless the player picked one.
  preLaunch = ''
    config="$state/.config/${dir}"
    mkdir -p "$config"
    target="$(realpath "$target")"
    cp --no-preserve=mode ${launcherSettings} "$config/jfg_launcher.txt"
    if ! grep -q '^language=' "$config/jfg_language.txt" 2>/dev/null; then
      printf 'language=\n' >"$config/jfg_language.txt"
    fi
    graphics="$config/graphics.json"
    if ! jq -e 'type == "object"' "$graphics" >/dev/null 2>&1; then
      echo '{"_config_version": 5}' >"$graphics"
    fi
    jq --arg wm "$([ -n "''${gotg_fullscreen:-}" ] && echo Fullscreen || echo Windowed)" \
      '. + {wm_option: $wm}' "$graphics" >"$graphics.gotg" && mv "$graphics.gotg" "$graphics"
  '';
  saves = [
    ".config/${dir}/saves/**"
    ".config/${dir}/mod_config/**"
  ];
  saveSettings = [
    ".config/${dir}/*.json"
    ".config/${dir}/jfg_port_options.txt"
    ".config/${dir}/jfg_profile.txt"
    ".config/${dir}/jfg_language.txt"
  ];
}
