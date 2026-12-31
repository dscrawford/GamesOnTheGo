# wwhd-controls.sh: Settings off GOTG's L+R+Select chord, Home on, seeded once,
# the player's own shortcuts kept; and the port source still reading it that way.
{ pkgs }:
let
  src =
    (pkgs.callPackage ../../pkgs/wwhd { sdl3 = (pkgs.callPackage ../../pkgs/sdl3.nix { }).game; }).src;
  controls = "${
    import ../../src/client/env/emulators/wwhd-controls.nix { inherit pkgs; }
  }/bin/gotg-wwhd-controls";
in
pkgs.runCommand "check-wwhd-controls" { nativeBuildInputs = [ pkgs.jq ]; } ''
  set -u
  fail() { echo "FAIL: $*" >&2; exit 1; }
  is() { jq -e "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1: not $2"; }; }

  # The port: hold Select is off once Select is some shortcut's modifier, and these are its ids.
  grep -q 'if (b.hold == input_map::kPadOptions && b.button) return false;' ${src}/runtime/src/overlay/overlay.cpp ||
    fail "the port no longer drops hold Select for a Select chord"
  grep -q '{"ShowHud", "Show HUD"' ${src}/runtime/src/input_map.cpp || fail "no ShowHud shortcut"
  grep -q '{"Options", "View / Share"}' ${src}/runtime/src/input_map.cpp || fail "Select is not Options"
  grep -q '{"RightStickButton", ' ${src}/runtime/src/input_map.cpp || fail "no RightStickButton"
  grep -q '{"Settings", "Settings", "General", {kVK_Escape}, {kVK_F1}, kPadHome}' ${src}/runtime/src/input_map.cpp ||
    fail "Settings is no longer Esc, F1 and Home by default"
  grep -q 'op->get("home_button")' ${src}/runtime/src/input_map.cpp || fail "no options.home_button"
  grep -q 'op->get("background_controllers")' ${src}/runtime/src/input_map.cpp || fail "no options.background_controllers"

  # A first launch: the chord, Home, and nothing about the background.
  j=$TMPDIR/a/controls.json
  ${controls} "$j"
  is "$j" '.shortcuts.ShowHud == {keys: [], hold: "Options", button: "RightStickButton"}'
  is "$j" '.options.home_button == "on" and (.options.background_controllers == null)'
  is "$j" '.shortcuts.Settings == null'

  # Once: what the player sets afterwards stays.
  jq '.options.home_button = "off" | .shortcuts.ShowHud = {keys: [], hold: "", button: ""}' "$j" >"$j.t" && mv "$j.t" "$j"
  ${controls} "$j"
  is "$j" '.options.home_button == "off" and .shortcuts.ShowHud.hold == ""'

  # The overlay's reset seeds it again.
  GOTG_CONTROL_DEFAULTS=1 ${controls} "$j"
  is "$j" '.options.home_button == "on" and .shortcuts.ShowHud.hold == "Options"'

  # A file the port wrote, ShowHud bound by the player: kept. Its other shortcuts too.
  j=$TMPDIR/b/controls.json
  mkdir -p "$(dirname "$j")"
  echo '{"shortcuts_version": 3, "options": {"format": 2},
         "shortcuts": {"ShowHud": {"keys": [{"key": "H", "modifiers": 0}, {"key": null, "modifiers": 0}], "hold": "", "button": ""},
                       "Settings": {"keys": [{"key": "Escape", "modifiers": 0}], "hold": "", "button": "Home"}}}' >"$j"
  ${controls} "$j"
  is "$j" '.shortcuts.ShowHud.keys[0].key == "H" and .shortcuts.ShowHud.hold == ""'
  is "$j" '.shortcuts.Settings.button == "Home" and .options.format == 2'

  # Select already a modifier of the player's: hold Select is off; nothing added.
  j=$TMPDIR/c/controls.json
  mkdir -p "$(dirname "$j")"
  echo '{"shortcuts": {"Photo": {"keys": [], "hold": "Options", "button": "X"}}}' >"$j"
  ${controls} "$j"
  is "$j" '.shortcuts.ShowHud == null'

  # A Deck: Home is Steam's.
  j=$TMPDIR/d/controls.json
  GOTG_MACHINE=deck ${controls} "$j"
  is "$j" '.options.home_button == null and .shortcuts.ShowHud.hold == "Options"'

  # A split copy: the background on, every launch.
  j=$TMPDIR/e/controls.json
  ${controls} "$j" --background
  jq '.options.background_controllers = false' "$j" >"$j.t" && mv "$j.t" "$j"
  ${controls} "$j" --background
  is "$j" '.options.background_controllers == true'
  touch $out
''
