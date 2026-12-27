# F-Zero GX on fzero-gx-pc, the native port off the fzero-gx-decomp matching
# decomp (aurora: GX on Vulkan, SDL3 pads), not Dolphin. Given the RVZ, its
# first start unpacks it and rewrites the files into the folder it reads.
{ gotgPkgs, ... }:
let
  port = gotgPkgs.fzero-gx-pc;
in
{
  emulator = port;
  bin = "fzgx";
  nativePort = true;
  # Settings are in-game, on F1.
  configurable = false;
  isolate = true;
  # The decomp ports' identity: every clone is a pad SDL's database knows.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Prepared only while assets/disc is missing or of an older format; the port
  # builds it in disc.new and renames it into place after it succeeds.
  args = [ "{target}" ];

  preLaunch = ''
    assets="''${state:?}/assets"
    stamp="$assets/.gotg-fzero-gx-pc"
    mkdir -p "$assets"
    # `gotg uninstall` removes a tree carrying the marker; saves never take it.
    touch "$assets/.gotg-derived"
    # A new release prepares the files again rather than trust an old tree.
    if [ "$(cat "$stamp" 2>/dev/null)" != ${port.version} ]; then
      rm -rf "''${assets:?}/disc" "$assets/disc.new" "$assets/disc.old" "$assets/disc.unpacked.iso"
      echo ${port.version} >"$stamp"
    fi
    [ -e "$assets/disc/port/format" ] ||
      echo "first run: preparing F-Zero GX from $target (about 1.6 GB, a minute or two, once per release)" >&2
    export FZGX_DISC="$assets/disc"
    # The memory cards, GCI folders (card_a, card_b); settings, controls, mods
    # and the Dawn caches go to XDG_DATA_HOME/fzgx, which isolate moves under state.
    export FZGX_SAVES="$state/saves"

    # Full screen as launched; the rest of settings.txt is the player's.
    conf="$XDG_DATA_HOME/fzgx/settings.txt"
    mkdir -p "''${conf%/*}"
    fs=0
    [ -z "''${gotg_fullscreen:-}" ] || fs=1
    if grep -q '^fullscreen=' "$conf" 2>/dev/null; then
      sed -i "s/^fullscreen=.*/fullscreen=$fs/" "$conf"
    else
      echo "fullscreen=$fs" >>"$conf"
    fi

    # Its static SDL tries PipeWire before PulseAudio; GOTG's sound route is
    # a pulse server, which a PipeWire desktop also answers on.
    if [ -n "''${PULSE_SERVER:-}" ] || [ -S "''${XDG_RUNTIME_DIR:-/nonexistent}/pulse/native" ]; then
      export SDL_AUDIO_DRIVER=pulseaudio
    fi
  '';

  saves = [ "saves/**" ];
  saveSettings = [
    "data/fzgx/settings.txt"
    "data/fzgx/input.json"
  ];
  # Mods, texture packs and dumps, the online lobby's last host, the copy of
  # the cards a mod plays on, and the caches stay on the machine.
  saveExcludes = [
    "assets/**"
    "data/fzgx/mods/**"
    "data/fzgx/mods-ready-*/**"
    "data/fzgx/mods-saves/**"
    "data/fzgx/textures/**"
    "data/fzgx/texture_dumps/**"
    "data/fzgx/*.db*"
  ];
}
