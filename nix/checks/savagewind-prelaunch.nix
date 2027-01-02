# BOTW pc's first launch on a stub port and hactool: failures keep nothing, a good
# setup gets the 1.9.0 dump and both DLC and is not redone, a new port only rebuilds code.
{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [
    p.cryptography
    p.pytest
  ]);
  # status/setup/settings as the real CLI answers them (docs/cli.md).
  port = pkgs.writeShellScriptBin "savagewind" ''
    d=''${SAVAGEWIND_DATA_ROOT:?}
    echo "$*" >>"$FAKE_RUNS"
    case "$1" in
      status)
        ready=false version=""
        [ -f "$d/files" ] && version=1.9.0
        [ -f "$d/code" ] && [ -n "$version" ] && ready=true
        echo "{\"ready\":$ready,\"version\":\"$version\"}"
        $ready ;;
      setup)
        echo '{"event":"progress","stage":"copy","percent":3,"step":"Copying the game files..."}'
        if [ -n "''${FAKE_FAIL:-}" ]; then
          echo '{"event":"done","ok":false,"message":"Setup failed.","hint":"zig ran out of memory"}'
          exit 1
        fi
        if [ "$2" != --json ]; then
          for f in exefs romfs aoc1 aoc2; do [ -d "$2/$f" ] || exit 1; done
          touch "$d/files"
        fi
        echo '{"event":"progress","stage":"build","percent":40,"step":"Building the game code..."}'
        touch "$d/code"
        echo '{"event":"done","ok":true,"message":"Game files ready.","hint":""}' ;;
    esac
  '';
  hactool = pkgs.writeShellScriptBin "hactool" ''
    echo "$*" >>"$FAKE_HACTOOL"
    for a in "$@"; do
      case "$a" in --exefsdir=* | --romfsdir=*) mkdir -p "''${a#*=}" ;; esac
    done
  '';
  game = import ../../src/client/env/games/switch/world.legend_of_zelda_breath_of_the_wild.pc.nix {
    inherit pkgs;
    gotgPkgs = {
      savagewind = port // {
        version = "stub";
      };
      inherit hactool;
    };
  };
  starting = builtins.readFile ../../src/client/env/starting.sh;
  launch = pkgs.writeText "savagewind-prelaunch.sh" (starting + game.preLaunch);
in
pkgs.runCommand "check-savagewind-prelaunch"
  {
    nativeBuildInputs = [
      python
      pkgs.util-linux
      pkgs.jq
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home XDG_STATE_HOME=$TMPDIR/xdg-state FAKE_RUNS=$TMPDIR/runs FAKE_HACTOOL=$TMPDIR/hactool
    mkdir -p "$HOME"
    : >"$FAKE_RUNS"
    tree=$XDG_STATE_HOME/gotg/savagewind
    setups() { grep -c '^setup' "$FAKE_RUNS" || true; }

    cp ${../../src/client/env/switch/content.py} content.py
    cp ${../../tests/client/test_switch_content.py} test_switch_content.py
    cp ${../../tests/client/test_switch_extract.py} test_switch_extract.py
    PYTHONPATH=${../../src/client/env/switch} python - <<'EOF'
    import shutil
    from pathlib import Path
    import test_switch_extract as t
    root = Path("work"); root.mkdir()
    t.install(root); t.prod_keys(root)
    shutil.move("work/world.zelda", "install")
    Path("state/keys").mkdir(parents=True)
    EOF
    state=$PWD/state install=$PWD/install

    (export state install; bash ${launch}) >nokeys.log 2>&1 && fail "started without keys"
    grep -q 'switch/prod.keys' nokeys.log || fail "no word about the keys: $(cat nokeys.log)"
    [ "$(setups)" = 0 ] || fail "ran setup without keys"
    cp work/prod.keys state/keys/prod.keys

    (export state install FAKE_FAIL=1; bash ${launch}) >fail.log 2>&1 && fail "a failed setup launched"
    grep -q 'setup failed' fail.log || fail "no word about the failed setup: $(cat fail.log)"
    grep -q 'zig ran out of memory' fail.log || fail "setup's hint left the log: $(cat fail.log)"
    [ ! -e "$tree/.gotg-dump" ] || fail "kept a failed setup's dump"

    : >"$FAKE_HACTOOL"
    mkdir -p picker
    (export state install GOTG_STARTING=$PWD/picker/starting; bash ${launch}) >ok.log 2>&1 || fail "setup: $(cat ok.log)"
    grep -q -- "--basenca=.* --exefsdir=$tree/.gotg-dump/exefs --romfsdir=$tree/.gotg-dump/romfs" "$FAKE_HACTOOL" ||
      fail "hactool did not merge the update: $(cat "$FAKE_HACTOOL")"
    [ "$(grep -c aoc "$FAKE_HACTOOL")" = 2 ] || fail "both DLC not extracted: $(cat "$FAKE_HACTOOL")"
    grep -qx "setup $tree/.gotg-dump --json" "$FAKE_RUNS" || fail "setup was not given the dump: $(cat "$FAKE_RUNS")"
    [ "$(cat picker/starting)" = "preparing Building the game code 40%" ] ||
      fail "GOTG's window was told: $(cat picker/starting)"
    [ ! -e "$tree/.gotg-dump" ] || fail "the dump outlived setup"
    grep -qx "settings set fullscreen 0" "$FAKE_RUNS" || fail "fullscreen not set: $(cat "$FAKE_RUNS")"

    (export state install; bash ${launch}) >again.log 2>&1 || fail "second launch: $(cat again.log)"
    [ "$(setups)" = 2 ] || fail "a ready tree was set up again"

    # A new Savage Wind: the game files stay, only the code is built again.
    rm "$tree/code"
    : >"$FAKE_HACTOOL"
    (export state install gotg_fullscreen=1; bash ${launch}) >rebuild.log 2>&1 || fail "rebuild: $(cat rebuild.log)"
    [ "$(tail -2 "$FAKE_RUNS" | head -1)" = "setup --json" ] || fail "not a code rebuild: $(cat "$FAKE_RUNS")"
    [ ! -s "$FAKE_HACTOOL" ] || fail "extracted again for a code rebuild"
    tail -1 "$FAKE_RUNS" | grep -qx "settings set fullscreen 1" || fail "fullscreen not set"
    touch $out
  ''
