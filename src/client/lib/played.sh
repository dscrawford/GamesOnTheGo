# shellcheck shell=bash
# What this user last played, kept by the GOTG service (GET/POST /played) so
# every machine and the website open on it. Nothing of it is kept here.

# <platform> <id>: in the background, so a slow or absent service never holds a game.
played_note() {
  local platform="$1" id="$2"
  service_have 2>/dev/null || return 0
  (
    service_curl -sS --max-time "${GOTG_PLAYED_TIMEOUT:-10}" -o /dev/null -X POST \
      "$(service_url)/played/$platform/$id" >/dev/null 2>&1 || true
  ) </dev/null >/dev/null 2>&1 &
  return 0
}

# The service's answer, newest first: what the picker orders its grid by.
cmd_played() {
  local out http
  [[ "${1:-}" == --json ]] || die "usage: gotg played --json"
  service_have || die "no GOTG service is configured; run: gotg login"
  out="$(mktemp)"
  http="$(service_curl -sS --max-time "${GOTG_PLAYED_TIMEOUT:-10}" -o "$out" -w '%{http_code}' \
    "$(service_url)/played" 2>/dev/null)" || http=000
  if [[ "$http" != 200 ]]; then
    local why
    why="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
    rm -f "$out"
    die "the GOTG service did not say what you played (HTTP $http)${why:+: $why}"
  fi
  jq -c . "$out"
  rm -f "$out"
}
