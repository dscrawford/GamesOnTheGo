# TOTK pc's first launch on a stub UltraTears and hactool: failures keep no dump, a good setup
# gets the 1.4.3 dump and Nix's tools, is not redone, and a new port rebuilds without extracting.
{ pkgs }:
let
  python = pkgs.python3.withPackages (p: [
    p.cryptography
    p.pytest
  ]);
  setup = pkgs.writeText "setup.py" ''
    import json, os, pathlib, sys
    args = sys.argv[1:]
    dump = pathlib.Path(args[args.index("--dump") + 1])
    with open(os.environ["FAKE_RUNS"], "a") as f:
        f.write(json.dumps({"args": args, "llvm": os.environ.get("ULTRS_LLVM"),
                            "kit": os.environ.get("ULTRS_LINUX_KIT_ZIP"),
                            "shaders": os.path.realpath("deps/shaders")}) + "\n")
    print("[5/9] compile", flush=True)
    print(json.dumps({"ev": "progress", "label": "compiling", "done": 40, "total": 100}), flush=True)
    if os.environ.get("FAKE_FAIL"):
        print(json.dumps({"ev": "error", "id": "compile", "message": "clang ran out of memory"}), flush=True)
        sys.exit(1)
    packed = pathlib.Path("data/romfs/romfs.bin")
    if not packed.exists():
        assert (dump / "exefs").is_dir() and (dump / "romfs").is_dir(), dump
        packed.parent.mkdir(parents=True)
        packed.touch()
    pathlib.Path("linux").mkdir(exist_ok=True)
    game = pathlib.Path("linux/ultratears")
    game.write_text("#!/bin/sh\necho game \"$PWD\" \"$@\"\n")
    game.chmod(0o755)
  '';
  src = pkgs.runCommand "ultratears-stub-src" { } ''
    install -Dm644 ${setup} $out/tools/setup.py
    install -Dm644 /dev/null $out/README.md
  '';
  xlate = pkgs.runCommand "ultrs-shaders-stub" { } "mkdir -p $out/lib/ultrs-shaders";
  kit = pkgs.runCommand "ultrs-kit-stub" { } "mkdir $out && touch $out/ultrs-linux-kit.zip";
  llvm = pkgs.emptyDirectory;
  port =
    pkgs.runCommand "ultratears-stub" { } "mkdir $out"
    // {
      inherit src xlate kit llvm;
      version = "stub";
      python = pkgs.python3;
      runtimeLibs = "";
    };
  hactool = pkgs.writeShellScriptBin "hactool" ''
    for a in "$@"; do
      case "$a" in --exefsdir=* | --romfsdir=*) mkdir -p "''${a#*=}" ;; esac
    done
  '';
  gameOf =
    p:
    import ../../src/client/env/games/switch/world.legend_of_zelda_tears_of_the_kingdom.pc.nix {
      inherit pkgs;
      gotgPkgs = {
        ultratears = p;
        inherit hactool;
      };
    };
  game = gameOf port;
  # The same port, another store path: an update of UltraTears.
  newer = gameOf (port // { outPath = "${pkgs.emptyFile}"; });
  starting = builtins.readFile ../../src/client/env/starting.sh;
  launch = pkgs.writeText "ultratears-prelaunch.sh" (starting + game.preLaunch);
  launchNewer = pkgs.writeText "ultratears-prelaunch-newer.sh" (starting + newer.preLaunch);
in
pkgs.runCommand "check-ultratears-prelaunch"
  {
    nativeBuildInputs = [
      python
      pkgs.util-linux
      pkgs.jq
      pkgs.rsync
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home XDG_STATE_HOME=$TMPDIR/xdg-state FAKE_RUNS=$TMPDIR/runs
    mkdir -p "$HOME"
    : >"$FAKE_RUNS"
    tree=$XDG_STATE_HOME/gotg/ultratears
    runs() { wc -l <"$FAKE_RUNS"; }

    cp ${../../src/client/env/switch/content.py} content.py
    cp ${../../tests/client/test_switch_content.py} test_switch_content.py
    cp ${../../tests/client/test_switch_extract.py} test_switch_extract.py
    PYTHONPATH=${../../src/client/env/switch} python - <<'EOF'
    import shutil
    from pathlib import Path
    import test_switch_extract as t
    root = Path("work"); root.mkdir()
    t.write_nsp(root / "world.zelda" / "world.zelda.nsp", t.base_ncas() + [("t.tik", t.ticket())])
    t.write_nsp(root / "world.zelda" / "extras" / "update_1.4.3" / "u.nsp", t.patch_ncas(720896))
    t.prod_keys(root)
    shutil.move("work/world.zelda", "install")
    Path("state/keys").mkdir(parents=True)
    EOF
    state=$PWD/state install=$PWD/install

    (export state install; bash ${launch}) >nokeys.log 2>&1 && fail "started without keys"
    grep -q 'switch/prod.keys' nokeys.log || fail "no word about the keys: $(cat nokeys.log)"
    [ "$(runs)" = 0 ] || fail "ran setup without keys"
    cp work/prod.keys state/keys/prod.keys

    (export state install FAKE_FAIL=1; bash ${launch}) >fail.log 2>&1 && fail "a failed setup launched"
    grep -q 'UltraTears setup failed' fail.log || fail "no word about the failed setup: $(cat fail.log)"
    grep -q 'error: clang ran out of memory' fail.log || fail "setup's error left the log: $(cat fail.log)"
    [ ! -e "$tree/.gotg-ultratears" ] || fail "a failed setup was stamped"
    [ ! -e "$tree/.gotg-dump" ] || fail "kept a failed setup's dump"

    mkdir -p picker
    (export state install GOTG_STARTING=$PWD/picker/starting; bash ${launch}) >ok.log 2>&1 || fail "setup: $(cat ok.log)"
    tail -1 "$FAKE_RUNS" | jq -e --arg d "$tree/.gotg-dump" --arg x "${xlate}/lib/ultrs-shaders" \
      '(.args | index("--dump")) as $i | .args[$i + 1] == $d and .llvm == "${llvm}/bin"
        and .kit == "${kit}/ultrs-linux-kit.zip" and .shaders == $x' >/dev/null ||
      fail "setup was not given the dump and Nix's tools: $(tail -1 "$FAKE_RUNS")"
    [ "$(cat picker/starting)" = "preparing compile 40%" ] || fail "GOTG's window was told: $(cat picker/starting)"
    [ ! -e "$tree/.gotg-dump" ] || fail "the dump outlived setup"
    [ "$(cat "$tree/.gotg-ultratears")" = "${port}" ] || fail "a good setup was not stamped"

    (export state install; bash ${launch}) >again.log 2>&1 || fail "second launch: $(cat again.log)"
    [ "$(runs)" = 2 ] || fail "a stamped tree was set up again"

    # A new UltraTears: setup again over what it made, with no keys and no extraction.
    rm state/keys/prod.keys
    (export state install; bash ${launchNewer}) >newer.log 2>&1 || fail "update: $(cat newer.log)"
    [ "$(runs)" = 3 ] || fail "a new port was not set up"
    [ ! -e "$tree/.gotg-dump" ] || fail "extracted again for a new port"

    out_=$(${game.emulator}/bin/${game.bin} --play) || fail "the launcher did not start the game"
    [ "$out_" = "game $tree --play" ] || fail "the game was started with: $out_"
    touch $out
  ''
