# shellcheck shell=bash
# `gotg settings`: the overlay's remembered settings (docs/overlay-settings.md).
#
# ~/.config/gotg/settings.json, written here only, keyed by <machine>-<display>:
#   {"deck-handheld": {"machine": {id: v}, "console": {"<platform>": {id: v}},
#                      "game": {"<platform>/<game>": {id: v}}}}
# The game's layer beats the console's beats the machine's beats the table's
# default; settings.rs resolves the same way.

settings_file() {
  printf '%s/settings.json' "$GOTG_CONFIG_DIR"
}

# deck-handheld, deck-docked or desktop-docked.
settings_machine() {
  local machine display=docked
  machine="$(logs_machine)"
  [[ "$machine" != deck ]] || stream_external_display || display=handheld
  printf '%s-%s' "$machine" "$display"
}

# The overlay's settings for a launch: the environment's table, then the scope
# its choices are remembered under (<machine>-<display> <platform> <attr>).
# Nothing when the environment ships no table.
settings_overlay() {
  local table
  table="$(env_root "$1")/share/gotg/settings.json"
  [[ -f "$table" && -n "$2" ]] || return 0
  printf '%s\n%s %s %s\n' "$table" "$(settings_machine)" "$2" "$1"
}

settings_usage() {
  cat <<'EOF'
usage: gotg settings get <platform> <game> [--table <settings.json>]
                                        — each setting's value and the layer it comes from, as JSON
       gotg settings set <platform> <game> [--console] <id>=<value>...
                                        — remember values for this game, or with --console for every game of it
EOF
}

cmd_settings() {
  local verb="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  case "$verb" in
    get) settings_get "$@" ;;
    set) settings_set "$@" ;;
    help | --help | -h | "") settings_usage ;;
    *)
      printf 'error: unknown settings command: %s\n\n' "$verb" >&2
      settings_usage >&2
      exit 1
      ;;
  esac
}

settings_get() {
  local platform="${1:-}" game="${2:-}" table='{"rows": []}' store='{}'
  [[ -n "$platform" && -n "$game" ]] || die "usage: gotg settings get <platform> <game> [--table <settings.json>]"
  shift 2
  if [[ "${1:-}" == --table ]]; then
    table="$(cat "${2:?--table needs a file}")" || die "cannot read $2"
  fi
  [[ ! -f "$(settings_file)" ]] || store="$(cat "$(settings_file)")"
  # shellcheck disable=SC2016 # the quotes hold a jq program
  jq -n --argjson table "$table" --argjson store "$store" \
    --arg machine "$(settings_machine)" --arg console "$platform" --arg game "$platform/$game" '
    ($store[$machine] // {}) as $m
    | [ ($table.rows | map({key: .id, value: {value: .default, layer: "default"}}) | from_entries),
        (($m.machine // {}) | map_values({value: ., layer: "machine"})),
        (($m.console[$console] // {}) | map_values({value: ., layer: "console"})),
        (($m.game[$game] // {}) | map_values({value: ., layer: "game"})) ]
    | add'
}

settings_set() {
  local platform="${1:-}" game="${2:-}" scope=game pair patch='{}'
  [[ -n "$platform" && -n "$game" ]] || die "usage: gotg settings set <platform> <game> [--console] <id>=<value>..."
  shift 2
  if [[ "${1:-}" == --console ]]; then
    scope=console
    shift
  fi
  [[ $# -gt 0 ]] || die "nothing to set: give <id>=<value>"
  for pair in "$@"; do
    [[ "$pair" =~ ^[a-z0-9_.]+=[A-Za-z0-9_.:-]+$ ]] || die "not <id>=<value>: $pair"
    patch="$(jq -c --arg k "${pair%%=*}" --arg v "${pair#*=}" '. + {($k): $v}' <<<"$patch")"
  done
  local key="$platform"
  [[ "$scope" == console ]] || key="$platform/$game"
  mkdir -p "$GOTG_CONFIG_DIR"
  local path store='{}'
  path="$(settings_file)"
  [[ ! -f "$path" ]] || store="$(cat "$path")"
  # The console's choice stands for the game too: its own one is cleared.
  # shellcheck disable=SC2016 # the quotes hold a jq program
  atomic_write "$path" "" -- jq -n --argjson store "$store" --argjson patch "$patch" \
    --arg machine "$(settings_machine)" --arg scope "$scope" --arg key "$key" \
    --arg game "$platform/$game" '
    $store
    | .[$machine][$scope][$key] = ((.[$machine][$scope][$key] // {}) + $patch)
    | if $scope == "console" and .[$machine].game[$game] then
        .[$machine].game[$game] |= with_entries(select(.key | in($patch) | not))
      else . end' ||
    die "could not write $path"
}
