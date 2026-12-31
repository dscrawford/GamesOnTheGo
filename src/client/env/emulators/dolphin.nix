# dolphin, for the two disc platforms that share it.
{
  pkgs,
  lib,
  discArchiveRecipe,
}:
let
  # The preLaunch below as Windows data (docs/windows.md). --user puts
  # Dolphin's whole user directory where XDG_DATA_HOME/dolphin-emu is on
  # Linux, so GC/, Wii/ and StateSaves/ sit at the same {state}-relative
  # paths and the platform's save globs mean the same files on both. Only the
  # config differs: Config/ inside that directory, not config/dolphin-emu.
  user = "{state}/data/dolphin-emu";
  ini = file: section: key: value: {
    ini = {
      file = "${user}/Config/${file}";
      inherit section key value;
    };
  };
  dolphinWindows = emulator: {
    inherit emulator;
    exe = "Dolphin.exe";
    args = [
      "--user=${user}"
      "-b"
      "{fullscreen}"
      "-e"
      "{target}"
    ];
    # A command-line config layer, which Dolphin never writes back: a
    # windowed run keeps the Fullscreen = False below, as Linux decides per
    # launch.
    fullscreenFlag = "--config=Dolphin.Display.Fullscreen=True";
    # GameCube port 1 on the first XInput pad, seeded once: pads-dolphin.sh's
    # bindings with XInput's names for the same positions. Wii remotes are
    # not written, as on Linux.
    configFiles."data/dolphin-emu/Config/GCPadNew.ini" = ./dolphin-windows/GCPadNew.ini;
    actions = [
      (ini "Dolphin.ini" "Input" "BackgroundInput" "True")
      (ini "Dolphin.ini" "Display" "Fullscreen" "False")
      (ini "Dolphin.ini" "Interface" "SkipNKitWarning" "True")
      (ini "Dolphin.ini" "Analytics" "PermissionAsked" "True")
      (ini "Dolphin.ini" "Analytics" "Enabled" "False")
      (ini "Dolphin.ini" "Interface" "ConfirmStop" "False")
      # Direct3D 11, Dolphin's own Windows default: every Windows 10/11 driver
      # has it, where Vulkan (Linux's pick, for Mesa) is missing or weakest
      # on the Intel iGPUs a Windows laptop is likely to have.
      (ini "Dolphin.ini" "Core" "GFXBackend" "D3D")
      # The bundle pins one Dolphin and its updater would replace emulator/
      # under gotg.exe. An empty track is the settings screen's "Don't Update".
      (ini "Dolphin.ini" "AutoUpdate" "UpdateTrack" "")
      (ini "GFX.ini" "Settings" "ShaderCompilationMode" "2")
      (ini "GFX.ini" "Settings" "WaitForShadersBeforeStarting" "True")
      # No InternalResolution: on Linux it comes from the player's video.json,
      # which has no Windows counterpart, and its "default" writes nothing.
    ];
  };
