# shellcheck shell=bash
# Installs a client asks this host for through its inbox, so a game it lacks
# can be streamed (docs/streaming-per-game.md §2, card 9).

stream_installs_dir() { printf '%s' "$GOTG_STATE_DIR/stream-installs"; }
# How often a running install may restate its progress on the request.
STREAM_INSTALL_EVERY="${GOTG_STREAM_INSTALL_EVERY:-5}"

# What the desk's own login installs with; set before the owner's file is taken.
STREAM_DESK_API_FILE="${GOTG_API_FILE-}"

# <request json>: started, or joined to the same game's install in progress.
stream_install_take() {
  local request="$1" id game variant key dir name why
  name="$(jq -r .name "$(stream_file)")"
  id="$(jq -r .id <<<"$request")"
  game="$(jq -r .game <<<"$request")"
  variant="$(stream_variant_of "$game" "$(jq -r '.variant // empty' <<<"$request")")"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || return 0
  why="$(stream_install_refusal "$game" "$variant")"
  if [[ -n "$why" ]]; then
    stream_request_state "$id" refused "$why"
    return 0
  fi
  key="${game%%/*}.${game#*/}${variant:+.$variant}"
  dir="$(stream_installs_dir)"
  mkdir -p "$dir"
  # Before the job starts: said after, it could overwrite the job's first word.
  stream_request_state "$id" claimed "$name is starting the install"
  (
    flock 7
    echo "$id" >>"$dir/$key.ids"
    if kill -0 "$(cat "$dir/$key.pid" 2>/dev/null || echo x)" 2>/dev/null; then
      log "request $id joins the install of $game already running"
      exit 0
    fi
    stream_install_run "$key" "$game" "$variant" </dev/null >>"$dir/$key.log" 2>&1 7>&- &
    echo "$!" >"$dir/$key.pid"
    log "installing $game for request $id"
  ) 7>"$dir/$key.lock"
}

stream_install_refusal() {
  local game="$1" variant="$2"
  if [[ ! "${game%%/*}" =~ $GOTG_PLATFORM_RE || ! "${game#*/}" =~ $GOTG_ID_RE ]]; then
    echo "unknown game"
  elif [[ -n "$variant" && ! "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
    echo "unknown variant"
  fi
}

# Installs whose job is gone (it was a child of the heartbeat unit, stopped or
# restarted under it): their requests said "claimed: downloading" for a day.
stream_install_reap_cut() {
  local dir ids key name
  dir="$(stream_installs_dir)"
  [[ -d "$dir" ]] || return 0
  name="$(jq -r .name "$(stream_file)")"
  for ids in "$dir"/*.ids; do
    [[ -f "$ids" ]] || continue
    key="$(basename "$ids" .ids)"
    (
      flock 7
      ! kill -0 "$(cat "$dir/$key.pid" 2>/dev/null || echo x)" 2>/dev/null || exit 0
      log "the install of $key was cut off; telling its requests"
      stream_install_tell "$key" refused "the install on $name was cut off (its host restarted); ask again"
      rm -f "$dir/$key.ids" "$dir/$key.pid" "$dir/$key.last"
    ) 7>"$dir/$key.lock"
  done
}

# <key> <state> [reason]: every request waiting on this install told at once.
stream_install_tell() {
  local key="$1" state="$2" reason="${3:-}" id
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9a-f]{16}$ ]] && stream_request_state "$id" "$state" "$reason"
  done < <(sort -u "$(stream_installs_dir)/$key.ids" 2>/dev/null)
}

# One of `gotg install`'s progress or stage lines in the picker's words
# (gotg_ui/prepare.py), or nothing for any other line.
stream_install_words() {
  local line="$1" tag a b c d
  IFS=$'\t' read -r tag a b c d <<<"$line"
  case "$tag" in
    progress)
      [[ "$a" =~ ^[0-9]+$ && "$b" =~ ^[0-9]+$ ]] || return 0
      if ((b > 0)); then
        printf 'downloading %d%% · %s of %s' "$((a * 100 / b))" "$(human_size "$a")" "$(human_size "$b")"
      else
        printf 'downloading · %s' "$(human_size "$a")"
      fi
      ;;
    stage)
      [[ "$b" =~ ^[0-9]+$ && "$c" =~ ^[0-9]+$ ]] || return 0
      case "$a" in
        eval) printf 'evaluating %s · %d files read' "${d:-the emulator}" "$b" ;;
        fetch) printf 'fetching the emulator · %d of %d' "$b" "$c" ;;
        build) printf 'building the emulator · %d of %d' "$b" "$c" ;;
      esac
      ;;
  esac
}

# Reads the install's output: progress restated on the requests now and then,
# the last plain line kept for a failure's reason.
stream_install_watch() {
  local key="$1" line words said="" at=0 now last
  last="$(stream_installs_dir)/$key.last"
  : >"$last"
  while IFS= read -r line; do
    printf '%s\n' "$line"
    words="$(stream_install_words "$line")"
    if [[ -z "$words" ]]; then
      line="$(printable "$(printf '%s' "$line" | sed 's/\x1b\[[0-9;]*m//g')")"
      [[ -z "${line//[[:space:]]/}" || "$line" == $'progress\t'* || "$line" == $'stage\t'* ]] ||
        printf '%s' "${line:0:160}" >"$last"
      continue
    fi
    now="$(date +%s)"
    if [[ "$words" != "$said" ]] && ((now - at >= STREAM_INSTALL_EVERY)); then
      stream_install_tell "$key" claimed "$words"
      said="$words" at="$now"
    fi
  done
}

# The background job for one game: one install at a time on this host, then
# the games list sent up before the requests hear the end, so a chooser asked
# after "installed" already says ready.
stream_install_run() {
  local key="$1" game="$2" variant="$3" dir name rc=0 why="" ids id
  dir="$(stream_installs_dir)"
  name="$(jq -r .name "$(stream_file)")"
  exec 8>"$dir/queue.lock"
  if ! flock -n 8; then
    stream_install_tell "$key" claimed "waiting for another install on $name to finish"
    flock 8
  fi
  (
    # The heartbeat's unit gives it the owner's file; the desk's login is what a streamed game syncs as.
    local desk="$STREAM_DESK_API_FILE"
    [[ "$desk" != "$(stream_api_file)" ]] || desk=""
    if [[ -n "$desk" ]]; then export GOTG_API_FILE="$desk"; else unset GOTG_API_FILE; fi
    GOTG_PROGRESS_LINES=1 exec "$(stream_gotg)" install "$game" ${variant:+"$variant"} 2>&1
  ) | stream_install_watch "$key" || rc=$?
  if ((rc != 0)); then
    why="$(cat "$dir/$key.last" 2>/dev/null)"
    why="did not install $game: ${why:-gotg install failed with status $rc}"
  elif stream_needs_first_run "$key"; then
    why="installed, but needs a first run at $name: play it there once to extract its assets"
  fi
  stream_post_once >/dev/null 2>&1 || true
  exec 8>&-
  ids="$({
    flock 7
    cat "$dir/$key.ids" 2>/dev/null
    rm -f "$dir/$key.ids" "$dir/$key.pid" "$dir/$key.last"
  } 7>"$dir/$key.lock")"
  while IFS= read -r id; do
    [[ "$id" =~ ^[0-9a-f]{16}$ ]] || continue
    if [[ -n "$why" ]]; then
      stream_request_state "$id" refused "$why"
    else
      stream_request_state "$id" ended "installed on $name"
    fi
  done < <(sort -u <<<"$ids")
  log "${why:-installed $game}"
}
