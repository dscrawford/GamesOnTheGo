# The session launcher against a stub picker and a stand-in display socket:
# isolation, credentials and the entries it prints (tests/stream).
{ pkgs }:
let
  session = pkgs.callPackage ../../src/stream { };
in
pkgs.runCommand "check-stream-session"
  {
    nativeBuildInputs = with pkgs; [
      bats
      jq
      coreutils
      python3
      procps
    ];
    GOTG_STREAM_SESSION_BIN = pkgs.lib.getExe session;
  }
  ''
    cp -r ${../../tests/stream} tests
    chmod -R u+w tests
    export HOME=$TMPDIR
    bats --print-output-on-failure tests/
    touch $out
  ''
