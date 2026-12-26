# RampageRE (pkgs/rampagere) as a `.pc` PS2 variant. It reads an ISO or a
# RAMPAGE.VOL, not the CHD the recipe keeps, so the first run pulls the three
# files it needs out of the disc into {state}/assets and the image goes again.
{ pkgs }:
{
  rampagerePort =
    {
      emulator,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
      sevenZip ? "${pkgs._7zz}/bin/7zz",
      bchunk ? "${pkgs.bchunk}/bin/bchunk",
    }:
    {
      inherit emulator;
      bin = "rampage";
      nativePort = true;
      configurable = false;
      isolate = true;
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # The data's path plus any option would start the viewer, not the game.
      args = [
        "{state}/assets/RAMPAGE.VOL"
        "--shell"
        "{fullscreen}"
      ];
      # Its own; ps2.nix's PCSX2 -fullscreen is no option here, only a stray word.
      fullscreenFlag = "--fullscreen";

      # The files are the disc's, not the port's, so a release bump keeps them.
      # USA 1.01 only: the European disc's ELF is SLES_538.00.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-rampagere"
        # The CHD is a DVD or a CD, by how it was made. extractdvd "succeeds" on
        # a CD and writes raw frames no ISO reader takes (a Crash disc did).
        gotg_rampage_iso() {
          local info kw n mode
          info="$(${chdman} info -i "$target")" || return
          case "$info" in
            *"Tag='DVD '"*) ${chdman} extractdvd -i "$target" -o "$1/disc.iso" >&2 ;;
            *"Tag='CHT2'"* | *"Tag='CHTR'"* | *"Tag='CHCD'"*)
              ${chdman} extractcd -i "$target" -o "$1/disc.cue" -ob "$1/disc.bin" >&2 || return
              while read -r kw n mode && [ "$kw $n" != "TRACK 01" ]; do :; done <"$1/disc.cue"
              case "$mode" in
                MODE1/2048) mv "$1/disc.bin" "$1/disc.iso" ;;
                # Raw sectors, as PS2 CDs are dumped: bchunk keeps each one's 2048 data bytes.
                MODE1/2352 | MODE2/2352)
                  ${bchunk} "$1/disc.bin" "$1/disc.cue" "$1/track" >&2 || return
                  [ -s "$1/track01.iso" ] || { echo "gotg: bchunk made no ISO of the $mode track" >&2; return 1; }
                  mv "$1/track01.iso" "$1/disc.iso"
                  ;;
                *) echo "gotg: the disc's first track is ''${mode:-missing}, not data" >&2; return 1 ;;
              esac
              ;;
            *) echo "gotg: $target is neither a CD nor a DVD CHD" >&2; return 1 ;;
          esac
        }
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: unpacking Rampage from $target (1.3 GB kept, about 4.6 GB more while it runs, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets/iso"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          if ! gotg_rampage_iso "$assets/iso" \
            || ! ${sevenZip} e -bd -y -o"$assets" "$assets/iso/disc.iso" \
              RAMPAGE.VOL SYSTEM.CNF SLUS_213.23 >&2 \
            || [ ! -s "$assets/RAMPAGE.VOL" ] || [ ! -s "$assets/SLUS_213.23" ]; then
            rm -rf "''${assets:?}"
            echo "gotg: could not unpack Rampage (see the reason above; it needs the USA SLUS-21323 disc); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          rm -rf "''${assets:?}/iso"
          echo 1 >"$stamp"
        fi
        mkdir -p "$state/user"
        # rampage.cfg, the profile, mods/ and a wii/ folder are the current folder's.
        cd "$state/user"
      '';

      saves = [
        "user/rampage_profile*.bin"
        "user/rampage.cfg"
      ];
    };
}
