# The Legend of Zelda: The Wind Waker HD on ZeldaWWHDRecomp, a static recompilation (no Cemu).
# The first launch compiles it from the .wux and wiiu/keys.txt into a tree every variant shares.
{
  pkgs,
  gotgPkgs,
  # The decomp build runs the verified decompilation as C++ (USA disc only).
  decomp ? false,
  ...
}:
let
  port = gotgPkgs.wwhd;
  release = "${port}/share/wwhd";
  controls = "${import ../../emulators/wwhd-controls.nix { inherit pkgs; }}/bin/gotg-wwhd-controls";
  flavour = if decomp then "decomp" else "recomp";
  # Keyed by the runtime the game links against; not under gotg/ports, whose
  # sm64coopdx sweep removes every other tree.
  tree = ''"''${XDG_STATE_HOME:-$HOME/.local/state}/gotg/wwhd/${builtins.baseNameOf port}-${flavour}"'';
  # Runs what setup installed, with the saves and settings this launch names.
  launcher = pkgs.writeShellApplication {
    name = "gotg-wwhd";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      data=${tree}
      exe="$(jq -r .exe "$data/install.json")"
      game="$(jq -r '.game_dir // "game"' "$data/install.json")"
      # install.json keeps paths relative to the tree.
      case "$exe" in /*) ;; *) exe="$data/$exe" ;; esac
      case "$game" in /*) ;; *) game="$data/$game" ;; esac
      # Setup prepares shaders in the tree's user dir, the game looks in its --user-dir.
      # GOTG_WWHD_LIVE: a split copy's own live caches, started from the tree's.
      prep="$data/user/shader-prebuild"
      gen="$(jq -r 'select(.status == "ready") | .generation // empty' "$prep/active.json" 2>/dev/null || true)"
      if [ -n "$gen" ] && [ -f "$prep/$gen/headstart.bin" ]; then
        export WWHD_HEADSTART="''${WWHD_HEADSTART:-$prep/$gen/headstart.bin}"
      fi
      live="''${GOTG_WWHD_LIVE:-$prep/live}"
      if [ ! -e "$live" ] && [ -d "$prep/live" ]; then
        mkdir -p "$(dirname "$live")"
        cp -r --reflink=auto "$prep/live" "$live.gotg" && mv "$live.gotg" "$live"
      fi
      export WWHD_SHADER_CACHE="''${WWHD_SHADER_CACHE:-$live/shaders.bin}"
      export WWHD_VK_SHADER_CACHE="''${WWHD_VK_SHADER_CACHE:-$live/vulkan-shaders}"
      export WWHD_VK_PIPELINE_CACHE_DIR="''${WWHD_VK_PIPELINE_CACHE_DIR:-$live}"
      export LD_LIBRARY_PATH="${port.runtimeLibs}''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
      cd "$data"
      exec "$exe" --game "$game" "$@"
    '';
  };
in
{
  emulator = launcher;
  bin = "gotg-wwhd";
  nativePort = true;
  firstRunSetup = true;
  configurable = false;
  isolate = true;
  # wwhd-controls.sh seeds its Settings shortcut off GOTG's chord.
  controlDefaults = true;
  # SDL's controller database: a mirrored clone of an unknown pad maps to nothing.
  padIdentity = "xbox360";
  padEmulator = null;
  saveStates = null;
  legacyPaths = [ ];

  # Cemu's format, both keys in one file; setup reads it for each.
  keys = {
    into = "keys";
    files = [ "keys.txt" ];
  };

  args = [
    "--save"
    "{state}/save"
    "--user-dir"
    "{state}/user"
  ];
  env = {
    # Its shader caches, else ~/.cache: isolate moves only config and data.
    XDG_CACHE_HOME = "{state}/cache";
  };

  path = [
    pkgs.python3
    pkgs.util-linux # flock: four co-op copies start at once
  ];

  # Replaces wiiu.nix's, which feeds the keys to Cemu: there is no Cemu here.
  # Setup works in the tree and the marker is written only when it finished,
  # so a failed one leaves nothing the next launch trusts.
  preLaunch = ''
    mkdir -p "''${state:?}/save" "$state/user"
    gotg_tree=${tree}
    mkdir -p "$(dirname "$gotg_tree")"
    exec 8>"$gotg_tree.lock"
    # Another launch may hold it for a whole setup.
    flock -n 8 || { gotg_preparing "Waiting for another setup of the game"; flock 8; }
    if [ ! -f "$gotg_tree/.gotg-wwhd" ]; then
      gotg_keys="$state/keys/keys.txt"
      if [ ! -s "$gotg_keys" ]; then
        echo "gotg: Wind Waker HD needs wiiu/keys.txt on the server (Cemu's format: the disc key and the Wii U common key)" >&2
        exit 1
      fi
      echo "first run: extracting and compiling The Wind Waker HD (${port.version}, ${flavour}): several minutes, once per release" >&2
      chmod -R u+w "$gotg_tree" 2>/dev/null || true
      rm -rf "''${gotg_tree:?}"
      gotg_preparing "Setting up the game (several minutes, once)"
      # Its start check runs the new game, which loads these. Its steps go to
      # GOTG's window; every line still reaches the log.
      # pipefail here, whatever runs this: the filter's status would hide a failed setup.
      if ! (set -o pipefail; LD_LIBRARY_PATH="${port.runtimeLibs}" WWHD_TOOLCHAIN_DIR=${port.zig} WWHD_SETUP_NO_DIALOGS=1 \
        python3 -I ${release}/tools/installer/setup.py --yes --no-launch --no-shortcuts --no-desktop-entry \
          --image "$target" --disc-key "$gotg_keys" --common-key "$gotg_keys" \
          --data-dir "$gotg_tree" ${if decomp then "--decomp" else "--recomp"} 2>&1 | gotg_setup_steps); then
        mv -f "$gotg_tree/setup.log" "$gotg_tree.setup.log" 2>/dev/null || true
        chmod -R u+w "$gotg_tree" 2>/dev/null || true
        rm -rf "''${gotg_tree:?}"
        echo "gotg: Wind Waker HD setup failed (see above; its log is $gotg_tree.setup.log); the next launch tries again" >&2
        exit 1
      fi
      touch "$gotg_tree/.gotg-wwhd"
      # Trees of older port builds: each holds the extracted disc (~1.7 GB).
      find "$(dirname "$gotg_tree")" -mindepth 1 -maxdepth 1 -type d \
        ! -name "${builtins.baseNameOf port}-*" -exec chmod -R u+w {} + -exec rm -rf {} + 2>/dev/null || true
    fi
    exec 8>&-
    ${controls} "$state/user/controls.json"
  '';

  # The Quest Logs and the port's settings; the tree is rebuilt from the disc.
  saves = [
    "save/**"
    "user/**"
  ];
  # The shader caches older launches kept here: big, and rebuilt from the disc.
  saveExcludes = [
    "user/states/**"
    "user/shader-prebuild/**"
  ];
}
