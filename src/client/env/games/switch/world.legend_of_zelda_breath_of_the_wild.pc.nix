# Breath of the Wild on Savage Wind, the Switch 1.9.0 static recomp (no Ryujinx): the first
# launch extracts the game from the install and compiles it into one shared tree.
{ pkgs, gotgPkgs, ... }:
let
  port = gotgPkgs.savagewind;
  sw = "${port}/bin/savagewind";
  python = pkgs.python3.withPackages (p: [ p.cryptography ]);
  # 1.9.0's title version; extract.py matches the update's CNMT to it.
  update = "1114112";
  # Not under gotg/env: 17 GB, and rebuilt from the install.
  tree = ''"''${XDG_STATE_HOME:-$HOME/.local/state}/gotg/savagewind"'';
  # setup --json's events as the [n/3] lines gotg_setup_steps shows.
  steps = ''
    (fromjson? // {text: .}) as $e
    | if $e.event == "progress" then
        "[\((["copy", "build", "shaders"] | index($e.stage) // 0) + 1)/3] \($e.step | rtrimstr("..."))\n  Progress \($e.percent)%"
      elif $e.event == "done" then "\($e.message) \($e.hint // "")"
      else ($e.text // .) end'';
in
{
  emulator = port;
  bin = "savagewind";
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

  gameVersionMin = "1.9.0";
  gameVersionMax = "1.9.0";

  keys = {
    into = "keys";
    files = [
      "prod.keys"
      "title.keys"
    ];
  };

  args = [ "run" ];
  env = {
    LD_PRELOAD = null;
    # One set of saves per environment, synced; the tree holds the rest.
    SAVAGEWIND_SAVE_DIR = "{state}/save";
  };

  path = [
    python
    pkgs.jq
    pkgs.util-linux # flock
  ];

  # Setup works in the tree and Savage Wind's own status says when it is done,
  # so a failed one leaves nothing the next launch trusts.
  preLaunch = ''
    mkdir -p "''${state:?}/save"
    gotg_tree=${tree}
    export SAVAGEWIND_DATA_ROOT="$gotg_tree"
    mkdir -p "$gotg_tree"
    exec 8>"$gotg_tree.lock"
    flock -n 8 || { gotg_preparing "Waiting for another setup of the game"; flock 8; }
    if ! ${sw} status --json 2>/dev/null | jq -e .ready >/dev/null; then
      gotg_dump="$gotg_tree/.gotg-dump"
      if ${sw} status --json 2>/dev/null | jq -e '.version == "1.9.0"' >/dev/null; then
        # The game files are there; a new Savage Wind only builds the code again.
        gotg_from=()
      else
        gotg_keys="$state/keys/prod.keys"
        if [ ! -s "$gotg_keys" ]; then
          echo "gotg: Breath of the Wild (Savage Wind) needs switch/prod.keys on the server" >&2
          exit 1
        fi
        echo "first run: extracting Breath of the Wild 1.9.0 and compiling it (${port.version}): tens of minutes, once" >&2
        gotg_preparing "Extracting the game files (once)"
        rm -rf "''${gotg_dump:?}"
        if ! python3 -I ${../../switch}/extract.py --keys "$gotg_keys" --hactool ${gotgPkgs.hactool}/bin/hactool \
          --version ${update} --out "$gotg_dump" "''${install:?}"; then
          rm -rf "''${gotg_dump:?}"
          echo "gotg: could not extract Breath of the Wild 1.9.0 from $install; the next launch tries again" >&2
          exit 1
        fi
        gotg_from=("$gotg_dump")
      fi
      if ! (set -o pipefail; ${sw} setup "''${gotg_from[@]}" --json 2>&1 | jq -R -r --unbuffered '${steps}' | gotg_setup_steps); then
        rm -rf "''${gotg_dump:?}"
        echo "gotg: Savage Wind setup failed (see above; its log is $gotg_tree/savagewind.log); the next launch tries again" >&2
        exit 1
      fi
      # Setup copied (or hard-linked) what it needs.
      rm -rf "''${gotg_dump:?}"
    fi
    exec 8>&-
    ${sw} settings set fullscreen "$([ -n "''${gotg_fullscreen:-}" ] && echo 1 || echo 0)" >/dev/null || true
  '';

  saves = [ "save/**" ];
  saveExcludes = [ "keys/**" ];
}
