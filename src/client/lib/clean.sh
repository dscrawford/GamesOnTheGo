# shellcheck shell=bash
# What updates leave behind: a replaced root's last build stays rooted under
# prev/; the one before is deleted with whatever only it held, and nothing else.

clean_dir() { printf '%s/prev' "$GOTG_STATE_DIR"; }
# "key<TAB>out<TAB>link": the build kept for each root, and the root keeping it.
clean_index() { printf '%s/index.tsv' "$(clean_dir)"; }
# Outputs let go of and not yet collected, one per line.
clean_pending() { printf '%s/pending' "$(clean_dir)"; }
# The games the last update found gone from the library.
clean_gone_file() { printf '%s/gone' "$(clean_dir)"; }
clean_nix_store() { printf '%s' "${GOTG_NIX_STORE:-nix-store}"; }

clean_enabled() {
  ! { config_exists && jq -e '.clean_after_update == false' "$GOTG_CONFIG_FILE" >/dev/null 2>&1; }
}

# "key<TAB>link" for every root an update may move.
_clean_roots() {
  local name link attr
  while IFS=$'\t' read -r name link; do
    printf '%s\t%s\n' "$name" "$link"
  done < <(library_tool_roots)
  while IFS= read -r attr; do
    printf 'games/%s\t%s/%s\n' "$attr" "$(library_games_dir)" "$attr"
  done < <(library_root_attrs)
}

# Where each root points now, as "key<TAB>link<TAB>target", for clean_rotate.
clean_snapshot() {
  local key link
  while IFS=$'\t' read -r key link; do
    [[ -L "$link" ]] || continue
    printf '%s\t%s\t%s\n' "$key" "$link" "$(readlink "$link")"
  done < <(_clean_roots)
}

