# The cluster host's pod against a stub service and a stub Wolf: ports per
# slot, session tokens, the Wolf config, pads and pairing (tests/stream-host).
{ pkgs }:
let
  session = pkgs.writeShellScriptBin "gotg-stream-session" ''
    { echo "ARGS=$*"; env; } >"$SESSION_OUT"
    [ -z "''${SESSION_SLEEP:-}" ] || exec sleep "$SESSION_SLEEP"
  '';
  host = pkgs.callPackage ../../src/stream-host {
    stream-session = session;
    wolf = pkgs.callPackage ../wolf.nix { };
  };
in
pkgs.runCommand "check-stream-host"
  {
    nativeBuildInputs = with pkgs; [
      bats
      jq
      coreutils
      gnused
      gnugrep
      python3
      util-linux
    ];
    GOTG_STREAM_HOST_BIN = pkgs.lib.getExe host;
  }
  ''
    cp -r ${../../tests/stream-host} tests
    chmod -R u+w tests
    export HOME=$TMPDIR STUB=$PWD/tests/stub.py
    bats --print-output-on-failure tests/
    touch $out
  ''
