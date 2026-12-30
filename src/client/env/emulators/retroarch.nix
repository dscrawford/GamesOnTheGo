# RetroArch, one libretro core per platform.
{ pkgs, lib }:
let
  cfgLine = k: v: "${k} = \"${toString v}\"";
  # RetroArch's default; only ever one game runs.
  commandPort = 55355;
  # Also where the overlay's Shader row reads back the preset in effect.
  logFile = "{state}/config/retroarch/retroarch.log";
  shaders = "${pkgs.libretro-shaders-slang}/share/libretro/shaders/shaders_slang";
  cfgFile =
    name: settings: pkgs.writeText name (lib.concatLines (lib.mapAttrsToList cfgLine settings));

  # What every platform gets. The paths into {state} are written at launch,
  # since a store file cannot name the state directory.
  settings = {
    video_driver = "vulkan";
    video_vsync = "true";
    # Paced by the display, with the audio rate nudged to match: the steady
    # frame times ares' audio-paced loop never had on the Deck.
    audio_sync = "true";
    audio_rate_control = "true";
    video_windowed_fullscreen = "true";
    # The overlay takes focus over the game; a pause then would freeze it.
    pause_nonactive = "false";
    input_menu_toggle_gamepad_combo = "0";
    input_joypad_driver = "sdl2";
    input_autodetect_enable = "true";
    # The keys the overlay presses (saveStates below), pinned over anything
    # bound in RetroArch's menu. No state_slot: RetroArch sets the slot to 0
    # whenever content loads (command.c, command_event_set_savestate_auto_index),
    # so the overlay steps to its slot with F7 and back with F6.
    input_save_state = "f2";
    input_load_state = "f4";
    input_state_slot_increase = "f7";
    input_state_slot_decrease = "f6";
    savestate_auto_index = "false";
    # The save is on disk within seconds of the game writing it, not only at
    # a clean exit.
    autosave_interval = "10";
    savestate_auto_load = "false";
    savestate_auto_save = "false";
    quit_press_twice = "true";
    sort_savefiles_enable = "false";
    sort_savestates_enable = "false";
    sort_savefiles_by_content_enable = "false";
    sort_savestates_by_content_enable = "false";
    menu_driver = "ozone";
    assets_directory = "${pkgs.retroarch-assets}/share/retroarch/assets";
    libretro_info_path = "${pkgs.libretro-core-info}/share/retroarch/cores";
    global_core_options = "true";
    # The overlay's Shader row (overlaySettings below) sends SET_SHADER here.
    network_cmd_enable = "true";
    network_cmd_port = toString commandPort;
    menu_show_core_updater = "false";
    menu_show_online_updater = "false";
  };