in
{
  # Two things here are about input rather than emulation, and both were learned
  # from a pad that worked in Dolphin's own configuration screen and did nothing
  # in the game:
  #
  # `-b` (batch) starts the game with no library window. Without it Dolphin opens
  # two windows, and only the render one reads a controller — so whichever window
  # the desktop happened to focus decided whether the pad did anything. The
  # configuration screen reads input regardless, which is what makes this look
  # like a binding fault when it is a focus fault.
  #
  # BackgroundInput is the setting that stops focus mattering at all. It is the
  # ini key; "Background Input" is only its label in the interface. Dolphin
  # writes this file itself, so it is edited in place on each launch rather than
  # seeded through configFiles, which only ever fills in a file that is absent.
  dolphinPlatform =
    {
      # The official Windows build (nix/windows/emulators/dolphin.nix), handed
      # in by the platform file from helpers.windowsEmulators; null is no facet.
      windowsEmulator ? null,
    }:
    {
      emulator = pkgs.dolphin-emu;
      bin = "dolphin-emu";

      # Isolated because both of the input fixes below need this environment to
      # own its Dolphin configuration — bindings written into the player's own
      # install would be ours to get wrong on their behalf.
      isolate = true;

      # Which follows from isolating: Dolphin's data directory moves under
      # {state}, so a memory card written before this would otherwise be in a
      # directory nothing reads any more, which from the sofa is exactly what
      # losing it looks like. `gotg saves adopt` copies them forward.
      saves = [
        "data/dolphin-emu/GC/**"
        "data/dolphin-emu/Wii/**"
      ];
      legacyPaths = [
        {
          from = "$XDG_DATA/dolphin-emu/GC";
          into = "data/dolphin-emu";
        }
        {
          from = "$XDG_DATA/dolphin-emu/Wii";
          into = "data/dolphin-emu";
        }
      ];

      # Dolphin's own default hotkeys: Shift+F<n> saves slot n, F<n> loads it.
      saveStates = {
        files = "data/dolphin-emu/StateSaves/*.s{slot2}";
        slots = 8;
        save = [
          "LEFTSHIFT"
          "F{slot}"
        ];
        load = [ "F{slot}" ];
      };

      # GameCube pads only. A Wii game played with a GameCube controller is
      # covered; Wii remotes live in a different file with a different shape,
      # and nothing here pretends to write them.
      padEmulator = "dolphin";

      # Disc images that travelled as archives are extracted and converted to
      # RVZ here, on first install — the pipeline inversion's client half.
      recipes = discArchiveRecipe;

      args = [
        "-b"
        "-e"
        "{target}"
      ];

      # The overlay's Video rows for Dolphin, live through its hotkeys: a FIFO
      # in its Pipes directory is an input device (Pipes.cpp), and preLaunch
      # binds the hotkeys below to its buttons. Read back from Dolphin's own
      # screenshot, which it saves at the internal resolution and shaped by
      # the aspect (Present.cpp, FrameDumpsResolutionType's default).
      overlaySettings.rows =
        let
          fifo = "{state}/data/dolphin-emu/Pipes/gotg";
          screenshot = measure: values: {
            via = "screenshot";
            button = "Y";
            dir = "{state}/data/dolphin-emu/ScreenShots";
            inherit measure values;
          };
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
            # "Decrease IR" stops at Auto (0) and "Increase IR" steps one
            # (HotkeyScheduler.cpp), so down past 8x and up N lands on N from
            # anywhere.
            apply = {
              via = "pipe";
              inherit fifo;
              reset = lib.replicate 8 "X";
              presses = lib.genAttrs [ "1" "2" "3" "4" ] (n: lib.replicate (lib.toInt n) "B");
            };
            read = screenshot "scale" {
              "1" = 1;
              "2" = 2;
              "3" = 3;
              "4" = 4;
            };
          }
          {
            id = "video.aspect";
            section = "Video";
            label = "Aspect";
            observe = "bbox";
            # Auto and Stretch are not offered: neither has a shape of its
            # own to read back (Stretch screenshots as Auto).
            choices = [
              (choice "4:3" "4:3")
              (choice "16:9" "16:9")
            ];
            default = "4:3";
            # "Toggle Aspect Ratio" steps Auto, 16:9, 4:3, Stretch and round
            # again, and nothing says where it is: pressed until the
            # screenshot has the shape chosen.
            apply = {
              via = "pipe";
              inherit fifo;
              cycle = "A";
              length = 4;
            };
            read = screenshot "shape" {
              "4:3" = 0;
              "16:9" = 1;
            };
          }
        ];
      preLaunch = ''
        # Dolphin writes these files itself and records only what differs from a
        # default, so there is usually no line to replace and often no section
        # either — which is why this sets a key rather than substituting one.
        gotg_ini_set() {
          gotg_ini_file="$1"
          gotg_ini_section="[$2]"
          gotg_ini_key="$3"
          gotg_ini_value="$4"

          mkdir -p "$(dirname "$gotg_ini_file")"
          touch "$gotg_ini_file"
          ${pkgs.gawk}/bin/awk \
            -v section="$gotg_ini_section" \
            -v key="$gotg_ini_key" \
            -v value="$gotg_ini_value" '
            BEGIN { line = key " = " value }
            # Leaving the section without having written the key: write it now,
            # ahead of the header that ends the section.
            /^\[/ {
              if (inSection && !written) { print line; written = 1 }
              inSection = ($0 == section)
            }
            inSection && index($0, key " ") == 1 { print line; written = 1; next }
            { print }
            END {
              if (!written) {
                if (!inSection) print section
                print line
              }
            }
          ' "$gotg_ini_file" > "$gotg_ini_file.gotg" &&
            mv "$gotg_ini_file.gotg" "$gotg_ini_file"
        }

        # Only where this environment owns its Dolphin configuration. Otherwise
        # this would be reaching into the settings of the player's own Dolphin
        # install, which is not ours to change. Tested at runtime rather than
        # against `isolate` here, so that a game file turning isolation on gets
        # this too.
        if [ "''${XDG_CONFIG_HOME:-}" = "$state/config" ]; then
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Input BackgroundInput True

          # Straight to the game; -b already skips the UI. Dolphin takes this
          # from its ini rather than the command line, so it reads the same
          # decision lib.nix made — True from Steam, False at a desk.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Display Fullscreen "$([ -n "$gotg_fullscreen" ] && echo True || echo False)"

          # An NKit-processed disc opens a modal warning before the game, with a
          # "don't show this again" box — which is fine at a desk and is a
          # session that never starts on a sofa, or inside a split-screen frame
          # where nothing has told the dialog where to go. The library is
          # largely NKit RVZ, so this is answered once here rather than per
          # environment by whoever finds it.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Interface SkipNKitWarning True

          # "Allow Usage Statistics Reporting?" -- Dolphin's first-run question,
          # a modal that nobody can answer from a sofa or inside a split-screen
          # frame, where it came up as a window with no slot on a Deck. Asked
          # and answered here: no, and do not ask again.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Analytics PermissionAsked True
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Analytics Enabled False

          # "Do you want to stop the current emulation?" — which nobody can
          # answer with a controller, and which is the last thing between a
          # game and the kill switch.
          #
          # It does not protect a save; it costs one. gotg-killswitch sends
          # SIGTERM, waits five seconds and then SIGKILLs, and Dolphin spends
          # those five seconds holding a modal dialog open instead of writing
          # its memory card. Off, the SIGTERM is taken and the shutdown is the
          # orderly one; on, every stop is the hard one.
          #
          # These consoles had a power switch, and pressing it was not a
          # question.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Interface ConfirmStop False

          # Vulkan rather than Dolphin's OpenGL default: the Mesa/RDNA2
          # handhelds this targets run markedly faster on it.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            Core GFXBackend Vulkan

          # What reads as "a little slow" is usually shader compilation, not
          # throughput. Mode 2 (hybrid ubershaders) draws through the
          # ubershader while the specialized shader compiles in the
          # background, and the warm-up compile clears the cached backlog
          # before the game starts instead of as stutter inside it.
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/GFX.ini" \
            Settings ShaderCompilationMode 2
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/GFX.ini" \
            Settings WaitForShadersBeforeStarting True

          # The overlay's Video rows (overlaySettings above): a FIFO Dolphin
          # opens as an input device, its buttons bound to the hotkeys, and
          # hotkeys taken without focus, since the overlay is on top.
          gotg_dolphin_data="''${XDG_DATA_HOME:-$state/data}/dolphin-emu"
          mkdir -p "$gotg_dolphin_data/Pipes"
          [ -p "$gotg_dolphin_data/Pipes/gotg" ] || mkfifo "$gotg_dolphin_data/Pipes/gotg"
          gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/Dolphin.ini" \
            General HotkeysRequireFocus False
          gotg_hotkeys="$XDG_CONFIG_HOME/dolphin-emu/Hotkeys.ini"
          # A Hotkeys.ini replaces every default binding (InputConfig.cpp), so
          # a first one carries the defaults GOTG uses: save states, F9.
          if [ ! -f "$gotg_hotkeys" ]; then
            {
              echo "[Hotkeys]"
              echo "Device = XInput2/0/Virtual core pointer"
              echo "General/Toggle Pause = F10"
              echo "General/Toggle Fullscreen = @(Alt+Return)"
              for n in 1 2 3 4 5 6 7 8; do
                echo "Load State/Load State Slot $n = F$n"
                echo "Save State/Save State Slot $n = @(Shift+F$n)"
              done
            } >"$gotg_hotkeys"
          fi
          gotg_pipe() { echo "\`Pipe/0/gotg:Button $1\`"; }
          gotg_ini_set "$gotg_hotkeys" Hotkeys "General/Take Screenshot" "F9 | $(gotg_pipe Y)"
          gotg_ini_set "$gotg_hotkeys" Hotkeys "Graphics Toggles/Toggle Aspect Ratio" "$(gotg_pipe A)"
          gotg_ini_set "$gotg_hotkeys" Hotkeys "Internal Resolution/Increase IR" "$(gotg_pipe B)"
          gotg_ini_set "$gotg_hotkeys" Hotkeys "Internal Resolution/Decrease IR" "$(gotg_pipe X)"

          # Internal resolution, from the player's own preference rather than
          # this flake: what looks right depends on the screen in front of you,
          # which is not something a derivation can know.
          #
          # Dolphin scales by whole multiples of the GameCube's 640x528, and
          # labels them by the width that lands on: 640*N wide, so 3x is 1080p
          # and 4K is 6x. Read off Dolphin's own label format, not guessed.
          gotg_res=default
          if [ -f "$GOTG_USER_CONFIG/video.json" ]; then
            gotg_res="$(${pkgs.jq}/bin/jq -r '.resolution // "default"' \
              "$GOTG_USER_CONFIG/video.json" 2>/dev/null || echo default)"
          fi

          gotg_scale=""
          case "$gotg_res" in
            default | native) gotg_scale="" ;;
            720p) gotg_scale=2 ;;
            1080p) gotg_scale=3 ;;
            1440p) gotg_scale=4 ;;
            4k | 4K) gotg_scale=6 ;;
            5k | 5K) gotg_scale=8 ;;
            [1-8]x) gotg_scale="''${gotg_res%x}" ;;
            *)
              echo "gotg: unknown resolution '$gotg_res' in $GOTG_USER_CONFIG/video.json" >&2
              echo "gotg: expected default, 720p, 1080p, 1440p, 4k, 5k, or 1x-8x" >&2
              ;;
          esac

          # "default" writes nothing at all, deliberately. It means this is not
          # ours to manage, so whatever Dolphin or the player set in its own
          # settings screen survives — rather than being reset on every launch.
          if [ -n "$gotg_scale" ]; then
            gotg_ini_set "$XDG_CONFIG_HOME/dolphin-emu/GFX.ini" \
              Settings InternalResolution "$gotg_scale"
          fi
        fi
      '';

      windows =
        if windowsEmulator == null then
          { reason = "no Windows Dolphin was handed to this platform"; }
        else
          dolphinWindows windowsEmulator;
    };

}
