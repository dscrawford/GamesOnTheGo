# PlayStation 2 — PCSX2, which reads the CHD the recipe makes from a Redump .7z.
{
  pkgs,
  lib,
  helpers,
  ...
}:
let
  # The console BIOS, placed by hand in the server's ps2 directory beside the
  # games and fetched once, like the Switch's keys.
  bios = "ps2-bios.bin";
in
{
  emulator = pkgs.pcsx2;
  bin = "pcsx2-qt";

  # PCSX2 keeps everything under $XDG_CONFIG_HOME/PCSX2; isolated, that is
  # {state}/config/PCSX2, and every setting below is this environment's own.
  isolate = true;
  fullscreenFlag = "-fullscreen";

  # -batch exits with the game rather than falling back to a library window,
  # and -nogui never opens that window: neither is answerable from a sofa.
  args = [
    "-batch"
    "-nogui"
    "{fullscreen}"
    "--"
    "{target}"
  ];

  keys = {
    into = "config/PCSX2/bios";
    files = [ bios ];
  };

  padEmulator = "pcsx2";
  recipes = helpers.chdArchiveRecipe;

  saves = [ "config/PCSX2/memcards/**" ];
  # Bound in [Hotkeys] below: Shift+F<n> saves slot n, F<n> loads it.
  saveStates = {
    files = "config/PCSX2/sstates/*.{slot2}.p2s";
    slots = 8;
    save = [
      "LEFTSHIFT"
      "F{slot}"
    ];
    load = [ "F{slot}" ];
  };

  # The overlay types PCSX2's hotkeys through XTEST (PINE has no settings),
  # so PCSX2 runs on XWayland, as it does in Game Mode.
  env.QT_QPA_PLATFORM = "xcb";

  # The overlay's Video rows: hotkeys bound in [Hotkeys] below, unmodified,
  # read back from the OSD lines PCSX2 logs for each (ImGuiManager.cpp).
  overlaySettings.rows =
    let
      log = after: values: {
        via = "log";
        file = "{state}/config/PCSX2/logs/emulog.txt";
        inherit after values;
      };
      class = "pcsx2-qt";
      choice = value: label: { inherit value label; };
    in
    [
      {
        id = "video.resolution";
        section = "Video";
        label = "Resolution";
        choices = [
          (choice "1" "Native")
          (choice "2" "2x (720p)")
          (choice "3" "3x (1080p)")
          (choice "4" "4x (1440p)")
        ];
        default = "1";
        # Down stops at native and the multiplier tops out at 12x
        # (GS.cpp HotkeyAdjustUpscaleMultiplier), so 11 down and N-1 up
        # land on N from anywhere.
        apply = {
          via = "keys";
          inherit class;
          reset = lib.replicate 11 "F9";
          presses = lib.genAttrs [ "1" "2" "3" "4" ] (n: lib.replicate (lib.toInt n - 1) "F10");
        };
        read = log "OSD [UpscaleMultiplierChanged]:" {
          "1" = "native resolution";
          "2" = " 2x.";
          "3" = " 3x.";
          "4" = " 4x.";
        };
      }
      {
        id = "video.aspect";
        section = "Video";
        label = "Aspect";
        choices = [
          (choice "auto" "Auto")
          (choice "4:3" "4:3")
          (choice "16:9" "16:9")
        ];
        default = "auto";
        # Pressed round PCSX2's ring until the log names the choice (GS.cpp).
        apply = {
          via = "keys";
          inherit class;
          chord = [ "F11" ];
          order = [
            "stretch"
            "auto"
            "4:3"
            "16:9"
            "10:7"
          ];
        };
        read = log "OSD [CycleAspectRatio]:" {
          auto = "'Auto 4:3/3:2'";
          "4:3" = "'4:3'";
          "16:9" = "'16:9'";
        };
      }
    ];

  preLaunch = ''
    gotg_pcsx2_ini="$XDG_CONFIG_HOME/PCSX2/inis/PCSX2.ini"
    mkdir -p "$(dirname "$gotg_pcsx2_ini")"
    touch "$gotg_pcsx2_ini"

    # One key of one section, added with its section when PCSX2 has not
    # written either yet.
    gotg_pcsx2_set() {
      ${pkgs.gawk}/bin/awk -v section="[$1]" -v key="$2" -v value="$3" '
        BEGIN { line = key " = " value }
        /^\[/ {
          if (inSection && !written) { print line; written = 1 }
          inSection = ($0 == section)
        }
        inSection && index($0, key " ") == 1 { print line; written = 1; next }
        { print }
        END { if (!written) { if (!inSection) print section; print line } }
      ' "$gotg_pcsx2_ini" >"$gotg_pcsx2_ini.gotg" && mv "$gotg_pcsx2_ini.gotg" "$gotg_pcsx2_ini"
    }

    # Without the version PCSX2 takes the file for a stale one and resets it
    # to defaults, dropping everything written here.
    gotg_pcsx2_set UI SettingsVersion 1
    # The first-run wizard, the "are you sure" on stop and a pause whenever the
    # overlay takes focus: each one a game nobody can reach with a pad.
    gotg_pcsx2_set UI SetupWizardIncomplete false
    gotg_pcsx2_set UI ConfirmShutdown false
    gotg_pcsx2_set UI PauseOnFocusLoss false
    gotg_pcsx2_set UI HideMouseCursor true
    gotg_pcsx2_set AutoUpdater CheckAtStartup false
    gotg_pcsx2_set Filenames BIOS ${bios}
    gotg_pcsx2_set InputSources SDL true

    # GOTG_PCSX2_STATS=1 shows speed, frame times and thread load, to find what
    # lags. Unset, the keys are PCSX2's menu's, unless a trial's are to undo.
    mkdir -p "$state"
    if [ "''${GOTG_PCSX2_STATS:-0}" = 1 ]; then
      gotg_pcsx2_stats=true
      touch "$state/.gotg-pcsx2-stats"
    elif [ -e "$state/.gotg-pcsx2-stats" ]; then
      gotg_pcsx2_stats=false
      rm "$state/.gotg-pcsx2-stats"
    else
      gotg_pcsx2_stats=
    fi
    if [ -n "$gotg_pcsx2_stats" ]; then
      for gotg_pcsx2_osd in OsdShowSpeed OsdShowFPS OsdShowCPU OsdShowGPU OsdShowFrameTimes; do
        gotg_pcsx2_set EmuCore/GS "$gotg_pcsx2_osd" "$gotg_pcsx2_stats"
      done
    fi
    # Frames the EE runs ahead of the GS (MTGS.cpp): each is a frame of input
    # lag, fewer leave the GS less slack. 1-5 as PCSX2 takes it. Off a Deck a
    # trial's value goes back to PCSX2's 2 when the switch is gone; on one,
    # every PS2 game takes 1 unless a trial says otherwise.
    gotg_pcsx2_queue="''${GOTG_PCSX2_FRAME_QUEUE:-}"
    case "$gotg_pcsx2_queue" in
      1 | 2 | 3 | 4 | 5) touch "$state/.gotg-pcsx2-queue" ;;
      "")
        [ ! -e "$state/.gotg-pcsx2-queue" ] || gotg_pcsx2_queue=2
        rm -f "$state/.gotg-pcsx2-queue"
        [ "''${GOTG_MACHINE:-}" != deck ] || gotg_pcsx2_queue=1
        ;;
      *)
        echo "gotg: GOTG_PCSX2_FRAME_QUEUE is 1 to 5, not '$gotg_pcsx2_queue'; ignored" >&2
        gotg_pcsx2_queue=
        [ "''${GOTG_MACHINE:-}" != deck ] || gotg_pcsx2_queue=1
        ;;
    esac
    [ -z "$gotg_pcsx2_queue" ] || gotg_pcsx2_set EmuCore/GS VsyncQueueSize "$gotg_pcsx2_queue"

    # MTVU, VU1 on its own thread: PCSX2 suggests it from 3 cores, the Deck
    # has 4, and its game database turns it off for the games it breaks.
    # GOTG_PCSX2_MTVU=0 is for a game the database misses; off a Deck a
    # trial goes back to PCSX2's off when the switch is gone.
    gotg_pcsx2_mtvu=
    [ "''${GOTG_MACHINE:-}" != deck ] || gotg_pcsx2_mtvu=true
    case "''${GOTG_PCSX2_MTVU:-}" in
      "")
        [ ! -e "$state/.gotg-pcsx2-mtvu" ] || gotg_pcsx2_mtvu="''${gotg_pcsx2_mtvu:-false}"
        rm -f "$state/.gotg-pcsx2-mtvu"
        ;;
      0)
        gotg_pcsx2_mtvu=false
        touch "$state/.gotg-pcsx2-mtvu"
        ;;
      1)
        gotg_pcsx2_mtvu=true
        touch "$state/.gotg-pcsx2-mtvu"
        ;;
      *) echo "gotg: GOTG_PCSX2_MTVU is 0 or 1, not '$GOTG_PCSX2_MTVU'; ignored" >&2 ;;
    esac
    [ -z "$gotg_pcsx2_mtvu" ] || gotg_pcsx2_set EmuCore/Speedhacks vuThread "$gotg_pcsx2_mtvu"

    # The whole section, so a default from an older run (F1 saves the selected
    # slot, F3 loads it) cannot fire beside the slot keys the overlay presses.
    ${pkgs.gawk}/bin/awk '
      /^\[/ { drop = ($0 == "[Hotkeys]") }
      !drop { print }
    ' "$gotg_pcsx2_ini" >"$gotg_pcsx2_ini.gotg" && mv "$gotg_pcsx2_ini.gotg" "$gotg_pcsx2_ini"
    {
      echo "[Hotkeys]"
      echo "OpenPauseMenu = Keyboard/Escape"
      echo "ToggleFullscreen = Keyboard/Alt & Keyboard/Return"
      # The overlay's Video rows (overlaySettings above).
      echo "DecreaseUpscaleMultiplier = Keyboard/F9"
      echo "IncreaseUpscaleMultiplier = Keyboard/F10"
      echo "CycleAspectRatio = Keyboard/F11"
      echo "Screenshot = Keyboard/F12"
      for gotg_slot in 1 2 3 4 5 6 7 8; do
        echo "SaveStateToSlot$gotg_slot = Keyboard/Shift & Keyboard/F$gotg_slot"
        echo "LoadStateFromSlot$gotg_slot = Keyboard/F$gotg_slot"
      done
    } >>"$gotg_pcsx2_ini"
  '';
}
