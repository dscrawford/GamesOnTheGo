# Orpheus (pkgs/orpheus) as a `.pc` PS2 variant. It reads a plain ISO on every
# run, not the CHD the recipe keeps, so the first run converts the disc into
# {state}/assets once and the game plays from that copy.
{ pkgs }:
{
  orpheusPort =
    {
      emulator,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
      sevenZip ? "${pkgs._7zz}/bin/7zz",
    }:
    {
      inherit emulator;
      bin = "p3pc";
      nativePort = true;
      configurable = false;
      isolate = true;
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # The disc, data folder and full screen all go by environment (preLaunch).
      args = [ ];
      fullscreenFlag = "1";

      # The ISO is the disc's, not the port's, so a release bump keeps it.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-orpheus"
        iso="$assets/disc.iso"
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: converting Persona 3 FES from $target to an ISO (4.6 GB, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          # Only the USA disc (SLUS-21621) has this ELF in its root.
          if ! ${chdman} extractdvd -i "$target" -o "$iso" >&2 \
            || ! listing="$(${sevenZip} l -ba "$iso" SLUS_216.21)" \
            || [[ "$listing" != *SLUS_216.21* ]]; then
            rm -rf "''${assets:?}"
            echo "gotg: could not unpack Persona 3 FES (see the reason above; it needs the USA SLUS-21621 disc); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          echo 1 >"$stamp"
        fi
        mkdir -p "$state/user/save"
        # RECOMPLAUNCHER_DATA is its data folder (settings, logs, the ELF it copies
        # off the disc, shader cache). The save dir is named because a run with
        # SDL_AUDIODRIVER set (gotg qa) counts as a test and gets no default one.
        # RECOMPLAUNCHER=1 stops even a "check now" from starting curl.
        export RECOMPLAUNCHER_DATA="$state/user" P4PC_SAVE_DIR="$state/user/save" \
          P4PC_ISO="$iso" P4PC_FULLSCREEN="''${gotg_fullscreen:-0}" \
          P4PC_UPDATE_CHECK=0 RECOMPLAUNCHER=1
        cd "$state/user"
      '';

      saves = [ "user/save/**" ];
      saveSettings = [ "user/orpheus.ini" ];
    };
}
