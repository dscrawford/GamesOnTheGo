# shellcheck shell=bash
# Fetching a game from the server.
#
# Downloads land in a staging directory first and are only moved into place once
# complete and verified, so an interrupted transfer can never look like an
# installed game — which matters when the next thing to touch it is Steam.

# Poll interval for the graphical progress dialog.
PROGRESS_TICK="${GOTG_PROGRESS_TICK:-0.5}"

# Where an entry's raw members stage before install: one directory per game,
# member names (nested included) preserved inside it.
download_partial_path() {
  printf '%s/%s' "$GOTG_PARTIAL_DIR" "$1"
}

# curl with resume, always: every member is a stable file on the service. The
# If-Range validator makes a resume against changed bytes restart cleanly
# instead of splicing two files.
_curl_download() {
  local url="$1" out="$2" etag="$3"
  shift 3
  local validate=()
  [[ -n "$etag" && "$etag" != "null" ]] && validate=(-H "If-Range: \"$etag\"")
  service_curl \
    -f --retry 3 --retry-connrefused --retry-delay 2 \
    -C - "${validate[@]}" "$@" -o "$out" "$url"
}

# One line of progress: how far, how fast, how long to go. Speed is the
# average since the transfer started — steadier than a per-tick figure, and
# what an ETA should be built from. Bytes already on disk from an earlier
# attempt count as done but not as speed.
_meter_line() {
  local size="$1" expected="$2" resumed_from="$3" start="$4" now="$5"
  local elapsed=$((now - start)) rate=0 eta="" pct=""
  ((elapsed > 0)) && rate=$(((size - resumed_from) / elapsed))
  if ((expected > 0)); then
    pct="$((size * 100 / expected))"
    ((pct > 99)) && pct=99
    if ((rate > 0)); then
      local left=$(((expected - size) / rate))
      if ((left >= 3600)); then eta="$((left / 3600))h$(((left % 3600) / 60))m"
      elif ((left >= 60)); then eta="$((left / 60))m$((left % 60))s"
      else eta="${left}s"; fi
    fi
    printf '%3s%%  %s of %s' "$pct" "$(human_size "$size")" "$(human_size "$expected")"
  else
    printf '%s' "$(human_size "$size")"
  fi
  ((rate > 0)) && printf '  %s/s' "$(human_size "$rate")"
  [[ -z "$eta" ]] || printf '  eta %s' "$eta"
}

# The terminal meter: curl in the background, one line redrawn in place from
# the size of the partial file — the same figures the graphical dialog shows.
_download_terminal() {
  local url="$1" out="$2" etag="$3" expected="${4:-0}"
  log "downloading to $out"
  local resumed_from start now size curl_pid status=0
  resumed_from="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
  start="$(date +%s)"
  _curl_download "$url" "$out" "$etag" --silent --show-error &
  curl_pid=$!
  while kill -0 "$curl_pid" 2>/dev/null; do
    size="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
    now="$(date +%s)"
    printf '\r\033[K  %s' "$(_meter_line "$size" "$expected" "$resumed_from" "$start" "$now")" >&2
    sleep "$PROGRESS_TICK"
  done
  wait "$curl_pid" || status=$?
  printf '\r\033[K' >&2
  return "$status"
}

_download_quiet() {
  local url="$1" out="$2" etag="$3"
  _curl_download "$url" "$out" "$etag" --silent --show-error
}

# Progress for a caller that draws its own -- the picker -- as one line per
# tick on stderr, tab-separated: progress <bytes> <expected> <bytes/s> <what>.
# The same figures as the terminal meter, minus the words; and one last line
# after curl ends, so a transfer shorter than a tick still says where it
# finished. Asked for with GOTG_PROGRESS_LINES=1.
_download_lines() {
  local url="$1" out="$2" etag="$3" title="$4" expected="${5:-0}"
  local resumed_from start now size curl_pid status=0
  resumed_from="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
  start="$(date +%s)"
  _curl_download "$url" "$out" "$etag" --silent --show-error &
  curl_pid=$!
  while kill -0 "$curl_pid" 2>/dev/null; do
    _progress_line "$out" "$expected" "$resumed_from" "$start" "$title"
    sleep "$PROGRESS_TICK"
  done
  wait "$curl_pid" || status=$?
  _progress_line "$out" "$expected" "$resumed_from" "$start" "$title"
  return "$status"
}

