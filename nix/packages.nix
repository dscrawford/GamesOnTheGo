# Every package the flake exposes for one system -- the environments, the
# client, the picker, the images -- as one set, for the flake's `packages` output
# and everything that needs "the flake's packages" (the library, the checks, the
# dev shell). The packages refer to each other here by name, not through `self`.
{
  pkgs,
  # The flake's own commit, "" for a dirty tree.
  gotgRev ? "",
  # What the service images report on /version: the commit, or the dirty one it started from.
  imageRev ? "unknown",
  # danstick's packages for this system (the flake input's).
  danstickPkgs,
  # The uv2nix workspace and its Python set for this system.
  py,
  # The crane flake input: rust/default.nix.
  crane,
}:
let
  inherit (import ./tools.nix { inherit pkgs; }) sdl3s tools;

  rustWorkspace = import ../rust { inherit pkgs crane sdl3s; };

  # Asks the same library the emulators ask, so nothing downstream has
  # to guess which physical controller is which.
  gotg-pads = pkgs.callPackage ../rust/gotg-pads.nix {
    inherit rustWorkspace;
    sdl3 = sdl3s.gamepad;
  };

  # A Plasma stream host's own display: a KWin virtual output, held per session.
  gotg-kwin-output = pkgs.callPackage ../rust/gotg-kwin-output.nix { inherit rustWorkspace; };

  # The controller's way out of a running game.
  gotg-killswitch = pkgs.callPackage ../rust/gotg-killswitch.nix {
    inherit rustWorkspace;
    sdl3 = sdl3s.overlay;
    theme = ../config/theme.yaml;
    iconRules = ../config/icons.yaml;
    iconArt = ../src/ui/assets/icons;
    controllerArt = ../src/ui/assets/controllers;
    controllerConfig = ../config/controllers;
    font = "${pkgs.freefont_ttf}/share/fonts/truetype/FreeSansBold.ttf";
  };

  # gotg.exe, the Windows bundle's launcher (docs/windows.md), and the same
  # crate built for this machine, which the tests run.
  gotg-launch = pkgs.callPackage ../rust/windows/gotg-launch.nix { };
  gotg-launch-windows = pkgs.pkgsCross.mingwW64.callPackage ../rust/windows/gotg-launch.nix { };

  # One launchable environment per platform, plus one per game that needs
  # its own settings -- see src/client/env. `gotg play` builds these by name.
  envs = import ../src/client/env {
    inherit pkgs;
    # The same tools the packages below expose, so an environment names the
    # derivation the flake builds rather than a second evaluation of it.
    inherit tools;
    # For the split-screen sessions, which put the game inside danstick's
    # sandbox themselves -- see mods/four-swords-split.nix. `gotg-pads`
    # goes with it: that session has to ask what the *game* will see,
    # which is not what the session sees.
    inherit (danstickPkgs) danstick-rs;
    inherit gotg-pads;
  };
  # wlroots' Vulkan renderer says a screencopy is ready before its GPU copy is
  # done, and NVIDIA's import ignores the dma-buf fence: the stream flashed black.
  # What helps is the wait (up to 100 ms, on the capture thread). Its "repeat the
  # last frame" branch cannot run on NVENC: wl_vram's snapshot takes the fds.
  # Noted here, not in the patch, so the CUDA build is not redone; drop at v2026.1216.
  fenced =
    sunshine:
    sunshine.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ./patches/sunshine-dmabuf-fence.patch
        # Each pad named by the client's seat ("Sunshine P2 ..."): the host seats it there (ordering.rs).
        ./patches/sunshine-client-seat.patch
      ];
    });
  # The emulators' Windows builds (docs/windows.md), as windows-<name>: what
  # a bundle ships as emulator/. nix/windows/emulators lists them.
  windowsEmulators = pkgs.lib.mapAttrs' (n: pkgs.lib.nameValuePair "windows-${n}") (
    import ./windows/emulators { inherit pkgs; }
  );
