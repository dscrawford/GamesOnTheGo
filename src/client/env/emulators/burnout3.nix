# burnout3-native (pkgs/burnout3) as a `.pc` PS2 variant: native_play reads the
# CHD the ps2 recipe makes in place, so nothing is unpacked and nothing is derived.
{ pkgs }:
{
  burnout3Port =
    { emulator }:
    {
      inherit emulator;
      bin = "burnout3";
      nativePort = true;
      configurable = false;
      isolate = true;
      # PCSX2's, which a port has no use for.
      keys = null;
      padEmulator = null;
      saveStates = null;
      legacyPaths = [ ];

      args = [
        "--game"
        "{target}"
      ];

      # Without --pref the launcher would have set it; logs and the HD cache land here too.
      preLaunch = ''
        export B3PORT_USER_DIR="''${state:?}/user"
        mkdir -p "$B3PORT_USER_DIR"
        gotg_b3_ini="$B3PORT_USER_DIR/pc_settings.ini"
        touch "$gotg_b3_ini"
        # A file without `version` is read as written (settings.cpp), so the
        # first run's two lines take no migration. native_play has no flag for
        # full screen; unfocused, it holds, and Game Mode may never focus it.
        gotg_b3_set() {
          ${pkgs.gawk}/bin/awk -v key="$1" -v value="$2" '
            BEGIN { line = key " = " value }
            index($0, key " ") == 1 || index($0, key "=") == 1 { if (!done) print line; done = 1; next }
            { print }
            END { if (!done) print line }
          ' "$gotg_b3_ini" >"$gotg_b3_ini.gotg" && mv "$gotg_b3_ini.gotg" "$gotg_b3_ini"
        }
        if [ -n "$gotg_fullscreen" ]; then gotg_b3_set fullscreen true; else gotg_b3_set fullscreen false; fi
        gotg_b3_set pause_unfocused false
      '';

      saves = [
        "user/saves/**"
        "user/pc_settings.ini"
        "user/controls.ini"
      ];
    };
}
