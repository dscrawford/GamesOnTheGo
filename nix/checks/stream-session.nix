# The session launcher against a stub picker and a stand-in display socket:
# isolation, credentials and the entries it prints (tests/stream).
{ pkgs }:
let
  session = pkgs.callPackage ../../src/stream { };
  tools = with pkgs; [
    bats
    jq
    coreutils
    python3
    procps
  ];
  bin = pkgs.lib.getExe session;
  # bats as this check runs it, outside the sandbox: CI's stress gate.
  runner = pkgs.writeShellApplication {
    name = "gotg-bats";
    runtimeInputs = tools;
    text = ''
      export GOTG_STREAM_SESSION_BIN=${bin}
      HOME="$(mktemp -d)"
      export HOME
      exec bats "$@"
    '';
  };
in
pkgs.runCommand "check-stream-session"
  {
    nativeBuildInputs = tools;
    GOTG_STREAM_SESSION_BIN = bin;
    passthru = { inherit runner; };
  }
  ''
    cp -r ${../../tests/stream} tests
    chmod -R u+w tests
    export HOME=$TMPDIR
    bats --print-output-on-failure tests/
    touch $out
  ''
