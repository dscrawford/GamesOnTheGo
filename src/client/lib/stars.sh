# shellcheck shell=bash
# shellcheck disable=SC2016 # each stars_edit's quotes hold a jq program
# The starred build of a game: what `play`, `install` and `steam add` run when
# no variant is named. Kept by the service (GET/PUT/DELETE /stars) so every
# machine and the website agree; the copy here is what a launch reads, so one
# from Steam or with no network still runs the star.
#
# stars.json: {"stars": {"<platform>/<id>": "<variant>" | ""}, "unsent": {key: variant | null}}.
# "" is the plain game; an unsent null is an unstar the service has not heard.

stars_file() { printf '%s' "${GOTG_STARS_FILE:-$GOTG_STATE_DIR/stars.json}"; }

# <platform> <id>: the star ("" plain); 1 when the game has none.
star_of() {
  local file
  file="$(stars_file)"
  [[ -s "$file" ]] || return 1
  jq -er --arg k "$1/$2" '.stars[$k] | strings' "$file" 2>/dev/null
}

_stars_read() {
  local file
  file="$(stars_file)"
  jq -c '{stars: (.stars // {} | with_entries(select(.value | type == "string"))),
          unsent: (.unsent // {})}' "$file" 2>/dev/null || printf '{"stars":{},"unsent":{}}'
}

# Under the lock: $1 a jq program over the whole file, the rest its --arg pairs.
_stars_rewrite() {
  local program="$1" file tmp
  shift
  file="$(stars_file)"
  mkdir -p "$(dirname "$file")"
  tmp="$(mktemp "$file.XXXXXX")"
  if _stars_read | jq "$@" "$program" >"$tmp"; then
    mv "$tmp" "$file"
  else
    rm -f "$tmp"
    die "could not rewrite $file"
  fi
}

stars_edit() {
  with_lock "$(stars_file).lock" 10 "another gotg is writing the stars; try again" _stars_rewrite "$@"
}

# <key> <variant>, or <key> alone to unstar: here at once, queued for the service.
star_record() {
  if [[ $# -ge 2 ]]; then
    stars_edit '.stars[$k] = $v | .unsent[$k] = $v' --arg k "$1" --arg v "$2"
  else
    stars_edit 'del(.stars[$k]) | .unsent[$k] = null' --arg k "$1"
  fi
}

# Send what the service has not heard; each one sent leaves the queue.
stars_push() {
  service_have 2>/dev/null || return 0
  local key value code
  # The value as JSON: null for an unstar, else the variant.
  while IFS=$'\t' read -r key value; do
    [[ "$key" =~ ^[a-z0-9_-]+/[a-z0-9._-]+$ ]] || continue
    if [[ "$value" == null ]]; then
      code="$(service_curl -sS --max-time "${GOTG_STARS_TIMEOUT:-5}" -o /dev/null -w '%{http_code}' \
        -X DELETE "$(service_url)/stars/$key" 2>/dev/null)" || code=000
    else
      # In the argument, not on stdin: service_curl hands curl its token there.
      code="$(service_curl -sS --max-time "${GOTG_STARS_TIMEOUT:-5}" -o /dev/null -w '%{http_code}' \
        -X PUT -H 'Content-Type: application/json' --data-binary "$(jq -c '{variant: .}' <<<"$value")" \
        "$(service_url)/stars/$key" 2>/dev/null)" || code=000
    fi
    # A 4xx will not get better by asking again; a 5xx or no answer is kept.
    [[ "$code" =~ ^[24] ]] || continue
    # Only if it is still what was sent: a star changed meanwhile goes next time.
    stars_edit 'if .unsent[$k] == ($v | fromjson) then del(.unsent[$k]) else . end' --arg k "$key" --arg v "$value"
  done < <(_stars_read | jq -r '.unsent | to_entries[] | [.key, (.value | tojson)] | @tsv')
}

# The service's stars, with what this machine has not sent yet on top. Quiet:
# without the service the copy here is still the answer.
stars_pull() {
  service_have 2>/dev/null || return 0
  stars_push
  local out http
  out="$(mktemp)"
  http="$(service_curl -sS --max-time "${GOTG_STARS_TIMEOUT:-5}" -o "$out" -w '%{http_code}' \
    "$(service_url)/stars" 2>/dev/null)" || http=000
  if [[ "$http" == 200 ]] && jq -e '.stars | type == "array"' "$out" >/dev/null 2>&1; then
    stars_edit '($said[0].stars
                 | map(select([.platform, .id, .variant] | all(type == "string")))
                 | map({key: "\(.platform)/\(.id)", value: .variant}) | from_entries) as $there
                | .stars = reduce (.unsent | to_entries[]) as $u ($there;
                    if $u.value == null then del(.[$u.key]) else .[$u.key] = $u.value end)' \
      --slurpfile said "$out"
  fi
  rm -f "$out"
}

# usage: gotg star [--json] | <id> [<variant> | --plain]
cmd_star() {
  case "${1:-}" in
    "" | --json)
      stars_pull
      _stars_read | jq -c '.stars'
      return 0
      ;;
    -h | --help)
      echo "usage: gotg star <id> [<variant> | --plain]    — the build \`gotg play <id>\`, install and Steam run when none is named; with no build, which it is. gotg unstar <id> drops it; gotg star --json lists them"
      return 0
      ;;
  esac
  local want="$1" variant="${2:-}" game platform id key
  manifest_cached || manifest_ensure
  game="$(manifest_find "$want")"
  platform="$(manifest_field "$game" platform)"
  id="$(manifest_field "$game" id)"
  key="$platform/$id"
  if [[ $# -lt 2 ]]; then
    local said
    if said="$(star_of "$platform" "$id")"; then
      printf '%s\n' "${said:-plain}"
    else
      printf 'none\n'
    fi
    return 0
  fi
  [[ $# -eq 2 ]] || die "usage: gotg star <id> [<variant> | --plain]"
  if [[ "$variant" == --plain ]]; then
    env_plain_runs "$platform" "$id" ||
      die "$(sanitize_title "$(manifest_field "$game" title)")'s plain build does not run; star one of its mods instead"
    variant=""
  else
    variant="$(game_variant "$game" "$variant")"
    local why
    why="$(env_variant_hidden_why "$platform" "$id" "$variant")"
    [[ -z "$why" ]] ||
      die "$(sanitize_title "$(manifest_field "$game" title)")'s $variant $why, not offered; star another build"
    # env_attr knows every variant, emulate included, and dies naming a typo.
    env_attr "$game" "$variant" >/dev/null
  fi
  star_record "$key" "$variant"
  stars_push
  log "starred: $(sanitize_title "$(manifest_field "$game" title)") (${variant:-plain})"
}

cmd_unstar() {
  local want="${1:-}" game key
  [[ -n "$want" && $# -eq 1 ]] || die "usage: gotg unstar <id>"
  manifest_cached || manifest_ensure
  game="$(manifest_find "$want")"
  key="$(manifest_field "$game" platform)/$(manifest_field "$game" id)"
  star_record "$key"
  stars_push
  log "unstarred: $(sanitize_title "$(manifest_field "$game" title)")"
}
