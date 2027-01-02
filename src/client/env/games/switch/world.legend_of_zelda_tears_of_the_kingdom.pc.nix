# Tears of the Kingdom on UltraTears, the Switch 1.4.3 static recomp (no Ryujinx): the first
# launch extracts 1.4.3 from the install and runs UltraTears' own setup into one shared tree.
{ pkgs, gotgPkgs, ... }:
let
  port = gotgPkgs.ultratears;
  python = pkgs.python3.withPackages (p: [ p.cryptography ]);
  # 1.4.3's title version; extract.py matches the update's CNMT to it.
  update = "720896";
  # Not under gotg/env: ~40 GB, rebuilt from the install. Kept across port
  # versions: setup rebuilds only what changed, and the dump is gone by then.
  tree = ''"''${XDG_STATE_HOME:-$HOME/.local/state}/gotg/ultratears"'';
  launcher = pkgs.writeShellApplication {
    name = "gotg-ultratears";
    text = ''
      cd ${tree}
      export LD_LIBRARY_PATH="${port.runtimeLibs}:/run/opengl-driver/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      exec ./linux/ultratears "$@"
    '';
  };
  # setup prints its own "[n/9] step" lines; its --json progress and errors as gotg_setup_steps reads them.
  steps = ''
    (fromjson? // {text: .}) as $e
    | if $e.ev == "progress" and ($e.total // 0) > 0 then "  Progress \(($e.done * 100 / $e.total) | floor)%"
      elif $e.ev == "error" then "error: \($e.message)"
      elif $e.ev then empty
      else ($e.text // .) end'';
in
{
  emulator = launcher;
  bin = "gotg-ultratears";
  nativePort = true;
  firstRunSetup = true;
  configurable = false;
  isolate = true;
  # SDL's controller database: a mirrored clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];
  firmware = null;
  overlaySettings = { };

  gameVersionMin = "1.4.3";
  gameVersionMax = "1.4.3";

  keys = {
    into = "keys";
    files = [
      "prod.keys"
      "title.keys"
    ];
  };

  args = [ ];
  env = {
    LD_PRELOAD = null;
    # ultratears.cfg's saves= is set only where the environment is not (boot.c).
    TOTK_PROFILE_DIR = "{state}/save";
  };

  path = [
    python
    pkgs.jq
    pkgs.rsync
    pkgs.util-linux # flock
  ];

  preLaunch = ''
    mkdir -p "''${state:?}/save"
    gotg_tree=${tree}
    mkdir -p "$gotg_tree"
    exec 8>"$gotg_tree.lock"
    flock -n 8 || { gotg_preparing "Waiting for another setup of the game"; flock 8; }
    if [ "$(cat "$gotg_tree/.gotg-ultratears" 2>/dev/null)" != "${port}" ]; then
      gotg_dump="$gotg_tree/.gotg-dump"
      # What setup made from the game stays; the source is this port's.
      rsync -rl --chmod=u+w --delete --exclude=/data --exclude=/deps --exclude=/build-linux --exclude=/linux \
        --exclude=/temp --exclude=/userdata --exclude=/ultratears.cfg --exclude='/.gotg-*' \
        ${port.src}/ "$gotg_tree/"
      mkdir -p "$gotg_tree/deps"
      rm -rf "$gotg_tree/deps/shaders"
      ln -s ${port.xlate}/lib/ultrs-shaders "$gotg_tree/deps/shaders"
      if [ ! -f "$gotg_tree/data/romfs/romfs.bin" ]; then
        gotg_keys="$state/keys/prod.keys"
        if [ ! -s "$gotg_keys" ]; then
          echo "gotg: Tears of the Kingdom (UltraTears) needs switch/prod.keys on the server" >&2
          exit 1
        fi
        echo "first run: extracting Tears of the Kingdom 1.4.3 and building it (UltraTears ${port.version}): about an hour, once" >&2
        gotg_preparing "Extracting the game files (once)"
        rm -rf "''${gotg_dump:?}"
        if ! python3 -I ${../../switch}/extract.py --keys "$gotg_keys" --hactool ${gotgPkgs.hactool}/bin/hactool \
          --version ${update} --out "$gotg_dump" "''${install:?}"; then
          rm -rf "''${gotg_dump:?}"
          echo "gotg: could not extract Tears of the Kingdom 1.4.3 from $install; the next launch tries again" >&2
          exit 1
        fi
      fi
      # Its own tools where deps_install looks, so it downloads none; the GPU question has nobody to answer it.
      if ! (set -o pipefail; cd "$gotg_tree" &&
        ULTRS_LLVM=${port.llvm}/bin ULTRS_LINUX_KIT_ZIP=${port.kit}/ultrs-linux-kit.zip ULTRS_SKIP_GPU_CHECK=1 \
        LD_LIBRARY_PATH="${port.runtimeLibs}:/run/opengl-driver/lib" \
        ${port.python}/bin/python3 tools/setup.py --dump "$gotg_dump" --cpus "$(nproc)" --json </dev/null 2>&1 |
        jq -R -r --unbuffered '${steps}' | gotg_setup_steps); then
        rm -rf "''${gotg_dump:?}"
        echo "gotg: UltraTears setup failed (see above; its log is $gotg_tree/ultratears-setup.log); the next launch tries again" >&2
        exit 1
      fi
      # Setup packed the RomFS and copied the ExeFS into data/: the dump's 16 GB are spare.
      rm -rf "''${gotg_dump:?}"
      echo ${port} >"$gotg_tree/.gotg-ultratears"
    fi
    exec 8>&-
  '';

  saves = [ "save/**" ];
  saveExcludes = [ "keys/**" ];
}
