# melonDS, for the Nintendo DS. Every key below was read off melonDS 1.1's own
# Config.cpp / EmuInstance.cpp and a melonDS.toml it wrote, not guessed.
{ pkgs, lib }:
let
  python = pkgs.python3.withPackages (p: [ p.tomlkit ]);
  setConfig = "${python}/bin/python3 ${./melonds-config.py}";
  # Qt::Key values, as melonDS stores a keyboard hotkey.
  qtKey = {
    Home = 16777232;
    PageUp = 16777238;
  };
in
{
  melondsPlatform =
    { }:
    {
      emulator = pkgs.melonds;
      bin = "melonDS";
      # The bindings written into melonDS.toml must not touch the player's own install.
      isolate = true;
      args = [
        "{fullscreen}"
        "{target}"
      ];

      # melonDS saves beside the ROM unless told otherwise, which is the
      # library's directory, shared by every machine's copy of it.
      saves = [ "saves/**" ];

      # The Qt menu's fixed shortcuts (Window.cpp): Shift+F<n> saves, F<n> loads.
      # States are named <rom stem>.ml<n> (getSavestateName).
      saveStates = {
        files = "states/{game}.ml{slot}";
        slots = 8;
        save = [
          "LEFTSHIFT"
          "F{slot}"
        ];
        load = [ "F{slot}" ];
      };

      # A real BIOS and firmware, when someone has put them on the server; the
      # built-in FreeBIOS otherwise, which boots nearly everything.
      keys = {
        into = "bios";
        files = [
          "bios7.bin"
          "bios9.bin"
          "firmware.bin"
        ];
        optional = true;
      };

      # pads-melonds.sh leaves melonds-pad.json; the preLaunch merges it.
      padEmulator = "melonds";

      # The overlay types melonDS's hotkeys through XTEST and reads its title,
      # both X11's, so melonDS runs on XWayland everywhere (it does in Game Mode).
      env.QT_QPA_PLATFORM = "xcb";

      # The overlay's live rows: hotkeys the preLaunch binds to keys no DS
      # binding uses (every keyboard binding is unbound by default, Config.cpp),
      # unmodified because a hotkey whose modifier comes up first never
      # releases (EmuInstance::onKeyRelease).
      overlaySettings.rows = [
        {
          id = "video.swap";
          section = "Video";
          label = "Swap screens";
          choices = [
            {
              value = "off";
              label = "Off";
            }
            {
              value = "on";
              label = "On";
            }
          ];
          default = "off";
          # A toggle nothing reads back, so where it is lives in a file the
          # preLaunch starts melonDS from and each press moves.
          apply = {
            via = "keys";
            class = "melonDS";
            chord = [ "Prior" ];
            order = [
              "off"
              "on"
            ];
            at = "{state}/settings/video.swap";
          };
        }
        {
          id = "emulator.speed";
          section = "Emulator";
          label = "Speed";
          choices = [
            {
              value = "normal";
              label = "Normal";
            }
            {
              value = "fast";
              label = "Fast-forward";
            }
          ];
          default = "normal";
          # HK_FastForwardToggle starts off with every run (EmuThread.cpp), and
          # the title's [fps/target] says which it is.
          apply = {
            via = "keys";
            class = "melonDS";
            chord = [ "Home" ];
            order = [
              "normal"
              "fast"
            ];
          };
          read = {
            via = "speed";
            class = "melonDS";
            values = {
              normal = 0;
              fast = 1;
            };
          };
        }
      ];

      preLaunch = ''
        gotg_melonds_config="$XDG_CONFIG_HOME/melonDS/melonDS.toml"
        mkdir -p "$state/saves" "$state/states"

        gotg_melonds_bios=false
        if [ -s "$state/bios/bios7.bin" ] && [ -s "$state/bios/bios9.bin" ] && [ -s "$state/bios/firmware.bin" ]; then
          gotg_melonds_bios=true
        fi

        # Side by side fills a television; a Deck on its own panel is held like
        # the console, top above bottom. GOTG_NDS_LAYOUT overrides either.
        # Values are Frontend::ScreenLayout: 0 natural, 1 vertical, 2 horizontal, 3 hybrid.
        gotg_melonds_layout=2
        if [ "''${GOTG_MACHINE:-}" = deck ] && [ "''${GOTG_EXTERNAL_DISPLAY:-0}" != 1 ]; then
          gotg_melonds_layout=0
        fi
        case "''${GOTG_NDS_LAYOUT:-}" in
          natural) gotg_melonds_layout=0 ;;
          vertical) gotg_melonds_layout=1 ;;
          horizontal) gotg_melonds_layout=2 ;;
          hybrid) gotg_melonds_layout=3 ;;
        esac

        # Swap screens where the overlay left it, and the frame limit on, which
        # the Speed row's read-back assumes (overlaySettings above).
        gotg_melonds_swap=false
        if [ "$(cat "$state/settings/video.swap" 2>/dev/null)" = on ]; then
          gotg_melonds_swap=true
        fi

        ${setConfig} "$gotg_melonds_config" "$(${pkgs.jq}/bin/jq -nc \
          --arg saves "$state/saves" --arg states "$state/states" --arg bios "$state/bios" \
          --argjson ext "$gotg_melonds_bios" --argjson layout "$gotg_melonds_layout" \
          --argjson swap "$gotg_melonds_swap" '{
            "Instance0.SaveFilePath": $saves,
            "Instance0.SavestatePath": $states,
            "Emu.ExternalBIOSEnable": $ext,
            "DS.BIOS7Path": "\($bios)/bios7.bin",
            "DS.BIOS9Path": "\($bios)/bios9.bin",
            "DS.FirmwarePath": "\($bios)/firmware.bin",
            "Emu.DirectBoot": true,
            "Instance0.Window0.ScreenLayout": $layout,
            "Instance0.Window0.ScreenSizing": 0,
            "Instance0.Window0.ScreenSwap": $swap,
            "LimitFPS": true,
            "Instance0.Keyboard.HK_SwapScreens": ${toString qtKey.PageUp},
            "Instance0.Keyboard.HK_FastForwardToggle": ${toString qtKey.Home},
            "Mouse.Hide": true,
            "PauseLostFocus": false
          }')" "@$state/melonds-pad.json" || echo "gotg: could not write melonDS settings" >&2
      '';
    };
}
