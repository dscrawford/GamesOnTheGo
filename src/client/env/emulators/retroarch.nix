# RetroArch, one libretro core per platform.
{ pkgs, lib }:
let
  cfgLine = k: v: "${k} = \"${toString v}\"";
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
    input_joypad_driver = "udev";
    input_autodetect_enable = "true";
    # The overlay presses these for its save-state menu (saveStates below).
    input_save_state = "f5";
    input_load_state = "f7";
    state_slot = "1";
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
    network_cmd_enable = "false";
    menu_show_core_updater = "false";
    menu_show_online_updater = "false";
  };
in
{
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
      # Shell run at the end of preLaunch, with $ra (RetroArch's directory
      # under {state}) set: the one-time import of another emulator's saves.
      importSaves ? "",
      recipe ? null,
    }:
    let
      machines = lib.unique (lib.attrNames machineSettings ++ lib.attrNames machineCoreOptions);
      cfgFor = m: cfgFile "retroarch-${platform}-${m}.cfg" (settings // (machineSettings.${m} or { }));
      optsFor =
        m: cfgFile "core-options-${platform}-${m}.cfg" (coreOptions // (machineCoreOptions.${m} or { }));
      # deck-external's arm first: without one, a docked Deck is a deck.
      pick =
        f:
        lib.concatMapStrings (m: ''
          ${lib.removeSuffix "-external" m}:1) ${f m} ;;
        '') (lib.filter (lib.hasSuffix "-external") machines)
        + lib.concatMapStrings (m: ''
          ${m}:*) ${f m} ;;
        '') (lib.filter (m: !lib.hasSuffix "-external" m) machines);
    in
    {
      emulator = pkgs.retroarch-bare;
      bin = "retroarch";
      isolate = true;
      fullscreenFlag = "--fullscreen";
      padEmulator = "retroarch";
      path = [ pkgs.gawk ];
      # Not preLaunch, which a game's file replaces: default.nix runs this first.
      setup = ''
        ra="$state/config/retroarch"
        mkdir -p "$ra/autoconfig/udev" "$state/saves/retroarch" "$state/states" "$state/system"
        # RetroArch reads one autoconfig directory, and danstick writes its
        # players' profiles into it, so the shipped database is copied in.
        if [ ! -e "$ra/autoconfig/.seeded" ]; then
          cp -rn --no-preserve=mode ${pkgs.retroarch-joypad-autoconfig}/share/libretro/autoconfig/. "$ra/autoconfig/"
          touch "$ra/autoconfig/.seeded"
        fi
        touch "$ra/danstick.cfg"

        cfg=${cfgFor "default"} opts=${optsFor "default"}
        case "''${GOTG_MACHINE:-}:''${GOTG_EXTERNAL_DISPLAY:-0}" in
        ${pick (m: "cfg=${cfgFor m} opts=${optsFor m}")}
        esac
        {
          cat "$cfg" "$ra/danstick.cfg"
          printf '%s = "%s"\n' \
            savefile_directory "$state/saves/retroarch" \
            savestate_directory "$state/states" \
            system_directory "$state/system" \
            joypad_autoconfig_dir "$ra/autoconfig" \
            input_remapping_directory "$ra/remaps" \
            core_options_path "$ra/core-options.cfg"
        } >"$ra/gotg.cfg"

        # Core options are RetroArch's file to write too: ours replace their
        # own keys in it each launch, and the rest are left as they were.
        touch "$ra/core-options.cfg"
        awk -F' = ' 'NR == FNR { ours[$1] = 1; print; next } !($1 in ours)' \
          "$opts" "$ra/core-options.cfg" >"$ra/core-options.cfg.new"
        mv "$ra/core-options.cfg.new" "$ra/core-options.cfg"
        ${lib.optionalString (remap != { }) ''
          mkdir -p "$ra/remaps/${library}"
          cp --no-preserve=mode ${cfgFile "${platform}.rmp" remap} "$ra/remaps/${library}/${library}.rmp"
        ''}
        ${importSaves}
      '';
      args = [
        "{fullscreen}"
        "--config"
        "{state}/config/retroarch/retroarch.cfg"
        "--appendconfig"
        "{state}/config/retroarch/gotg.cfg"
        "-L"
        "${core}/lib/retroarch/cores/${coreLib}"
        "{target}"
      ];
      # For checks: what the pads go through on their way to the core.
      retroarch = { inherit coreOptions remap; };
      recipes = lib.optionalAttrs (recipe != null) recipe;
      saves = [ "saves/**" ];
      saveStates = {
        files = "states/{game}.state{slot}";
        slots = 1;
        save = [ "F5" ];
        load = [ "F7" ];
      };
    };
}
