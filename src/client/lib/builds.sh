# shellcheck shell=bash
# A game's builds -- the plain game and its mods -- and what a launch that
# names none does with them: the star (stars.sh), else ask in the chooser
# (`gotg-ui --choose`), else the game's default. docs/builds.md.

# The builds the picker offers, one a line, "plain" for the plain game: the
# plain one where it runs, each <id>.<variant>.nix and `emulate` where it would
# do something (gotg_ui/variants.py `listed`). Hidden mods (hidden_variants)
# and mods no version here can run are left out.
builds_offered() {
  local game="$1" platform id name attr
  platform="$(manifest_field "$game" platform)"
  id="$(manifest_field "$game" id)"
  env_plain_runs "$platform" "$id" && printf 'plain\n'
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    [[ "$name" == emulate || -f "$GOTG_ENV_DIR/games/$platform/$id.$name.nix" ]] || continue
    ! env_variant_hidden "$platform" "$id" "$name" || continue
    attr="$(env_attr "$game" "$name" 2>/dev/null)" || continue
    versions_variant_runnable "$game" "$attr" 2>/dev/null || continue
    printf '%s\n' "$name"
  done < <(env_variant_names "$platform" "$id" | LC_ALL=C sort -u)
}

# A build's word in a list: the plain game as native or emulate, a mod by its
# <id>.json name (picker: variants.arrange, without its drop-down groups).
builds_label() {
  local game="$1" build="$2" platform id json said
  platform="$(manifest_field "$game" platform)"
  id="$(manifest_field "$game" id)"
  if [[ "$build" == plain ]]; then
    local attr
    attr="$(env_attr "$game" 2>/dev/null)" || attr=""
    if [[ -n "$attr" && -e "$(env_root "$attr")/share/gotg/native-port" ]]; then
      printf 'native'
    else
      printf 'emulate'
    fi
    return 0
  fi
  json="$GOTG_ENV_DIR/games/$platform/$id.json"
  said=""
  [[ ! -f "$json" ]] || said="$(jq -r --arg v "$build" '.names[$v] // empty | strings' "$json" 2>/dev/null || true)"
  printf '%s' "$(sanitize_title "${said:-$build}")"
}

# Whether a build of the game has a root under games/ ("plain" the game's own).
builds_rooted() {
  local game="$1" build="$2"
  [[ "$build" != plain ]] || build=""
  [[ -e "$(library_games_dir)/$(library_attr "$game" "$build")" ]]
}

# <game> [--json]: the builds, the current one (GOTG_GAME / GOTG_BUILD, which a
# launch exports), the star and the default. What the chooser and the overlay read.
cmd_builds() {
  local want="${1:-}" json=0
  [[ -n "$want" ]] || die "usage: gotg builds <id> [--json]"
  [[ "${2:-}" != --json ]] || json=1
  manifest_cached || manifest_ensure
  local game platform id key star default="" current=null build rows=()
  game="$(manifest_find "$want")"
  platform="$(manifest_field "$game" platform)"
  id="$(manifest_field "$game" id)"
  key="$platform/$id"
  star="$(star_of "$platform" "$id")" && star="$(jq -cn --arg s "$star" '$s')" || star=null
  default="$(GOTG_PLAIN_ASKED=1 env_default_variant "$platform" "$id")"
  [[ "${GOTG_GAME:-}" != "$key" ]] || current="$(jq -cn --arg s "${GOTG_BUILD:-}" '$s')"
  # What a build that is not here costs: the game's files, when they are not here either.
  local download=null
  game_is_installed "$game" ||
    download="$(jq -c '[.files[]?.size_bytes | numbers] | if length > 0 then add else null end' <<<"$game")"
  while IFS= read -r build; do
    local variant="$build" installed=false
    [[ "$build" != plain ]] || variant=""
    builds_rooted "$game" "$build" && installed=true
    rows+=("$(jq -cn --arg v "$variant" --arg label "$(builds_label "$game" "$build")" \
      --argjson installed "$installed" --argjson download "$download" \
      '{variant: $v, label: $label, installed: $installed,
        needs_download_bytes: (if $installed then null else $download end)}')")
  done < <(builds_offered "$game")
  local out
  out="$(printf '%s\n' "${rows[@]+"${rows[@]}"}" | jq -cs --arg game "$key" --argjson current "$current" \
    --argjson star "$star" --arg default "$default" '
    {game: $game, current: $current, star: $star, default: $default,
     builds: map(. + {starred: (.variant == $star), default: (.variant == $default)})}')"
  if ((json)); then
    printf '%s\n' "$out"
    return 0
  fi
  jq -r '.builds[] | "\(if .starred then "★" else " " end) \(.label)\(if .variant != "" and .variant != .label
           then " (\(.variant))" else "" end)\(if .installed then "  installed" else "  not built" end)"' <<<"$out"
}

# The program the chooser is: the picker Steam runs, else one on PATH.
builds_ui_bin() {
  local found
  for found in "${GOTG_UI_BIN:-}" "$GOTG_STATE_DIR/picker/bin/gotg-ui" "$(command -v gotg-ui 2>/dev/null || true)"; do
    [[ -n "$found" && -x "$found" ]] && {
      printf '%s' "$found"
      return 0
    }
  done
  return 1
}

# Whether a launch asks which build: only the game's Steam entry asks (--ask),
# with a screen to ask on, two or more builds and no star, and not carrying
# emulator arguments or a version ($2).
builds_should_ask() {
  local game="$1" carrying="${2:-}" builds=()
  [[ -n "${GOTG_ASK:-}" && -z "$carrying" ]] || return 1
  [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]] || return 1
  star_of "$(manifest_field "$game" platform)" "$(manifest_field "$game" id)" >/dev/null && return 1
  mapfile -t builds < <(builds_offered "$game")
  ((${#builds[@]} > 1))
}

# The chooser in place of this process, which runs `gotg play` again with the
# build picked; returns only when there is no gotg-ui to ask with.
builds_choose() {
  local game="$1" ui
  if ui="$(builds_ui_bin)"; then
    log "asking which build of $(sanitize_title "$(manifest_field "$game" title)") to run"
    # Steam's Game Mode is the screen, as for the picker's own entry.
    [[ -z "${SteamGamepadUI:-}${GAMESCOPE_WAYLAND_DISPLAY:-}" ]] || export GOTG_UI_FULLSCREEN=1
    exec "$ui" --choose "$(manifest_field "$game" platform)/$(manifest_field "$game" id)"
  fi
  warn "no gotg-ui to ask with, so this runs the default build; choose one with: gotg star $(manifest_field "$game" id) <build>"
}