# One bar for the whole game, however many files it is.
#
# Each file used to report itself -- its own bytes over its own size -- so a
# game of twelve files was a bar that filled and emptied twelve times with the
# figures of whichever file was going. What well-behaved downloaders do (apt's
# "Need to get", rsync's --info=progress2, wget, and the Material and Windows
# progress guidance; docs/download-progress.md has the sources) is one total
# known before the first byte, bytes already on disk counted from the start,
# a bar that never goes back, and a rate taken only over this run's bytes, in
# a window, left out until it has settled. _fetch_members sets this up; the
# lines below then speak for the game rather than the file.
_AGG_TOTAL=""   # the game's bytes; empty outside _fetch_members
_AGG_DONE=0     # bytes of the files already finished
_AGG_MOVED=0    # bytes this run moved for the files already finished
_AGG_HIGH=0     # the most `done` has said, so it never says less
_AGG_LAST=0     # bytes this run moved for the file going now
_AGG_AHEAD=0    # bytes already on disk for the files not started yet
_AGG_START=0    # when this run began, in microseconds
_AGG_LABEL=""
_AGG_T=()       # the rate window: when, and how much had moved by then
_AGG_B=()
# Rate over the last five seconds of samples (rsync keeps five, wget at
# least three), and nothing said about it for the first three.
AGG_WINDOW_US=5000000
AGG_SETTLE_US=3000000

_agg_now() { local t="$EPOCHREALTIME"; printf '%s' "${t//[!0-9]/}"; }

_agg_begin() {
  _AGG_TOTAL="$1" _AGG_AHEAD="${2:-0}" _AGG_DONE=0 _AGG_MOVED=0 _AGG_HIGH=0 _AGG_LAST=0
  _AGG_START="$(_agg_now)" _AGG_T=() _AGG_B=()
}

# A file is in: its bytes are done, and what this run moved for it is moved.
_agg_finished() {
  _AGG_DONE=$((_AGG_DONE + $1))
  _AGG_MOVED=$((_AGG_MOVED + $2))
  _AGG_LAST=0
}

_agg_end() { _AGG_TOTAL=""; }

# Bytes a second over the window, or 0 while it is still settling, into
# _AGG_RATE: in this shell, not a $(...) one, or the window it keeps would
# be thrown away with the subshell on every line.
_AGG_RATE=0
_agg_rate() {
  local moved="$1" now keep=() keepb=() i t
  t="$EPOCHREALTIME"
  now="${t//[!0-9]/}"
  _AGG_T+=("$now") _AGG_B+=("$moved")
  for i in "${!_AGG_T[@]}"; do
    if ((now - _AGG_T[i] <= AGG_WINDOW_US)); then
      keep+=("${_AGG_T[i]}") keepb+=("${_AGG_B[i]}")
    fi
  done
  _AGG_T=("${keep[@]}") _AGG_B=("${keepb[@]}")
  if ((now - _AGG_START < AGG_SETTLE_US || now <= _AGG_T[0])); then
    _AGG_RATE=0
    return
  fi
  _AGG_RATE=$(((moved - _AGG_B[0]) * 1000000 / (now - _AGG_T[0])))
}

_progress_line() {
  local out="$1" expected="$2" resumed_from="$3" start="$4" title="$5"
  local size now elapsed rate=0
  size="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
  if [[ -n "$_AGG_TOTAL" ]]; then
    local moved_file=$((size - resumed_from)) got
    ((moved_file >= 0)) || moved_file=0
    _AGG_LAST="$moved_file"
    got=$((_AGG_DONE + size + _AGG_AHEAD))
    ((_AGG_TOTAL <= 0 || got <= _AGG_TOTAL)) || got="$_AGG_TOTAL"
    if ((got < _AGG_HIGH)); then got="$_AGG_HIGH"; else _AGG_HIGH="$got"; fi
    _agg_rate $((_AGG_MOVED + moved_file))
    rate="$_AGG_RATE"
    printf 'progress\t%s\t%s\t%s\t%s\n' "$got" "$_AGG_TOTAL" "$rate" "$title" >&2
    return
  fi
  now="$(date +%s)"
  elapsed=$((now - start))
  ((elapsed > 0)) && rate=$(((size - resumed_from) / elapsed))
  printf 'progress\t%s\t%s\t%s\t%s\n' "$size" "$expected" "$rate" "$title" >&2
}

