# shellcheck shell=bash
# The saves store, as the client sees it: save and retrieve, nothing else.
#
#   store_save     <attr> <bundle> [parent] [force]   -> meta JSON on stdout
#   store_retrieve <attr> <out-file> [generation]     -> "<generation> <hash>"
#   store_meta     <attr>                             -> meta JSON on stdout
#   store_history  <attr>                             -> {"generations": [...]}
#
# All three speak to the one GOTG service — the same url and token that carry
# artwork requests, from the same api.json — so a machine is configured once.
# Conflicts are the server's to decide: a save carries the hash of the
# generation this machine descends from, and the service either advances the
# head atomically or answers 409 with what is actually there. store_save
# returns 2 for that refusal, with the head's metadata on stdout, and the
# caller's whole job is to repeat it to a person. Retention is also the
# server's, which is why nothing here can delete anything.
#
# Return codes are the vocabulary: 0 is an answer, 1 is "nothing there yet" —
# the ordinary first-run case, never an error — and 2 is "could not ask".
# Anything unexpected dies here, naming the service.

saves_api_file() { printf '%s' "${GOTG_API_FILE:-$GOTG_CONFIG_DIR/api.json}"; }

saves_have_remote() {
  # gotg qa: a scratch state is never a save to pull into or push from. Only
  # saves: the run still downloads its game from the service.
  [[ -z "${GOTG_SAVES_OFFLINE:-}" ]] || return 1
  service_have
}

saves_api_url() {
  local url
  url="$(jq -r '.url // empty' "$(saves_api_file)")"
  printf '%s' "${url%/}"
}

# The token authenticates to a service on the public internet, so the file is
# held to the same permission rule as every other secret here, and the token
# reaches curl on stdin — /proc/<pid>/cmdline is world-readable, and argv is
# not a place for credentials.
#
# Auth and nothing else: timeouts, size caps and progress flags belong to each
# caller — a catalog fetch and a multi-gigabyte download want opposite ones.
service_curl() {
  config_check_perms "$(saves_api_file)"
  jq -r '"header = \"Authorization: Bearer \(.token)\""' "$(saves_api_file)" |
    "${GOTG_CURL:-curl}" --config - --connect-timeout 10 "$@"
}

# One file of /files/<platform>/, from whichever byte host answers first, into
# <dest> (removed again if nothing did):
#
#   service_fetch_file <platform> <file> <dest> <max-seconds> [<max-bytes>]
#
# The byte hosts are the catalog's to name, in its order of preference, and
# they move: the files host sits behind a VPN whose forwarded port is reassigned
# on every reconnect, so a cache from before one names a port nothing listens
# on. When every host refused, the catalog is read once more and the hosts tried
# again -- the same re-read a game download makes between attempts -- and
# without it a reconnect is a console that cannot decrypt a game until somebody
# thinks to run `gotg refresh`. /files lives beside /games, off the proxied
# control plane, which answers for it with a 503 from a service that is working
# perfectly, so the control plane is never asked.
#
# keys_fetch and firmware_fetch each had this loop, word for word but for the
# timeout variable and a size cap, and each had to learn the re-read separately.
service_fetch_file() {
  local platform="$1" file="$2" dest="$3" seconds="$4" cap="${5:-}" host refreshed=0
  while :; do
    while IFS= read -r host; do
      [[ -n "$host" ]] || continue
      if service_curl -fsS --max-time "$seconds" ${cap:+--max-filesize "$cap"} \
        "$host/files/$platform/$(jq -rn --arg n "$file" '$n | @uri')" \
        >"$dest" 2>/dev/null && [[ -s "$dest" ]]; then
        return 0
      fi
      rm -f "$dest"
    done < <(manifest_files_hosts)
    ((refreshed == 0)) || return 1
    refreshed=1
    manifest_refresh >/dev/null 2>&1 || return 1
  done
}

service_url() { saves_api_url; }

service_have() {
  local file
  file="$(saves_api_file)"
  [[ -f "$file" ]] || return 1
  jq -e '.url and .token' "$file" >/dev/null 2>&1
}

saves_api_curl() {
  service_curl -sS --max-time "${GOTG_API_TIMEOUT:-120}" "$@"
}