in
{
  # One frame of run-ahead in a second instance: the core's own input lag
  # taken out, at about twice its CPU, which an 8/16-bit core can spare.
  retroarchRunAhead = {
    run_ahead_enabled = "true";
    run_ahead_frames = "1";
    run_ahead_secondary_instance = "true";
    run_ahead_hide_warnings = "true";
  };

  # A remap delivering the bottom face as the console's A and the right as
  # its B, where ares put them (data/ares-pads.json); RetroArch's SDL profile
  # has them the other way round, as RetroPad B and A.
  retroarchAresAB =
    lib.foldl'
      (
        a: n:
        a
        // {
          "input_player${toString n}_btn_b" = "8";
          "input_player${toString n}_btn_a" = "0";
        }
      )
      { }
      [
        1
        2
        3
        4
      ];

  # The left stick presses the D-pad too (ANALOG_DPAD_LSTICK), for a console
  # whose games read nothing else; RetroArch leaves it off.
  retroarchStickDpad = lib.genAttrs (map (n: "input_player${toString n}_analog_dpad_mode") [
    1
    2
    3
    4
  ]) (_: "1");

  retroarchPlatform =
    {
      platform,
      # The libretro core's package, and its .so under lib/retroarch/cores.
      core,
      coreLib,
      # RetroArch settings and core options per machine (deck, desktop,
      # deck-external; see machine.sh), over the defaults above. A machine
      # with no entry gets the defaults alone.
      machineSettings ? { },
      coreOptions ? { },
      machineCoreOptions ? { },
      # The core's library name (its remap directory) and its RetroPad remap,
      # { input_player1_btn_a = "1"; }: what each button the pad's profile
      # names is delivered to the core as. Rewritten each launch.
      library ? null,
      remap ? { },
      # Shell run before RetroArch starts and after it exits, with $state and
      # $saves (the save set's directory) set and RetroArch's own saves in
      # $state/retroarch/saves: for a platform whose saves the store keeps in
      # another emulator's files.
      beforeRun ? "",
      afterRun ? "",
      # Shell run every 30 s while RetroArch runs, so the save set (and the
      # store's watcher) sees a save made mid-session, not only at exit.
      duringRun ? "",
      # Per game, by catalog id (or <id>.<variant>): { options, machine.<m> },
      # written as RetroArch's per-game .opt over the layers above.
      games ? { },
      recipe ? null,
      # RetroArch settings for every machine on this platform, under machineSettings.
      platformSettings ? { },
      # A save set kept in ares' files, the cartridge platforms' since they
      # left ares: { dir = "Super Famicom"; format = "raw"; } (ares-srm.py).
      # Each launch builds the game's .srm from its ares file and each exit,
      # and every 30 s of play, writes it back.
      aresSaves ? null,
    }:
    let
      machines = lib.unique (lib.attrNames machineSettings ++ lib.attrNames machineCoreOptions);
      cfgFor =
        m:
        cfgFile "retroarch-${platform}-${m}.cfg" (
          settings // platformSettings // (machineSettings.${m} or { })
        );
      aresSrm =
        mode:
        lib.optionalString (aresSaves != null) ''
          ${pkgs.python3}/bin/python3 -I ${./ares-srm.py} ${mode} ${aresSaves.format} \
            "$saves/saves/${aresSaves.dir}" "''${!#}" "$state/retroarch/saves/$gotg_srm" "$state/retroarch/kept" \
            || echo "gotg: could not ${mode} the ${platform} save for $gotg_srm" >&2
        '';
      aresStem = lib.optionalString (aresSaves != null) ''
        # RetroArch names the .srm for the content, as ares names its file.
        gotg_srm="''${!#}"
        gotg_srm="''${gotg_srm##*/}"
        gotg_srm="''${gotg_srm%.*}.srm"
        # The browser plays the same core: its save, pulled by the client, and
        # the link its pushes find this game's ares file by (saves-web.sh).
        if [ -n "''${GOTG_WEB_SAVE:-}" ]; then
          ${pkgs.python3}/bin/python3 -I ${./ares-srm.py} web-in ${aresSaves.format} \
            "$saves/saves/${aresSaves.dir}" "''${!#}" "$state/retroarch/kept" "$saves/web" "$GOTG_WEB_SAVE" \
            || echo "gotg: could not compare the browser's save for $gotg_srm" >&2
        fi
      '';
      optionsOn = m: coreOptions // (machineCoreOptions.${m} or { });
      optsFor = m: cfgFile "core-options-${platform}-${m}.cfg" (optionsOn m);
      # A per-game .opt replaces the global options file, so it holds them all.
      gameOptions =
        key: m:
        let
          g = games.${key};
        in
        optionsOn m // (g.options or { }) // ((g.machine or { }).${m} or { });
      tuned = lib.filterAttrs (_: g: g ? options || g ? machine) games;
      optMachines = lib.unique (
        [ "default" ]
        ++ machines
        ++ lib.concatMap (g: lib.attrNames (g.machine or { })) (lib.attrValues tuned)
      );
      gameOpts = pkgs.linkFarm "retroarch-${platform}-game-options" (
        lib.concatMap (
          key:
          map (m: {
            name = "${key}.${m}.opt";
            path = pkgs.writeText "${key}.${m}.opt" (
              "# gotg: ${key}, ${m}\n" + lib.concatLines (lib.mapAttrsToList cfgLine (gameOptions key m))
            );
          }) optMachines
        ) (lib.attrNames tuned)
      );
      # deck-external's arm first: without one, a docked Deck is a deck.
      pick =
        f:
        lib.concatMapStrings (m: ''
          ${lib.removeSuffix "-external" m}:1) ${f m} gotg_ra_machine=${m} ;;
        '') (lib.filter (lib.hasSuffix "-external") machines)
        + lib.concatMapStrings (m: ''
          ${m}:*) ${f m} gotg_ra_machine=${m} ;;
        '') (lib.filter (m: !lib.hasSuffix "-external" m) machines);
    in
    {
      # Its .srm saves are not ares' files, so a Windows ares would not share
      # them; the ares alternative (`-ares`) is what has a Windows build.
      windows.reason = "RetroArch has no Windows build yet; the ${platform} ares alternative has one";
      # RetroArch, between beforeRun and afterRun. A TERM (the kill switch, the
      # overlay's restart) is passed on, and afterRun still runs.
      emulator = pkgs.writeShellScriptBin "retroarch" ''
        state="$GOTG_RETROARCH_STATE"
        # The save set played: another environment's, for a twin.
        saves="''${GOTG_ENV_SAVES:-$state}"
        ${lib.optionalString (tuned != { }) ''
          # RetroArch reads a game's .opt by the content's name, which only
          # the command line knows; ours are rewritten each launch.
          content="''${!#}" key="''${GOTG_GAME_KEY:-''${GOTG_GAME_ID:-}}"
          dir="$state/config/retroarch/${library}"
          mkdir -p "$dir"
          grep -l '^# gotg: ' "$dir"/*.opt 2>/dev/null | xargs -r rm -f
          opt=${gameOpts}/"$key.''${GOTG_RETROARCH_MACHINE:-default}.opt"
          [ -f "$opt" ] || opt=${gameOpts}/"$key.default.opt"
          if [ -n "$key" ] && [ -f "$opt" ]; then
            name="''${content##*/}"
            cp --no-preserve=mode "$opt" "$dir/''${name%.*}.opt"
            if [ -n "''${GOTG_RETROARCH_CORE_SET:-}" ]; then
              printf '%s\n' "$GOTG_RETROARCH_CORE_SET" >"$dir/over"
              awk -F' = ' 'NR == FNR { ours[$1] = 1; print; next } !($1 in ours)' "$dir/over" "$dir/''${name%.*}.opt" >"$dir/new"
              mv "$dir/new" "$dir/''${name%.*}.opt"
              rm -f "$dir/over"
            fi
            echo "gotg: RetroArch options for $key ($GOTG_RETROARCH_MACHINE)" >&2
          fi
        ''}
        ${aresStem}
        ${aresSrm "pack"}
        ${beforeRun}
        "''${GOTG_RETROARCH_BIN:-${pkgs.retroarch-bare}/bin/retroarch}" "$@" &
        child=$!
        ${lib.optionalString (duringRun != "" || aresSaves != null) ''
          # Ends within a second of RetroArch, after any sync it is in.
          (
            n=0
            while sleep 1 && kill -0 "$child" 2>/dev/null; do
              n=$((n + 1))
              [ $((n % 30)) -ne 0 ] || { ${aresSrm "sync"} ${duringRun} }
            done
          ) &
          during=$!
        ''}
        trap 'kill -TERM "$child" 2>/dev/null' TERM INT HUP
        status=0
        wait "$child" || status=$?
        while kill -0 "$child" 2>/dev/null; do wait "$child" || status=$?; done
        ${lib.optionalString (duringRun != "" || aresSaves != null) ''
          wait "$during" 2>/dev/null
        ''}
        ${aresSrm "unpack"}
        ${afterRun}
        exit "$status"
      '';
      bin = "retroarch";
      isolate = true;
      fullscreenFlag = "--fullscreen";
      padEmulator = "retroarch";
      path = [ pkgs.gawk ];
      # Not preLaunch, which a game's file replaces: default.nix runs this first.
      setup = ''
        ra="$state/config/retroarch"
        mkdir -p "$ra/autoconfig/sdl2" "$state/retroarch/saves" "$state/states" "$state/system"
        # RetroArch reads one autoconfig directory, and gotg writes its seats'
        # profiles into it (pads-retroarch.sh), so the shipped database is
        # copied in for a pad nobody seated.
        if [ ! -e "$ra/autoconfig/.seeded" ]; then
          cp -rn --no-preserve=mode ${pkgs.retroarch-joypad-autoconfig}/share/libretro/autoconfig/. "$ra/autoconfig/"
          touch "$ra/autoconfig/.seeded"
        fi
        touch "$ra/pads.cfg"
        # RetroArch's own file, which its menu saves to. It must exist: with
        # no --config file RetroArch skips --appendconfig (configuration.c,
        # config_load_file), so a first launch ran on its defaults, none of
        # gotg.cfg: udev, no seats, glcore.
        [ -s "$ra/retroarch.cfg" ] ||
          echo "# RetroArch's own settings; gotg.cfg is appended over them each launch." >"$ra/retroarch.cfg"

        cfg=${cfgFor "default"} opts=${optsFor "default"} gotg_ra_machine=default
        case "''${GOTG_MACHINE:-}:''${GOTG_EXTERNAL_DISPLAY:-0}" in
        ${pick (m: "cfg=${cfgFor m} opts=${optsFor m}")}
        esac
        {
          cat "$cfg" "$ra/pads.cfg"
          printf '%s = "%s"\n' \
            savefile_directory "$state/retroarch/saves" \
            savestate_directory "$state/states" \
            system_directory "$state/system" \
            joypad_autoconfig_dir "$ra/autoconfig" \
            input_remapping_directory "$ra/remaps" \
            rgui_config_directory "$ra" \
            game_specific_options true \
            core_options_path "$ra/core-options.cfg"
        } >"$ra/gotg.cfg"
        # A one-off over all of it (scripts/deck-n64-bench.sh): `key = "value"`
        # lines, for RetroArch and for the core.
        gotg_ra_over() {
          [ -n "$2" ] || return 0
          printf '%s\n' "$2" >"$1.over"
          awk -F' = ' 'NR == FNR { ours[$1] = 1; print; next } !($1 in ours)' "$1.over" "$1" >"$1.new"
          mv "$1.new" "$1"
          rm -f "$1.over"
        }
        # The overlay's Aspect row (overlaySettings below), kept for this launch.
        # Always written once chosen: RetroArch saves the last one in its own file.
        gotg_ra_aspect=""
        [ ! -f "$state/settings/video.aspect" ] || read -r gotg_ra_aspect <"$state/settings/video.aspect" || true
        case "$gotg_ra_aspect" in
        core) gotg_ra_over "$ra/gotg.cfg" 'aspect_ratio_index = "22"' ;;
        4x3) gotg_ra_over "$ra/gotg.cfg" 'aspect_ratio_index = "0"' ;;
        stretch) gotg_ra_over "$ra/gotg.cfg" 'aspect_ratio_index = "24"' ;;
        esac
        gotg_ra_over "$ra/gotg.cfg" "''${GOTG_RETROARCH_SET:-}"

        # Core options are RetroArch's file to write too: ours replace their
        # own keys in it each launch, and the rest are left as they were.
        touch "$ra/core-options.cfg"
        awk -F' = ' 'NR == FNR { ours[$1] = 1; print; next } !($1 in ours)' \
          "$opts" "$ra/core-options.cfg" >"$ra/core-options.cfg.new"
        mv "$ra/core-options.cfg.new" "$ra/core-options.cfg"
        gotg_ra_over "$ra/core-options.cfg" "''${GOTG_RETROARCH_CORE_SET:-}"
        ${lib.optionalString (remap != { }) ''
          mkdir -p "$ra/remaps/${library}"
          cp --no-preserve=mode ${cfgFile "${platform}.rmp" remap} "$ra/remaps/${library}/${library}.rmp"
        ''}
        export GOTG_RETROARCH_STATE="$state" GOTG_RETROARCH_MACHINE="$gotg_ra_machine"
      '';
      args = [
        "{fullscreen}"
        # What RetroArch ran with, for gotg qa: the config it loaded and
        # appended, its joypad and video drivers, the pads it seated.
        "--verbose"
        "--log-file"
        logFile
        "--config"
        "{state}/config/retroarch/retroarch.cfg"
        "--appendconfig"
        "{state}/config/retroarch/gotg.cfg"
        "-L"
        "${core}/lib/retroarch/cores/${coreLib}"
        "{target}"
      ];
      # For checks: what the pads go through on their way to the core.
      retroarch = {
        inherit
          coreOptions
          remap
          gameOptions
          gameOpts
          ;
        # The settings every launch appends, for tests/e2e's save states.
        cfg = cfgFor "default";
      };
      recipes = lib.optionalAttrs (recipe != null) recipe;
      # Live through the command port: SET_SHADER (command.c, command_set_shader,
      # at 1.22.2) loads a preset over the running game, and RetroArch logs the
      # preset it applied (video_shader_parse.c, MSG_APPLYING_SHADER).
      overlaySettings = {
        retroarch.port = commandPort;
        # RetroArch draws at the panel's size, so gamescope has nothing to scale.
        without = [ "video.scaler" ];
        rows = [
          # Not settable live in 1.22.2 (docs/overlay-settings.md): the launch
          # writes aspect_ratio_index (gfx/video_defines.h; 24 is Full).
          {
            id = "video.aspect";
            section = "Video";
            label = "Aspect (next launch)";
            choices = [
              {
                value = "core";
                label = "Original";
              }
              {
                value = "4x3";
                label = "4:3";
              }
              {
                value = "stretch";
                label = "Stretch";
              }
            ];
            default = "core";
            apply = {
              via = "launch";
              at = "{state}/settings/video.aspect";
            };
          }
          {
            id = "video.shader";
            section = "Video";
            label = "Shader";
            observe = "colors";
            choices = [
              {
                value = "nearest";
                label = "Sharp";
              }
              {
                value = "bilinear";
                label = "Smooth";
              }
              {
                value = "crt";
                label = "CRT";
              }
              {
                value = "lcd";
                label = "LCD";
              }
            ];
            default = "nearest";
            apply = {
              via = "retroarch";
              commands = {
                nearest = "SET_SHADER ${shaders}/nearest.slangp";
                bilinear = "SET_SHADER ${shaders}/bilinear.slangp";
                crt = "SET_SHADER ${shaders}/crt/crt-easymode.slangp";
                lcd = "SET_SHADER ${shaders}/handheld/lcd-grid-v2.slangp";
              };
            };
            read = {
              via = "log";
              file = logFile;
              after = "[Shaders] Applying shader:";
              values = {
                nearest = "/nearest.slangp";
                bilinear = "/bilinear.slangp";
                crt = "/crt-easymode.slangp";
                lcd = "/lcd-grid-v2.slangp";
              };
            };
          }
        ];
      };
      saves = [ "saves/**" ];
      # Slot N is RetroArch's slot N (.stateN); its slot 0 (.state, no
      # digit) is never one of ours.
      saveStates = {
        files = "states/{game}.state{slot}";
        slots = 4;
        save = [ "F2" ];
        load = [ "F4" ];
        up = [ "F7" ];
        down = [ "F6" ];
      };
    };
}