# Graphical progress. curl runs in the background and the dialog is driven from
# the size of the partial file, which also works for the streamed zips that have
# no Content-Length.
_download_zenity() {
  local url="$1" out="$2" etag="$3" title="$4" expected="${5:-0}"

  local mode=(--auto-close)
  ((expected <= 0)) && mode+=(--pulsate)

  local resumed_from start
  resumed_from="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
  start="$(date +%s)"
  # A dialog that never came up is not a cancellation: fetch without it
  # (zenity_supervise's fallback). Cancelling it stops the transfer and keeps
  # the partial file, so the next attempt resumes.
  zenity_supervise "downloading $title" "download stopped" \
    _download_tick "$out" "$expected" "$resumed_from" "$start" -- \
    --progress --title="GOTG" --text="Downloading $title…" "${mode[@]}" -- \
    _curl_download "$url" "$out" "$etag" --silent --show-error -- \
    _download_quiet "$url" "$out" "$etag"
}

# What the dialog is told each tick: the percentage (when the size is known)
# and the meter line; and, when the transfer failed, that it did.
#   $1 file  $2 expected bytes  $3 resumed from  $4 start  $5 fd  $6 tick|failed
_download_tick() {
  local out="$1" expected="$2" resumed_from="$3" start="$4" fd="$5" event="$6" size pct now
  # Every write may find the dialog gone (see zenity_supervise): not an error
  # of the download's.
  if [[ "$event" == failed ]]; then
    dialog_say "$fd" '# download failed' 2>/dev/null || true
    return
  fi
  size="$(stat -c '%s' "$out" 2>/dev/null || echo 0)"
  now="$(date +%s)"
  if [[ "$expected" -gt 0 ]]; then
    pct=$((size * 100 / expected))
    ((pct > 99)) && pct=99
    dialog_say "$fd" "$pct" 2>/dev/null || true
  fi
  dialog_say "$fd" "# $(_meter_line "$size" "$expected" "$resumed_from" "$start" "$now")" 2>/dev/null || true
}

_download_with_progress() {
  local url="$1" out="$2" etag="$3" title="$4" expected="$5"
  if is_tty; then
    _download_terminal "$url" "$out" "$etag" "$expected"
  elif [[ "${GOTG_PROGRESS_LINES:-}" == "1" ]]; then
    _download_lines "$url" "$out" "$etag" "$title" "$expected"
  elif has_display && have_zenity; then
    _download_zenity "$url" "$out" "$etag" "$title" "$expected"
  else
    _download_quiet "$url" "$out" "$etag"
  fi
}

# A member's server path, when it lies inside the library mounted here
# (GOTG_LIBRARY_MOUNT) and is a plain file. Anything else is a download.
_library_member() {
  local path="$1" mount="${GOTG_LIBRARY_MOUNT:-}"
  [[ -n "$mount" && -n "$path" ]] || return 1
  mount="${mount%/}"
  case "$path" in
    "$mount"/?*) ;;
    *) return 1 ;;
  esac
  [[ "$path" != *"/../"* && "$path" != *"/./"* ]] || return 1
  [[ -f "$path" && ! -L "$path" ]] || return 1
  printf '%s' "$path"
}

# The importer writes bare-hex sidecars, so the manifest digest and the sidecar
# agree; either is enough to catch a truncated or corrupted transfer.
_verify_checksum() {
  local file="$1" expected="$2" size="${3:-}" zips="${4:-}"
  if [[ -z "$expected" || "$expected" == "null" ]]; then
    _verify_unhashed "$file" "$size" "$zips"
    return
  fi
  local actual
  actual="$(sha256sum "$file" | cut -d' ' -f1)"
  if [[ "$actual" != "$expected" ]]; then
    rm -f "$file"
    die "checksum mismatch for $(basename "$file") — deleted the download.
     expected $expected
     got      $actual"
  fi
  log "checksum ok"
}

