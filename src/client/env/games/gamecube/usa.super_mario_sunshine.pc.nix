# Super Mario Sunshine on sms-pc-port, the native port off the GMSE01 decomp
# (SMS Launcher's game, without the launcher), not Dolphin: 60 fps, widescreen.
# Upstream publishes no binary, so the first launch compiles it here, like
# sm64coopdx, and converts the RVZ to the ISO it reads; both are derived data.
{
  pkgs,
  gotgPkgs,
  ...
}:
let
  builder = gotgPkgs.sms-pc-port;
  # Keyed by the builder, whose hash covers the source and the toolchain: a
  # nixpkgs bump under an old binary is a loader that no longer matches.
  key = builtins.baseNameOf builder;
  launcher = pkgs.writeShellApplication {
    name = "gotg-sms";
    text = ''
      exec "''${GOTG_SMS_PORT:?}/sms" "$@"
    '';
  };
in
{
  emulator = launcher;
  bin = "gotg-sms";
  nativePort = true;
  configurable = false;
  isolate = true;
  # SDL2's controller database: a clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  args = [ "{state}/assets/disc.iso" ];
  env = {
    # Off where the port has a switch; it has no updater or telemetry.
    SMS_MULTIPLAYER = "0";
    SMS_PRESENCE = "0";
    SMS_SETTINGS = "{state}/settings.txt";
    SMS_BINDINGS = "{state}/bindings.txt";
    # Its shader cache, else ~/.cache: isolate moves only config and data.
    XDG_CACHE_HOME = "{state}/cache";
  };

  path = [
    builder
    pkgs.dolphin-emu
  ];

  # Each step works in a scratch name and is renamed only when it succeeded,
  # so a failed one leaves nothing the next launch trusts.
  preLaunch = ''
    assets="''${state:?}/assets"
    mkdir -p "$assets"
    # `gotg uninstall` removes a tree carrying this; saves never do.
    touch "$assets/.gotg-derived"

    port="$assets/port"
    if [ "$(cat "$port/.gotg-sms" 2>/dev/null)" != ${key} ]; then
      echo "first run: compiling Super Mario Sunshine (sms-pc-port ${builder.version}): several minutes, once per release" >&2
      rm -rf "''${port:?}" "''${port:?}.new"
      if ! gotg-build-sms "$port.new"; then
        rm -rf "''${port:?}.new"
        echo "gotg: could not compile sms-pc-port (see above); nothing was kept, the next launch tries again" >&2
        exit 1
      fi
      echo ${key} >"$port.new/.gotg-sms"
      mv "$port.new" "$port"
    fi

    # The port reads ISO, GCM and CISO, not the RVZ the library keeps.
    disc="$assets/disc.iso"
    want="$(stat -Lc '%s %Y' "$target") $target"
    if [ "$(cat "$disc.gotg" 2>/dev/null)" != "$want" ] || [ ! -f "$disc" ]; then
      echo "first run: converting $target to ISO" >&2
      rm -f "''${disc:?}" "''${disc:?}.new" "''${disc:?}.gotg"
      if ! dolphin-tool convert -f iso -i "$target" -o "$disc.new"; then
        rm -f "''${disc:?}.new"
        echo "gotg: could not convert $target; nothing was kept, the next launch tries again" >&2
        exit 1
      fi
      mv "$disc.new" "$disc"
      echo "$want" >"$disc.gotg"
    fi

    export GOTG_SMS_PORT="$port"
    export SMS_RADAR_DIR="$port/assets/maps"
    [ -f "$state/settings.txt" ] || cp "$port/settings.txt" "$state/settings.txt"
    [ -f "$state/bindings.txt" ] || cp "$port/bindings.txt" "$state/bindings.txt"
    chmod u+w "$state/settings.txt" "$state/bindings.txt"
    if [ -n "''${gotg_fullscreen:-}" ]; then export SMS_FULLSCREEN=1; else export SMS_FULLSCREEN=0; fi
    cd "$state"
  '';

  # Its own card files (not Dolphin's GCI), HUD layout and save states.
  saves = [ "data/sms-port/**" ];
  saveSettings = [
    "settings.txt"
    "bindings.txt"
  ];
  saveExcludes = [ "data/sms-port/mods/**" ];
}
