# The cluster host's pod against a stub service and a stub Wolf: ports per
# slot, session tokens, the Wolf config, pads and pairing (tests/stream-host).
{ pkgs }:
let
  session = pkgs.writeShellScriptBin "gotg-stream-session" ''
    { echo "ARGS=$*"; echo "NODES_AT_START=$(ls "$GOTG_STREAM_INPUT_DIR" 2>/dev/null | sort | paste -sd' ')"; env; } >"$SESSION_OUT"
    [ -z "''${SESSION_SLEEP:-}" ] || exec sleep "$SESSION_SLEEP"
  '';
  # `gotg refresh` as the session runs it: a catalog where the client keeps one.
  gotg = pkgs.writeShellScriptBin "gotg" ''
    echo "$* HOME=$HOME NIX_CONFIG=$NIX_CONFIG" >>"$GOTG_CALLS"
    [ -z "''${GOTG_REFRESH_FAILS:-}" ] || exit 1
    mkdir -p "$HOME/.local/state/gotg"
    echo '{"version":2,"games":[]}' >"$HOME/.local/state/gotg/manifest.json"
  '';
  # The real nvrtc is 200 MB of unfree binary; the check needs only its path.
  nvrtc = pkgs.runCommand "fake-nvrtc" { } "mkdir -p $out/lib && touch $out/lib/libnvrtc.so";
  # A mesa's shape, without a gigabyte of it.
  mesa = pkgs.runCommand "fake-mesa" { } "mkdir -p $out/lib/dri";
  # The real bridge builds moonlight-web-stream; `bridge` is tested by what it is run with.
  gotg-stream-bridge = pkgs.writeShellScriptBin "gotg-stream-bridge" "exit 0";
  host = pkgs.callPackage ../../src/stream-host {
    inherit gotg mesa gotg-stream-bridge;
    stream-session = session;
    wolf = pkgs.callPackage ../wolf.nix { } // {
      inherit nvrtc;
    };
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
    NVRTC_LIB = "${nvrtc}/lib/libnvrtc.so";
  }
  ''
    cp -r ${../../tests/stream-host} tests
    chmod -R u+w tests
    export HOME=$TMPDIR STUB=$PWD/tests/stub.py
    bats --print-output-on-failure tests/
    touch $out
  ''
