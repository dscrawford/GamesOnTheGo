# shellcheck shell=bash
# `gotg saves` — moving saves between machines.
#
# A separate noun because `gotg sync` already means "rebuild the nix GC roots",
# and one command that sometimes rebuilds emulators and sometimes uploads saves
# would be a bad thing to mistype.
#
# What moves is a generation: one bundle per environment, addressed by its
# content, holding paths relative to the state directory and nothing about the
# machine that made it. The GOTG service keeps the newest few generations and
# decides conflicts; which files a bundle becomes, and where, is decided by
# the machine pulling it at the moment it pulls it.

saves_usage() {
  cat <<'EOF'
usage: gotg saves <command> [args]

  setup [url]            point at the GOTG service, and check it answers
  status [<id> [variant]|--all]
                         compare this machine with the service; writes nothing
  push   [<id> [variant]|--all]
                         send this machine's saves         [--force]
  pull   [<id> [variant]|--all]
                         take the service's saves
  check  <id> [variant]  where this machine and the service stand, and
                         whether they conflict             [--json]
  keep   <id> [variant] here|remote
                         settle a conflict: keep this machine's saves (the
                         service's generation is kept too) or the service's
                         (what is here is archived first)
  list   <id> [variant]  every save to go back to: the service's kept
                         generations and this machine's archives  [--json]
  restore <id> [variant] remote:<generation>|local:<archive>
                         put one back (what is here is archived first)
  adopt  [<id> [variant]|--all]
                         copy in saves from before the emulators were
                         told where to put them          [--yes]
  sync   [<id> [variant]|--all]
                         push what is new here, pull what is new on the
                         service, leave a conflict alone  [--push-only]
  states <id> [variant]  the emulator's save-state slots, and when each
                         was written                      [--lines|--json]
  watch  <env> --follow <pid>
                         beside a running game: push each time its saves
                         change and settle, and once more when it ends

An id is resolved the same way `play` resolves it, but saves belong to the
*environment*, which several games can share — env-snes holds every SNES memory
save. The commands say which environment they are working on.
An environment that plays another's save set (savesOf, two variants of one
game) is that environment here.

A save set behind a symlink is never pushed or pulled: the commands name the
link and fail. A set where only settings matched is not pushed either.

A push that would overwrite work done elsewhere stops and says so. A pull
archives what was here first, and the last few generations are kept on both
sides.
EOF
}

cmd_saves() {
  local verb="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  # In the command's own shell, so the cleanup trap belongs to the process that
  # is going to exit rather than to a subshell that is about to.
  saves_tmp_init
  case "$verb" in
    setup) saves_cmd_setup "$@" ;;
    status) saves_cmd_status "$@" ;;
    push) saves_cmd_push "$@" ;;
    pull) saves_cmd_pull "$@" ;;
    check) saves_cmd_check "$@" ;;
    keep) saves_cmd_keep "$@" ;;
    list) saves_cmd_list "$@" ;;
    restore) saves_cmd_restore "$@" ;;
    adopt) saves_cmd_adopt "$@" ;;
    sync) saves_cmd_sync "$@" ;;
    watch) saves_cmd_watch "$@" ;;
    states) saves_cmd_states "$@" ;;
    help | --help | -h | "") saves_usage ;;
    *)
      printf 'error: unknown saves command: %s\n\n' "$verb" >&2
      saves_usage >&2
      exit 1
      ;;
  esac
}

# A stray word used to replace the variant silently: the wrong environment answered.
saves_extra_word() {
  die "unexpected argument: $1 (saves commands take <id> [variant], or an env-… name)"
}

