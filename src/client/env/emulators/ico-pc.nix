# ico-pc (pkgs/ico-pc) as a `.pc` PS2 variant. The game copies a verified archive
# out of the disc into SDL's pref dir; the first launch has it do that headless
# into assets/, and links the archive back so saves and it live apart.
{ pkgs }:
{
  icoPcPort =
    {
      emulator,
      # What the game names the disc's archive (port/data/discs.c): ico-ntsc.o2r is SCUS-97113's.
      archive,
    }:
    {
      inherit emulator;
      bin = "ico-pc";
      nativePort = true;
      configurable = false;
      # XDG_DATA_HOME={state}/data, so the pref dir is {state}/data/ico-pc/ico-pc.
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      # Given every launch: the game picks the archive by the image's boot file.
      args = [
        "--iso"
        "{target}"
      ];

      preLaunch = ''
        assets="''${state:?}/assets"
        ico_user="''${XDG_DATA_HOME:?}/ico-pc/ico-pc"
        stamp="$assets/.gotg-ico-pc"
        mkdir -p "$ico_user"
        # One the game copied again itself (it does when its copy reads back damaged).
        if [ -f "$ico_user/${archive}" ] && [ ! -L "$ico_user/${archive}" ]; then
          mkdir -p "$assets"
          touch "$assets/.gotg-derived"
          mv -f "$ico_user/${archive}" "$assets/${archive}"
          echo ${archive} >"$stamp"
        fi
        if [ "$(cat "$stamp" 2>/dev/null)" != ${archive} ] || [ ! -f "$assets/${archive}" ]; then
          echo "first run: copying ICO's data out of $target (a minute or two, once)" >&2
          rm -rf "''${assets:?}"
          mkdir -p "$assets/stage"
          # `gotg uninstall` removes a tree carrying this; saves never do.
          touch "$assets/.gotg-derived"
          # --ticks 0 exits 0 once the archive is verified, read back and its
          # tables loaded, before any window opens. No display: no progress window.
          ico_rc=0
          ${pkgs.coreutils}/bin/env -u DISPLAY -u WAYLAND_DISPLAY XDG_DATA_HOME="$assets/stage" \
            ${emulator}/bin/ico-pc --console --ticks 0 --iso "$target" >"$assets/stage.log" 2>&1 || ico_rc=$?
          if [ "$ico_rc" -ne 0 ] || [ ! -f "$assets/stage/ico-pc/ico-pc/${archive}" ]; then
            ${pkgs.gnugrep}/bin/grep -E 'first run|error' "$assets/stage.log" >&2 || cat "$assets/stage.log" >&2
            echo "gotg: ico-pc exited $ico_rc" >&2
            rm -rf "''${assets:?}"
            echo "gotg: could not copy ICO's data (see the reason above; ${archive} is the North American disc's); nothing was kept, the next launch tries again" >&2
            exit 1
          fi
          mv "$assets/stage/ico-pc/ico-pc/${archive}" "$assets/${archive}"
          rm -rf "''${assets:?}/stage" "''${assets:?}/stage.log"
          echo ${archive} >"$stamp"
        fi
        # Relative, so QA's linked assets/ still resolves.
        ln -sfn "../../../assets/${archive}" "$ico_user/${archive}"

        # The game has no full-screen flag; [video] window_mode is its row.
        if [ -n "$gotg_fullscreen" ]; then ico_mode=fullscreen; else ico_mode=windowed; fi
        ico_toml="$ico_user/config.toml"
        touch "$ico_toml"
        ${pkgs.gawk}/bin/awk -v line="window_mode = \"$ico_mode\"" '
          /^\[/ { if (video && !done) { print line; done = 1 } video = ($0 == "[video]") }
          video && /^window_mode[ =]/ { if (!done) print line; done = 1; next }
          { print }
          END { if (!done) { if (!video) print "[video]"; print line } }
        ' "$ico_toml" >"$ico_toml.gotg" && mv "$ico_toml.gotg" "$ico_toml"
      '';

      saves = [
        "data/ico-pc/ico-pc/memcard/**"
        "data/ico-pc/ico-pc/states/**"
        "data/ico-pc/ico-pc/config.toml"
        "data/ico-pc/ico-pc/difficulty.toml"
      ];
    };
}