# The size catches a resume curl calls done on a 416, the one an oversized
# partial earns. A recipe's unpacking checks a zip's CRCs itself, so only a
# zip placed as it is (`zips`) is tested. Info-ZIP reads $UNZIP as options.
_verify_unhashed() {
  local file="$1" size="$2" zips="$3"
  if [[ "$size" =~ ^[0-9]+$ && "$(stat -c '%s' "$file")" != "$size" ]]; then
    rm -f "$file"
    die "$(basename "$file") is not the catalog's $size bytes — deleted the download"
  fi
  [[ -n "$zips" && "${file,,}" == *.zip ]] || return 0
  if ! (unset UNZIP UNZIPOPT && exec "${GOTG_UNZIP:-unzip}" -tqq "$file") >/dev/null 2>&1; then
    rm -f "$file"
    die "$(basename "$file") failed its CRC check — deleted the download"
  fi
}

# Move a completed download into place. Staging lives under the games directory
# so this is a rename on one filesystem, never a copy.
_install_file() {
  local staged="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  mv -f "$staged" "$dest"
}

# Every member the catalog lists for a game -- or, given a JSON array of
# release names, only the members under those extras/<release>/ directories --
# into the staging directory, each verified against the catalog's hash -- or,
# with none, its size, and a zip's CRCs when `zips` says it is placed as is.
_fetch_members() {
  local game="$1" staged="$2" title="$3" want="$4" zips="${5:-}"
  local id platform
  id="$(manifest_field "$game" id)"
  platform="$(manifest_field "$game" platform)"
  local files_base
  files_base="$(manifest_files_pick)"

  local name size sha mtime validator out url encoded server_path local_src rows row
  mapfile -t rows < <(jq -r --argjson want "$want" '.files[] | select(.name as $n | $want | if type == "array" then any(.[]; . as $r | $n | startswith("extras/" + $r + "/")) else true end)
    | [.name, .size_bytes, (.sha256 // "null"), (.mtime // "null"),
    (.name | split("/") | map(@uri) | join("/")), (.path // "")] | @tsv' <<<"$game")
  # The whole game's size, from the catalog, before a byte moves -- and what
  # of it is on disk already, from a run that stopped, so a resumed download
  # opens part full rather than at zero.
  local total=0 ahead=0 count="${#rows[@]}" index=0 label present
  local -a on_disk=()
  for row in "${rows[@]+"${rows[@]}"}"; do
    IFS=$'\t' read -r name size _ <<<"$row"
    [[ "$size" =~ ^[0-9]+$ ]] && total=$((total + size))
    present="$(stat -c '%s' "$staged/$name" 2>/dev/null || echo 0)"
    on_disk+=("$present")
    ahead=$((ahead + present))
  done
  _agg_begin "$total" "$ahead"
  for row in "${rows[@]+"${rows[@]}"}"; do
    IFS=$'\t' read -r name size sha mtime encoded server_path <<<"$row"
    index=$((index + 1))
    # This file's bytes on disk are its own to count from here.
    _AGG_AHEAD=$((_AGG_AHEAD - on_disk[index - 1]))
    label="$title"
    ((count <= 1)) || label="$title — file $index of $count"
    validate_filename "$name"
    [[ "$sha" == "null" || "$sha" =~ ^[0-9a-f]{64}$ ]] ||
      die "invalid sha256 in catalog for $name"
    # The If-Range a resume sends: the hash, else what the service makes of
    # size and mtime. It is a header, so nothing else shaped is let through.
    validator="$sha"
    [[ "$sha" != "null" || "$mtime" == "null" ]] || validator="$size-$mtime"
    [[ "$validator" == "$sha" || "$validator" =~ ^[0-9]+-[0-9]+$ ]] ||
      die "invalid size or mtime in catalog for $name"
    out="$staged/$name"
    mkdir -p "$(dirname "$out")"
    # The library is mounted here: the member is copied from it, and verified
    # exactly as a download would be — the catalog's hash is the contract.
    if local_src="$(_library_member "$server_path")"; then
      log "copying $name from the library at $GOTG_LIBRARY_MOUNT"
      cp --reflink=auto -- "$local_src" "$out" || die "could not copy $name from $local_src"
      (_verify_checksum "$out" "$sha" "$size" "$zips") || die "the library's copy of $name does not match the catalog"
      _agg_finished "$(stat -c '%s' "$out")" 0
      continue
    fi
    url="$files_base/games/$platform/$id/$encoded"
    local fetched="" dl_status attempt
    for attempt in 1 2 3; do
      if _download_with_progress "$url" "$out" "$validator" "$label" "${size:-0}"; then
        # Verified inside the loop, in a subshell so its die ends the attempt
        # rather than the command: a poisoned partial resumes into a file
        # that hashes wrong — curl even calls a 416 on an oversized offset
        # success — and verify already deletes it, which is exactly the reset
        # the next attempt needs.
        if (_verify_checksum "$out" "$sha" "$size" "$zips"); then
          fetched=1
          break
        fi
      else
        dl_status=$?
        # Exit 33: the server refused to resume these bytes; keeping them
        # would wedge every retry. Everything else — a reset mid-transfer, a
        # timeout — keeps the partial and resumes from where it stopped,
        # which is the difference between finishing the last megabyte and
        # paying for the whole file again.
        [[ "$dl_status" -eq 33 ]] && rm -f "$out"
      fi
      # The byte host is the catalog's to name and can move between reads —
      # a VPN-fronted files host changes address and port on reconnect, which
      # is also the likeliest source of the reset being retried here.
      manifest_refresh || true
      files_base="$(manifest_files_pick)"
      url="$files_base/games/$platform/$id/$encoded"
      [[ "$attempt" -lt 3 ]] && warn "download interrupted — retrying (attempt $((attempt + 1)) of 3)"
    done
    [[ -n "$fetched" ]] ||
      die "download failed for $id (partials kept at $staged; run again to resume)"
    _agg_finished "$(stat -c '%s' "$out")" "$_AGG_LAST"
  done
  _agg_end
}

# Download one game if it is not already here. Returns 0 when the game is ready.
#
# An entry is a list of raw member files; each downloads with resume and its
# own checksum. What happens after the last member depends on the handler:
# a single file moves into place, a tree stays a tree, and everything else is
# a recipe the game's environment carries — unrar, convert, whatever this
# platform's raw sources need. The raw members are deleted once the refined
# artifact exists; they are re-downloadable, it is deterministic.
download_game() {
  local game="$1"
  local id platform handler title dest staged
  id="$(manifest_field "$game" id)"
  platform="$(manifest_field "$game" platform)"
  handler="$(manifest_field "$game" handler)"
  title="$(manifest_field "$game" title)"
  : "${title:=$id}"

  validate_id "$id"
  validate_platform "$platform"

  if game_is_installed "$game"; then
    _top_up_extras "$game"
    return 0
  fi
  dest="$(game_local_path "$game")"

  mkdir -p "$GOTG_PARTIAL_DIR"
  staged="$(download_partial_path "$id")"

  # Two fetches of one game share a staging directory, so a terminal
  # `gotg install` racing a Steam launch of the same title would interleave.
  # The lock makes the second wait and then see the finished install.
  with_lock "$GOTG_STATE_DIR/locks/$id.lock" 3600 \
    "timed out waiting for another gotg process to finish downloading $id" \
    _download_game_locked "$game" "$id" "$platform" "$handler" "$title" "$dest" "$staged"
}

# download_game's fetch, under the game's lock.
_download_game_locked() {
  local game="$1" id="$2" platform="$3" handler="$4" title="$5" dest="$6" staged="$7"
  if game_is_installed "$game"; then
    return 0
  fi

  # Nothing of its own to fetch: its games are the environment's `requires`.
  if [[ "$handler" == "composite" ]]; then
    mkdir -p "$dest"
    return 0
  fi

  service_have || die "no service configured — run: gotg login"

  # With the library mounted, a cache fetched before it was carries no
  # paths: one refresh, so the copy below has somewhere to copy from.
  if [[ -n "${GOTG_LIBRARY_MOUNT:-}" ]] && ! jq -e '[.files[]?.path] | any' <<<"$game" >/dev/null 2>&1; then
    if manifest_refresh; then
      game="$(manifest_find "$platform/$id")"
    fi
  fi

  local total count
  total="$(jq -r '[.files[].size_bytes] | add' <<<"$game")"
  count="$(jq -r '.files | length' <<<"$game")"
  log "fetching $title ($(human_size "$total"), $count file(s))"

  # An `unzip` override means this game's own environment carries the recipe
  # that unpacks it — the same pipeline every processed source goes through —
  # and so do attached updates or DLC, which only a recipe can set beside the
  # game. Everything else is placement, not processing.
  local placed=""
  case "$handler" in
    single_file | no_intro_set)
      [[ "$(override_field "$game" unzip)" == "true" ]] || game_has_extras "$game" || placed=1
      ;;
  esac

  _fetch_members "$game" "$staged" "$title" true "$placed"

  case "$handler" in
    single_file | no_intro_set)
      if [[ -z "$placed" ]]; then
        _run_recipe "$game" "$handler" "$staged" "$dest"
      else
        local member
        member="$staged/$(game_base_member "$game")"
        _install_file "$member" "$dest"
      fi
      ;;
    wiiu_decrypted | xbox_series_dump | ps4_tree)
      # Placement too: the tree is already what the emulator reads, so no
      # environment (and no built recipe) is required to put it in place.
      mkdir -p "$(dirname "$dest")"
      rm -rf "$dest"
      mv "$staged" "$dest"
      ;;
    *)
      _run_recipe "$game" "$handler" "$staged" "$dest"
      ;;
  esac
  rm -rf "$staged"

  log "installed $(game_installed_path "$game" || printf '%s' "$dest")"
}