# A game id, or --all for every environment built here. A bare id is resolved
# through the catalog exactly as `play` does, so the two can never disagree
# about which environment a game belongs to. An environment that plays
# another's save set (savesOf) resolves to that one: the set is the unit.
saves_resolve() {
  local want="${1:-}" variant="${2:-}" self="${3:-}"
  [[ -z "$variant" || "$want" != env-* ]] ||
    die "$want already names an environment; drop \"$variant\", or give the game id: <id> $variant"
  [[ -z "$variant" || "$want" != "--all" ]] || saves_extra_word "$variant"
  if [[ -z "$want" || "$want" == "--all" ]]; then
    local name
    while IFS= read -r name; do
      [[ -f "$(env_saves_manifest "$name")" ]] && saves_owner "$name" && echo
    done < <(env_built_attrs) | awk 'NF && !seen[$0]++'
    return 0
  fi

  # An attribute names an environment directly. Anything else is a game, and is
  # looked up — which needs the catalog, and a network if it is not cached.
  local attr owner
  if [[ "$want" == env-* ]]; then
    validate_attr "$want"
    attr="$want"
    # Built, or the owner of a set something built here plays.
    saves_manifest "$attr" >/dev/null
  else
    manifest_cached || manifest_ensure
    local game
    game="$(manifest_find "$want")"
    attr="$(env_attr "$game" "$variant")"
    # Say it out loud: several games can share one environment, so "pushing
    # usa.zelda" would be a small lie about what is being moved.
    log "$want runs in $attr, which is what saves belong to"
  fi
  # The emulator's own files, its save states, are never another's.
  if [[ "$self" == self ]]; then
    printf '%s\n' "$attr"
    return 0
  fi
  owner="$(saves_owner "$attr")"
  [[ "$owner" == "$attr" ]] || log "$attr plays the saves of $owner"
  printf '%s\n' "$owner"
}

