# DKR-R's pad bindings, seeded once: N64 B on the pad's B, and its menu on Back + Start,
# not Back alone, which GOTG's L+R+Select presses. The player's changes stay.
set -euo pipefail
ini="$1"
stamp="$(dirname "$ini")/.gotg-controls"
mkdir -p "$(dirname "$ini")"
touch "$ini"

if [ -n "${GOTG_CONTROL_DEFAULTS:-}" ]; then
  sed -i -E '/^(player[1-4]\.controller_binding(_secondary)?\.|shortcut\.[a-z_]+\.controller_|quick_restart_controller_|sdk2_tools_chord=)/d' "$ini"
  rm -f "$stamp"
fi
[ "$(cat "$stamp" 2>/dev/null)" = 1 ] && exit 0

get() { sed -n "s/^${1//./\\.}=//p" "$ini" | tail -n 1; }
put() {
  if grep -q "^${1//./\\.}=" "$ini"; then
    sed -i "s/^${1//./\\.}=.*/$1=$2/" "$ini"
  elif grep -q '^settings_complete=' "$ini"; then
    # The port writes that one last (runtime_ui.cpp SaveSettings).
    sed -i "0,/^settings_complete=/s//$1=$2\n&/" "$ini"
  else
    [ ! -s "$ini" ] || [ -z "$(tail -c 1 "$ini")" ] || echo >>"$ini"
    echo "$1=$2" >>"$ini"
  fi
}

# seed N KEY... STOCK... GOTG...: a binding still at the port's stock value, or unset, takes GOTG's.
seed() {
  local n="$1" i value
  shift
  local keys=("${@:1:n}") stock=("${@:n+1:n}") ours=("${@:2*n+1:n}")
  for ((i = 0; i < n; i++)); do
    value="$(get "${keys[i]}")"
    [ -z "$value" ] || [ "$value" = "${stock[i]}" ] || return 0
  done
  for ((i = 0; i < n; i++)); do
    put "${keys[i]}" "${ours[i]}"
  done
}

for p in 1 2 3 4; do
  seed 2 "player$p.controller_binding.b" "player$p.controller_binding_secondary.b" 2 -1 1 2
done
seed 2 shortcut.toggle_overlay.controller_primary shortcut.toggle_overlay.controller_secondary 4 -1 4 6
# The D-pad and Start are the game's; recentring a gyro a 360 clone lacks is on
# the stick clicks the camera uses. The keyboard keeps both (Ctrl+R, Ctrl+G).
seed 4 shortcut.quick_restart.controller_primary shortcut.quick_restart.controller_secondary \
  quick_restart_controller_primary quick_restart_controller_secondary 12 6 12 6 -1 -1 -1 -1
seed 2 shortcut.recenter_gyro.controller_primary shortcut.recenter_gyro.controller_secondary 7 8 -1 -1
# Back + Y opens the mod SDK's tools.
seed 1 sdk2_tools_chord 1 0
echo 1 >"$stamp"