# The releases the catalog attaches under extras/, one name per line.
game_extras_releases() {
  jq -r '[.files[]?.name | select(startswith("extras/")) | split("/")[1]] | unique[]' <<<"$1"
}

# Which of those are not beside an installed bundle yet. collect-extras names
# what it unpacks <release>-<file>, so a release is here when anything under
# extras/ starts with its name.
_extras_missing() {
  local install="$1" release
  while IFS= read -r release; do
    [[ -n "$release" ]] || continue
    validate_filename "$release"
    local here=("$install/extras/$release-"*)
    [[ -e "${here[0]}" ]] || printf '%s\n' "$release"
  done < <(game_extras_releases "$2")
}

# Fetch the extras a bundle lacks (a 32 GB TOTK is not downloaded again for a
# half-gigabyte update). A plain-file install is first renamed into the bundle
# shape, when the environment's recipe can merge into one.
_top_up_extras() {
  local game="$1" id title install legacy missing staged
  id="$(manifest_field "$game" id)"
  title="$(manifest_field "$game" title)"
  : "${title:=$id}"
  game_has_extras "$game" || return 0

  legacy="$(game_legacy_path "$game" "$(game_games_dir "$game")")" || legacy=""
  if [[ -n "$legacy" && -f "$legacy" ]]; then
    install="$(dirname "$legacy")/$id"
    missing="$(game_extras_releases "$game")"
  else
    legacy=""
    install="$(game_installed_path "$game")" || return 0
    # A recipe's <id>.<ext> from before the catalog attached anything (an RVZ
    # before its texture pack) is bundled in place like a legacy file.
    if [[ -f "$install" && "$(basename "$install")" == "$id".* ]]; then
      legacy="$install"
      install="$(dirname "$install")/$id"
      missing="$(game_extras_releases "$game")"
    else
      [[ -d "$install" ]] || return 0
      missing="$(_extras_missing "$install" "$game")"
    fi
  fi
  [[ -n "$missing" ]] || return 0

  # An extra is never worth a launch that does not start. An environment
  # built before its recipe knew extras -- or before recipes existed -- is a
  # rebuild away (`gotg update`); until then the game runs as it is, and the
  # catalog's new release waits.
  local attr
  env_build_wait
  attr="$(_extras_env "$game")"
  if ! _recipe_takes "$attr" extras; then
    warn "$title has extras this build of $attr cannot install -- rebuild it: gotg update"
    return 0
  fi
  log "fetching what $title is missing: $(tr '\n' ' ' <<<"$missing")"

  mkdir -p "$GOTG_PARTIAL_DIR" "$GOTG_STATE_DIR/locks"
  staged="$(download_partial_path "$id")"
  with_lock "$GOTG_STATE_DIR/locks/$id.lock" 3600 \
    "timed out waiting for another gotg process to finish downloading $id" \
    _top_up_extras_locked "$game" "$staged" "$title" "$install" "$missing" "$legacy" "$attr"
}

