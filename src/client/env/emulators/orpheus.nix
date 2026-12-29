# Orpheus (pkgs/orpheus) as a `.pc` PS2 variant. It reads a plain ISO on every
# run, not the CHD the recipe keeps, so the first run converts the disc into
# {state}/assets once and the game plays from that copy.
{ pkgs }:
let
  # usage: <disc.chd> <out.iso>. A PS2 CHD is a DVD (createdvd) or a CD
  # (createcd), and extractdvd "completes" on a CD one with an image no game
  # reads, so the CHD's own type picks the extractor. Tools by store path: the
  # launcher's PATH is coreutils and whatever the host has.
  chdToIso =
    chdman:
    pkgs.writeShellScript "gotg-ps2-chd-iso" ''
      set -euo pipefail
      chd="$1" iso="$2"
      info="$(${chdman} info -i "$chd")"
      if [[ "$info" == *"Tag='DVD "* ]]; then
        exec ${chdman} extractdvd -i "$chd" -o "$iso"
      fi
      cd_dir="$iso.cd"
      mkdir -p "$cd_dir"
      ${chdman} extractcd -i "$chd" -o "$cd_dir/disc.cue" -ob "$cd_dir/disc.bin"
      cue="$(<"$cd_dir/disc.cue")"
      case "$cue" in
        *"TRACK 01 MODE1/2048"*) mv "$cd_dir/disc.bin" "$iso" ;;
        # Raw sectors: keep the 2048 user bytes of each, the ISO a game reads.
        *"TRACK 01 MODE1/2352"* | *"TRACK 01 MODE2/2352"*)
          ${pkgs.bchunk}/bin/bchunk "$cd_dir/disc.bin" "$cd_dir/disc.cue" "$cd_dir/track" >/dev/null
          mv "$cd_dir/track01.iso" "$iso"
          ;;
        *)
          echo "gotg: the CD's first track is not one data track this reads: $cue" >&2
          exit 1
          ;;
      esac
      rm -rf "''${cd_dir:?}"
    '';
in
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

      # The disc, data folder and full screen all go by environment (preLaunch);
      # the flag is only P4PC_FULLSCREEN's value, as nothing renders {fullscreen}.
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
          if ! ${chdToIso chdman} "$target" "$iso" >&2 \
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
        # With no orpheus.ini (a test run like gotg qa writes none) a 640x448
        # window is drawn "direct" and stays in a corner when cage or gamescope
        # resizes it, and fit means stretch; blit scales to any size, 4:3 boxed.
        export RECOMPLAUNCHER_DATA="$state/user" P4PC_SAVE_DIR="$state/user/save" \
          P4PC_ISO="$iso" P4PC_FULLSCREEN="''${gotg_fullscreen:-0}" \
          P4PC_PRESENT=blit P4PC_PRESENT_FIT=4:3 \
          P4PC_UPDATE_CHECK=0 RECOMPLAUNCHER=1
        cd "$state/user"
      '';

      saves = [ "user/save/**" ];
      saveSettings = [ "user/orpheus.ini" ];
    };
}
