# MikuPan (pkgs/mikupan) as a `.pc` PS2 variant. It reads a 2048-byte-sector
# ISO, not the CHD the recipe keeps, so the first run extracts the disc image
# into {state}/assets and mikupan.ini is pointed at it.
{ pkgs }:
{
  mikupanPort =
    {
      emulator,
      # The disc's boot ELF: the US release's; MikuPan also plays PAL SLES_508.21.
      serial ? "SLUS_203.88",
      chdman ? "${pkgs.mame-tools}/bin/chdman",
      sevenZip ? "${pkgs._7zz}/bin/7zz",
      bchunk ? "${pkgs.bchunk}/bin/bchunk",
      grep ? "${pkgs.gnugrep}/bin/grep",
    }:
    {
      inherit emulator;
      bin = "mikupan";
      nativePort = true;
      configurable = false;
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # No command line: the disc and full screen are mikupan.ini's.
      args = [ ];

      # The image is the disc's, not the port's, so a release bump keeps it.
      preLaunch = ''
        assets="''${state:?}/assets"
        stamp="$assets/.gotg-mikupan"
        iso="$assets/disc.iso"
        # The CHD is a DVD or a CD, by how it was made. extractdvd "succeeds" on
        # a CD and writes raw frames no ISO reader takes (a Crash disc did).
        gotg_mp_iso() {
          local info kw n mode
          info="$(${chdman} info -i "$target")" || return
          case "$info" in
            *"Tag='DVD '"*) ${chdman} extractdvd -i "$target" -o "$iso" >&2 ;;
            *"Tag='CHT2'"* | *"Tag='CHTR'"* | *"Tag='CHCD'"*)
              mkdir -p "$assets/cd"
              ${chdman} extractcd -i "$target" -o "$assets/cd/disc.cue" -ob "$assets/cd/disc.bin" >&2 || return
              while read -r kw n mode && [ "$kw $n" != "TRACK 01" ]; do :; done <"$assets/cd/disc.cue"
              case "$mode" in
                MODE1/2048) mv "$assets/cd/disc.bin" "$iso" ;;
                # Raw sectors, as PS2 CDs are dumped: bchunk keeps each one's 2048 data bytes.
                MODE1/2352 | MODE2/2352)
                  ${bchunk} "$assets/cd/disc.bin" "$assets/cd/disc.cue" "$assets/cd/track" >&2 || return
                  [ -s "$assets/cd/track01.iso" ] || { echo "gotg: bchunk made no ISO of the $mode track" >&2; return 1; }
                  mv "$assets/cd/track01.iso" "$iso"
                  ;;
                *) echo "gotg: the disc's first track is ''${mode:-missing}, not data" >&2; return 1 ;;
              esac
              ;;
            *) echo "gotg: $target is neither a CD nor a DVD CHD" >&2; return 1 ;;
          esac
        }
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: extracting the Fatal Frame disc image from $target (once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves live in data/.
          touch "$assets/.gotg-derived"
          # The archive MikuPan plays, and the boot ELF of the release this is.
          if ! gotg_mp_iso \
            || ! ${sevenZip} l -ba "$iso" >"$assets/listing" \
            || ! ${grep} -qF IMG_BD.BIN "$assets/listing" \
            || ! ${grep} -qF ${serial} "$assets/listing"; then
            rm -rf "''${assets:?}"
            echo "gotg: could not extract Fatal Frame (see the reason above; it needs the ${serial} disc); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          rm -rf "$assets/listing" "''${assets:?}/cd"
          echo 1 >"$stamp"
        fi

        # SDL's pref path, under {state}/data once isolated.
        gotg_mp_dir="''${XDG_DATA_HOME:?}/Mikompilation/MikuPan"
        gotg_mp_ini="$gotg_mp_dir/mikupan.ini"
        mkdir -p "$gotg_mp_dir"
        touch "$gotg_mp_ini"
        # MikuPan rewrites the whole file on save, so only these keys are forced;
        # the data folder would otherwise be saved as the store path it runs from.
        gotg_mp_set() {
          ${pkgs.gawk}/bin/awk -v sec="[$1]" -v key="$2" -v value="$3" '
            BEGIN { line = key " = " value }
            function emit() { if (insec && !done) { print line; done = 1 } }
            /^[ \t]*\[/ { emit(); insec = ($0 == sec); print; next }
            insec && (index($0, key " ") == 1 || index($0, key "=") == 1) { if (!done) print line; done = 1; next }
            { print }
            END { emit(); if (!done) { print sec; print line } }
          ' "$gotg_mp_ini" >"$gotg_mp_ini.gotg" && mv "$gotg_mp_ini.gotg" "$gotg_mp_ini"
        }
        gotg_mp_set paths iso_path "$iso"
        gotg_mp_set paths data_folder "$assets"
        if [ -n "$gotg_fullscreen" ]; then
          gotg_mp_set renderer is_fullscreen 1
        else
          gotg_mp_set renderer is_fullscreen 0
        fi

        # Through Xwayland, its SDL 3.4.12 loses an NVIDIA GPU at start (Xid 32).
        # SDL takes the first that starts, so a session without Wayland gets X11.
        export SDL_VIDEO_DRIVER="''${SDL_VIDEO_DRIVER:-wayland,x11}"
        # On Wayland a window has keyboard focus only from a keyboard, and SDL
        # drops a pad's presses without it: a seat with no keyboard (gotg qa's
        # cage) never got past the title. gotg play sets this too (danstick.sh).
        export SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS="''${SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS:-1}"
      '';

      # The memory card folders (BASLUS-20388zero0, BASLES-50821zero0) and settings;
      # IMG_TEX*.BIN beside them is a cache it rebakes, photos and screenshots stay local.
      saves = [
        "data/Mikompilation/MikuPan/BA*zero0/**"
        "data/Mikompilation/MikuPan/mikupan.ini"
      ];
    };
}
