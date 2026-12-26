# Pikmin 2 on Open Nectar, the native port off the pikmin2 decomp (GX on
# OpenGL), not Dolphin. Its launcher installs Pikmin 2 only from its window, so
# dolphin-tool extracts the disc's files: the same tree, NKit included.
{
  pkgs,
  gotgPkgs,
  ...
}:
let
  port = gotgPkgs.open-nectar;
in
{
  emulator = port;
  # The USA build; pikmin2_pc is the European one.
  bin = "pikmin2_pc-usa";
  nativePort = true;
  # Settings are in-game, on F1.
  configurable = false;
  isolate = true;
  args = [ ];

  path = [ pkgs.dolphin-emu ];

  # Re-extracted when the port moves, staged beside assets/ so a failed run
  # leaves nothing the next launch trusts; the stamp is written only after it.
  preLaunch = ''
    assets="''${state:?}/assets"
    partial="$state/assets.partial"
    stamp="$assets/.gotg-open-nectar"
    if [ "$(cat "$stamp" 2>/dev/null)" != ${port.version} ]; then
      echo "first run: extracting Pikmin 2 from $target (about 1 GB, once per release)" >&2
      rm -rf "''${assets:?}" "''${partial:?}"
      # What upstream's installer checks for before it accepts a disc.
      if ! dolphin-tool extract -q -i "$target" -o "$partial" \
        || [ ! -d "$partial/files/user" ] \
        || [ ! -f "$partial/files/AudioRes/Conductor.arc" ] \
        || [ ! -f "$partial/files/message/font_foreign.szs" ]; then
        rm -rf "''${partial:?}"
        echo "gotg: could not extract Pikmin 2 from $target; nothing was kept, the next launch tries again" >&2
        exit 1
      fi
      # `gotg uninstall` removes a tree carrying this; saves never do.
      touch "$partial/files/.gotg-derived"
      mv "$partial/files" "$assets"
      rm -rf "''${partial:?}"
      echo ${port.version} >"$stamp"
    fi

    # Pikmin 1's reasons (usa.pikmin_rev1.nix): its GLX visual hunt fails
    # under Xwayland on NVIDIA, and on Wayland it stalls before a window.
    export SDL_VIDEODRIVER=x11
    export SDL_VIDEO_X11_FORCE_EGL=1
    # Its card goes beside the binary, the store, unless told otherwise; this
    # state is Pikmin 2's alone, so Pikmin 1's card is never in reach.
    export NECTAR_SAVE_DIR="$state/save"
    # Discord rich presence, over Discord's local socket.
    export OPEN_NECTAR_NO_DISCORD=1

    # Full screen is a settings-file key, not a flag: 2 is borderless, which
    # fills the screen without a mode change, 0 a window. The rest is the player's.
    conf="$state/pikmin_settings.conf"
    mode=0
    [ -z "''${gotg_fullscreen:-}" ] || mode=2
    if grep -q '^displayMode *=' "$conf" 2>/dev/null; then
      sed -i "s/^displayMode *=.*/displayMode = $mode/" "$conf"
    else
      echo "displayMode = $mode" >>"$conf"
    fi

    # It resolves assets/ relative to here.
    cd "$state"
  '';

  saves = [
    "save/**"
    "pikmin_settings.conf"
    "pikmin2_achievements.txt"
  ];
  saveExcludes = [
    "assets/**"
    "assets.partial/**"
    "save/shaders/**"
    "save/shader_cache/**"
    "shader_cache/**"
    "**/*.shadercache"
  ];
}
