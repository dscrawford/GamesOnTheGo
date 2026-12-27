# Super Mario Strikers on Strikers, the native port off the smstrikers decomp
# (aurora: GX on Vulkan, SDL3 pads), not Dolphin. It cannot read RVZ, so the
# first launch converts the disc to a GCZ, which it reads.
{ pkgs, gotgPkgs, ... }:
let
  # Its SDL plays through ALSA alone, which reaches a PipeWire or PulseAudio
  # desktop only through the pulse plugin. A name of its own: a desktop's
  # /etc/alsa/conf.d loads later and points `default` back at a pipewire
  # plugin that ALSA_PLUGIN_DIR below no longer finds, which is silence.
  asound = pkgs.writeText "strikers-asound.conf" ''
    pcm.gotg_pulse { type pulse }
    ctl.gotg_pulse { type pulse }
  '';
in
{
  emulator = gotgPkgs.strikers;
  bin = "strikers";
  nativePort = true;
  configurable = false;
  isolate = true;
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  # Configured through STRIKERS_* variables only; it takes no options.
  args = [ ];

  path = [ pkgs.dolphin-emu ];

  preLaunch = ''
    user="''${state:?}/user"
    assets="$state/assets"
    disc="$assets/disc.gcz"
    mkdir -p "$user" "$assets"
    # `gotg uninstall` removes a tree carrying the marker; saves never take it.
    touch "$assets/.gotg-derived"

    if [ "$(head -c 3 "$target")" = RVZ ]; then
      want="$(stat -c '%s %Y' "$target")"
      if [ "$(cat "$disc.stamp" 2>/dev/null)" != "$want" ]; then
        echo "first run: converting $target to GCZ for Strikers (about 450 MB, only this once)" >&2
        rm -f "''${disc:?}" "$disc.stamp" "$disc.part"
        if ! dolphin-tool convert -f gcz -b 32768 -i "$target" -o "$disc.part"; then
          rm -f "''${disc:?}.part"
          echo "could not convert $target for Strikers" >&2
          exit 1
        fi
        mv "$disc.part" "$disc"
        echo "$want" >"$disc.stamp"
      fi
      export STRIKERS_DATA="$disc"
    else
      export STRIKERS_DATA="$target"
    fi

    # Without this it reads and rewrites strikers.ini beside the binary, in
    # the store. Seeded once; past that the file is the player's.
    export STRIKERS_CONFIG="$user/strikers.ini"
    if [ ! -f "$STRIKERS_CONFIG" ]; then
      # Off unless the player turns them on: a UPnP request to the router at
      # every launch (and STUN when hosting), and Discord rich presence.
      printf '%s\n' "online_public = 0" "discord = 0" >"$STRIKERS_CONFIG"
    fi
    export STRIKERS_USER_DIR="$user" STRIKERS_CACHE_DIR="$assets/cache"
    STRIKERS_FULLSCREEN=0
    [ -z "''${gotg_fullscreen:-}" ] || STRIKERS_FULLSCREEN=1
    export STRIKERS_FULLSCREEN

    export SDL_AUDIO_DRIVER=alsa SDL_AUDIODRIVER=alsa
    if [ -n "''${PULSE_SERVER:-}" ] || [ -S "''${XDG_RUNTIME_DIR:-/nonexistent}/pulse/native" ]; then
      export ALSA_PLUGIN_DIR=${pkgs.alsa-plugins}/lib/alsa-lib
      export ALSA_CONFIG_PATH=${pkgs.alsa-lib}/share/alsa/alsa.conf:${asound}
      export SDL_AUDIO_ALSA_DEFAULT_DEVICE=gotg_pulse
    fi
  '';

  saves = [ "user/**" ];
  # Texture packs, dumps and desync reports stay on the machine.
  saveExcludes = [
    "user/mods/**"
    "user/texture_dumps/**"
    "user/desync/**"
    "user/*.tmp"
  ];
}
