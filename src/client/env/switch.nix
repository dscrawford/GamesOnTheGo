# Switch — Ryubing, the maintained Ryujinx fork, as nixpkgs dropped the
# original.
#
# Isolated, which is what makes the keys below land somewhere known: Ryujinx
# keeps everything under $XDG_CONFIG_HOME/Ryujinx, and reads its keys from the
# "system" directory inside that. Confirmed by running it against an empty
# config home and reading back the tree it created — Logs, sdcard, system, bis,
# profiles, games.
{
  pkgs,
  helpers,
  gotgPkgs,
  ...
}:
let
  inherit (import ./emulators/jq-edit.nix { inherit pkgs; }) gotgJqEdit;

  # Reads NCA headers to find what an install holds; see switch/content.py.
  contentPython = pkgs.python3.withPackages (p: [ p.cryptography ]);
in
{
  # Not pkgs.ryubing: the packaged 1.3.3 aborts when a large game outgrows
  # its 256 MB JIT cache — pkgs/ryubing/default.nix says how and restores the
  # 2 GB reservation upstream always had.
  emulator = gotgPkgs.ryubing;

  # A Switch release, and the updates and DLC the catalog attached to it,
  # unpacked into one directory on first install.
  recipes = helpers.switchRecipe;
  bin = "Ryujinx";
  isolate = true;
  args = [ "{target}" ];

  # Not generated bindings like ares and dolphin get — kept ones. See
  # pads-ryujinx.sh: Ryujinx's settings screen deletes a sleeping pad's entry
  # from Config.json on save, so the client keeps the last working set and puts
  # it back before a launch that would otherwise start unbound.
  #
  # And a pad that is bound should stay connected: with none, a game opens the
  # Switch's controller applet, which Ryubing 1.3.3 cannot show. With
  # ignore_missing_services pinned below the emulator no longer aborts on that
  # applet's unimplemented call, but the game still waits on a screen that
  # never opens. Seen on TOTK 1.4.3, 2026-09-04.
  padEmulator = "ryujinx";

  preLaunch = ''
    gotg_ryujinx_config="$XDG_CONFIG_HOME/Ryujinx/Config.json"

    # On a first run there is no config to edit yet — Ryujinx writes one on
    # startup — so the settings pinned below would not take until the *second*
    # launch. Starting it once writes the full default config, which is then
    # edited.
    #
    # With the display hidden, so it cannot put a window on screen: Ryujinx
    # takes no flag that means "just write the config and stop" — it treats an
    # unknown argument as a file to load, which is how the first attempt at
    # this opened a second window reporting it "couldn't find any application
    # in '--help'". Blinded it writes the config and exits on its own, seen and
    # discarded here.
    #
    # Seeding a few keys ourselves was the alternative and is worse: a config
    # with no version is rejected outright ("Failed to load config! Loading
    # the default config instead"), and one with a version but few keys leaves
    # the rest at whatever the deserialiser picks rather than at Ryujinx's own
    # defaults.
    if [ ! -f "$gotg_ryujinx_config" ]; then
      env -u DISPLAY -u WAYLAND_DISPLAY ${gotgPkgs.ryubing}/bin/Ryujinx >/dev/null 2>&1 || true

      # The config it just wrote binds a keyboard and no pad. The client keeps
      # a copy of whatever pad this environment last had bound — and seeds that
      # file from a sibling environment for one that has never run — but it
      # cannot write it into a config that did not exist when it ran, which on
      # a first launch is this one. So it goes in here, in the seconds between
      # the file being born and the emulator reading it, and a new mod arrives
      # with the controller already bound instead of on the launch after.
      gotg_ryujinx_pads="$XDG_CONFIG_HOME/../input-config.json"
      if [ -s "$gotg_ryujinx_pads" ] && [ -f "$gotg_ryujinx_config" ]; then
        ${gotgJqEdit {
          file = "$gotg_ryujinx_config";
          args = ''--slurpfile saved "$gotg_ryujinx_pads"'';
          filter = ".input_config = $saved[0]";
          suffix = ".pads";
          indent = "    ";
        }}
      fi
    fi

    # Pinned on every launch, not seeded once: these are what makes a launch go
    # straight to the game and straight back out of it, on a machine where
    # nothing but the game is on screen. The update check is doubly dead weight
    # here — the nix build cannot update itself, only the flake can.
    #
    # ignore_missing_services: a service command Ryujinx has not implemented
    # answers "success" with a warning instead of throwing. Without it, Tears
    # of the Kingdom 1.4.3 aborts on its first save (prepo 10107, telemetry)
    # and any game opening the controller applet aborts on ILibraryAppletAccessor
    # 90 — both calls a real console answers and neither one the game needs.
    if [ -f "$gotg_ryujinx_config" ]; then
      ${gotgJqEdit {
        file = "$gotg_ryujinx_config";
        args = ''--argjson fs "$([ -n "$gotg_fullscreen" ] && echo true || echo false)"'';
        filter = ''
          .update_checker_type = "Off" | .show_confirm_exit = false | .start_fullscreen = $fs
           | .ignore_missing_services = true'';
        indent = "  ";
      }}
    fi
    # A Deck's defaults. Ryujinx's own is docked mode -- a 1080p render for a
    # 1280x800 panel, 2.25 times the pixels, on a machine that gains nothing
    # when docked -- so on a Deck the console is handheld unless a television
    # is actually connected; and the emulated DRAM stays the console's 4 GiB,
    # because since Ryubing 1.2.67 the texture cache grows with it and the
    # Deck's 16 GB are shared with the GPU. Written on every launch, so what a
    # dock changes between evenings is followed; the mods' own helpers read
    # the same machine (ryujinxDram, the UltraCam profiles). Everything else
    # in the config is already what the Deck guides and EmuDeck ship. See
    # docs/research/switch-on-deck.md.
    if [ "''${GOTG_MACHINE:-}" = deck ] && [ -f "$gotg_ryujinx_config" ]; then
      ${gotgJqEdit {
        file = "$gotg_ryujinx_config";
        args = ''--argjson docked "$([ "''${GOTG_EXTERNAL_DISPLAY:-0}" = 1 ] && echo true || echo false)"'';
        filter = ".docked_mode = $docked | .dram_size = 0";
        indent = "  ";
      }}
    fi

    # The overlay's rows (overlaySettings below): the keys its live row types,
    # F6 because Ryujinx binds no resolution key and F9 is its dock toggle
    # (MainWindow.axaml), and the next-launch choices it kept, after the
    # Deck's defaults so that a choice beats them.
    if [ -f "$gotg_ryujinx_config" ]; then
      gotg_ryujinx_aspect="" gotg_ryujinx_docked=""
      [ ! -f "$state/settings/video.aspect" ] || read -r gotg_ryujinx_aspect <"$state/settings/video.aspect" || true
      [ ! -f "$state/settings/video.docked" ] || read -r gotg_ryujinx_docked <"$state/settings/video.docked" || true
      ${gotgJqEdit {
        file = "$gotg_ryujinx_config";
        args = ''--arg aspect "$gotg_ryujinx_aspect" --arg docked "$gotg_ryujinx_docked"'';
        filter = ''
          .hotkeys.res_scale_up = "F6" | .hotkeys.screenshot = "F8"
           | .aspect_ratio = ({"4x3": "Fixed4x3", "16x9": "Fixed16x9", "16x10": "Fixed16x10",
               "21x9": "Fixed21x9", "32x9": "Fixed32x9", "stretched": "Stretched"}[$aspect] // .aspect_ratio)
           | .docked_mode = (if $docked == "" then .docked_mode else $docked == "docked" end)'';
        indent = "  ";
      }}
    fi

    # Ryujinx reads updates and DLC only from games/<title>/{updates,dlc}.json,
    # and a launch by path skips the library screen that writes them — so they
    # are written here from the NCA headers, every launch (milliseconds, and a
    # re-download or hand-added file never goes stale). A bare-file install
    # has nothing to register.
    if [ -d "$install" ] && [ -f "$XDG_CONFIG_HOME/Ryujinx/system/prod.keys" ]; then
      # GOTG_GAME_VERSION is the update `gotg play` settled on — asked for on
      # the command line, or the newest one a mod in this environment can take.
      # Without it the newest installed wins, which is what the emulator would
      # have done anyway.
      gotg_version=""
      [ -z "''${GOTG_GAME_VERSION:-}" ] || gotg_version="--select=$GOTG_GAME_VERSION"
      ${contentPython}/bin/python3 ${./switch/content.py} register \
        --keys "$XDG_CONFIG_HOME/Ryujinx/system/prod.keys" \
        ''${gotg_version:+"$gotg_version"} \
        --ryujinx "$XDG_CONFIG_HOME/Ryujinx" "$install" ||
        echo "gotg: could not register this game's updates and DLC; launching without them" >&2
    fi
  '';

  # The overlay's rows. The resolution is live: Ryujinx's ResScaleUp hotkey
  # steps it round 1-4 (AppHost.cs), read back from the size of the screenshot
  # its screenshot hotkey saves. The rest are read at boot only, and Ryujinx
  # has no save states to restart from, so they are kept for the next launch.
  overlaySettings.rows =
    let
      launch = id: {
        via = "launch";
        at = "{state}/settings/${id}";
      };
    in
    [
      {
        id = "video.res_scale";
        section = "Video";
        label = "Resolution";
        choices = [
          {
            value = "1";
            label = "Native";
          }
          {
            value = "2";
            label = "2x";
          }
          {
            value = "3";
            label = "3x";
          }
          {
            value = "4";
            label = "4x";
          }
        ];
        default = "1";
        apply = {
          via = "keys";
          class = "Ryujinx";
          chord = [ "F6" ];
          order = [
            "1"
            "2"
            "3"
            "4"
          ];
        };
        read = {
          via = "screenshot";
          key = "F8";
          measure = "switch";
          dir = "{state}/config/Ryujinx/screenshots";
          config = "{state}/config/Ryujinx/Config.json";
          values = {
            "1" = 1;
            "2" = 2;
            "3" = 3;
            "4" = 4;
          };
        };
      }
      {
        id = "video.aspect";
        section = "Video";
        label = "Aspect (next launch)";
        choices = [
          {
            value = "16x9";
            label = "16:9";
          }
          {
            value = "4x3";
            label = "4:3";
          }
          {
            value = "16x10";
            label = "16:10";
          }
          {
            value = "21x9";
            label = "21:9";
          }
          {
            value = "32x9";
            label = "32:9";
          }
          {
            value = "stretched";
            label = "Stretch";
          }
        ];
        default = "16x9";
        apply = launch "video.aspect";
      }
      {
        id = "video.docked";
        section = "Video";
        label = "Mode (next launch)";
        choices = [
          {
            value = "docked";
            label = "Docked";
          }
          {
            value = "handheld";
            label = "Handheld";
          }
        ];
        default = "docked";
        apply = launch "video.docked";
      }
    ];

  env = {
    # Ryujinx ships its own libSDL2.so — genuine SDL2 2.30.0 — and .NET loads
    # that in preference to anything on the system. Genuine SDL2 cannot see a
    # Steam Controller: it has no evdev node, so it is reachable only through
    # the HIDAPI driver, and SDL2's is not up to it. nixpkgs' SDL2 is
    # sdl2-compat, the SDL2 API on top of SDL3, and SDL3's is.
    #
    # Measured against the pad in question, hint set in every case:
    #
    #   bundled SDL2 2.30.0            1 joystick   (Xbox only)
    #   bundled + this preload         2 joysticks  (Steam Controller + Xbox)
    #
    # Preloading works because both carry the same SONAME: by the time .NET
    # dlopens the bundled path, the loader already has that name resolved and
    # hands back what is loaded. Nothing is patched or replaced on disk.
    #
    # This is necessary and not sufficient. A Steam Controller also needs Steam
    # itself to be running: without it the puck stays in lizard mode, emulating
    # a keyboard and mouse, and *no* SDL sees a gamepad — measured with Steam
    # stopped, where even SDL3 reports only the other pad. Both conditions
    # together, or no controller.
    LD_PRELOAD = "${pkgs.SDL2}/lib/libSDL2-2.0.so.0";
  };

  # A Switch game will not decrypt without console keys, and they are not ours
  # to ship: they belong to a console, they are not redistributable, and they
  # track firmware, so a copy baked into a derivation would be stale as often as
  # not. They live beside the games on the server instead, and are fetched once.
  keys = {
    into = "config/Ryujinx/system";
    files = [
      "prod.keys"
      # Not every dump needs this one, and a library without it still runs most
      # things, so a missing title.keys is a warning rather than a refusal.
      "title.keys"
    ];
  };

  # Without firmware Ryujinx stops every game launch on an install dialog, and
  # no setting suppresses it — pre-installing is the only way past. The layout
  # the client writes is exactly what the emulator's own installer produces, so
  # the two are interchangeable. Like the keys it is a console's own software:
  # fetched from the server, never in the store.
  firmware = {
    into = "config/Ryujinx/bis/system/Contents/registered";
    file = "firmware.zip";
  };

  # Ryujinx keeps its emulated NAND under bis/, which is where save data lands.
  saves = [ "config/Ryujinx/bis/user/save/**" ];
  # The keys are not a save: they are re-fetchable from the server, they are the
  # one thing here worth not copying between machines by accident, and they
  # would otherwise ride along in every bundle.
  saveExcludes = [ "config/Ryujinx/system/*.keys" ];
  legacyPaths = [
    {
      from = "$XDG_CONFIG/Ryujinx/bis";
      into = "config/Ryujinx";
    }
  ];
}
