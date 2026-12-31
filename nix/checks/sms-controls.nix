# sms-controls.sh on the port's own files: keys and mouse only while the keyboard
# holds seat 1, settings seeded once, the player's edits kept.
{ pkgs }:
let
  src = (pkgs.callPackage ../../pkgs/sms-pc-port { }).src;
  controls = import ../../src/client/env/emulators/sms-controls.nix { inherit pkgs; };
  prompts = import ../../src/client/env/emulators/sms-prompts.nix { inherit pkgs; };
in
pkgs.runCommand "check-sms-controls"
  {
    nativeBuildInputs = [
      pkgs.file
      pkgs.gawk
    ];
  }
  ''
    set -u
    fail() { echo "FAIL: $*" >&2; exit 1; }
    state=$TMPDIR/state port=$TMPDIR/port
    mkdir -p "$state" "$port"
    cp ${src}/settings.txt ${src}/bindings.txt "$port/"
    export GOTG_DANSTICK_RUNTIME=$TMPDIR/danstick
    mkdir -p "$GOTG_DANSTICK_RUNTIME"
    run() { ${controls}/bin/gotg-sms-controls "$state" "$port" ${prompts} >"$TMPDIR/env" || fail "the script failed"; }
    exports() { grep -qx "$1" "$TMPDIR/env" || { cat "$TMPDIR/env" >&2; fail "no $1"; }; }
    noexport() { ! grep -q "^$1=" "$TMPDIR/env" || fail "$1 exported"; }
    set_() { [ "$(grep -cE "^$1 = " "$state/settings.txt")" -eq 1 ] && grep -qx "$1 = $2" "$state/settings.txt" || fail "settings: not $1 = $2"; }
    seats() { echo "$1" >"$GOTG_DANSTICK_RUNTIME/assignments.json"; }
    derived=$state/bindings.gotg.txt
    # The port's lines carry nothing but PAD_ buttons, and every control it knows is cleared.
    pads_only() {
      awk '!/^#/ && index($0, "=") { n = split(substr($0, index($0, "=") + 1), t, /[ \t]+/)
        for (i = 1; i <= n; i++) if (t[i] != "" && t[i] !~ /^PAD_/) { print; bad = 1 } } END { exit bad }' "$derived" ||
        fail "a key in the bindings the port reads"
      for c in $(sed -n '/kControlNames\[C_COUNT\] = {/,/};/p' ${src}/platform/pad/pad.cpp | grep -o '"[A-Z_]*"' | tr -d '"'); do
        grep -qx "$c =" "$derived" || fail "$c keeps the port's default keys"
      done
    }

    # What the seeds take as the port's own.
    grep -qx '# button_prompts = gamecube' ${src}/settings.txt || fail "the port's prompts default moved"
    grep -qx '# background_input = off' ${src}/settings.txt || fail "the port's background_input default moved"
    grep -qx 'A = MOUSE_LEFT' ${src}/bindings.txt || fail "the port's bindings changed"

    # The owner's evening: a Steam Controller in seat 1, the keyboard unseated.
    seats '[{"player": 1, "path": "/dev/hidraw2", "name": "Steam Controller"}]'
    run
    pads_only
    exports "SMS_BINDINGS=$derived"
    exports SMS_MOUSE_CAMERA=0
    exports "SMS_BUTTON_PROMPT_DIR=${prompts}"
    noexport SMS_BUTTON_PROMPTS
    set_ button_prompts xbox
    set_ background_input on
    cmp -s ${src}/bindings.txt "$state/bindings.txt" || fail "bindings.txt is not the port's"
    first=$(sha256sum "$state/settings.txt" "$derived")
    run
    [ "$(sha256sum "$state/settings.txt" "$derived")" = "$first" ] || fail "a second launch changed the files"

    # No danstick at all: nobody seated, so no keys either.
    rm "$GOTG_DANSTICK_RUNTIME/assignments.json"
    run
    pads_only
    exports SMS_MOUSE_CAMERA=0

    # The keyboard in seat 2: the port's keyboard is only ever player 1.
    seats '[{"player": 1, "path": "/dev/input/event5"}, {"player": 2, "path": "keyboard"}]'
    run
    pads_only

    # The keyboard in seat 1: the player's bindings as they are, mouse look, keyboard prompts.
    seats '[{"player": 1, "path": "keyboard", "name": "Keyboard and Mouse"}, {"player": 2, "path": "/dev/input/event5"}]'
    run
    cmp -s "$state/bindings.txt" "$derived" || fail "the seated keyboard lost its keys"
    noexport SMS_MOUSE_CAMERA
    exports SMS_BUTTON_PROMPTS=keyboard

    # The player's own buttons survive with the keyboard unseated, their keys do not.
    seats '[]'
    printf 'A = PAD_Y SPACE\nMAP = PAD_BACK M  # the map\nSAVE_STATE = PAD_LB+PAD_RB LCTRL+S\nX = Q\n' >>"$state/bindings.txt"
    run
    pads_only
    grep -qx 'A = PAD_Y' "$derived" || fail "A's button lost"
    grep -qx 'MAP = PAD_BACK' "$derived" || fail "MAP's button lost"
    grep -qx 'SAVE_STATE = PAD_LB+PAD_RB' "$derived" || fail "a two-button binding lost"
    [ "$(grep -c '^X = ' "$derived")" -eq 0 ] || fail "a keys-only line left a line behind"
    grep -q 'A = PAD_Y SPACE' "$state/bindings.txt" || fail "the player's bindings.txt was rewritten"

    # Settings changed after the seed, or before it: kept.
    sed -i 's/^button_prompts = xbox/button_prompts = playstation/' "$state/settings.txt"
    echo 'button_prompt_dir = /home/me/prompts' >>"$state/settings.txt"
    run
    set_ button_prompts playstation
    noexport SMS_BUTTON_PROMPT_DIR
    rm "$state/settings.txt" "$state/.gotg-controls"
    cp --no-preserve=mode ${src}/settings.txt "$state/settings.txt"
    echo 'button_prompts = steamdeck   # mine' >>"$state/settings.txt"
    run
    grep -qx 'button_prompts = steamdeck   # mine' "$state/settings.txt" || fail "a choice made before the seed was replaced"
    set_ background_input on

    # The overlay's reset: the port's bindings and GOTG's settings.
    sed -i 's/^button_prompts = xbox/button_prompts = nintendo/' "$state/settings.txt"
    GOTG_CONTROL_DEFAULTS=1 run
    cmp -s ${src}/bindings.txt "$state/bindings.txt" || fail "the reset kept the player's bindings"
    set_ button_prompts xbox
    set_ background_input on

    # A first launch: nothing in the state yet.
    rm -rf "$state" && mkdir -p "$state"
    run
    pads_only
    set_ button_prompts xbox

    for style in xbox keyboard; do
      file ${prompts}/$style.png | grep -q 'PNG image data, 512 x 64' || fail "$style.png is not eight 64x64 cells"
    done
    touch $out
  ''
