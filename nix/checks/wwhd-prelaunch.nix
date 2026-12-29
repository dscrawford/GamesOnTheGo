# The Wind Waker HD's first launch without a disc: missing keys keep nothing;
# setup links placeholder game code and the launcher starts it.
{ pkgs, packages }:
let
  port = packages.wwhd;
  game = import ../../src/client/env/games/wiiu/world.legend_of_zelda_the_wind_waker_hd.pc.nix {
    inherit pkgs;
    gotgPkgs.wwhd = port;
  };
  launch = pkgs.writeText "wwhd-prelaunch.sh" game.preLaunch;
in
pkgs.runCommand "check-wwhd-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.python3
      pkgs.util-linux
      pkgs.file
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR/home XDG_STATE_HOME=$TMPDIR/xdg-state
    mkdir -p "$HOME"

    state=$TMPDIR/state target=$TMPDIR/game.wux
    mkdir -p "$state"
    : >"$target"
    (export state target; bash ${launch}) >nokeys.log 2>&1 && fail "started without keys"
    grep -q 'wiiu/keys.txt' nokeys.log || fail "no word about the keys: $(cat nokeys.log)"
    [ -z "$(ls -A "$XDG_STATE_HOME/gotg/wwhd" | grep -v '\.lock$')" ] || fail "kept a tree without keys"

    # The tree the launcher runs, prepared from placeholder game code.
    tree="$(grep -oE 'gotg/wwhd/[^"]+' ${launch} | head -1)"
    data="$XDG_STATE_HOME/$tree"
    python3 -I ${port.src}/tools/recomp/stubgen.py "$TMPDIR/gen-stub" --online-hooks
    WWHD_TOOLCHAIN_DIR=${port.zig} WWHD_SETUP_NO_DIALOGS=1 python3 -I ${port}/share/wwhd/tools/installer/setup.py \
      --yes --no-launch --no-shortcuts --no-desktop-entry --gen-dir "$TMPDIR/gen-stub" --data-dir "$data" ||
      fail "setup from the store"
    exe="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["exe"])' "$data/install.json")"
    case "$exe" in /*) ;; *) exe="$data/$exe" ;; esac
    file "$exe" | grep -q x86-64 || fail "not an x86-64 game: $(file "$exe")"

    ${game.emulator}/bin/${game.bin} --game "$TMPDIR/nogame" --save "$state/save" --user-dir "$state/user" \
      >run.log 2>&1 || true
    grep -q "cannot load" run.log || fail "the launcher did not start the game: $(cat run.log)"
    touch $out
  ''
