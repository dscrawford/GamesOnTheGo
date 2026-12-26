# Tenkaichi3Decomp (pkgs/tenkaichi3) as a `.pc` PS2 variant. Its setup reads an
# ISO, not the CHD the recipe keeps, and unpacks beside its own program, so the
# first run gives it the image and a copy of the program in {state}/assets.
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
  tenkaichi3Port =
    {
      emulator,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
    }:
    let
      share = "${emulator}/share/tenkaichi3";
    in
    {
      inherit emulator;
      bin = "Tenkaichi3Decomp";
      nativePort = true;
      configurable = false;
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];
      # It takes no arguments: everything is the environment and the working folder.
      # So the platform's fullscreenFlag (-fullscreen) is only read as set or not.
      args = [ ];

      # The data is the disc's, not the port's, so a release bump keeps it. The
      # setup checks the USA SLUS-21678 checksums and runs the demo fight headless.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-tenkaichi3"
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: unpacking Budokai Tenkaichi 3 from $target (about 4 GB, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets/iso" "$assets/setup"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          # Copies, not links: the setup writes beside /proc/self/exe.
          cp ${share}/Tenkaichi3Decomp ${share}/Tenkaichi3Decomp-setup \
            ${share}/Tenkaichi3Decomp.dat ${share}/Tenkaichi3Decomp.mem "$assets/setup/"
          ln -s ${share}/fonts ${share}/tbo ${share}/translations "$assets/setup/"
          if ! ${chdToIso chdman} "$target" "$assets/iso/disc.iso" >&2 \
            || ! "$assets/setup/Tenkaichi3Decomp-setup" --install "$assets/iso/disc.iso" >&2 \
            || [ ! -f "$assets/setup/gamedata/.installed" ]; then
            [ ! -f "$assets/setup/install.log" ] || tail -n 20 "$assets/setup/install.log" >&2
            rm -rf "''${assets:?}"
            echo "gotg: could not unpack Budokai Tenkaichi 3 (see the reason above; it needs the unmodified USA SLUS-21678 disc); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          mv "$assets/setup/gamedata" "$assets/gamedata"
          rm -rf "''${assets:?}/setup" "''${assets:?}/iso"
          echo 1 >"$stamp"
        fi

        mkdir -p "$state/user"
        export BT3_DATA="$assets/gamedata"
        # Its updater would write over the store; it also asks GitHub at every start.
        export BT3_UPDATE_CHECK=0
        if [ -n "$gotg_fullscreen" ]; then export BT3_FULLSCREEN=1; else export BT3_FULLSCREEN=0; fi
        # Saves, settings and the online name are the working folder's; tbo/ is
        # read only from there, and mods/ is upstream's examples, off until chosen.
        ln -sfnT ${share}/tbo "$state/user/tbo"
        ln -sfnT ${share}/mods "$state/user/mods"
        cd "$state/user"
      '';

      saves = [
        "user/saves/**"
        "user/bt3_settings.txt"
        "user/bt3_mods.txt"
        "user/online_name.txt"
      ];
    };
}