# .save(): publish this bundle as the next generation.
#
# 0 with the published metadata; 2 with the current head's metadata when the
# remote has moved on and this push was not forced — the caller formats that
# refusal, because only it knows what to tell a person to do about it.
store_save() {
  local attr="$1" bundle="$2" parent="${3:-}" force="${4:-}"
  validate_attr "$attr"
  local query="" out http
  [[ "$force" == "force" ]] && query="?force=1"
  out="$(saves_tmp)/store-save.json"

  http="$(saves_api_curl -X PUT --data-binary "@$bundle" \
    -H "X-Gotg-Parent: $parent" -H "X-Gotg-Device: $(device_name)" \
    -o "$out" -w '%{http_code}' \
    "$(saves_api_url)/saves/$attr$query")" ||
    die "could not reach the GOTG service at $(saves_api_url)"

  case "$http" in
    200) cat "$out" ;;
    409)
      cat "$out"
      return 2
      ;;
    401) die "the GOTG service refused the token — it may be revoked or expired; run: gotg login" ;;
    *) die "the GOTG service answered HTTP $http pushing $attr: $(jq -r '.error // "no detail"' "$out" 2>/dev/null)" ;;
  esac
}

# .retrieve(): the current generation's bundle, and which generation it is --
# or, given a number, that kept generation's. 1 is "not kept": nothing pushed,
# or retention has dropped it.
store_retrieve() {
  local attr="$1" out="$2" generation="${3:-}" path
  validate_attr "$attr"
  path="saves/$attr"
  if [[ -n "$generation" ]]; then
    [[ "$generation" =~ ^[0-9]+$ ]] || die "not a generation number: $generation"
    path="$path/gen/$generation"
  fi
  local headers http
  headers="$(saves_tmp)/retrieve-headers"

  # The size cap is handed to curl rather than checked afterwards, so a
  # hostile or broken service cannot fill the disk before being refused.
  http="$(saves_api_curl -D "$headers" -o "$out.part" -w '%{http_code}' \
    --max-filesize "$(saves_max_bytes)" \
    "$(saves_api_url)/$path")" || {
    rm -f "$out.part"
    return 2
  }

  case "$http" in
    200) ;;
    404)
      rm -f "$out.part"
      return 1
      ;;
    # Not a die: this function's output is consumed inside $( ), where die
    # kills only the subshell and rc 1 masquerades as 404. The caller owns
    # the message.
    401) return 3 ;;
    *)
      rm -f "$out.part"
      return 2
      ;;
  esac

  mv "$out.part" "$out"
  # The headers say which generation these bytes are, so the journal can be
  # set from one request. The hash is verified against the bytes by the
  # caller before anything is extracted — the header is a claim, not proof.
  awk 'tolower($1) == "x-gotg-generation:" { gen = $2 }
       tolower($1) == "x-gotg-hash:" { hash = $2 }
       END { gsub("\r", "", gen); gsub("\r", "", hash); print gen, hash }' "$headers"
}

# What is current, without moving the bytes. For status, and for deciding
# whether a pull would change anything.
store_meta() {
  local attr="$1"
  validate_attr "$attr"
  local out http
  out="$(saves_tmp)/store-meta.json"

  http="$(saves_api_curl -o "$out" -w '%{http_code}' \
    "$(saves_api_url)/saves/$attr/meta")" || return 2

  case "$http" in
    200) cat "$out" ;;
    404) return 1 ;;
    # Not a die: this function's output is consumed inside $( ), where die
    # kills only the subshell and rc 1 masquerades as 404. The caller owns
    # the message.
    401) return 3 ;;
    *) return 2 ;;
  esac
}

# The kept generations, newest first: what a person picking a save to go back
# to chooses from. Empty, not "nothing there", when nothing has been pushed.
store_history() {
  local attr="$1"
  validate_attr "$attr"
  local out http
  out="$(saves_tmp)/store-history.json"

  http="$(saves_api_curl -o "$out" -w '%{http_code}' \
    "$(saves_api_url)/saves/$attr/history")" || return 2

  case "$http" in
    200) jq -ce '{generations: [.generations[]]}' "$out" 2>/dev/null || return 2 ;;
    # Not a die, for the same reason as store_meta's.
    401) return 3 ;;
    *) return 2 ;;
  esac
}
