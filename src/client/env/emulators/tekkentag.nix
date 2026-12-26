# The Tekken Tag Tournament port (pkgs/tekkentag) as a `.pc` PS2 variant. It
# reads the disc at every start but not from a CHD, so the first run turns the
# catalog's CHD back into the image it was ({state}/assets) and lets the port
# check it and make its data file there.
{ pkgs }:
{
  tekkentagPort =
    {
      emulator,
      chdman ? "${pkgs.mame-tools}/bin/chdman",
    }:
    {
      inherit emulator;
      bin = "ttt";
      nativePort = true;
      configurable = false;
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # The disc is TTT_DISC, not an argument.
      args = [ ];

      # The image is the disc's, not the port's, so a release bump keeps it; a
      # new release remakes ttt.dat from it by itself. The game is a CD, but a
      # catalog CHD made with createdvd is read back as the .iso it was.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-tekkentag"
        export TTT_DATA="$assets/ttt.dat" TTT_SAVES="$state/user/saves" TTT_CONFIG="$state/user/settings.ini"
        mkdir -p "$TTT_SAVES"
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: unpacking Tekken Tag Tournament from $target (about 0.7 GB, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves live in user/.
          touch "$assets/.gotg-derived"
          # The CHD is a CD (this disc is, MODE2/2352) or a DVD, by how it was
          # made; the port reads a CD's raw bin/cue as it is. extractdvd
          # "succeeds" on a CD and writes frames no reader takes.
          if ! gotg_ttt_info="$(${chdman} info -i "$target")"; then
            gotg_ttt_mode=
          elif [[ "$gotg_ttt_info" == *"Tag='DVD '"* ]]; then
            gotg_ttt_disc="$assets/disc.iso" gotg_ttt_mode=extractdvd
          elif [[ "$gotg_ttt_info" =~ Tag=\'(CHT2|CHTR|CHCD)\' ]]; then
            gotg_ttt_disc="$assets/disc.cue" gotg_ttt_mode=extractcd
          else
            echo "gotg: $target is neither a CD nor a DVD CHD" >&2
            gotg_ttt_mode=
          fi
          # --setup refuses (exit 4, its reason on stderr) all but the USA v2.00 disc.
          if [ -z "$gotg_ttt_mode" ] \
            || ! ${chdman} "$gotg_ttt_mode" -i "$target" -o "$gotg_ttt_disc" >&2 \
            || ! TTT_DISC="$gotg_ttt_disc" ${emulator}/bin/ttt --setup "$gotg_ttt_disc" >&2; then
            rm -rf "''${assets:?}"
            echo "gotg: could not unpack Tekken Tag Tournament (see the reason above; it needs the USA v2.00 disc, SLUS-20001); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          echo 1 >"$stamp"
        fi
        TTT_DISC="$assets/disc.cue"
        [ -f "$TTT_DISC" ] || TTT_DISC="$assets/disc.iso"
        export TTT_DISC
        # It has no full-screen flag; the variable wins over its settings file.
        if [ -n "$gotg_fullscreen" ]; then export TTT_FULLSCREEN=1; else export TTT_FULLSCREEN=0; fi
        cd "$state/user"
      '';

      saves = [
        "user/saves/**"
        "user/settings.ini"
      ];
    };
}
