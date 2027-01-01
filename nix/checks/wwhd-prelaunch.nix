# The Wind Waker HD's first launch, on a stub port: missing keys or a failed
# setup keep nothing; a good setup gets the server's keys.txt for both keys,
# shows its steps in GOTG's window, is stamped and not redone, and the
# launcher starts what it installed.
{ pkgs }:
let
  port = import ./wwhd-stub-port.nix { inherit pkgs; };
  gameOf =
    decomp:
    import ../../src/client/env/games/wiiu/world.legend_of_zelda_the_wind_waker_hd.pc.nix {
      inherit pkgs decomp;
      gotgPkgs.wwhd = port;
    };
  game = gameOf false;
  # The launcher's helpers a preLaunch calls (lib.nix embeds the file before it).
  starting = builtins.readFile ../../src/client/env/starting.sh;
  launch = pkgs.writeText "wwhd-prelaunch.sh" (starting + game.preLaunch);
  launchDecomp = pkgs.writeText "wwhd-prelaunch-decomp.sh" (starting + (gameOf true).preLaunch);
in
pkgs.runCommand "check-wwhd-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.util-linux
      pkgs.jq
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home XDG_STATE_HOME=$TMPDIR/xdg-state FAKE_RUNS=$TMPDIR/runs
    mkdir -p "$HOME"
    : >"$FAKE_RUNS"
    trees() { ls -A "$XDG_STATE_HOME/gotg/wwhd" 2>/dev/null | grep -v '\.lock$' || true; }

    state=$TMPDIR/state target=$TMPDIR/game.wux
    mkdir -p "$state"
    : >"$target"
    (export state target; bash ${launch}) >nokeys.log 2>&1 && fail "started without keys"
    grep -q 'wiiu/keys.txt' nokeys.log || fail "no word about the keys: $(cat nokeys.log)"
    [ -z "$(trees)" ] || fail "kept a tree without keys"
    [ ! -s "$FAKE_RUNS" ] || fail "ran setup without keys"

    # The server's file: every disc's key, commented, the common key among them.
    mkdir -p "$state/keys"
    for i in $(seq 1 500); do printf '%032x # disc %d\n' "$i" "$i"; done >"$state/keys/keys.txt"

    (export state target FAKE_FAIL=1; bash ${launch}) >fail.log 2>&1 && fail "a failed setup launched"
    grep -q 'setup failed' fail.log || fail "no word about the failed setup: $(cat fail.log)"
    [ -z "$(trees)" ] || fail "kept a failed setup's tree: $(trees)"

    mkdir -p picker
    (export state target GOTG_STARTING=$PWD/picker/starting; bash ${launch}) >ok.log 2>&1 || fail "setup: $(cat ok.log)"
    grep -q 'compiling 10% 8 of 80 files' ok.log || fail "setup's progress left the log: $(cat ok.log)"
    # `started` is the launcher's, after this (launcher-starting.nix).
    [ "$(cat picker/starting)" = "preparing Compiling the game code 10%" ] ||
      fail "GOTG's window was told: $(cat picker/starting)"
    grep -q -- "--image $target --disc-key $state/keys/keys.txt --common-key $state/keys/keys.txt" "$FAKE_RUNS" ||
      fail "setup was not given the server's keys: $(cat "$FAKE_RUNS")"
    grep -q -- '--recomp' "$FAKE_RUNS" || fail "pc did not ask for the recompiled build"
    [ "$(trees)" = "$(basename ${port})-recomp" ] || fail "tree: $(trees)"
    [ -f "$XDG_STATE_HOME/gotg/wwhd/$(trees)/.gotg-wwhd" ] || fail "a good setup was not stamped"

    (export state target; bash ${launch}) >again.log 2>&1 || fail "second launch: $(cat again.log)"
    [ "$(wc -l <"$FAKE_RUNS")" = 2 ] || fail "a stamped tree was set up again"

    (export state target; bash ${launchDecomp}) >decomp.log 2>&1 || fail "decomp: $(cat decomp.log)"
    tail -1 "$FAKE_RUNS" | grep -q -- '--decomp' || fail "decomp did not ask for the decomp build"
    [ "$(trees | sort | tr '\n' ' ')" = "$(basename ${port})-decomp $(basename ${port})-recomp " ] ||
      fail "decomp shares or replaced the recomp tree: $(trees)"

    data="$XDG_STATE_HOME/gotg/wwhd/$(basename ${port})-recomp"
    out_=$(${game.emulator}/bin/${game.bin} --save "$state/save") || fail "the launcher did not start the game"
    [ "$out_" = "--game $data/game --save $state/save" ] || fail "the game was started with: $out_"

    # The launch seeds its controls: Settings off the L+R+Select chord, Home on.
    jq -e '.shortcuts.ShowHud.hold == "Options" and .options.home_button == "on"' "$state/user/controls.json" >/dev/null ||
      fail "controls.json not seeded: $(cat "$state/user/controls.json" 2>&1)"

    # Shaders setup prepared in the tree reach the game, whose --user-dir is elsewhere.
    prep="$data/user/shader-prebuild"
    mkdir -p "$prep/generation-1" "$prep/live"
    : >"$prep/generation-1/headstart.bin"
    echo '{"schema": 1, "status": "ready", "generation": "generation-1"}' >"$prep/active.json"
    printf '#!/bin/sh\nenv\n' >"$data/env.sh" && chmod +x "$data/env.sh"
    jq '.exe = "env.sh"' "$data/install.json" >"$data/i" && mv "$data/i" "$data/install.json"
    ${game.emulator}/bin/${game.bin} --user-dir "$state/user" >env.out || fail "the launcher failed"
    grep -qx "WWHD_HEADSTART=$prep/generation-1/headstart.bin" env.out || fail "no head start: $(grep WWHD env.out)"
    grep -qx "WWHD_VK_PIPELINE_CACHE_DIR=$prep/live" env.out || fail "live caches not the tree's: $(grep WWHD env.out)"
    # A split copy's live caches are its own, started from the tree's.
    GOTG_WWHD_LIVE=$TMPDIR/copy/live ${game.emulator}/bin/${game.bin} >env.out || fail "the launcher failed"
    grep -qx "WWHD_VK_PIPELINE_CACHE_DIR=$TMPDIR/copy/live" env.out && [ -d "$TMPDIR/copy/live" ] ||
      fail "a copy's live caches: $(grep WWHD env.out)"
    # Not prepared: no head start.
    echo '{"schema": 1, "status": "skipped"}' >"$prep/active.json"
    ${game.emulator}/bin/${game.bin} >env.out
    ! grep -q '^WWHD_HEADSTART=' env.out || fail "a head start setup never prepared"
    touch $out
  ''