_recipe_takes() {
  [[ -x "$(env_root "$1")/bin/gotg-recipe" ]] && _recipe_declares "$1" "$2"
}

# The environment whose recipe installs this game's extras: the plain one, or
# a variant's build when that is the fresh one here -- a game played only
# through its port has no plain root, and the port's recipe is the platform's.
_extras_env() {
  local game="$1" attr id platform spec other
  attr="${GOTG_PINNED_ATTR:-$(env_attr "$game")}"
  _recipe_takes "$attr" extras && {
    printf '%s' "$attr"
    return 0
  }
  id="$(manifest_field "$game" id)"
  platform="$(manifest_field "$game" platform)"
  for spec in "$GOTG_STATE_DIR/games/$platform.$id"*/share/gotg/spec.json; do
    [[ -f "$spec" ]] || continue
    other="$(jq -r --arg id "$id" --arg p "$platform" \
      'select(.game.id == $id and .game.platform == $p) | .attr // empty' "$spec" 2>/dev/null)"
    [[ -n "$other" ]] || continue
    if _recipe_takes "$other" extras; then
      printf '%s' "$other"
      return 0
    fi
  done
  printf '%s' "$attr"
}

# A plain <id>.<ext> becomes <id>/<id>.<ext>; an empty <id>/ left by a failed
# move would hide the file from game_installed_path, so it is removed.
_bundle_in_place() {
  local game="$1" legacy="$2" install="$3" ext
  ext="${legacy##*.}"
  [[ -f "$legacy" && ! -e "$install" ]] || return 0
  mkdir "$install"
  mv -- "$legacy" "$install/$(manifest_field "$game" id).${ext,,}" || {
    rmdir "$install"
    die "could not move $legacy into $install"
  }
}

