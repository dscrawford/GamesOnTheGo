# A stand-in for pkgs/wwhd with what the launcher reads of it, so the checks
# need no runtime build (over CI's 45 minutes). Its setup.py logs each call to
# $FAKE_RUNS, prints a step as the real one does, fails on $FAKE_FAIL, and
# installs coreutils' echo as the game (multi-call: it must be named echo).
{ pkgs }:
let
  setup = pkgs.writeText "setup.py" ''
    import argparse, json, os, shutil, sys
    ap = argparse.ArgumentParser()
    for a in ("--image", "--disc-key", "--common-key", "--data-dir"):
        ap.add_argument(a, required=True)
    opts, rest = ap.parse_known_args()
    with open(os.environ["FAKE_RUNS"], "a") as f:
        f.write(" ".join(sys.argv[1:]) + "\n")
    print("[5/7] Compiling the game code (the longest step: several minutes)", flush=True)
    print("  compiling 10% 8 of 80 files", flush=True)
    os.makedirs(os.path.join(opts.data_dir, "game"))
    if os.environ.get("FAKE_FAIL"):
        sys.exit("setup: zig: out of memory")
    shutil.copy("${pkgs.coreutils}/bin/echo", os.path.join(opts.data_dir, "echo"))
    with open(os.path.join(opts.data_dir, "install.json"), "w") as f:
        json.dump({"exe": "echo", "game_dir": "game"}, f)
  '';
in
pkgs.runCommand "wwhd-stub"
  {
    passthru = {
      version = "stub";
      zig = pkgs.emptyDirectory;
      runtimeLibs = "";
    };
  }
  ''
    install -Dm644 ${setup} $out/share/wwhd/tools/installer/setup.py
  ''
