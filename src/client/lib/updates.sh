# shellcheck shell=bash
# What is out of date on this machine: gotg, the picker, and the games.
#
# A Deck once ran a day-old picker for a week after its library's pin had
# moved, and a fix that had shipped looked like one that did not work
# (CLAUDE.md: the pin alone is not what Steam runs). Nothing here said so.
# This is the saying: `gotg complete updates` answers in a moment from a
# cache and the filesystem, for the picker to draw a badge from, and `gotg
# update --check` is the work behind the cache -- the network and the
# evaluation -- for a worker to run now and then.
#
# What "out of date" means, each read off something real rather than a stamp:
#
#   gotg.behind    the library's locked `gotg` revision is not the head of
#                  where it came from (`nix flake metadata`, which Nix caches
#                  itself and fetches with the person's own tokens)
#   gotg.unbuilt   the picker's or the client's root is not what the library
#                  as locked would build -- the pin moved, `gotg update` did
#                  not run; the Deck's week
#   a game: build  one of its roots is not what the library as locked would
#                  build. Evaluated, never read off the root's .by stamp:
#                  that stamp is a hash of the whole flake.lock and flips on
#                  every catalog move, which would flag every game at once
#   a game: extras the catalog has attached a release the install lacks --
#                  an update, DLC, a texture pack (download.sh's top-up)
#
# The evaluation is only trusted for the lock it was made against: a cache
# from before the lock moved is `pending`, and pending says nothing, so no
# badge flashes between `gotg refresh` and the next check.

# An update rebuilds danstick and the overlay when the pin moves: minutes on
# a Deck, whose idle timer suspended one mid-build. Held until this process
# ends; the installer holds its own and says so with GOTG_AWAKE.
updates_stay_awake() {
  local inhibit="${GOTG_INHIBIT_BIN:-systemd-inhibit}"
  [[ -z "${GOTG_AWAKE:-}" ]] || return 0
  command -v "$inhibit" >/dev/null 2>&1 || return 0
  "$inhibit" --what=idle:sleep --who=GOTG --why="updating GOTG" --mode=block \
    tail --pid=$$ -f /dev/null </dev/null >/dev/null 2>&1 &
  export GOTG_AWAKE=1
}

updates_cache_file() { printf '%s/updates.json' "$GOTG_STATE_DIR"; }
updates_system() { printf '%s-linux' "$(uname -m)"; }

# A root's attribute, platform.region.name[.variant], as the key the picker
# knows a game by: platform/region.name.
updates_attr_key() {
  local attr="$1" platform rest region name
  platform="${attr%%.*}"
  rest="${attr#*.}"
  region="${rest%%.*}"
  rest="${rest#*.}"
  name="${rest%%.*}"
  printf '%s/%s.%s' "$platform" "$region" "$name"
}

# Where the library's gotg came from, as a flake reference -- for a GitHub
# input, the one kind whose head is a cheap question. Anything else (a path,
# a git checkout: a developer's library) has no "latest" and says nothing.
updates_gotg_original() {
  jq -r '.nodes.gotg.original // {} | select(.type == "github")
         | "github:\(.owner)/\(.repo)" + (if .ref then "/" + .ref else "" end)' \
    "$1/flake.lock" 2>/dev/null || true
}

updates_gotg_locked() {
  jq -r '.nodes.gotg.locked.rev // empty' "$1/flake.lock" 2>/dev/null || true
}

# The head of that reference, or nothing when offline or refused.
updates_latest_rev() {
  # --refresh: without it Nix answers from its tarball-ttl cache, an hour old.
  timeout "${GOTG_UPDATE_EVAL_TIMEOUT:-120}" "$(nix_bin)" flake metadata --refresh --json "$1" 2>/dev/null |
    jq -r '.locked.rev // empty' 2>/dev/null || true
}