# Point at the GOTG service. The same api.json carries the artwork requests,
# so a machine set up for one is set up for both — which is the point of there
# being one service. Merged rather than written, for the same reason
# config_patch merges: setting up saves must not unconfigure anything else.
saves_cmd_setup() {
  local url="${1:-}"

  if [[ -n "$url" ]]; then
    [[ "$url" == http://* || "$url" == https://* ]] ||
      die "the service is an http(s) URL: $url"
    local token file
    file="$(saves_api_file)"
    token="$(prompt_secret "token for ${url%/}: ")"
    [[ -n "$token" ]] || die "a token is required — it is what keeps the service closed"

    mkdir -p "$GOTG_CONFIG_DIR"
    chmod 700 "$GOTG_CONFIG_DIR"
    json_merge_file "$file" \
      "$(jq -n --arg url "${url%/}" --arg token "$token" '{url: $url, token: $token}')" 600
  fi

  saves_have_remote ||
    die "no service configured. Point at one with:
       gotg saves setup https://gotg-api.example.net"

  # Prove it answers with this token rather than claiming it does. A 404 for
  # an environment nobody has pushed is the service working; store_meta dies
  # by itself on a refused token.
  log "checking the service…"
  local rc=0
  store_meta env-setup-probe >/dev/null || rc=$?
  ((rc == 2)) && die "could not reach the GOTG service at $(saves_api_url)"
  ((rc == 3)) && die "the GOTG service refused the token — it may be revoked or expired; run: gotg login"
  log "  reachable, and the token is accepted"
  log ""
  log "Ready. Try: gotg saves status --all"
}

# What each side has. Writes nothing, and works with no network — a machine that
# cannot reach the server should still be able to say what it is holding.
saves_cmd_status() {
  config_load
  local attrs=() rc=0 want="" variant="" arg resolved
  for arg in "$@"; do
    case "$arg" in
      --all) want="--all" ;;
      -*) die "unknown option: $arg (usage: gotg saves status [<id> [variant] | --all])" ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done
  # Outside a pipe, so a refusal stops here instead of reading as "nothing built".
  resolved="$(saves_resolve "$want" "$variant")" || exit 1
  [[ -z "$resolved" ]] || mapfile -t attrs <<<"$resolved"
  [[ ${#attrs[@]} -gt 0 ]] || {
    log "nothing is built here yet"
    return 0
  }

  local attr
  for attr in "${attrs[@]}"; do
    saves_status_one "$attr" || rc=1
  done
  return "$rc"
}

# A symlink in the way is a failure, so a script asking can tell.
saves_status_one() {
  saves_status_say "$1"
  [[ -z "$(saves_links "$1")" ]]
}

saves_status_say() {
  local attr="$1" tmp hash="" files=0 links=() nosave="" link
  tmp="$(saves_tmp)"
  mapfile -t links < <(saves_links "$attr")

  if saves_bundle "$attr" "$tmp/status.tar.zst" 2>/dev/null; then
    hash="$(saves_hash "$tmp/status.tar.zst")"
    files="$(saves_member_count "$attr")"
    saves_has_save "$attr" || nosave="$C_WARN, not one of them a save -- only settings$C_RESET"
  fi

  local base_gen base_hash pushed
  base_gen="$(saves_journal_get "$attr" base_generation)"
  base_hash="$(saves_journal_get "$attr" base_hash)"
  pushed="$(saves_journal_get "$attr" pushed_hash)"
  : "${base_gen:=0}"

  printf '%s%s%s\n' "$C_HEAD" "$attr" "$C_RESET"
  for link in "${links[@]}"; do
    printf '  %srefused%s %s is a symlink (-> %s); nothing behind it is pushed\n' \
      "$C_WARN" "$C_RESET" "$link" "$(readlink "$(env_state_dir "$attr")/$link" 2>/dev/null || echo '?')"
  done
  if [[ -z "$hash" ]]; then
    printf '  %slocal  %s no saves here yet\n' "$C_MUTED" "$C_RESET"
  else
    # Unpushed work is the one thing on this line that might need acting on,
    # so it is the one thing that is not the default colour.
    local changed=""
    if [[ "$hash" != "$pushed" && "$hash" != "$base_hash" ]]; then
      changed="$C_WARN, changed since the last sync$C_RESET"
    fi
    printf '  %slocal  %s %s file(s), %s, generation %s, on %s, updated %s%s\n' \
      "$C_MUTED" "$C_RESET" \
      "$files" "$(human_size "$(stat -c '%s' "$tmp/status.tar.zst")")" "$base_gen" \
      "$(device_name)" "$(saves_local_updated "$attr" || true)" "$changed$nosave"
  fi

  if ! saves_have_remote; then
    printf '  %sremote %s none configured — gotg saves setup <url>\n' "$C_MUTED" "$C_RESET"
    return 0
  fi

  # An unreachable service is a fact to report, not a failure: this command is
  # most useful precisely when something is wrong. The service tells "nothing
  # pushed" and "cannot ask" apart, so the report can too.
  local latest rc=0
  latest="$(store_meta "$attr" 2>/dev/null)" || rc=$?
  if ((rc == 1)); then
    printf '  %sremote %s nothing pushed yet\n' "$C_MUTED" "$C_RESET"
    return 0
  elif ((rc == 3)); then
    printf '  %sremote %s token refused — run: gotg login\n' "$C_MUTED" "$C_RESET"
    return 0
  elif ((rc != 0)); then
    printf '  %sremote %s unreachable\n' "$C_MUTED" "$C_RESET"
    return 0
  fi

  local rgen rdev rat rsize
  rgen="$(jq -r '.generation' <<<"$latest")"
  rdev="$(jq -r '.device // "?"' <<<"$latest")"
  rat="$(jq -r '.written_at // "?"' <<<"$latest")"
  rsize="$(jq -r '.size // 0' <<<"$latest")"
  printf '  %sremote %s generation %s from device %s, %s, %s\n' \
    "$C_MUTED" "$C_RESET" "$rgen" "$rdev" "$(human_size "$rsize")" "$rat"

  if [[ -n "$hash" && "$hash" == "$(jq -r '.hash' <<<"$latest")" ]]; then
    printf '  in step with the remote\n'
  elif ((rgen > base_gen)); then
    printf '  the remote has moved on since this machine last synced\n'
  fi
}

saves_cmd_push() {
  config_load
  local want="" variant="" force="no" arg
  for arg in "$@"; do
    case "$arg" in
      --force) force="force" ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done

  local attrs=()
  mapfile -t attrs < <(saves_resolve "$want" "$variant")
  [[ ${#attrs[@]} -gt 0 ]] || die "nothing to push — no environment is built here"

  saves_have_remote ||
    die "no remote configured. Point at one with: gotg saves setup <url>"

  local attr
  for attr in "${attrs[@]}"; do
    saves_push_one "$attr" "$force"
  done
}

saves_push_one() {
  local attr="$1" force="$2" rc=0
  saves_push_try "$attr" "$force" || rc=$?
  case "$rc" in
    0) log "$attr: pushed generation $SAVES_PUSH_GENERATION" ;;
    # store_save already said what went wrong, from inside the substitution.
    1) exit 1 ;;
    2) saves_divergence "$attr" "$SAVES_PUSH_HEAD" "$(saves_tmp)/push-$attr.tar.zst" ;;
    3) saves_say_nothing "$attr" ;;
    4) log "$attr: already up to date" ;;
    5) die "$SAVES_PUSH_LINKS" ;;
  esac
}

