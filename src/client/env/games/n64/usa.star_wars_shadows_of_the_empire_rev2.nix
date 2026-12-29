# Star Wars: Shadows of the Empire on SotE-Recomp, the N64Recomp/RT64 static recompilation, in place of ares.
#
# SotE-Recomp accepts the USA Rev 2 (v1.2) ROM alone (XXH3 6956d19ef40eaf58,
# SHA-256 e7085e01...), which is this catalog entry; it travels zipped, so
# data/overrides.json marks it unzip. It has no launcher: the ROM is its one
# positional argument and it boots straight into the game. It is not on
# RecompFrontend, so recompControls does not apply; its own pad mapping stands.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  dir = "sote";
  share = "${gotgPkgs.soterecomp}/share/soterecomp";
  # It keeps settings, saves, logs and Sdata/ beside its executable (found
  # through /proc/self/exe), so it runs from a copy in $state, which this starts.
  port = pkgs.writeShellScriptBin "sote_recomp" ''
    exec "$HOME/.config/${dir}/sote_recomp" "$@"
  '';
in
helpers.recompPort {
  emulator = port;
  bin = "sote_recomp";
  inherit dir;
}
// {
  controlDefaults = false;
  args = [ "{target}" ];
  path = [
    pkgs.unzip
    pkgs.jq
    pkgs.diffutils
  ];
  preLaunch = ''
    export HOME="$state"
    run="$state/.config/${dir}"
    mkdir -p "$run"
    cmp -s ${share}/sote_recomp "$run/sote_recomp" ||
      install -m 755 ${share}/sote_recomp "$run/sote_recomp"
    ln -sfn ${share}/textures "$run/textures"
    # Writable: it writes Sdata/controls_bindings.ini and Sdata/UI/fonts.ini.
    # CONTROLS_MODERN.INI is its tuning file, and its presence is what makes
    # the port keep everything beside the executable.
    cp -rn --no-preserve=mode ${share}/Sdata "$run/"
    [ -e "$run/CONTROLS_MODERN.INI" ] ||
      cp --no-preserve=mode ${share}/CONTROLS_MODERN.INI "$run/"

    # Full screen as launched (its "borderless"); the rest is the player's.
    options="$run/sote_options.json"
    jq -e 'type == "object"' "$options" >/dev/null 2>&1 || echo '{}' >"$options"
    jq --argjson fs "$([ -n "''${gotg_fullscreen:-}" ] && echo true || echo false)" \
      '. + {borderless: $fs}' "$options" >"$options.gotg" && mv "$options.gotg" "$options"
  '';
  saves = [ ".config/${dir}/saves/**" ];
  saveSettings = [
    ".config/${dir}/*.json"
    ".config/${dir}/*.INI"
    ".config/${dir}/Sdata/*.ini"
    ".config/${dir}/Sdata/UI/fonts.ini"
  ];
}
