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

      # The files are the disc's, not the port's, so a release bump keeps them.
      # USA 1.01 only: the European disc's ELF is SLES_538.00.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-rampagere"
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: unpacking Rampage from $target (1.35 GB, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets/iso"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          if ! ${chdman} extractdvd -i "$target" -o "$assets/iso/disc.iso" >&2 \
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