# _top_up_extras' fetch, under the game's lock.
_top_up_extras_locked() {
  local game="$1" staged="$2" title="$3" install="$4" missing="$5" legacy="${6:-}" attr="${7:-}"
  service_have || die "no service configured — run: gotg login"

  _fetch_members "$game" "$staged" "$title" "$(jq -cR . <<<"$missing" | jq -cs .)"
  [[ -z "$legacy" ]] || _bundle_in_place "$game" "$legacy" "$install"
  _run_recipe "$game" extras "$staged" "$install" "$attr"
  rm -rf "$staged"
  log "added to $install: $(tr '\n' ' ' <<<"$missing")"
}

_recipe_declares() {
  jq -e --arg h "$2" '.handlers | index($h)' \
    "$(env_root "$1")/share/gotg/recipe.json" >/dev/null 2>&1
}

# The environment owns the recipe and its tools; the catalog only said what
# the source is. The refined artifact keeps the id and the recipe picks the
# extension, which game_installed_path resolves by glob.
_run_recipe() {
  local game="$1" handler="$2" staged="$3" dest="$4"
  local attr recipe
  attr="${5:-${GOTG_PINNED_ATTR:-$(env_attr "$game")}}"
  # The game may still be building beside the download (install's overlap).
  env_build_wait
  recipe="$(env_root "$attr")/bin/gotg-recipe"
  # A recipe the environment gained after this build -- `extras` arrived after
  # the first bundles -- is a rebuild away, which `update` does.
  [[ -x "$recipe" ]] ||
    die "$attr has no recipe built for '$handler' -- rebuild it: gotg update"
  _recipe_declares "$attr" "$handler" ||
    die "$attr declares no recipe for '$handler' -- rebuild it: gotg update"
  log "processing $(manifest_field "$game" id) ($handler)"
  mkdir -p "$(dirname "$dest")"
  "$recipe" "$handler" "$staged" "$dest" ||
    die "the $handler recipe failed for $(manifest_field "$game" id)"
}

cmd_download() {
  local want="${1:-}"
  [[ -n "$want" ]] || die "usage: gotg download <id>"
  manifest_ensure
  local game
  game="$(manifest_find "$want")"
  local here
  if here="$(game_installed_path "$game")"; then
    log "already installed: $here"
    _top_up_extras "$game"
    return 0
  fi
  download_game "$game"
}