# The 409 body is the head this push lost to, which is everything a person
# needs to choose a side.
saves_divergence() {
  local attr="$1" head="$2" bundle="$3"
  local rgen rdev rat rsize base_gen
  rgen="$(jq -r '.generation' <<<"$head")"
  rdev="$(jq -r '.device // "?"' <<<"$head")"
  rat="$(jq -r '.written_at // "?"' <<<"$head")"
  rsize="$(jq -r '.size // 0' <<<"$head")"
  base_gen="$(saves_journal_get "$attr" base_generation)"
  : "${base_gen:=0}"

  die "$attr has moved on since this machine last synced.
     remote  on $rdev  updated $rat  generation $rgen  $(human_size "$rsize")
     here    on $(device_name)  updated $(saves_local_updated "$attr" || true)  changed since generation $base_gen  $(human_size "$(stat -c '%s' "$bundle")")
   Nothing was uploaded. Both sides are intact; choose one:
     Keep the remote's (what is here is archived first):  gotg saves keep <id> remote
     Keep this machine's (the remote's is kept too):      gotg saves keep <id> here
     Look before choosing:                                gotg saves check <id>"
}

saves_cmd_adopt() {
  local want="" variant="" apply="no" arg
  for arg in "$@"; do
    case "$arg" in
      --yes | -y) apply="yes" ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done

  local attrs=()
  mapfile -t attrs < <(saves_resolve "$want" "$variant")
  [[ ${#attrs[@]} -gt 0 ]] || die "nothing to adopt into — no environment is built here"

  local attr total=0 found declared
  for attr in "${attrs[@]}"; do
    log "$attr"
    declared="$(jq -r '.legacy | length' <<<"$(saves_manifest "$attr")")"
    if [[ "$declared" == "0" ]]; then
      # Distinct from "nothing to copy": this environment has not been told
      # where its emulator used to write, so it is not looking.
      log "  no older location declared for this environment — nothing to look at"
      continue
    fi
    found="$(saves_adopt "$attr" "$apply")"
    [[ "$found" == "0" ]] && log "  nothing left behind to copy"
    total=$((total + found))
  done

  log ""
  if [[ "$apply" == "yes" ]]; then
    log "copied $total file(s). The originals are untouched — delete them yourself once"
    log "you have started each game and seen its save."
  else
    log "$total file(s) would be copied. Nothing has been changed."
    log "Run it again with --yes to do it."
  fi
}

saves_cmd_pull() {
  config_load
  local want="" variant="" arg
  for arg in "$@"; do
    case "$arg" in
      --force) ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done

  local attrs=()
  mapfile -t attrs < <(saves_resolve "$want" "$variant")
  [[ ${#attrs[@]} -gt 0 ]] || die "nothing to pull into — no environment is built here"

  saves_have_remote ||
    die "no remote configured. Point at one with: gotg saves setup <url>"

  local attr
  for attr in "${attrs[@]}"; do
    saves_pull_one "$attr"
  done
}

saves_pull_one() {
  local attr="$1" tmp latest rc=0 links=()
  tmp="$(saves_tmp)"
  # Extracting would write through the link, into somewhere that is not this
  # environment's.
  mapfile -t links < <(saves_links "$attr")
  [[ ${#links[@]} -eq 0 ]] || die "$(saves_links_say "$attr" "${links[@]}" | sed 's/Nothing was pushed/Nothing was pulled/')"

  latest="$(store_meta "$attr")" || rc=$?
  if ((rc == 1)); then
    log "$attr: nothing has been pushed yet"
    return 0
  elif ((rc == 3)); then
    die "the GOTG service refused the token — it may be revoked or expired; run: gotg login"
  elif ((rc != 0)); then
    die "$attr: could not reach the GOTG service at $(saves_api_url)"
  fi

  local rhash rgen rsize
  rhash="$(jq -r '.hash' <<<"$latest")"
  rgen="$(jq -r '.generation' <<<"$latest")"
  rsize="$(jq -r '.size // 0' <<<"$latest")"

  local current=""
  if saves_bundle "$attr" "$tmp/current.tar.zst" 2>/dev/null; then
    current="$(saves_hash "$tmp/current.tar.zst")"
  fi
  # Or the files here are that generation as this machine bundles them: a
  # generation pushed from Windows (gotg.exe) holds the same files in
  # different bytes, so its hash never equals a bundle made here.
  if [[ "$current" == "$rhash" ]] ||
    [[ -n "$current" && "$current" == "$(saves_journal_get "$attr" pushed_hash)" &&
      "$rgen" == "$(saves_journal_get "$attr" base_generation)" ]]; then
    log "$attr: already has generation $rgen"
    saves_journal_set "$attr" "$(jq -nc --argjson g "$rgen" --arg h "$rhash" \
      '{base_generation: $g, base_hash: $h}')"
    return 0
  fi

  # A pull is the one operation that can overwrite local work, so what is here
  # is archived first.
  saves_snapshot "$attr"

  # The retrieve says which generation its bytes are — the head can have moved
  # since the meta was read, and the journal must record what actually arrived.
  # store_retrieve hands curl the size cap, so an oversized answer is refused
  # in flight rather than measured afterwards.
  log "$attr: fetching generation $rgen ($(human_size "$rsize"))"
  local got fetch_rc=0
  got="$(store_retrieve "$attr" "$tmp/pull.tar.zst")" || fetch_rc=$?
  ((fetch_rc == 3)) &&
    die "the GOTG service refused the token — it may be revoked or expired; run: gotg login"
  ((fetch_rc != 0)) &&
    die "$attr: could not download the bundle from $(saves_api_url)"
  read -r rgen rhash <<<"$got"

  saves_verify_bundle "$attr" "$tmp/pull.tar.zst" "$rhash"
  saves_extract "$attr" "$tmp/pull.tar.zst"

  # pushed_hash is what a bundle of these files hashes to *here*, so the next
  # push sees nothing new. The same as $rhash for a bundle this client made;
  # not for one from gotg.exe, whose archiver writes the same files in other
  # bytes -- recording $rhash would push that generation straight back.
  local here="$rhash"
  if saves_bundle "$attr" "$tmp/here.tar.zst" 2>/dev/null; then
    here="$(saves_hash "$tmp/here.tar.zst")"
  fi

  saves_journal_set "$attr" "$(jq -nc --argjson g "$rgen" --arg h "$rhash" --arg here "$here" --arg at "$(iso_now)" \
    --arg written "$(jq -r '.written_at // empty' <<<"$latest")" \
    '{base_generation: $g, base_hash: $h, pushed_hash: $here, pulled_at: $at, base_written_at: $written}')"
  log "$attr: now at generation $rgen"
}

# Where this machine and the service stand for one game, for a person -- or a
# screen -- choosing between two saves.
#
#   same           nothing to choose: the two are the same save
#   remote-newer   the service moved on and nothing here changed: a pull
#   here-newer     this machine changed and the service did not: a push
#   conflict       both moved on since they last agreed: somebody chooses
#   here-only      nothing pushed yet
#   remote-only    nothing here yet
#   offline        no service configured, or it could not be asked
#
# `here` and `remote` each say which machine the save is on and when it was
# last updated; the service's side names the machine that pushed it.
saves_cmd_check() {
  config_load
  local want="" variant="" json="no" arg
  for arg in "$@"; do
    case "$arg" in
      --json) json="yes" ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done
  [[ -n "$want" ]] || die "which game? usage: gotg saves check <id> [variant] [--json]"

  local attrs=() attr
  mapfile -t attrs < <(saves_resolve "$want" "$variant")
  for attr in "${attrs[@]}"; do
    if [[ "$json" == "yes" ]]; then
      saves_check_one "$attr"
    else
      saves_check_say "$(saves_check_one "$attr")"
    fi
  done
}

saves_check_one() {
  local attr="$1" tmp hash="" files=0 size=0 links saved="no"
  tmp="$(saves_tmp)"
  links="$(saves_links "$attr" | jq -Rsc 'split("\n") | map(select(. != ""))')"
  if saves_bundle "$attr" "$tmp/check.tar.zst" 2>/dev/null; then
    hash="$(saves_hash "$tmp/check.tar.zst")"
    files="$(saves_member_count "$attr")"
    size="$(stat -c '%s' "$tmp/check.tar.zst")"
    saves_has_save "$attr" && saved="yes"
  fi
  local base_gen base_hash pushed changed="no"
  base_gen="$(saves_journal_get "$attr" base_generation)"
  base_hash="$(saves_journal_get "$attr" base_hash)"
  pushed="$(saves_journal_get "$attr" pushed_hash)"
  : "${base_gen:=0}"
  [[ -n "$hash" && "$hash" != "$base_hash" && "$hash" != "$pushed" ]] && changed="yes"

  local here
  here="$(jq -nc --arg device "$(device_name)" --arg updated "$(saves_local_updated "$attr" || true)" \
    --argjson generation "$base_gen" --argjson files "$files" --argjson size "$size" \
    --arg changed "$changed" --arg hash "$hash" --argjson links "$links" --arg saved "$saved" \
    '{device: $device, updated: $updated, generation: $generation, files: $files,
      size: $size, changed: ($changed == "yes"), present: ($hash != ""),
      saves: ($saved == "yes"), links: $links}')"

  local latest rc=0 state remote="null"
  if ! saves_have_remote; then
    state="offline"
  else
    latest="$(store_meta "$attr" 2>/dev/null)" || rc=$?
    if ((rc == 1)); then
      state="$([[ -n "$hash" ]] && echo here-only || echo same)"
    elif ((rc != 0)); then
      state="offline"
    else
      local rgen rhash
      rgen="$(jq -r '.generation' <<<"$latest")"
      rhash="$(jq -r '.hash' <<<"$latest")"
      remote="$(jq -c '{device: (.device // ""), updated: (.written_at // ""),
        generation: .generation, size: (.size // 0)}' <<<"$latest")"
      if [[ -z "$hash" ]]; then
        state="remote-only"
      elif [[ "$hash" == "$rhash" ]]; then
        state="same"
      elif ((rgen > base_gen)) && [[ "$changed" == "yes" ]]; then
        state="conflict"
      elif ((rgen > base_gen)); then
        state="remote-newer"
      elif [[ "$changed" == "yes" ]]; then
        state="here-newer"
      else
        state="same"
      fi
    fi
  fi
  jq -nc --arg attr "$attr" --arg state "$state" --argjson here "$here" --argjson remote "$remote" \
    '{attr: $attr, state: $state, here: $here, remote: $remote}'
}

saves_check_say() {
  local c="$1"
  printf '%s%s%s  %s\n' "$C_HEAD" "$(jq -r .attr <<<"$c")" "$C_RESET" "$(jq -r .state <<<"$c")"
  jq -r '"  here    on \(.here.device)  updated \(if .here.updated == "" then "never" else .here.updated end)" +
    (if .here.changed then "  (changed since the last sync)" else "" end)' <<<"$c"
  jq -r '.here.links[] | "  refused  \(.) is a symlink; nothing behind it is pushed"' <<<"$c"
  jq -r 'if .here.present and (.here.saves | not) then "  here    only settings, not one save" else empty end' <<<"$c"
  jq -r 'if .remote == null then "  remote  nothing to compare with"
    else "  remote  on \(if .remote.device == "" then "?" else .remote.device end)  updated \(.remote.updated)  generation \(.remote.generation)" end' <<<"$c"
}

# Settle it: keep this machine's saves, or the service's.
saves_cmd_keep() {
  config_load
  local want="" variant="" side="" arg
  for arg in "$@"; do
    case "$arg" in
      here | remote) side="$arg" ;;
      *) if [[ -z "$want" ]]; then want="$arg"; elif [[ -z "$variant" ]]; then variant="$arg"; else saves_extra_word "$arg"; fi ;;
    esac
  done
  [[ -n "$want" && -n "$side" ]] || die "usage: gotg saves keep <id> [variant] here|remote"
  saves_have_remote || die "no remote configured. Point at one with: gotg saves setup <url>"

  local attrs=() attr
  mapfile -t attrs < <(saves_resolve "$want" "$variant")
  for attr in "${attrs[@]}"; do
    if [[ "$side" == "here" ]]; then
      # The service's generation is not lost: it waits for retention.
      saves_push_one "$attr" force
    else
      # What is here is archived before anything is written over it.
      saves_pull_one "$attr"
    fi
  done
}
