# ares, for the cartridge platforms that share it.
{
  pkgs,
  lib,
  windowsEmulators,
}:
let
  # Where ares put saves before it was told otherwise: beside the ROM, named
  # for it. `gotg saves adopt` copies these forward, into saves/<system>.
  aresLegacyPaths =
    platform: system:
    lib.optionals (system != null) (
      map
        (ext: {
          from = "$GAMES/${platform}/*.${ext}";
          into = "saves/${system}";
        })
        [
          "ram"
          "eeprom"
          "flash"
          "rtc"
          "iram"
          "bsx"
          "dram"
        ]
    );
in
{
  inherit aresLegacyPaths;

  # ares as the twin of a platform on RetroArch, playing that platform's save
  # set, which stays in ares' files: they are copied into this environment
  # before ares starts and back after it exits, so its save states (beside
  # them, which ares cannot put elsewhere) stay its own. Whatever a copy would
  # replace is kept in ares/kept first.
  aresTwin =
    {
      # The directory under saves/ ares files this platform's saves in.
      dir,
      # The save files' extensions, beside the save states.
      exts,
    }:
    let
      files = from: lib.concatMapStringsSep " " (e: ''"${from}/saves/${dir}"/*.${e}'') exts;
    in
    {
      emulator = pkgs.writeShellScriptBin "ares" ''
        state="$GOTG_ARES_STATE" saves="''${GOTG_ARES_SAVES:-$GOTG_ARES_STATE}"
        copy() {
          for f in ${files "$1"}; do
            [ -f "$f" ] || continue
            to="$2/saves/${dir}/''${f##*/}"
            ! cmp -s "$f" "$to" || continue
            if [ -f "$to" ]; then
              mkdir -p "$state/ares/kept"
              cp -p "$to" "$state/ares/kept/''${f##*/}.$(date -u +%Y%m%dT%H%M%SZ)"
            fi
            mkdir -p "$2/saves/${dir}"
            cp -p "$f" "$to"
          done
        }
        if [ "$saves" != "$state" ]; then
          copy "$saves" "$state"
          # Save states made when the platform itself ran ares are this
          # twin's now; one already here is never replaced.
          for f in "$saves/saves/${dir}"/*.bs[0-9]; do
            [ -f "$f" ] && [ ! -e "$state/saves/${dir}/''${f##*/}" ] || continue
            mkdir -p "$state/saves/${dir}"
            cp -p "$f" "$state/saves/${dir}/"
          done
        fi
        "''${GOTG_ARES_BIN:-${pkgs.ares}/bin/ares}" "$@" &
        child=$!
        trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP
        status=0
        wait "$child" || status=$?
        while kill -0 "$child" 2>/dev/null; do wait "$child" || status=$?; done
        [ "$saves" = "$state" ] || copy "$state" "$saves"
        exit "$status"
      '';
      setup = ''
        export GOTG_ARES_STATE="$state" GOTG_ARES_SAVES="''${saves_state:-$state}"
      '';
    };

  # It does not consult XDG for saves. Emulator::locate reads settings.paths.saves,
  # which is empty by default, and falls back to the ROM's own path with the
  # extension swapped — so a memory save lands in ~/Games next to the ROM, where
  # env-snes and env-snes-world_super_metroid would also be writing over each
  # other. Paths/Saves is that setting, and **the trailing slash is load-bearing**:
  # ares concatenates it with the filename without inserting a separator.
  #
  # ares restores command-line overrides before it saves settings, so passing
  # this never rewrites the user's own settings.bml.
  #
  # The platforms share this because what they share is the part that has to be
  # right. A platform that needs to differ stops calling this and says so.
  aresPlatform =
    {
      platform,
      # The ares console section this platform's games appear under. Only set
      # where it has been read off a real settings.bml — ares creates the
      # section on first run, so it cannot be derived from the platform slug,
      # and a wrong name would write bindings nothing ever reads.
      console ? null,
      # Which core to run, as `ares --help` lists it. Unset, ares picks by file
      # extension and prompts when more than one core claims it (both Game Boy
      # cores do) — naming it here makes that choice once, not per launch.
      aresSystem ? null,
      # The directory ares files this platform's saves in (a subdirectory of
      # Paths/Saves, not Paths/Saves itself) — distinct from `aresSystem`, since
      # ares names it for the cartridge, not the core it ran.
      #
      # Measured on ares v148 with `--system "Game Boy Color"`: both a
      # CGB-enhanced and a CGB-only cart saved into "{state}/saves/Game Boy/",
      # never "Game Boy Color/" — the empty "Game Boy Color" directory under
      # env-gb is the older, guessed answer.
      #
      # This is what an older save is adopted into. A wrong guess writes it
      # somewhere ares never reads, indistinguishable from losing it — so an
      # unconfirmed directory adopts nothing.
      system ? null,
      # What the catalog can attach beside a game and how it installs: a
      # helpers.bundleRecipe, for a platform whose games take mods as extras.
      # Unset, the platform declares no recipe and every game stays a plain file.
      recipe ? null,
      # ares settings for one machine (lib.nix's machineArgs), as `--setting`
      # pairs: { deck = { "Video/Quality" = "HD"; }; }. They come after the
      # pins below, and ares keeps the last value it is given, so a machine
      # can override those; `gotg play` arguments come later still.
      machineSettings ? { },
    }:
    {
      emulator = pkgs.ares;
      bin = "ares";
      isolate = true;
      # Not --fullscreen: that re-creates ares' GL window as an override-redirect
      # child of the X root (ruby/video/glx.cpp), which Xwayland under sway or
      # cage shows by luck -- black and stuck when it loses, and it lost on a
      # desktop every time. This one fullscreens the GTK window the compositor
      # manages, and the GL output stays where it was.
      fullscreenFlag = "--pseudofullscreen";
      padConsole = console;
      # The overlay's Aspect row, kept for this launch: ares takes the last
      # --setting it is given, and {machine} is where these land.
      setup = ''
        gotg_ares_aspect=""
        [ ! -f "$state/settings/video.aspect" ] || read -r gotg_ares_aspect <"$state/settings/video.aspect" || true
        case "$gotg_ares_aspect" in
        original) gotg_machine_args+=(--setting Video/Output=Scale) ;;
        integer) gotg_machine_args+=(--setting Video/Output=Integer) ;;
        stretch) gotg_machine_args+=(--setting Video/Output=Stretch) ;;
        esac
      '';
      overlaySettings = {
        # ares draws at the panel's size, so gamescope has nothing to scale.
        without = [ "video.scaler" ];
        # Video/Output (desktop-ui/program/platform.cpp at v148) is read at
        # start; live it is ares' GTK menu only.
        rows = [
          {
            id = "video.aspect";
            section = "Video";
            label = "Aspect (next launch)";
            choices = [
              {
                value = "original";
                label = "Original";
              }
              {
                value = "integer";
                label = "Integer";
              }
              {
                value = "stretch";
                label = "Stretch";
              }
            ];
            default = "original";
            apply = {
              via = "launch";
              at = "{state}/settings/video.aspect";
            };
          }
        ];
      };
      args = [
        # A launch from the sofa goes straight to the game; the windowed UI is
        # one Esc away when wanted. Expands to nothing from a terminal — see
        # the gotg_fullscreen block in lib.nix for why that is the default.
        "{fullscreen}"
        "--setting"
        "Paths/Saves={state}/saves/"
        # Hotkeys while another window has focus. ares drops them otherwise
        # unless it is in true fullscreen (input/hotkeys.cpp, pollHotkeys), and
        # --pseudofullscreen is not: the overlay's menu holds the focus when it
        # presses F5 or F7. Pause, the default, also froze the game under it.
        "--setting"
        "Input/Defocus=Allow"

        # Audio latency, and it is not a preference — it is the difference
        # between sound and crackling.
        #
        # ruby/audio/sdl.cpp sizes its buffer as (latency * frequency) / 1000,
        # and ares v148 starts a fresh environment with latency 0. It never
        # recovers: initialize() writes the negotiated rate back into
        # `frequency` but never into `latency`, so Audio::latency() keeps
        # returning 0, hasLatency(0) stays false, and audioLatencyUpdate()
        # dutifully sets the setting to 0 again on every launch.
        #
        # A zero buffer is not silence, which is what makes it hard to place.
        # output() blocks while `bytesRemaining > _bufferSize`, so with a
        # buffer of 0 it waits for the device queue to drain *completely*
        # before writing each sample — the card is starved by construction and
        # the result is a permanent underrun.
        #
        # 60 has to be one of the values hasLatencies() lists — {10, 20, 40,
        # 60, 80, 100} — because a value outside it is rejected and replaced by
        # the same broken 0. Measured through PipeWire: without this the ares
        # node runs at quantum 960/48000, with it at 2880/48000, which is
        # exactly the (60 * 48000) / 1000 the source asks for.
        #
        # Frequency is pinned alongside it only so the buffer is right on the
        # very first initialize() rather than on the re-init a moment later;
        # that one does self-correct, since spec.freq is written back.
        #
        # Every ares platform, not just the one it was noticed on. The bug is
        # in ares, so it applies to all of them — the older environments here
        # escape it only because they were first run by an ares that still
        # negotiated a real latency, and would hit it the moment their state
        # was rebuilt.
        "--setting"
        "Audio/Frequency=48000"
        "--setting"
        "Audio/Latency=60"
        "{machine}"

        # No "now load a second ROM" dialog. A launch from here always names
        # exactly one game, and a modal file browser in front of it is
        # unanswerable from a sofa — there is no keyboard and the pad does not
        # drive a file dialog.
        #
        # Not hypothetical, and not only the 64DD. nintendo-64.cpp gates two
        # prompts on this: the 64DD disk, and a Transfer Pak asking for a Game
        # Boy cartridge for any cart whose database entry sets tpak. That is 19
        # games in ares' own table, ten of which are in this library — Pokémon
        # Stadium 1 and 2, Perfect Dark, Mario Golf, Mario Tennis among them.
        #
        # Safe for the rest: the flag only suppresses requests for *additional*
        # media, never the game named on the command line.
        "--no-file-prompt"
      ]
      ++ lib.optionals (aresSystem != null) [
        "--system"
        aresSystem
      ]
      ++ [ "{target}" ];
      machineArgs = lib.mapAttrs (
        _: settings:
        lib.concatLists (
          lib.mapAttrsToList (k: v: [
            "--setting"
            "${k}=${v}"
          ]) settings
        )
      ) machineSettings;
      recipes = lib.optionalAttrs (recipe != null) recipe;

      # The same ares (nix/windows/emulators/ares.nix, the release matching
      # pkgs.ares), told the same things where they still apply. Read off
      # ares v148's desktop-ui.cpp and ruby/, and run under Wine:
      #
      #   * --settings-file: the isolation `isolate` gives on Linux. Unasked,
      #     ares takes a settings.bml beside ares.exe, else the one in
      #     %LOCALAPPDATA%\ares\ an installed ares made -- shared by every
      #     game, and the user's own -- else creates one beside ares.exe.
      #     Pointed into {state}, each environment has its own; ares creates
      #     the file, and the directory exists (saves_dirs is under it).
      #   * Paths/Home: the <System>.sys directories ares writes (mia's
      #     System::locate), which would otherwise go to Systems\ beside the
      #     exe, i.e. into the unpacked bundle. Trailing slash as for Saves.
      #   * Not Audio/Frequency, Audio/Latency: the zero-latency starvation is
      #     ruby/audio/sdl.cpp's; Windows starts on WASAPI, whose shared-mode
      #     buffer is at least two device periods whatever Latency says, and
      #     which only accepts the mixer's own rate.
      #   * --fullscreen, not --pseudofullscreen: the override-redirect
      #     trouble is X11's (ruby/video/glx.cpp); on Windows it is plain
      #     exclusive-or-borderless fullscreen of the presentation window.
      #
      # No seed config: ares writes a complete settings.bml on first start.
      # The overlay's save-state hotkeys (states_prepare) are Linux only.
      windows = {
        emulator = windowsEmulators.ares;
        exe = "ares.exe";
        fullscreenFlag = "--fullscreen";
        args = [
          "{fullscreen}"
          "--settings-file"
          "{state}/settings.bml"
          "--setting"
          "Paths/Saves={state}/saves/"
          "--setting"
          "Paths/Home={state}/Systems/"
          "--no-file-prompt"
        ]
        ++ lib.optionals (aresSystem != null) [
          "--system"
          aresSystem
        ]
        ++ [ "{target}" ];
      };

      saves = [ "saves/**" ];
      # Nothing is bound in ares' Hotkey block until the launch writes it.
      saveStates = {
        files = "saves/*/{game}.bs{slot}";
        slots = 1;
        save = [ "F5" ];
        load = [ "F7" ];
        hotkeys = "ares";
      };
      # Save states are tied to the ares that wrote them, so one carried from
      # another machine may simply refuse to load. Memory saves always travel.
      saveExcludes = [ "saves/*.bs[0-9]" ];
      legacyPaths = aresLegacyPaths platform system;
    };

}
