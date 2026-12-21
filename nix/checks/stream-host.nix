# The cluster host's pod against a stub service and a stub Wolf: ports per
# slot, session tokens, the Wolf config, pads and pairing (tests/stream-host).
{ pkgs }:
let
  session = pkgs.writeShellScriptBin "gotg-stream-session" ''
    { echo "ARGS=$*"; echo "NODES_AT_START=$(ls "$GOTG_STREAM_INPUT_DIR" 2>/dev/null | sort | paste -sd' ')"; env; } >"$SESSION_OUT"
    # The netrc as the session found it: once it exits the watcher removes it.
    netrc="$(sed -n 's/^netrc-file = //p' <<<"''${NIX_CONFIG:-}")"
    [ -z "$netrc" ] || echo "NETRC_AT_START=$(cat "$netrc") $(stat -c %a "$netrc")" >>"$SESSION_OUT"
    [ -z "''${SESSION_SLEEP:-}" ] || exec sleep "$SESSION_SLEEP"
    [ -z "''${SESSION_RUNS_PICKER:-}" ] || exec "$GOTG_PICKER"
  '';
  # `gotg refresh` as the session runs it: a catalog where the client keeps one.
  # `play` and `saves` say what they got, and play exits with PLAY_EXIT; PLAY_BUILD is
  # what its build says first, a line each PLAY_BUILD_STEP seconds, failing with PLAY_BUILD_FAILS.
  gotg = pkgs.writeShellScriptBin "gotg" ''
    echo "$* HOME=$HOME NIX_CONFIG=$NIX_CONFIG" >>"$GOTG_CALLS"
    case "$1" in
      play) if [ -n "''${PLAY_BUILD:-}" ]; then
          while IFS= read -r line; do echo "$line" >&2; sleep "''${PLAY_BUILD_STEP:-0}"; done <"$PLAY_BUILD"
          [ -z "''${PLAY_BUILD_FAILS:-}" ] || exit 1
        fi
        mkdir -p "$HOME/.local/state/gotg/games/$(echo "$2" | tr / .)''${3:+.$3}/bin"
        [ -z "''${PLAY_SLEEP:-}" ] || sleep "$PLAY_SLEEP"; exit "''${PLAY_EXIT:-0}" ;;
      saves) echo "saves $* config=$(tr -d " \n" <"$GOTG_CONFIG_DIR/api.json")" >>"$GOTG_CALLS"; exit 0 ;;
    esac
    [ -z "''${GOTG_REFRESH_FAILS:-}" ] || exit 1
    mkdir -p "$HOME/.local/state/gotg"
    echo '{"version":2,"games":[]}' >"$HOME/.local/state/gotg/manifest.json"
  '';
  # The real nvrtc is 200 MB of unfree binary; the check needs only its path.
  nvrtc = pkgs.runCommand "fake-nvrtc" { } "mkdir -p $out/lib && touch $out/lib/libnvrtc.so";
  # The real bridge builds moonlight-web-stream; `bridge` is tested by what it is run with.
  gotg-stream-bridge = pkgs.writeShellScriptBin "gotg-stream-bridge" "exit 0";
  # Notes how it was run and with what, then runs its client as gamescope would.
  gamescope = pkgs.writeShellScriptBin "gamescope" ''
    { echo "ARGS=$*"; env; } >"$GAMESCOPE_OUT"
    if [ -n "''${GAMESCOPE_DISPLAY:-}" ]; then export DISPLAY="$GAMESCOPE_DISPLAY"; fi
    while [ "$1" != -- ]; do shift; done
    shift
    exec "$@"
  '';
  host = pkgs.callPackage ../../src/stream-host {
    inherit gotg gotg-stream-bridge gamescope;
    stream-session = session;
    wolf = pkgs.callPackage ../wolf.nix { } // {
      inherit nvrtc;
    };
  };
  tools = with pkgs; [
    bats
    jq
    coreutils
    gnused
    gnugrep
    python3
    util-linux
    glibc.bin
  ];
  testEnv = {
    GOTG_STREAM_HOST_BIN = pkgs.lib.getExe host;
    NVRTC_LIB = "${nvrtc}/lib/libnvrtc.so";
    # A driver library as node3's pod sees one: its RUNPATH names a store the
    # pod has not, and it needs one library nothing anywhere has.
    ORPHAN_LIB = pkgs.runCommand "orphan-lib" { nativeBuildInputs = [ pkgs.patchelf ]; } ''
      cp ${pkgs.libxv}/lib/libXv.so.1 $out
      chmod u+w $out
      patchelf --set-rpath /nonexistent --add-needed libnvidia-nowhere.so.1 $out
    '';
  };
  # bats as this check runs it, outside the sandbox: CI's stress gate.
  runner = pkgs.writeShellApplication {
    name = "gotg-bats";
    runtimeInputs = tools;
    text =
      pkgs.lib.concatStrings (
        pkgs.lib.mapAttrsToList (k: v: "export ${k}=${pkgs.lib.escapeShellArg "${v}"}\n") testEnv
      )
      + ''
        HOME="$(mktemp -d)"
        export HOME STUB="$PWD/tests/stream-host/stub.py"
        exec bats "$@"
      '';
  };
in
pkgs.runCommand "check-stream-host"
  (
    {
      nativeBuildInputs = tools;
      passthru = { inherit runner; };
    }
    // testEnv
  )
  ''
    cp -r ${../../tests/stream-host} tests
    chmod -R u+w tests
    export HOME=$TMPDIR STUB=$PWD/tests/stub.py
    bats --print-output-on-failure tests/
    touch $out
  ''