clean_let_go() {
  local out
  for out in "$@"; do
    [[ "$out" == /* ]] || continue
    mkdir -p "$(clean_dir)"
    printf '%s\n' "$out" >>"$(clean_pending)"
  done
}

# Drop the build kept for <key>: its out is let go, its link removed once no
# other key shares it.
clean_forget() {
  local key="$1" index out link
  index="$(clean_index)"
  [[ -f "$index" ]] || return 0
  IFS=$'\t' read -r _ out link < <(awk -F'\t' -v k="$key" '$1 == k' "$index") || return 0
  [[ -n "$out" ]] || return 0
  awk -F'\t' -v k="$key" '$1 != k' "$index" >"$index.new" && mv -f "$index.new" "$index"
  clean_let_go "$out"
  awk -F'\t' -v l="$link" '$3 == l { found = 1 } END { exit !found }' "$index" || rm -f -- "$link"
}

# After an update: each root that moved keeps what it had as its previous
# build, and the one before that is let go. The catalog keeps none.
clean_rotate() {
  local snapshot="$1" key link was now dir batch target found
  local -A keep=() kept=()
  local -a outs=()
  while IFS=$'\t' read -r key link was; do
    [[ -n "$key" && -n "$was" ]] || continue
    now="$(readlink "$link" 2>/dev/null || true)"
    [[ "$now" != "$was" ]] || continue
    if [[ "$key" == catalog ]]; then
      clean_let_go "$was"
    else
      keep["$key"]="$was"
    fi
  done <<<"$snapshot"
  ((${#keep[@]} > 0)) || return 0
  dir="$(clean_dir)/roots"
  mkdir -p "$dir"
  batch="$dir/$(date +%s)-$$"
  mapfile -t outs < <(printf '%s\n' "${keep[@]}" | sort -u)
  # One call roots them all, as batch, batch-1, ...; matched back by target.
  "$(nix_bin)" build "${outs[@]}" -o "$batch" >/dev/null 2>&1 || true
  for link in "$batch" "$batch"-*; do
    [[ -L "$link" ]] || continue
    kept["$(readlink "$link")"]="$link"
  done
  for key in "${!keep[@]}"; do
    target="${keep[$key]}"
    found="${kept[$target]:-}"
    if [[ -z "$found" ]]; then
      warn "could not keep the previous build of $key; nix's own garbage collection may take it"
      continue
    fi
    clean_forget "$key"
    printf '%s\t%s\t%s\n' "$key" "$target" "$found" >>"$(clean_index)"
  done
}

# Total bytes of <paths...> in the store.
_clean_size() {
  "$(nix_bin)" path-info --json "$@" 2>/dev/null |
    jq '(if type == "array" then map(.narSize) else [.[] | .narSize?] end) | map(. // 0) | add // 0' 2>/dev/null ||
    echo 0
}

_clean_human() {
  awk -v b="$1" 'BEGIN { split("B KiB MiB GiB TiB", u); i = 1; while (b >= 1024 && i < 5) { b /= 1024; i++ }
    printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i] }'
}

# <dry: 0|1> [extra out...]: delete what the pending outputs and the extras
# alone held -- their closure, less anything a root or a running program needs.
clean_collect() {
  local dry="$1" pending out bytes
  shift
  local -a outs=() doomed=()
  pending="$(clean_pending)"
  while IFS= read -r out; do
    if [[ "$out" == /* && -e "$out" ]]; then outs+=("$out"); fi
  done < <({
    [[ ! -f "$pending" ]] || cat "$pending"
    (($# == 0)) || printf '%s\n' "$@"
  } | sort -u)
  if ((${#outs[@]} == 0)); then
    log "nothing to clean"
    ((dry)) || [[ ! -f "$pending" ]] || : >"$pending"
    return 0
  fi
  local busy
  busy="$(machines_busy)"
  if ((!dry)) && [[ -n "$busy" ]]; then
    log "$(if [[ "$busy" == stream ]]; then echo "a stream is being hosted"; else echo "a game is running"; fi); old builds are deleted after the next update or \`gotg clean\`"
    return 0
  fi
  mapfile -t doomed < <(
    comm -12 \
      <("$(clean_nix_store)" --query --requisites "${outs[@]}" 2>/dev/null | sort -u) \
      <("$(clean_nix_store)" --gc --print-dead 2>/dev/null | sort -u)
  )
  if ((${#doomed[@]} == 0)); then
    log "nothing to clean: what updates replaced is still in use"
    ((dry)) || : >"$pending"
    return 0
  fi
  bytes="$(_clean_size "${doomed[@]}")"
  if ((dry)); then
    printf '%s\n' "${doomed[@]}"
    log "would delete ${#doomed[@]} store path(s), $(_clean_human "$bytes")"
    return 0
  fi
  # One call, so nix orders the deletions; a path that came alive meanwhile is refused.
  if "$(nix_bin)" store delete "${doomed[@]}" >"$GOTG_STATE_DIR/clean.log" 2>&1; then
    log "deleted ${#doomed[@]} old store path(s), $(_clean_human "$bytes")"
  else
    warn "some old builds could not be deleted (see $GOTG_STATE_DIR/clean.log); nix's own garbage collection can take them"
  fi
  : >"$pending"
}

# Under the update's lock: no nix call when nothing moved.
clean_after_update() {
  local snapshot="$1"
  clean_enabled || return 0
  clean_rotate "$snapshot"
}

# After the update has reported, as the liveness scan reads the whole store.
# <bg: 0|1>: detached, for a caller waiting on this process (the picker, the timer).
clean_collect_after_update() {
  local bg="${1:-0}"
  clean_enabled && [[ -s "$(clean_pending)" ]] || return 0
  local setsid="${GOTG_SETSID:-setsid}"
  if ((bg)) && [[ "${GOTG_CLEAN_DETACH:-1}" == 1 ]] && command -v "$setsid" >/dev/null; then
    "$setsid" -f "$GOTG_ROOT/bin/gotg" clean >>"$GOTG_STATE_DIR/clean.log" 2>&1 </dev/null || true
    return 0
  fi
  log "deleting the old builds this update replaced"
  with_lock "$GOTG_STATE_DIR/locks/library.lock" "" "" clean_collect 0
}

clean_record_gone() {
  (($# > 0)) || [[ -f "$(clean_gone_file)" ]] || return 0
  mkdir -p "$(clean_dir)"
  { (($# == 0)) || printf '%s\n' "$@"; } >"$(clean_gone_file)"
}

# The gone games' builds here, as "attr<TAB>out".
_clean_gone_roots() {
  local attr root
  [[ -s "$(clean_gone_file)" ]] || return 0
  while IFS= read -r attr; do
    [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || continue
    root="$(library_games_dir)/$attr"
    if [[ -L "$root" ]]; then printf '%s\t%s\n' "$attr" "$(readlink "$root")"; fi
  done <"$(clean_gone_file)"
}

_clean_locked() {
  local dry="$1" prev="$2" gone="$3" key out attr root
  local -a extra=()
  if ((gone)); then
    while IFS=$'\t' read -r attr out; do
      extra+=("$out")
      ((!dry)) || continue
      root="$(library_games_dir)/$attr"
      rm -f -- "$root" "$root.by"
      clean_forget "games/$attr"
      log "removed build: $root (saves and game files stay)"
    done < <(_clean_gone_roots)
    ((dry)) || : >"$(clean_gone_file)"
  fi
  if ((prev)) && [[ -f "$(clean_index)" ]]; then
    while IFS=$'\t' read -r key out _; do
      [[ -n "$key" ]] || continue
      extra+=("$out")
      ((dry)) || clean_forget "$key"
    done < <(cat "$(clean_index)")
  fi
  # Rooted still, so nix cannot say yet what letting them go would free.
  if ((dry && ${#extra[@]} > 0)); then
    printf '%s\n' "${extra[@]}"
    log "would let go of ${#extra[@]} build(s), and delete whatever only they hold"
    extra=()
  fi
  clean_collect "$dry" "${extra[@]}"
}

cmd_clean() {
  local dry=0 prev=0 gone=0
  while (($# > 0)); do
    case "$1" in
      --dry-run | -n) dry=1 ;;
      --prev) prev=1 ;;
      --gone) gone=1 ;;
      -h | --help)
        command_help clean
        return 0
        ;;
      *) die "usage: gotg clean [--dry-run] [--prev] [--gone]" ;;
    esac
    shift
  done
  mkdir -p "$GOTG_STATE_DIR"
  with_lock "$GOTG_STATE_DIR/locks/library.lock" "" "" _clean_locked "$dry" "$prev" "$gone"
}
