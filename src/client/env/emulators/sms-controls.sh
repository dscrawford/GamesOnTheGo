# Sunshine's controls per launch: keys and mouse only while the keyboard holds
# danstick's seat 1. Prints the SMS_* to export.
# usage: gotg-sms-controls <state> <port> <prompts>
set -euo pipefail
state="$1" port="$2" prompts="$3"
settings="$state/settings.txt"
bindings="$state/bindings.txt"
stamp="$state/.gotg-controls"

if [ -n "${GOTG_CONTROL_DEFAULTS:-}" ]; then
  rm -f "$bindings" "$stamp"
  [ ! -f "$settings" ] || sed -i -E '/^[[:space:]]*(button_prompts|background_input)[[:space:]]*=/d' "$settings"
fi
[ -f "$settings" ] || cp "$port/settings.txt" "$settings"
[ -f "$bindings" ] || cp "$port/bindings.txt" "$bindings"
chmod u+w "$settings" "$bindings"

# The last uncommented `name = value` (port_runtime.cpp load_settings).
get() {
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^#]*[^#[:space:]])?[[:space:]]*(#.*)?\$/\1/p" "$settings" | tail -n 1
}
# Seeded once, while the player has left it at the port's own.
seed() {
  local value
  value="$(get "$1")"
  [ -z "$value" ] || [ "$value" = "$2" ] || return 0
  sed -i -E "/^[[:space:]]*$1[[:space:]]*=/d" "$settings"
  [ ! -s "$settings" ] || [ -z "$(tail -c 1 "$settings")" ] || echo >>"$settings"
  echo "$1 = $3" >>"$settings"
}
if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
  seed button_prompts gamecube xbox
  # The port drops a pad's presses while its window is unfocused, which a
  # game started under gamescope may never be; SDL gives keys only to the focused one.
  seed background_input off on
  echo 1 >"$stamp"
fi

runtime="${GOTG_DANSTICK_RUNTIME:-${XDG_RUNTIME_DIR:-/tmp}/danstick}"
keyboard="$(jq -r 'if type == "array" then .[] | select(.path == "keyboard") | .player else empty end' \
  "$runtime/assignments.json" 2>/dev/null | head -n 1 || true)"

# A game control's key makes the keyboard player 1 (pad.cpp coop_update), and a
# PAD_-only line keeps the default keys: clear every control, then add buttons back.
derived="$state/bindings.gotg.txt"
if [ "$keyboard" = 1 ]; then
  cp "$bindings" "$derived.new"
else
  {
    echo "# Written by GOTG at each launch from bindings.txt, which is yours to edit:"
    echo "# the keyboard has no danstick seat, so only controller buttons are kept."
    for c in A B X Y Z L R START DPAD_UP DPAD_DOWN DPAD_LEFT DPAD_RIGHT STICK_UP STICK_DOWN STICK_LEFT \
      STICK_RIGHT CSTICK_UP CSTICK_DOWN CSTICK_LEFT CSTICK_RIGHT HALF_TILT QUIT L_SOFT R_SOFT SAVE_STATE \
      LOAD_STATE MAP CAMERA_ZOOM HUD_TOGGLE CHARACTER_NEXT; do
      echo "$c ="
    done
    awk '{
      sub(/(^|[ \t])#.*/, "")
      eq = index($0, "=")
      if (!eq) next
      name = substr($0, 1, eq - 1)
      gsub(/[ \t]/, "", name)
      if (name == "") next
      n = split(substr($0, eq + 1), tok, /[ \t,]+/)
      pads = ""
      for (i = 1; i <= n; i++) if (toupper(tok[i]) ~ /^PAD_/) pads = pads " " tok[i]
      if (pads != "") print name " =" pads
    }' "$bindings"
  } >"$derived.new"
fi
mv "$derived.new" "$derived"

echo "SMS_BINDINGS=$derived"
[ "$keyboard" = 1 ] || echo "SMS_MOUSE_CAMERA=0"
[ -n "$(get button_prompt_dir)" ] || echo "SMS_BUTTON_PROMPT_DIR=$prompts"
if [ "$keyboard" = 1 ] && [ "$(get button_prompts)" = xbox ]; then echo "SMS_BUTTON_PROMPTS=keyboard"; fi
