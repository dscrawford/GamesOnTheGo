# Pokémon Colosseum on the native port Orre Launcher builds (pkgs/colo-port),
# off the pkmn-colosseum decomp, not Dolphin. It reads only an ISO/GCM, so an
# RVZ install is converted to one under {state}/assets on the first launch.
{
  pkgs,
  gotgPkgs,
  ...
}:
let
  port = gotgPkgs.colo-port;
in
{
  emulator = port;
  bin = "colosseum";
  nativePort = true;
  configurable = false;
  isolate = true;
  # SDL2's own controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  # The disc is COLO_DISC, set below once it is an ISO.
  args = [ ];

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    assets="''${state:?}/assets"
    disc="$target"
    case "$target" in
      *.iso | *.ISO | *.gcm | *.GCM) ;;
      *)
        # Converted again when the install changes; a failed one keeps nothing.
        disc="$assets/GC6E01.iso"
        stamp="$assets/.gotg-disc"
        want="$(stat -c '%s %Y' "$target") $target"
        if [ "$(cat "$stamp" 2>/dev/null)" != "$want" ]; then
          echo "first run: converting $target to an ISO the port can read (about 650 MB, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves never do.
          touch "$assets/.gotg-derived"
          if ! dolphin-tool convert -f iso -i "$target" -o "$disc.part" || ! mv "$disc.part" "$disc"; then
            rm -rf "''${assets:?}"
            echo "gotg: could not convert $target (see the reason above); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          echo "$want" >"$stamp"
        fi
        ;;
    esac
    export COLO_DISC="$disc"

    # run.sh's defaults, with every cache and report under {state}: the
    # renderer's and the crash reports' would be in ~/.cache and ~/.local/state.
    export SMS_GX_BACKEND="''${SMS_GX_BACKEND:-vulkan}" SMS_GX_SCALE="''${SMS_GX_SCALE:-4}"
    export COLO_FPS="''${COLO_FPS:-60}" COLO_WIDESCREEN="''${COLO_WIDESCREEN:-auto}"
    export SMS_ANISO="''${SMS_ANISO:-16}" SMS_TEXTURE_PACK_MB=3000
    export SMS_GX_SHADER_CACHE="$assets/cache/gx-programs.bin" SMS_TEXTURE_PACK_CACHE="$assets/cache/texture-mips"
    export XDG_CACHE_HOME="$assets/cache" XDG_STATE_HOME="$state/logs"
    export SDL_ENABLE_SCREEN_KEYBOARD=0
    SMS_FULLSCREEN=0
    [ -z "''${gotg_fullscreen:-}" ] || SMS_FULLSCREEN=1
    export SMS_FULLSCREEN
    mkdir -p "$assets/cache" "$state/run"
    touch "$assets/.gotg-derived"
    # It reads bindings.txt and mods/ (textures, hdtext.bin) from here.
    cd "$state/run"
  '';

  # The memory cards (card-a, card-a-2 ..., card-slot) under XDG_DATA_HOME.
  saves = [ "data/colo-port/**" ];
  saveExcludes = [
    "data/colo-port/music/**"
    "data/colo-port/xd/**"
  ];
}