in
envs
// windowsEmulators
// rec {
  gotg-picker-art = pkgs.callPackage ../src/client/art { };

  gotg = pkgs.callPackage ../src/client {
    inherit gotg-pads gotg-killswitch gotg-picker-art;
    inherit (danstickPkgs) danstick danstick-rs;
  };

  # The picker. Takes the client rather than reimplementing it: what
  # makes a game run is already in src/client/lib and already tested,
  # and the copy nobody runs from a terminal is the one that rots.
  gotg-ui = pkgs.callPackage ../src/ui {
    inherit gotg gotg-killswitch;
    inherit (danstickPkgs) danstick;
  };

  # The picker as a streaming backend's app: docs/streaming-plan.md.
  stream-session = pkgs.callPackage ../src/stream { inherit gotg-ui; };

  # A personal host's Sunshine, its app and the openssl `pair` pins its cert
  # with, under one root (docs/stream-personal-host.md).
  stream-backend = pkgs.callPackage ./stream-backend.nix {
    inherit stream-session gotg-kwin-output;
    sunshine = fenced pkgs.sunshine;
  };
  # NVENC on a wlroots capture needs Sunshine's CUDA path; Hydra builds no
  # CUDA, cache.nixos-cuda.org does -- but not with the patch, so it builds here.
  stream-backend-nvidia = pkgs.callPackage ./stream-backend.nix {
    inherit stream-session gotg-kwin-output;
    sunshine = fenced (pkgs.sunshine.override { cudaSupport = true; });
  };

  # Moonlight for a device that streams a game from a host (docs/streaming-per-game.md §4).
  stream-client = pkgs.callPackage ./stream-client.nix { };

  # A cluster host's pod, around the runner nix/wolf.nix pins: docs/stream-host.md.
  stream-host = pkgs.callPackage ../src/stream-host {
    inherit
      gotg
      gotgRev
      stream-session
      gotg-stream-bridge
      ;
    wolf = pkgs.callPackage ./wolf.nix { };
  };

  # The controller requirement, run against a real danstick daemon and
  # real kernel devices: tests/e2e. Packaged rather than left in the
  # dev shell so the machine that matters can run it -- `nix run
  # .#test-controllers` on a Deck, over ssh, with no checkout to set
  # up first. Its own python because the picker's needs pygame and the
  # dev venv has none.
  # The N64 platform's RetroArch, its settings and save-state keys, and the
  # 2048 core, which runs headless with no content: test_save_states.py.
  retroarch-states-e2e =
    let
      inherit (pkgs) lib;
      helpers = import ../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
      n64 = import ../src/client/env/n64.nix { inherit pkgs lib helpers; };
    in
    pkgs.runCommand "gotg-retroarch-states-e2e" { } ''
      mkdir -p $out
      ln -s ${n64.retroarch.cfg} $out/gotg.cfg
      cp ${pkgs.writeText "states.json" (builtins.toJSON n64.saveStates)} $out/states.json
      ln -s ${pkgs.retroarch-bare}/bin/retroarch $out/retroarch
      ln -s ${pkgs.bubblewrap}/bin/bwrap $out/bwrap
      ln -s ${pkgs.libretro.twenty-fortyeight}/lib/retroarch/cores/2048_libretro.so $out/core.so
    '';

  gotg-test-controllers =
    let
      testPython = pkgs.python3.withPackages (ps: [
        ps.pygame-ce
        ps.pyyaml
        ps.pytest
      ]);
    in
    pkgs.writeShellScriptBin "gotg-test-controllers" ''
      root="''${GOTG_DEV_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
      if [ ! -d "$root/tests/e2e" ]; then
        echo "gotg-test-controllers: no tests/e2e under $root" >&2
        echo "      set GOTG_DEV_ROOT to your checkout" >&2
        exit 1
      fi
      export PATH="${
        pkgs.lib.makeBinPath [
          danstickPkgs.danstick
          # The overlay over a stand-in game, for test_leaving.py.
          gotg-killswitch
        ]
      }:$PATH"
      export PYTHONPATH="$root/src/ui''${PYTHONPATH:+:$PYTHONPATH}"
      export GOTG_E2E_RETROARCH="''${GOTG_E2E_RETROARCH:-${retroarch-states-e2e}}"
      # SDL3, as the native ports link it: test_native_pads.py reads the clones through it.
      export GOTG_E2E_LIBSDL3="''${GOTG_E2E_LIBSDL3:-${pkgs.sdl3.lib}/lib/libSDL3.so.0}"
      export SDL_VIDEODRIVER="''${SDL_VIDEODRIVER:-dummy}"
      # Nothing here plays a sound; without this every test's
      # pygame.init() probed ALSA, and in a pod logged a screenful of
      # errors about it.
      export SDL_AUDIODRIVER="''${SDL_AUDIODRIVER:-dummy}"
      # Each test starts a danstick of its own under its tmp_path. This
      # is the one variable that could point it at the daemon somebody
      # is playing with instead.
      unset DANSTICK_SKIP_DAEMON_CHECK
      exec ${testPython}/bin/python3 -m pytest "$root/tests/e2e" "$@"
    '';

  # The installer, for a machine that has never heard of Nix. Packaged
  # as well as curl-able so that `gotg-install` is on PATH afterwards:
  # a SteamOS update wipes the udev rule, and re-running this is how it
  # comes back.
  gotg-install = pkgs.writeShellApplication {
    name = "gotg-install";
    runtimeInputs = with pkgs; [
      curl
      gnugrep
      procps # pgrep, to notice Steam is running
    ];
    text = builtins.readFile ../install.sh;
  };
  # Its inverse. Nix stays: the script says how to remove it instead.
  gotg-uninstall = pkgs.writeShellApplication {
    name = "gotg-uninstall";
    runtimeInputs = with pkgs; [ gnugrep ];
    text = builtins.readFile ../uninstall.sh;
  };

  # Both roles come from the one workspace: the indexer venv carries
  # the yaml extra, the service venv carries nothing at all.
  gotg-importer = pkgs.callPackage ./gotg-importer.nix {
    venv = py.set.mkVirtualEnv "gotg-indexer-env" py.workspace.deps.optionals;
  };
  gotg-art-warm = pkgs.callPackage ./gotg-art-warm.nix { };
  # The Windows runtimes a game's zip can carry (GOTG_RUNTIMES_DIR).
  gotg-runtimes = pkgs.callPackage ./windows/runtimes.nix { inherit envs; };
  gotg-proxy = pkgs.callPackage ./gotg-proxy.nix {
    venv = py.set.mkVirtualEnv "gotg-service-env" py.workspace.deps.default;
    inherit
      play-patches
      play-roms
      play-recipes
      gotg-runtimes
      ;
  };
  # The UPS patches the browser player applies for a variant (GOTG_PLAY_PATCHES_DIR).
  play-patches = pkgs.callPackage ./play-patches.nix { };
  # The variants Nix builds whole, served to the browser player (GOTG_PLAY_ROMS_DIR).
  play-roms = pkgs.callPackage ./play-roms.nix { };
  # The mods made from catalog ROMs, made on the pod that holds them (GOTG_PLAY_RECIPES_DIR).
  play-recipes = import ./play-recipes.nix { inherit pkgs tools; };
  # The web app: the static frontend and the service that backs it. The service
  # is the same gotg-proxy (sign-in is configuration, docs/web-app.md), named
  # for what a web deployment calls it.
  gotg-web = pkgs.callPackage ./gotg-web.nix {
    frontend = ../src/gotg/service/static;
    icons = "${gotg-picker-art}/web";
  };

  # The browser client's end on a stream host: moonlight-web-stream on loopback
  # and the gate the service relays to (docs/streaming-plan.md, "Browser client").
  moonlight-web-stream = pkgs.callPackage ./moonlight-web-stream.nix { };
  gotg-stream-bridge = pkgs.callPackage ../src/bridge { inherit moonlight-web-stream; };
  gotg-service = gotg-proxy;
  # The browser player's emulators, trimmed to the cores play_systems.json maps.
  emulatorjs = pkgs.callPackage ./emulatorjs.nix { };
  default = gotg;
  inherit
    gotg-pads
    gotg-killswitch
    gotg-kwin-output
    gotg-launch
    gotg-launch-windows
    ;
  inherit (tools)
    banjorecomp
    blastcorpsrecomp
    dk64recomp
    goemon64recomp
    melee-pc
    tssm-dehydrated
    safehouse
    rampagere
    ico-pc
    burnout3
    tekkentag
    crashwoc
    openrac
    opengoal
    tenkaichi3
    mikupan
    orpheus
    nookery
    acgc-mp
    partyboard
    papercut
    dusklight
    strikers
    fzero-gx-pc
    sfa-recomp
    fepor-recomp
    sa2b-recompiled
    redthree
    mkdd-nx
    colo-port
    lmrecomp
    dkr-r
    rocket-r
    project-midas
    bluewake
    wwhd
    savagewind
    hactool
    ultratears
    sms-pc-port
    foxhollow
    open-nectar
    battleship
    bm64recomp
    bmherorecomp
    bm64u2recomp
    soterecomp
    paperboat
    paperboat-torch
    spaghettikart
    spaghettikart-torch
    starship
    hm64recomp
    megaman64recomp
    hybridheavenrecomp
    banjotooierecomp
    dinotale
    conkerbfdreloaded
    halberd
    jetforcegeminirecomp
    fzeroxrecomp
    mariogolfrecomp
    excitebike64recomp
    rayman2recomp
    mariopartytrinityrecomp
    snap64recomp
    snowboardkids2recomp
    snowboardkidsrecomp
    waverace64recomp
    wiimms-szs-tools
    pyisotools
    shipwright
    _2ship2harkinian
    anchor-server
    perfect_dark
    dolphin-gba-audio
    darner
    pengvin
    vodka-continued
    ;

  # What `gotg qa` runs a game inside: headless compositor, recorders,
  # analyzers, and a python that can create uinput pads. Built on
  # demand like the emulator environments.
  qa-tools = pkgs.callPackage ../src/client/qa/tools.nix { };

  # The controller suite as a container, for Jobs on the cluster.
  #
  #   nix build .#controllers-image
  #   skopeo copy docker-archive:result docker://localhost:30500/gotg-controllers:0.1.0
  #
  # `src` is the checkout, because a pod has no git tree and the suite
  # is what is under test: see tests/e2e/image.nix.
  # GOTG's Moonlight with no GPU: lavapipe and the software decoder (test_stream_pad.py).
  moonlight-software = pkgs.writeShellScriptBin "gotg-e2e-moonlight" ''
    export VK_DRIVER_FILES=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json PLVK_ALLOW_SOFTWARE=1
    export LIBGL_DRIVERS_PATH=${pkgs.mesa}/lib/dri
    export __EGL_VENDOR_LIBRARY_FILENAMES=${pkgs.mesa}/share/glvnd/egl_vendor.d/50_mesa.json
    export QT_QPA_PLATFORM=''${QT_QPA_PLATFORM:-wayland} SDL_VIDEODRIVER=wayland
    [ "$1" != stream ] || set -- "$@" --video-decoder software
    exec ${pkgs.lib.getExe stream-client.moonlight-qt} "$@"
  '';

  controllers-image = pkgs.callPackage ../tests/e2e/image.nix {
    controllerTests = gotg-test-controllers;
    # A whole stream on one kernel, for test_stream_pad.py: the host's Sunshine as
    # GOTG patches it, the client's Moonlight, and what the client's loop calls.
    streamPad = [
      (fenced pkgs.sunshine)
      moonlight-software
      gotg-killswitch
      pkgs.xvfb
      pkgs.pulseaudio
      pkgs.cage
      pkgs.bubblewrap
      pkgs.curl
      pkgs.jq
      pkgs.gawk
      pkgs.gnused
      pkgs.findutils
      pkgs.util-linux
    ];
    inherit (danstickPkgs) danstick;
    # Only what the suite reads. The whole checkout made every edit --
    # a doc, the bash client, a crate -- a new image, a new push and a
    # new tag to run, for tests that had not changed.
    src = pkgs.lib.fileset.toSource {
      root = ../.;
      fileset = pkgs.lib.fileset.unions [
        ../tests/e2e
        ../src/ui
        # test_leaving.py's stub client sources danstick.sh and killswitch.sh.
        ../src/client/lib
        ../config
      ];
    };
  };

  # Image for the in-cluster CronJob. The archive listers (unrar, 7z)
  # arrive through the wrapper's closure, so no extra PATH wiring is needed.
  #
  #   nix build .#importer-image
  #   skopeo copy docker-archive:result docker://localhost:30500/gotg-importer:0.1.0
  importer-image = pkgs.dockerTools.buildLayeredImage {
    name = "gotg-importer";
    tag = gotg-importer.passthru.version;
    contents = [
      gotg-importer
      pkgs.cacert
    ];
    config = {
      Entrypoint = [ (pkgs.lib.getExe gotg-importer) ];
      Env = [ "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" ];
    };
  };

  # The daily art warm's CronJob (KubeServer config/GOTG/art-warm.yaml). The
  # names cache is a mounted emptyDir: the image has no writable directory.
  #
  #   nix build .#art-warm-image
  art-warm-image = pkgs.dockerTools.buildLayeredImage {
    name = "gotg-art-warm";
    tag = gotg-art-warm.passthru.version;
    contents = [
      gotg-art-warm
      pkgs.cacert
    ];
    config = {
      Entrypoint = [ (pkgs.lib.getExe gotg-art-warm) ];
      Env = [ "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt" ];
      User = "65534:65534";
    };
  };

  # Image for the in-cluster GOTG service. cacert is not optional here:
  # every upstream it talks to is HTTPS, and a container with no trust
  # store fails every one of them at the handshake. The saves store
  # turns on when the deployment mounts a volume and points
  # GOTG_SAVES_DIR at it; without one the service is proxy-only.
  #
  #   nix build .#proxy-image
  #   skopeo copy docker-archive:result docker://localhost:30500/gotg-proxy:0.1.0
  # The service image, with the static frontend alongside at /share/gotg-web
  # for a pod that serves it itself rather than from a reverse proxy, and the
  # browser player's EmulatorJS at /share/emulatorjs (GOTG_EJS_DIR).
  #   nix build .#web-image
  web-image = pkgs.dockerTools.buildLayeredImage {
    name = "gotg-web";
    tag = gotg-web.passthru.version;
    contents = [
      gotg-proxy
      pkgs.cacert
      (pkgs.runCommand "gotg-web-share" { } ''
        mkdir -p $out/share
        ln -s ${gotg-web} $out/share/gotg-web
        ln -s ${emulatorjs} $out/share/emulatorjs
      '')
    ];
    config = {
      Entrypoint = [ (pkgs.lib.getExe gotg-proxy) ];
      Env = [
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "GOTG_WEB_DIR=/share/gotg-web"
        "GOTG_EJS_DIR=/share/emulatorjs"
        "GOTG_REVISION=${imageRev}"
      ];
      ExposedPorts = {
        "8080/tcp" = { };
      };
      User = "65534:65534";
    };
  };

  # A cluster host's pod (docs/stream-host.md): seed copies this closure, Nix
  # database and all, into the PVC's /nix, where upstream's Wolf runs it.
  #   nix build .#stream-host-image
  stream-host-image =
    let
      env = pkgs.buildEnv {
        name = "gotg-stream-host-env";
        paths = [
          stream-host
          stream-session
          # The ports' trimmed SDL (pkgs/sdl3.nix) is GOTG's own, in no cache: seeded,
          # a first play of DK64 on node3 fetched its port instead of compiling SDL.
          sdl3s.sdl2
          pkgs.nix
          pkgs.bashInteractive
          pkgs.coreutils
          pkgs.cacert
        ];
      };
    in
    pkgs.dockerTools.buildLayeredImage {
      name = "gotg-stream-host";
      tag = "0.1.0";
      contents = [ env ];
      includeNixDB = true;
      # curl, mktemp and bash's here-documents all reach for it; #47's rollout had none.
      extraCommands = "mkdir -m 1777 tmp";
      config = {
        Entrypoint = [ (pkgs.lib.getExe stream-host) ];
        Env = [
          "GOTG_STREAM_HOST_ENV=${env}"
          "PATH=${env}/bin"
          "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
          "NIX_CONFIG=experimental-features = nix-command"
        ];
      };
    };

  proxy-image = pkgs.dockerTools.buildLayeredImage {
    name = "gotg-proxy";
    tag = gotg-proxy.passthru.version;
    contents = [
      gotg-proxy
      pkgs.cacert
    ];
    config = {
      Entrypoint = [ (pkgs.lib.getExe gotg-proxy) ];
      Env = [
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
        "GOTG_REVISION=${imageRev}"
      ];
      ExposedPorts = {
        "8080/tcp" = { };
      };
      # Nothing here needs root, and a service holding every API
      # credential is the last place to hand it out.
      User = "65534:65534";
    };
  };
}
