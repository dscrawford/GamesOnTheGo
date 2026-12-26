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
        if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
          echo "first run: extracting the Fatal Frame disc image from $target (once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets"
          # `gotg uninstall` removes a tree carrying this; saves live in data/.
          touch "$assets/.gotg-derived"
          # The archive MikuPan plays, and the boot ELF of the release this is.
          if ! ${chdman} extractdvd -i "$target" -o "$iso" >&2 \
            || ! ${sevenZip} l -ba "$iso" >"$assets/listing" \
            || ! grep -qF IMG_BD.BIN "$assets/listing" \
            || ! grep -qF ${serial} "$assets/listing"; then
            rm -rf "''${assets:?}"
            echo "gotg: could not extract Fatal Frame (see the reason above; it needs the ${serial} disc); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          rm -f "$assets/listing"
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
      '';

      # The memory card folders (BASLUS-20388zero0, BASLES-50821zero0) and settings;
      # IMG_TEX*.BIN beside them is a cache it rebakes, photos and screenshots stay local.
      saves = [
        "data/Mikompilation/MikuPan/BA*zero0/**"
        "data/Mikompilation/MikuPan/mikupan.ini"
      ];
    };
}