# What the library, as locked, would build for each root: attribute -> store
# path, null for an attribute the library no longer has. One evaluation for
# all of them. Each attribute has passed library_root_attrs' pattern, so what
# reaches the Nix string is letters, digits, dots, dashes and underscores.
updates_eval_games() {
  local library="$1"
  shift
  (($# > 0)) || {
    printf '{}'
    return 0
  }
  local attr attrs
  for attr in "$@"; do
    [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || die "refusing to evaluate an attribute named $attr"
  done
  attrs="$(printf '%s\n' "$@" | jq -R . | jq -cs .)"
  timeout "${GOTG_UPDATE_EVAL_TIMEOUT:-120}" "$(nix_bin)" eval --json \
    "$library#legacyPackages.$(updates_system)" --apply "
      root:
      let
        walk = s: parts:
          if parts == [ ] then s
          else if builtins.isAttrs s && builtins.hasAttr (builtins.head parts) s
          then walk s.\${builtins.head parts} (builtins.tail parts)
          else null;
        want = attr:
          let
            parts = builtins.filter builtins.isString (builtins.split \"[.]\" attr);
            found = walk root parts;
            got = builtins.tryEval (if found == null then null else (found.outPath or null));
          in if got.success then got.value else null;
      in builtins.listToAttrs (map (attr: { name = attr; value = want attr; }) (builtins.fromJSON ''${attrs}''))
    " 2>/dev/null || true
}

updates_eval_apps() {
  timeout "${GOTG_UPDATE_EVAL_TIMEOUT:-120}" "$(nix_bin)" eval --json \
    "$1#packages.$(updates_system)" \
    --apply 'p: { gotg = p.gotg.outPath or null; ui = p."gotg-ui".outPath or null; }' 2>/dev/null || true
}

# A root that already is what the library would build is current, whatever
# its stamp says: the stamp is re-written so a launch does not run a build
# that would conclude the same thing (library_current). Only for the lock
# the evaluation was made against: a lock that moved meanwhile -- a refresh,
# an `update self` pressed while the check ran -- makes the wants answers
# about nothing, and stamping old builds with the new lock's hash would be
# the Deck's week again, with a stamp this time saying it was fine.
updates_restamp() {
  local library="$1" evaluated="$2" cache attr want root stamp
  cache="$(updates_cache_file)"
  stamp="$(library_stamp "$library")"
  [[ "$stamp" == "$evaluated" ]] || return 0
  [[ "$(jq -r '.stamp // ""' "$cache" 2>/dev/null)" == "$evaluated" ]] || return 0
  while IFS=$'\t' read -r attr want; do
    [[ -n "$attr" && -n "$want" && "$want" != null ]] || continue
    [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || continue
    root="$(library_games_dir)/$attr"
    [[ -e "$root" && "$(readlink -f "$root")" == "$want" ]] || continue
    [[ "$(cat "$root.by" 2>/dev/null)" == "$stamp" ]] || printf '%s' "$stamp" >"$root.by"
  done < <(jq -r '.want // {} | to_entries[] | "\(.key)\t\(.value // "null")"' "$cache" 2>/dev/null)
}

# Whether the cache is for this lock and younger than the interval.
_updates_fresh() {
  local cache="$1" stamp="$2" now="$3" at cstamp
  [[ -s "$cache" ]] || return 1
  # Joined on the unit separator, not a tab: bash collapses runs of a
  # whitespace separator, so an empty field would shift the ones after it.
  IFS=$'\x1f' read -r cstamp at < <(jq -r '[.stamp // "", (.checked_at // 0 | tostring)] | join("\u001f")' "$cache" 2>/dev/null) || return 1
  [[ "$cstamp" == "$stamp" && "$at" =~ ^[0-9]+$ ]] || return 1
  ((now - at < ${GOTG_UPDATE_CHECK_TTL:-21600}))
}

# The work: ask upstream, evaluate, write the cache. Once per interval
# unless --force; under a lock, since the picker's worker and a terminal
# may both ask -- and the interval is read again under it, so the second
# asker finds the first one's answer rather than doing the work twice.
# Anything that fails -- offline, an evaluation refused -- keeps the last
# answer for that part and marks the cache stale; a failed evaluation
# written as "nothing out of date" would have been believed for six hours.
updates_check() {
  local force=0
  [[ "${1:-}" != "--force" ]] || force=1
  local library cache stamp now
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: set GOTG_LIBRARY, or \`library\` in $GOTG_CONFIG_FILE"
  cache="$(updates_cache_file)"
  stamp="$(library_stamp "$library")"
  now="$(date +%s)"
  if ((!force)) && _updates_fresh "$cache" "$stamp" "$now"; then
    _updates_rev_due "$cache" "$now" || return 0
    with_lock "$GOTG_STATE_DIR/locks/updates.lock" "" "" _updates_rev_locked "$library" "$cache" "$now"
    return 0
  fi
  with_lock "$GOTG_STATE_DIR/locks/updates.lock" "" "" \
    _updates_check_locked "$library" "$cache" "$stamp" "$now" "$force"
}

# Whether GitHub's head is older than GOTG_UPDATE_REV_TTL in the cache. The
# picker sets it to 0, so every opening asks: one cheap question, where the
# evaluation is answered by the lock's hash and needs no clock.
_updates_rev_due() {
  local at
  at="$(jq -r '.rev_at // .checked_at // 0' "$1" 2>/dev/null)"
  [[ "$at" =~ ^[0-9]+$ ]] || return 0
  (($2 - at >= ${GOTG_UPDATE_REV_TTL:-600}))
}

# Only the head, under the check's lock; offline keeps what the cache had.
_updates_rev_locked() {
  local library="$1" cache="$2" now="$3" url latest
  _updates_rev_due "$cache" "$now" || return 0
  url="$(updates_gotg_original "$library")"
  [[ -n "$url" ]] || return 0
  manifest_refresh >/dev/null 2>&1 || true
  latest="$(updates_latest_rev "$url")"
  [[ -n "$latest" ]] || return 0
  # shellcheck disable=SC2016 # a jq program, run by atomic_write
  atomic_write "$cache" -- jq --arg latest "$latest" --argjson at "$now" '.latest = $latest | .rev_at = $at' "$cache"
}

# updates_check's work, under its lock. The freshness is asked again here, so
# the asker that waited finds the answer the first one wrote.
_updates_check_locked() {
  local library="$1" cache="$2" stamp="$3" now="$4" force="$5"
  ((force)) || ! _updates_fresh "$cache" "$stamp" "$now" || return 0

  local url="" latest="" stale=false
  url="$(updates_gotg_original "$library")"
  if [[ -n "$url" ]]; then
    latest="$(updates_latest_rev "$url")"
    if [[ -z "$latest" ]]; then
      stale=true
      latest="$(jq -r '.latest // empty' "$cache" 2>/dev/null || true)"
    fi
  fi
  local attrs=() want apps
  # The catalog moves on its own (a mod attached since); a refresh that
  # fails leaves the one here.
  manifest_refresh >/dev/null 2>&1 || true
  mapfile -t attrs < <(library_root_attrs)
  # An evaluation that answers nothing, or not an object, keeps the last.
  want="$(updates_eval_games "$library" "${attrs[@]}")"
  if ! jq -e 'type == "object"' <<<"$want" >/dev/null 2>&1; then
    stale=true
    want="$(jq -c '.want // {} | select(type == "object")' "$cache" 2>/dev/null || true)"
    [[ -n "$want" ]] || want='{}'
  fi
  apps="$(updates_eval_apps "$library")"
  if ! jq -e 'type == "object"' <<<"$apps" >/dev/null 2>&1; then
    stale=true
    apps="$(jq -c '{gotg: .app_want, ui: .ui_want}' "$cache" 2>/dev/null || true)"
    [[ -n "$apps" ]] || apps='{}'
  fi
  # shellcheck disable=SC2016 # the quotes hold a jq/awk program, run by atomic_write
  if atomic_write "$cache" -- jq -n --arg stamp "$stamp" --argjson at "$now" --arg url "$url" --arg latest "$latest" \
    --argjson stale "$stale" --argjson want "$want" --argjson apps "$apps" \
    '{version: 1, stamp: $stamp, checked_at: $at, rev_at: $at, url: $url, latest: $latest, stale: $stale,
      want: $want, app_want: ($apps.gotg // null), ui_want: ($apps.ui // null)}'; then
    updates_restamp "$library" "$stamp"
  fi
}

# The catalog rows that carry extras, each on a line: the only games whose
# install can lack a release. Four of ~5,000 rows do, and reading the whole
# catalog once for them is 75 ms; asking it once per installed game, as this
# first did, was 2.6 seconds with 41 games installed -- the picker's whole
# timeout, spent before a single badge.
_updates_games_with_extras() {
  [[ -s "$GOTG_CACHE_FILE" ]] || return 0
  jq -c --arg plat_re "$GOTG_PLATFORM_RE" --arg id_re "$GOTG_ID_RE" '
    if .version != 2 then empty else
      .games[]
      | select((.platform | type) == "string" and (.id | type) == "string")
      | select((.platform | test($plat_re)) and (.id | test($id_re)))
      | select(any(.files[]?; (.name | type) == "string" and (.name | startswith("extras/"))))
    end' "$GOTG_CACHE_FILE" 2>/dev/null || true
}

# The answer, from the cache and the filesystem only -- never the network,
# never an evaluation: the picker asks at startup and after every install,
# and a Deck should not feel it. See the top of this file for each field.
updates_json() {
  local library cache stamp writable=false pending=true stale=false
  local url="" latest="" locked="" behind=false unbuilt=false
  local app_want="" ui_want="" app_real="" ui_real="" cstamp="" at=0
  library="$(gotg_library)"
  cache="$(updates_cache_file)"
  if [[ -n "$library" ]]; then
    stamp="$(library_stamp "$library")"
    locked="$(updates_gotg_locked "$library")"
    [[ -d "$library" && -w "$library" && "$library" != /nix/store/* ]] && writable=true
  fi
  if [[ -n "$library" && -s "$cache" ]]; then
    # One read of the cache for every scalar it holds; see _updates_fresh
    # for the separator.
    IFS=$'\x1f' read -r cstamp url latest stale app_want ui_want at < <(
      jq -r '[.stamp // "", .url // "", .latest // "", (.stale // false | tostring),
              .app_want // "", .ui_want // "", (.checked_at // 0 | tostring)] | map(tostring) | join("\u001f")' \
        "$cache" 2>/dev/null
    ) || true
    [[ "$cstamp" == "$stamp" ]] && pending=false
    [[ "$stale" == true ]] || stale=false
    [[ "$at" =~ ^[0-9]+$ ]] || at=0
  fi
  [[ -n "$latest" && -n "$locked" && "$latest" != "$locked" ]] && behind=true
  [[ -e "$GOTG_APP_ROOT" ]] && app_real="$(readlink -f "$GOTG_APP_ROOT")"
  [[ -e "$GOTG_UI_ROOT" ]] && ui_real="$(readlink -f "$GOTG_UI_ROOT")"
  # A root that exists and is not what the lock wants. A root that was
  # never made -- a machine that has not set Steam up -- is not out of
  # date; it is absent, and `gotg steam` is the step it is missing.
  local picker_current=false
  if [[ "$pending" == false ]]; then
    [[ -n "$app_want" && -n "$app_real" && "$app_real" != "$app_want" ]] && unbuilt=true
    [[ -n "$ui_want" && -n "$ui_real" && "$ui_real" != "$ui_want" ]] && unbuilt=true
    # The root is what the lock wants: a picker running from anywhere else
    # has only to restart into it -- and not otherwise, since a newer picker
    # run from a checkout would be offered a restart into an older root.
    [[ -n "$ui_want" && "$ui_real" == "$ui_want" ]] && picker_current=true
  fi

  # Games: a root that is not what the lock would build, and an install
  # missing an attached release. Keyed by platform/id, the variants' roots
  # gathered under the game.
  local -A reasons=() attrs=()
  local attr want root key
  if [[ "$pending" == false ]]; then
    while IFS=$'\t' read -r attr want; do
      [[ -n "$attr" && -n "$want" && "$want" != null ]] || continue
      [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || continue
      root="$(library_games_dir)/$attr"
      [[ -e "$root" ]] || continue
      [[ "$(readlink -f "$root")" != "$want" ]] || continue
      key="$(updates_attr_key "$attr")"
      attrs["$key"]+="${attrs[$key]:+ }$attr"
      [[ " ${reasons[$key]:-} " == *" build "* ]] || reasons["$key"]+="${reasons[$key]:+ }build"
    done < <(jq -r '.want // {} | to_entries[] | "\(.key)\t\(.value // "null")"' "$cache" 2>/dev/null)
  fi
  # Only the games that carry extras can lack one; the rest are not asked.
  local game install
  while IFS= read -r game; do
    [[ -n "$game" ]] || continue
    install="$(game_installed_path "$game")" || continue
    # A plain-file install lacks every release; the top-up moves it into the bundle.
    [[ -n "$(_extras_missing "$install" "$game")" ]] || continue
    key="$(manifest_field "$game" platform)/$(manifest_field "$game" id)"
    attrs["$key"]="${attrs[$key]:-}"
    reasons["$key"]+="${reasons[$key]:+ }extras"
  done < <(_updates_games_with_extras)

  # The games as one jq over one line each, not a jq per game: on the day
  # the pin moves every installed game is on this list.
  local games
  games="$(
    for key in "${!reasons[@]}"; do
      printf '%s\t%s\t%s\n' "$key" "${attrs[$key]:-}" "${reasons[$key]}"
    done | jq -Rsc '[split("\n")[] | select(length > 0) | split("\t")
                     | {key: .[0], attrs: (.[1] | split(" ") | map(select(length > 0))), reasons: (.[2] | split(" "))}]'
  )"
  jq -n --argjson pending "$pending" --argjson stale "$stale" --arg library "$library" \
    --argjson writable "$writable" --arg url "$url" --arg locked "$locked" --arg latest "$latest" \
    --argjson behind "$behind" --argjson unbuilt "$unbuilt" --arg picker "$ui_real" --argjson games "$games" \
    --argjson at "$at" --argjson picker_current "$picker_current" \
    '{version: 1, checked_at: $at, stale: $stale, pending: $pending, library: $library, writable: $writable,
      gotg: {url: $url, locked: $locked, latest: $latest, behind: $behind, unbuilt: $unbuilt,
             available: ($behind or $unbuilt), picker: (if $picker == "" then null else $picker end),
             picker_current: $picker_current},
      games: ($games | sort_by(.key))}'
}
