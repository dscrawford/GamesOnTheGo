# Wind Waker HD's controls.json, seeded once; the player's changes stay. GOTG's L+R+Select
# is the port's hold-Select-for-Settings, which it drops once Select is any shortcut's
# modifier (select_hold_shortcut), so Show HUD goes on Select+R3. --background: every launch.
set -euo pipefail
json="$1"
background="${2:-}"
stamp="$(dirname "$json")/.gotg-controls"
mkdir -p "$(dirname "$json")"

edit() {
  local text
  if [ -s "$json" ]; then
    text="$(jq "$@" "$json")" || return 0 # a file the port cannot read either: leave it to the port
  else
    text="$(jq -n '{shortcuts_version: 3}' | jq "$@")"
  fi
  printf '%s\n' "$text" >"$json.gotg" && mv -f "$json.gotg" "$json"
}

if [ -n "${GOTG_CONTROL_DEFAULTS:-}" ]; then
  edit 'del(.shortcuts.ShowHud, .options.home_button)'
  rm -f "$stamp"
fi

if [ "$(cat "$stamp" 2>/dev/null)" != 1 ]; then
  # Home on, but not on a Deck, where it is Steam's button.
  home=on
  [ "${GOTG_MACHINE:-}" != deck ] || home=""
  # shellcheck disable=SC2016 # jq, not the shell
  edit --arg home "$home" '
    def unbound: (. // {}) | ((.hold // "") == "" and (.button // "") == "" and ([.keys[]? | .key // empty] | length) == 0);
    def select_is_modifier: [.shortcuts // {} | .[] | select(.hold == "Options" and (.button // "") != "")] | length > 0;
    (if (select_is_modifier | not) and (.shortcuts.ShowHud | unbound)
     then .shortcuts.ShowHud = {keys: [], hold: "Options", button: "RightStickButton"} else . end)
    | (if $home != "" and (.options.home_button // "") == "" then .options.home_button = $home else . end)'
  echo 1 >"$stamp"
fi

if [ "$background" = --background ]; then
  edit '.options.background_controllers = true'
fi
