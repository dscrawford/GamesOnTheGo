# shellcheck shell=bash
# `gotg steam` — putting a game in Steam without the file picker.
#
# `install` writes a launcher and tells you to add it by hand: Games → Add a
# Non-Steam Game → Browse, change the filter to All Files, find the script,
# rename the entry. That is six steps to run one command, and it has to be
# repeated per variant.
#
# Steam keeps its non-Steam games in a binary shortcuts.vdf, so the file itself
# is handled by client/steam/shortcuts.py. What is here is everything around it:
# which game, which launcher, which Steam account, and the one rule that makes
# the difference between working and silently doing nothing —
#
#   STEAM REWRITES THAT FILE WHEN IT EXITS. Anything written while it is running
#   is discarded without a word — which is the whole reason this is a command
#   and not a line in the README.
#
# That rule cannot be worked around, only waited out: Steam holds the shortcut
# list in memory and hands its own copy back on the way out, so an edit made
# underneath it is not racing, it is being overwritten later by design. The one
# route that does work while Steam runs is Steam's own API, which needs the
# client started with CEF debugging on — not something to require of somebody
# who just wants a game in their library.
#
# So a change asked for while Steam is up is *queued* rather than refused or
# quietly thrown away, and applied the moment Steam is gone. The command
# succeeds either way; what differs is when the file is touched.

steam_usage() {
  cat <<'EOF'
usage: gotg steam <command> [args]

  picker                 put GOTG itself in Steam, to pick a game from a sofa
  add <id> [variant]     put it in Steam, writing the launcher if needed
  remove <id> [variant]  take it out again; `remove picker` takes GOTG out
  sync                   add every installed game Steam lacks, and take out
                         the games gotg put there that are no longer installed
  art <id> [variant]     fetch its artwork again, --force to replace
                         --from <file|url> to choose the picture yourself
                         `art picker` puts GOTG's own artwork back
  list                   every non-Steam game Steam knows about
  pending                what is waiting for Steam to close, if anything

Steam rewrites its shortcut file when it exits, so a change made while it is
running would be thrown away. Asked for anyway, it is queued and applied the
next time one of these commands runs with Steam closed.

Steam reads that file once, at startup: restart Steam for a change to show up
in your library.
EOF
}

cmd_steam() {
  local verb="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  # Before anything else, because the whole point of the queue is that it
  # empties itself at the first moment it can, rather than waiting to be
  # remembered. Help is exempt: reading the usage is not a reason to write to
  # Steam's file.
  case "$verb" in
    help | --help | -h | "") : ;;
    *) steam_flush ;;
  esac

  case "$verb" in
    picker) steam_picker "$@" ;;
    add) steam_add "$@" ;;
    remove | rm) steam_remove "$@" ;;
    sync) steam_sync "$@" ;;
    art | artwork) steam_art "$@" ;;
    list | ls) steam_list "$@" ;;
    pending | queue) steam_pending "$@" ;;
    help | --help | -h | "") steam_usage ;;
    *)
      printf 'error: unknown steam command: %s\n\n' "$verb" >&2
      steam_usage >&2
      exit 1
      ;;
  esac
}

# Steam's per-account directory. Flatpak and the native package put it in
# different places, and an account that has never had a non-Steam game has no
# shortcuts.vdf yet — which is a file to create, not an error.
steam_shortcuts_file() {
  # Overridable so the tests can point at a file of their own rather than at a
  # real Steam library.
  if [[ -n "${GOTG_STEAM_SHORTCUTS:-}" ]]; then
    printf '%s' "$GOTG_STEAM_SHORTCUTS"
    return 0
  fi

  local root candidates=(
    "$HOME/.local/share/Steam"
    "$HOME/.steam/steam"
    "$HOME/.var/app/com.valvesoftware.Steam/data/Steam"
  )
  for root in "${candidates[@]}"; do
    [[ -d "$root/userdata" ]] || continue
    local user users=()
    for user in "$root"/userdata/*/; do
      [[ -d "$user" ]] || continue
      [[ "$(basename "$user")" == "0" ]] && continue
      users+=("$user")
    done
    ((${#users[@]} > 0)) || continue
    if ((${#users[@]} > 1)); then
      warn "several Steam accounts here; using $(basename "${users[0]}")"
    fi
    printf '%sconfig/shortcuts.vdf' "${users[0]}"
    return 0
  done
  die "no Steam account found. Looked in ${candidates[*]}"
}

# Is Steam up, and therefore holding the shortcut file hostage?
#
# The question only matters for Steam's own file. Pointed at another one — which
# is what GOTG_STEAM_SHORTCUTS is for — there is nothing for Steam to overwrite,
# so whether it is running stops mattering. GOTG_STEAM_RUNNING answers for both,
# which is how the queue is tested without a Steam to start.
steam_running() {
  case "${GOTG_STEAM_RUNNING:-}" in
    1) return 0 ;;
    0) return 1 ;;
  esac
  [[ -z "${GOTG_STEAM_SHORTCUTS:-}" ]] || return 1
  pgrep -x steam >/dev/null 2>&1
}

steam_pending_file() {
  printf '%s' "${GOTG_STEAM_PENDING_FILE:-$GOTG_STATE_DIR/steam-pending.json}"
}

# Remember a change Steam is currently in no position to accept.
#
# Keyed on the game, the variant *and* the operation, rather than appended
# blindly: asking for the same thing twice is one entry. Keyed on the operation
# too because the first version was not, and `steam art X` behind a queued
# `steam add X` replaced it — so the add never happened and the art then failed
# for a game that was not in Steam. Two different things to do to one entry are
# two entries, in the order they were asked for.
#
# The exception is a remove, which cancels an add or an artwork fetch that has
# not happened yet: changing your mind should not leave the queue adding a game
# in order to take it straight back out.
steam_queue() {
  local file
  file="$(steam_pending_file)"
  with_lock "$file.lock" 10 "another gotg is writing the Steam queue; try again" _steam_queue_add "$@"
}

# The write itself, under steam_queue's lock: the queue is a file rewritten in
# place and two runs can want it at once -- the picker adds one game per press,
# and a person with two terminals is not doing anything strange. The same flock
# the download and firmware caches use, on a lock file of its own so that the
# losing run waits rather than writing over the winner.
_steam_queue_add() {
  local op="$1" want="$2" variant="${3:-}" file tmp
  file="$(steam_pending_file)"
  [[ -f "$file" ]] || printf '[]\n' >"$file"
  tmp="$(mktemp "$file.XXXXXX")"
  if jq --arg op "$op" --arg id "$want" --arg variant "$variant" \
    'def mine: .id == $id and .variant == $variant;
     [ .[] | select((mine | not) or ($op != "remove" and .op != $op)) ]
     + [ { op: $op, id: $id, variant: $variant } ]' \
    "$file" >"$tmp"; then
    mv "$tmp" "$file"
  else
    # Loudly, because the whole promise of queueing is that the change is not
    # lost. A pending file that has stopped being JSON — hand-edited, or a
    # machine that went down mid-write — would otherwise take every change from
    # here on while printing the same reassuring paragraph about it waiting.
    rm -f "$tmp"
    die "could not record this in $file — it is no longer readable as JSON.
     Look at it, or remove it and ask again: rm $file"
  fi
}

# Take the rows out of the queue, under steam_flush's lock: _steam_flush_claim
# <file> <array-name> fills the caller's array, and drops the file once the
# catalog is known to be there.
#
# Claimed under the lock so that two runs cannot both take the same rows and
# apply everything twice. Only objects: a file that has stopped being a list
# of records would otherwise reach the reads below as a bare number and take
# the whole command down with a jq error.
_steam_flush_claim() {
  local file="$1"
  local -n out="$2"
  mapfile -t out < <(
    jq -c '.[]? | select(type == "object" and (.op | type) == "string")' \
      "$file" 2>/dev/null
  )
  if ((${#out[@]} == 0)); then
    # The file existed and was not empty, so something was in it and is now
    # going in the bin. Said out loud: a change nobody can see disappearing is
    # the failure this whole queue exists to avoid.
    warn "the Steam queue in $file held nothing readable; discarding it"
    rm -f "$file"
    return 0
  fi

  # Before the file is dropped, not after: manifest_ensure dies when there is no
  # catalog cached and no network to fetch one, and a queue deleted on the way
  # into that death is three changes the person made and will never see again.
  manifest_ensure
  rm -f "$file"
}

# Apply everything that was waiting, now that Steam is not.
#
# The queue is cleared before the work rather than after: a change that fails —
# a game since uninstalled, a mod since disabled — has said so once, and a queue
# that retries it forever would say it at the start of every command from here
# on.
#
# Each runs in a subshell so one bad entry does not abort the rest, and each is
# *checked* before it runs. A subshell on the left of `||` has errexit switched
# off for the whole of it, and `set -e` inside does not bring it back — measured,
# not assumed. Without the check, a queued add whose game had gone walked past
# the death of `manifest_find` — which dies inside a command substitution,
# killing only that — and failed again further down, saying something else.
steam_flush() {
  local file rows=() row op id variant code
  file="$(steam_pending_file)"
  [[ -s "$file" ]] || return 0
  ! steam_running || return 0

  with_lock "$file.lock" 10 "another gotg is writing the Steam queue; try again" _steam_flush_claim "$file" rows
  ((${#rows[@]} > 0)) || return 0

  log "Steam is closed; applying $(steam_count "${#rows[@]}") that waited for it."
  for row in "${rows[@]}"; do
    # One jq for the three fields, not three: the row is a few dozen bytes and
    # the cost is entirely in spawning. Ordered so that no empty field can come
    # first — a tab is IFS whitespace, so `read` would skip a leading empty one
    # and shift every value left, and `op` is the one field that is never empty.
    IFS=$'\t' read -r op id variant < <(
      jq -r '[.op, .id, (.variant // "")] | @tsv' <<<"$row"
    )

    # The whole library, against what is installed when Steam has closed.
    if [[ "$op" == sync ]]; then
      # Not `(…) || warn`: tested that way, the subshell ignores set -e (above).
      set +e
      (
        set -e
        steam_sync
      )
      code=$?
      ((code == 0)) || warn "queued Steam sync failed"
      set -e
      continue
    fi

    # GOTG's own entry, which no catalog id names.
    if [[ "$op" == picker || "$id" == picker ]]; then
      case "$op" in
        picker) (steam_picker) || warn "queued picker shortcut failed" ;;
        remove) (steam_remove picker) || warn "queued remove of the picker failed" ;;
        art) (steam_picker_art) || warn "queued art for the picker failed" ;;
      esac
      continue
    fi

    if ! (manifest_find "$id" >/dev/null 2>&1); then
      warn "queued $(printable "$op") of $(printable "$id"): not in the catalog any more, so it was dropped"
      continue
    fi

    # Each of these asks whether Steam is running again, which this function has
    # already answered — and that is worth the pgrep: Steam starting *during* a
    # long flush puts the entries still to come back in the queue rather than
    # writing them into a file that is about to be overwritten.
    case "$op" in
      add) (steam_add "$id" ${variant:+"$variant"}) || warn "queued add of $id failed" ;;
      remove) (steam_remove "$id" ${variant:+"$variant"}) || warn "queued remove of $id failed" ;;
      art) (steam_art "$id" ${variant:+"$variant"}) || warn "queued art for $id failed" ;;
    esac
  done
}

steam_count() { [[ "$1" == 1 ]] && printf '1 change' || printf '%s changes' "$1"; }

# `add` gets this from env_attr, which also insists the file exists — but a
# variant being removed may have had its environment deleted already, and one
# having artwork fetched need not have been built. Both still turn into a
# launcher path, and the queue now writes such a value down and reads it back
# later, so it is checked against the same rule env.sh uses.
steam_variant_ok() {
  local variant="${1:-}"
  [[ -z "$variant" ]] || [[ "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]] ||
    die "invalid variant name: $(printable "$variant")"
}

# What a command should do when Steam is up: remember it, say so, and stop.
# Returns 0 when it queued — the caller is done — and 1 when there is nothing in
# the way and the real work should go ahead.
steam_defer() {
  local op="$1" want="$2" variant="${3:-}"
  steam_running || return 1
  steam_queue "$op" "$want" "$variant"
  log "Steam is running, so this is waiting for it."
  log ""
  log "It rewrites its shortcut file when it exits, so writing now would be"
  log "undone the moment you close it. Close Steam and run any gotg steam"
  log "command — the queue is applied first. Then start Steam: it reads that"
  log "file once, at startup, so it has to be restarted to see the change."
  return 0
}

# What is waiting, for somebody who wants to know rather than guess.
steam_pending() {
  local file line
  file="$(steam_pending_file)"
  if [[ ! -s "$file" ]] || [[ "$(jq -r 'length' "$file" 2>/dev/null)" == "0" ]]; then
    log "nothing is waiting for Steam."
    return 0
  fi
  # Through printable, like every other string this did not choose: jq -r
  # decodes \u001b, and a pending file is a file somebody can edit.
  while IFS= read -r line; do
    printable "$line"
  done < <(
    jq -r '.[]? | select(type == "object")
           | "  \(.op)  \(.id)\(if (.variant // "") == "" then "" else " " + .variant end)"' \
      "$file" 2>/dev/null
  )
  log ""
  log "Applied when Steam is closed and any gotg steam command runs."
}

# Invoked through python rather than by its shebang: /usr/bin/env does not
# exist in a nix build sandbox, so `#!/usr/bin/env python3` fails there — which
# is exactly where the tests run. The python on PATH is the package's own, with
# the vdf module in it.
steam_helper() {
  python3 "${GOTG_STEAM_HELPER:-$GOTG_ROOT/steam/shortcuts.py}" "$@"
}

steam_localconfig_helper() {
  python3 "${GOTG_STEAM_LOCALCONFIG_HELPER:-$GOTG_ROOT/steam/localconfig.py}" "$@"
}

# Steam's per-game settings, beside the shortcuts: Steam Input among them.
steam_localconfig_file() {
  printf '%s' "${GOTG_STEAM_LOCALCONFIG:-$(dirname "$(steam_shortcuts_file)")/localconfig.vdf}"
}

# Whether gotg turns Steam Input off for its shortcuts here. Not on a Deck:
# there Steam Input is how the built-in controls reach anything until
# danstick seats them, and that is unchecked with it off. GOTG_STEAM_INPUT=keep
# leaves Steam's setting alone anywhere.
steam_input_managed() {
  [[ "${GOTG_STEAM_INPUT:-off}" != keep ]] && [[ "$(logs_machine)" != deck ]]
}

# <off|forget> [--dry-run] <appid>...: Steam Input for gotg's shortcuts, with
# Steam closed. Steam's virtual pad (28de:11ff) carries the shortcut's
# controller config, so a game would read it beside danstick's clone. Turning
# it off does not take the pad away (exec hides it); it stops Steam driving it.
# Prints how many entries it changed (or would change).
steam_input() {
  local op="$1" dry=()
  shift
  [[ "${1:-}" != --dry-run ]] || {
    dry=(--dry-run)
    shift
  }
  local id ids=()
  for id in "$@"; do
    [[ -z "$id" ]] || ids+=("$id")
  done
  ((${#ids[@]})) || { printf 0; return 0; }
  [[ "$op" == forget ]] || steam_input_managed || { printf 0; return 0; }
  local said
  said="$(steam_localconfig_helper --file "$(steam_localconfig_file)" ${dry[@]+"${dry[@]}"} "$op" "${ids[@]}")" || {
    warn "could not change Steam Input in $(steam_localconfig_file)"
    printf 0
    return 0
  }
  jq -r '[.apps[] | select(. == "set" or . == "forgot")] | length' <<<"$said"
}

steam_artwork_helper() {
  python3 "${GOTG_STEAM_ARTWORK:-$GOTG_ROOT/steam/artwork.py}" "$@"
}

# Where Steam keeps a non-Steam game's pictures: beside the shortcuts, keyed by
# the appid the shortcut carries.
steam_grid_dir() { printf '%s/grid' "$(dirname "$(steam_shortcuts_file)")"; }

# What the Steam entry is called, which also feeds the artwork search. A
# variant environment may carry its own title in its built manifest —
# "Majora's Mask (rando)" — read off the GC root like everything else on this
# path, never a nix evaluation. Without one, the catalog title.
#
# A mod always ends up named "<game> (<mod>)". Environments write their titles
# that way, and this puts the parentheses on whatever forgot to: a Steam
# library sorts by name, so the whole point is that a game's mods sit next to
# it and say which mod they are. Without the guarantee here that convention
# holds only until the next environment somebody adds.
steam_display_name() {
  local game="$1" variant="${2:-}" name
  name="$(sanitize_title "$(manifest_field "$game" title)")"
  # The plain build beside the game's own entry, which asks: "(native)", "(emulate)".
  if [[ "$variant" == plain ]]; then
    printf '%s (%s)' "$name" "$(builds_label "$game" plain)"
    return 0
  fi
  if [[ -z "$variant" ]] && steam_asks "$game"; then
    printf '%s' "$name"
    return 0
  fi
  if [[ -z "$variant" ]]; then
    # The picker's word for a plain build that is a port, not an emulator.
    local attr
    attr="$(env_attr "$game" 2>/dev/null)" || attr=""
    if [[ -n "$attr" && -e "$(env_root "$attr")/share/gotg/native-port" ]]; then
      name+=" (native)"
    fi
    printf '%s' "$name"
    return 0
  fi
  local root title=""
  root="$(env_root "$(env_attr "$game" "$variant")")"
  if [[ -f "$root/share/gotg/saves.json" ]]; then
    title="$(jq -r '.title // empty' "$root/share/gotg/saves.json")"
  fi
  [[ -n "$title" ]] && name="$(sanitize_title "$title")"
  # Already named for this mod — "(rando)" — is left alone, so a title that
  # says it in its own words does not end up saying it twice.
  # Case aside: Darner's own title says "(Darner)".
  case "${name,,}" in
    *"(${variant,,})"*) printf '%s' "$name" ;;
    *) printf '%s (%s)' "$name" "$variant" ;;
  esac
}


# The fetched icon's path: grid art is keyed on the unsigned 32-bit appid,
# whichever way the shortcut spelled it. The vdf is another tool's to write
# too, so what came out of it is validated before bash arithmetic sees it.
steam_icon_path() {
  local appid
  appid="$(steam_unsigned "$1")"
  [[ -z "$appid" ]] || printf '%s/%s_icon.ico' "$(steam_grid_dir)" "$appid"
}

steam_unsigned() {
  local appid="$1"
  [[ "$appid" =~ ^-?[0-9]+$ ]] || return 0
  ((appid < 0)) && appid=$((appid + 4294967296))
  printf '%s' "$appid"
}

# Point the shortcut's own icon field at the fetched icon. Grid art Steam
# finds by filename; the list icon it reads only off the shortcut — so a
# downloaded _icon.ico does nothing until this runs. Best-effort throughout:
# the vdf write needs Steam closed, and artwork must never take the shortcut
# with it. set-icon rather than add, because add recomputes appid and AppName
# — a rename made inside Steam, or the random appid of an entry Steam itself
# created, must survive having a picture attached.
steam_attach_icon() {
  local launcher="$1" icon="$2"
  [[ -n "$icon" && -f "$icon" ]] || return 0

  local current
  current="$(steam_helper --file "$(steam_shortcuts_file)" list |
    jq -r --arg e "$launcher" '.[] | select(.exe == $e) | .icon')" || {
    warn "could not read the shortcut list — the icon stays unattached"
    return 0
  }
  [[ "$current" != "$icon" ]] || return 0

  if [[ -z "${GOTG_STEAM_SHORTCUTS:-}" ]] && pgrep -x steam >/dev/null 2>&1; then
    log "the icon is fetched but Steam is running — close it and rerun to attach it"
    return 0
  fi
  steam_helper --file "$(steam_shortcuts_file)" set-icon \
    --exe "$launcher" --icon "$icon" >/dev/null ||
    warn "could not attach the icon to the shortcut"
}

# The SteamGridDB key. Its own file, like the controller order: it is a
# credential, but not the server password, and it is the one part of this that
# cannot be automated — an unauthenticated request to their API is a 401.
steam_api_key() {
  local file="${GOTG_STEAMGRIDDB_KEY_FILE:-$GOTG_CONFIG_DIR/steamgriddb.json}"
  [[ -f "$file" ]] || return 0
  jq -r '.api_key // empty' "$file" 2>/dev/null || true
}

# The cluster proxy, if this machine has been pointed at one.
#
# It holds the real keys and swaps them in, so a client configured this way
# needs no SteamGridDB key of its own — which is the whole reason it exists.
# One token for our own service beats a key for somebody else's on every laptop
# and Steam Deck, and rotating it is one kubectl command rather than a tour of
# the house.
steam_api_file() { printf '%s' "${GOTG_API_FILE:-$GOTG_CONFIG_DIR/api.json}"; }
steam_api_field() {
  local file
  file="$(steam_api_file)"
  [[ -f "$file" ]] || return 1
  jq -re --arg f "$1" '.[$f] // empty' "$file" 2>/dev/null
}

# It holds a bearer token for a service on the public internet, so it is checked
# the same way the server credentials are — a token anyone on the machine can
# read is a token anyone on the machine can spend.
#
# Called here rather than from steam_api_field, which is only ever run inside a
# command substitution: a die in there ends the subshell and nothing else, so
# the refusal was swallowed by the caller and the token read anyway. The check
# has to happen where it can actually stop the command.
steam_check_api_perms() {
  local file
  file="$(steam_api_file)"
  [[ ! -f "$file" ]] || config_check_perms "$file"
}

# Which SteamGridDB the artwork helper is pointed at, as ART_BASE (its
# --base-url/--api-key arguments) and ART_SAY_KEY ("yes" when no key was found
# anywhere and the news is worth printing). Separate because it is a choice
# among four sources -- an explicit override, the cluster proxy by this
# machine's own token, a key of its own, none -- and the fetch is not.
_steam_art_source() {
  local proxy="" proxy_token="" key
  ART_BASE=() ART_SAY_KEY="no"
  proxy="$(steam_api_field url)" || proxy=""
  proxy_token="$(steam_api_field token)" || proxy_token=""

  if [[ -n "${GOTG_STEAMGRIDDB_URL:-}" ]]; then
    # An explicit override wins over everything, including the proxy.
    ART_BASE=(--base-url "$GOTG_STEAMGRIDDB_URL")
    key="$(steam_api_key)"
    [[ -z "$key" ]] || ART_BASE+=(--api-key "$key")
    [[ -n "$key" ]] || ART_SAY_KEY="yes"
  elif [[ -n "$proxy" && -n "$proxy_token" ]]; then
    # The client sends its own token; the proxy swaps in the real key. Nothing
    # about the helper changes — it is the same API under a prefix.
    ART_BASE=(--base-url "$proxy/steamgriddb" --api-key "$proxy_token")
  else
    key="$(steam_api_key)"
    if [[ -n "$key" ]]; then
      ART_BASE=(--api-key "$key")
    else
      ART_SAY_KEY="yes"
    fi
  fi
}

# Best-effort by design: a shortcut with no picture is a working shortcut.
#
# Two sources. SteamGridDB is better when it has the game, but needs a key;
# libretro-thumbnails needs nothing and is keyed by No-Intro names, so it runs
# whether or not there is a key and fills whatever the first source left. That
# is why a missing key is a note rather than a reason to stop.
steam_fetch_artwork() {
  local name="$1" appid="$2" game="$3"
  shift 3

  # Overridable so the tests can point at a stand-in rather than the real
  # service, the same seam GOTG_STEAM_SHORTCUTS provides for Steam's own file.
  local lr=()
  [[ -z "${GOTG_LIBRETRO_URL:-}" ]] || lr=(--libretro-url "$GOTG_LIBRETRO_URL")

  steam_check_api_perms
  _steam_art_source

  # A mod's own title leads the search; the game it is a mod of stands
  # behind it, and is always what libretro is asked for.
  local fallback=()
  local base_title
  base_title="$(sanitize_title "$(manifest_field "$game" title)")"
  [[ "$name" == "$base_title" ]] || fallback=(--fallback-name "$base_title")

  local result rc=0
  result="$(steam_artwork_helper --grid-dir "$(steam_grid_dir)" \
    --appid "$appid" --name "$name" "${fallback[@]}" \
    --id "$(manifest_field "$game" id)" \
    --platform "$(manifest_field "$game" platform)" \
    --playlists "$GOTG_DATA/libretro-playlists.json" \
    --cache-dir "$GOTG_STATE_DIR/libretro" \
    "${ART_BASE[@]}" "${lr[@]}" "$@")" || rc=$?

  # A picture named by hand is the one case that is not best-effort: somebody
  # typed a path, so a path that cannot be used is an error rather than a
  # warning to read past.
  local problem
  problem="$(jq -r '.error // empty' <<<"$result" 2>/dev/null || true)"
  [[ -z "$problem" ]] || die "$problem"
  ((rc == 0)) || {
    warn "artwork fetch failed; the shortcut is fine"
    return 0
  }

  _steam_art_report "$result"
}

# The news about a fetch, from the helper's JSON ($1): what was written, how
# many files came from where, or why there were none. Said once, at the end,
# are the ways to get a SteamGridDB key -- and only when ART_SAY_KEY is "yes",
# since only then would it have made a difference.
_steam_art_report() {
  local result="$1"
  local wrote
  wrote="$(jq -r '.wrote // empty' <<<"$result")"
  if [[ -n "$wrote" ]]; then
    log "artwork: $wrote, from $(jq -r '.source' <<<"$result")"
    return 0
  fi

  local got lr_got kept
  got="$(jq -r '.downloaded | length' <<<"$result")"
  lr_got="$(jq -r '.libretro.downloaded | length' <<<"$result")"
  # Counted, because "everything is already there" and "neither source had
  # anything" both download nothing and are not the same news.
  kept="$(jq -r '(.kept | length) + (.libretro.kept | length)' <<<"$result")"

  if ((got == 0 && lr_got == 0 && kept == 0)); then
    warn "no artwork: $(jq -r '[.skipped, .libretro.skipped] | map(select(.)) | join("; ")' <<<"$result")"
  else
    log "artwork: $((got + lr_got)) file(s)$(jq -r 'if .game then " for \(.game)" else "" end' <<<"$result")"
    ((lr_got == 0)) || log "  $lr_got from libretro-thumbnails"
  fi

  # Said once, at the end, and only when it would have made a difference.
  if [[ "$ART_SAY_KEY" == "yes" ]]; then
    log ""
    log "No SteamGridDB key. libretro-thumbnails needs none and was used instead;"
    log "for Switch games, which it has none of, either point at the cluster"
    log "proxy, which holds the key for every machine:"
    log "  echo '{\"url\": \"https://gotg.dcraw.net\", \"token\": \"...\"}' > $(steam_api_file)"
    log "or give this machine its own key:"
    log "  https://www.steamgriddb.com/profile/preferences/api"
    log "  echo '{\"api_key\": \"...\"}' > $GOTG_CONFIG_DIR/steamgriddb.json"
    log "  gotg steam art <id> --force"
  fi
}

steam_art() {
  local want="${1:-}" variant="" opts=()
  if [[ "$want" == picker ]]; then
    shift
    steam_picker_art "$@"
    return
  fi
  [[ -n "$want" ]] || die "usage: gotg steam art <id> [variant] [--force] [--from <file|url> [--as tile|capsule|hero|logo|icon]]"
  shift
  if [[ $# -gt 0 && "$1" != -* ]]; then
    variant="$1"
    shift
  fi
  # Passed through rather than enumerated: --from and --as belong to the
  # helper, which is where their meaning and their error messages live.
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --force)
        opts+=(--force)
        shift
        ;;
      --from | --as)
        [[ -n "${2:-}" ]] || die "$1 needs a value"
        opts+=("$1" "$2")
        shift 2
        ;;
      *) die "unknown option for steam art: $1" ;;
    esac
  done

  manifest_ensure
  steam_variant_ok "$variant"

  local game launcher name appid
  game="$(manifest_find "$want")"
  variant="$(game_variant "$game" "$variant")"

  # Queued after the game is resolved, so a name that is not one is answered
  # here rather than minutes later — and never when a picture was named, since
  # the queue remembers the game and the variant and nothing else. Coming back
  # to fetch whatever the internet offers, when somebody asked for the file in
  # their pictures folder, is worse than saying no.
  if steam_running && ((${#opts[@]} > 0)); then
    die "artwork chosen by hand cannot wait for Steam: it would come back as
     whatever the search finds. Close Steam and run this again."
  fi
  ! steam_defer art "$want" "$variant" || return 0

  launcher="$(launcher_path "$game" "$variant")"
  name="$(steam_display_name "$game" "$variant")"

  # The id Steam files artwork under is the one on the shortcut, so it is read
  # back rather than recomputed — if the two ever disagree, the shortcut wins.
  appid="$(steam_helper --file "$(steam_shortcuts_file)" list |
    jq -r --arg e "$launcher" '.[] | select(.exe == $e) | .appid')"
  [[ -n "$appid" ]] || die "$name is not in Steam yet — run: gotg steam add $want${variant:+ $variant}"

  steam_fetch_artwork "$name" "$appid" "$game" "${opts[@]}"
  steam_attach_icon "$launcher" "$(steam_icon_path "$appid")"
}

# The picker, as a Steam entry, so Game Mode can reach it.
#
# A launcher script rather than the binary itself: on a Deck the picker comes
# from a nix profile, and the store path changes on every upgrade. Steam
# remembers the path it was given -- it is half of how an entry is identified --
# so a shortcut pointing into the store would stop working at the next
# `gotg sync`, in Game Mode, where there is nothing to read the error.
steam_picker() {
  local name="${GOTG_PICKER_NAME:-Games On The Go}"
  local launcher
  launcher="$(steam_picker_launcher)"

  # Overridable like every other tool this shells out to: a test needs to be
  # able to say there is no picker on a machine that has one.
  local picker="${GOTG_PICKER:-}"
  # The root sync keeps current, before whatever PATH has: PATH is the
  # shell's, and the shell that started Steam may be a day older than the
  # one typing this.
  if [[ -z "$picker" && -x "$GOTG_UI_ROOT/bin/gotg-ui" ]]; then
    picker="$GOTG_UI_ROOT/bin/gotg-ui"
  fi
  if [[ -z "$picker" ]]; then
    picker="$(command -v gotg-ui 2>/dev/null)" || picker=""
  fi
  [[ -x "$picker" ]] ||
    die "no gotg-ui here. Build the picker first: gotg update"

  # The launcher is written whether Steam is open or not. It is our file,
  # read fresh each time the entry is pressed, and only the shortcut file
  # has to wait for Steam to close -- on a Deck, where Steam is up from boot
  # to shutdown, deferring the launcher too meant it was never rewritten and
  # every fix to it sat in the queue.
  steam_write_picker_launcher "$launcher"

  # The pictures are files Steam only reads, so an entry that is already
  # there gets them now; the shortcut and its icon field wait with the rest.
  if steam_running; then
    local appid
    appid="$(steam_picker_appid)"
    [[ -z "$appid" ]] || steam_install_picker_art "$appid"
  fi
  ! steam_defer picker picker "" || return 0

  local result
  result="$(steam_helper --file "$(steam_shortcuts_file)" add \
    --name "$name" --exe "$launcher" --start-dir "$(dirname "$launcher")" \
    --tag "GOTG")" ||
    die "could not write the Steam shortcut"

  log "$(jq -r '"\(.action): \(.name)"' <<<"$result")"
  log "  $launcher -> $picker"
  steam_install_picker_art "$(steam_unsigned "$(jq -r '.appid' <<<"$result")")"
  steam_attach_icon "$launcher" "$(steam_icon_path "$(jq -r '.appid' <<<"$result")")"
  log ""
  log "Restart Steam and it will be in your library — it reads its shortcut"
  log "file once, at startup, so a Steam that is already open will not see it."
}

steam_picker_launcher() { printf '%s/launchers/gotg-ui.sh' "$GOTG_STATE_DIR"; }

# The picker entry's unsigned appid, or nothing when Steam has no such entry.
steam_picker_appid() {
  local appid
  appid="$(steam_helper --file "$(steam_shortcuts_file)" list 2>/dev/null |
    jq -r --arg e "$(steam_picker_launcher)" 'first(.[] | select(.exe == $e) | .appid) // empty')" || return 0
  steam_unsigned "$appid"
}

# GOTG's own artwork (src/client/art), built with this client, and the name
# Steam reads each piece under: <appid><suffix> in the grid directory.
steam_picker_art_dir() { printf '%s' "${GOTG_PICKER_ART:-$GOTG_ROOT/art}"; }
STEAM_PICKER_ART=(
  "p.png capsule.png"
  ".png wide.png"
  "_hero.png hero.png"
  "_logo.png logo.png"
  "_icon.ico icon.ico"
)

# Copied rather than linked: a link into the store breaks at the next garbage
# collection, and Steam shows a broken picture as no picture.
steam_install_picker_art() {
  local appid="$1" src grid pair
  src="$(steam_picker_art_dir)"
  [[ -n "$appid" ]] || return 0
  if [[ ! -f "$src/capsule.png" ]]; then
    warn "no GOTG artwork in $src; the entry stays without pictures"
    return 0
  fi
  grid="$(steam_grid_dir)"
  mkdir -p "$grid"
  for pair in "${STEAM_PICKER_ART[@]}"; do
    install -m 0644 "$src/${pair#* }" "$grid/$appid${pair%% *}"
  done
  log "artwork: GOTG's own, as $grid/$appid*"
}

steam_remove_picker_art() {
  local appid="$1" pair grid
  [[ -n "$appid" ]] || return 0
  grid="$(steam_grid_dir)"
  for pair in "${STEAM_PICKER_ART[@]}"; do
    rm -f "$grid/$appid${pair%% *}"
  done
}

# `gotg steam art picker`: the pictures now, the icon field when Steam allows.
# --if-present is the update's: quiet, and nothing at all on a machine
# without Steam or without the entry.
steam_picker_art() {
  local quiet=0 appid launcher
  case "${1:-}" in
    --if-present) quiet=1 ;;
    "") ;;
    *) die "usage: gotg steam art picker" ;;
  esac
  if ((quiet)); then
    (steam_shortcuts_file >/dev/null 2>&1) || return 0
  fi
  appid="$(steam_picker_appid)"
  if [[ -z "$appid" ]]; then
    ((quiet)) && return 0
    die "GOTG is not in Steam yet — run: gotg steam picker"
  fi
  steam_install_picker_art "$appid"

  launcher="$(steam_picker_launcher)"
  if steam_running; then
    local current
    current="$(steam_helper --file "$(steam_shortcuts_file)" list |
      jq -r --arg e "$launcher" 'first(.[] | select(.exe == $e) | .icon) // empty')"
    [[ "$current" == "$(steam_icon_path "$appid")" ]] || steam_defer art picker ""
    return 0
  fi
  steam_attach_icon "$launcher" "$(steam_icon_path "$appid")"
}

# What `gotg steam picker` writes for Steam to press. Its own function so the
# launcher can be refreshed while the shortcut waits.
steam_write_picker_launcher() {
  local launcher="$1"
  mkdir -p "$(dirname "$launcher")"
  # By name, not by path, for the reason above -- resolved against PATH each
  # time it is pressed.
  # Steam's environment carries none of Nix's profile directories, so the
  # picker is looked for rather than assumed on PATH. `exec gotg-ui` exited
  # 127 under Steam before anything was drawn -- which from Game Mode is an
  # entry that opens and closes with nothing to read anywhere. Hence both
  # halves of this: the search, and a log for whatever it has to say.
  cat >"$launcher" <<'LAUNCHER'
#!/usr/bin/env bash
# Written by gotg steam picker. Safe to delete; it is rewritten.
#
# Steam's environment is not a shell's. It carries none of Nix's profile
# directories, and little enough of a PATH that `mkdir` and `date` are not
# to be counted on either -- the first draft of this died on `mkdir: command
# not found` while setting up the log it would have written the reason to.
# So: the timestamp comes from bash itself, and the log is best effort.
# Nothing here may stand between Steam and the picker starting.

# A Flatpak Steam's sandbox has no /nix: the picker is started on the host,
# with the display it was given (the installer allows the hop).
if [ -e /.flatpak-info ] && command -v flatpak-spawn >/dev/null 2>&1; then
  exec flatpak-spawn --host --watch-bus \
    --env=DISPLAY="${DISPLAY:-}" --env=WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-}" \
    --env=XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" --env=SteamAppId="${SteamAppId:-}" \
    --env=SteamGameId="${SteamGameId:-}" "$0" "$@"
fi
gotg_logs="${XDG_STATE_HOME:-$HOME/.local/state}/gotg/logs"
if mkdir -p "$gotg_logs" 2>/dev/null; then
  exec >>"$gotg_logs/gotg-ui.log" 2>&1
fi
printf '%(%FT%T)T: launched by Steam\n' -1

# The whole screen: this entry is pressed from Game Mode, where a window in
# the corner of one is not what anybody meant.
export GOTG_UI_FULLSCREEN=1

# Steam preloads its overlay into everything it starts, and a nix-wrapped
# program cannot carry it: on a Deck the picker died before drawing anything
# with "libGL.so.1: cannot open shared object file". The overlay is the only
# thing lost by dropping that one entry. POSIX sh, no arrays: this runs
# before anything of ours is on PATH.
case "${LD_PRELOAD:-}" in
  *gameoverlayrenderer*)
    kept=""
    for entry in $(printf '%s' "$LD_PRELOAD" | tr ':' ' '); do
      case "$entry" in *gameoverlayrenderer*) ;; *) kept="${kept:+$kept:}$entry" ;; esac
    done
    if [ -n "$kept" ]; then export LD_PRELOAD="$kept"; else unset LD_PRELOAD; fi
    ;;
esac
LAUNCHER

  # A checkout, when this was added from one. The picker on such a machine is
  # a wrapper that finds its source by asking git about the *current*
  # directory -- and Steam starts this script in the launchers directory, so
  # that question has no answer and the wrapper exits before drawing
  # anything. It only appeared to work because Steam, started from a terminal
  # in the checkout, had inherited the variable.
  #
  # A default rather than an override: a machine that sets its own still wins,
  # and a packaged picker ignores this entirely.
  local dev_root=""
  for dev_root in "${GOTG_DEV_ROOT:-}" "$(git rev-parse --show-toplevel 2>/dev/null || true)"; do
    [[ -n "$dev_root" && -d "$dev_root/src/ui/gotg_ui" ]] && break
    dev_root=""
  done
  if [[ -n "$dev_root" ]]; then
    {
      printf '\n# The checkout this entry was added from; see gotg steam picker.\n'
      printf '%s\n' ": \"\${GOTG_DEV_ROOT:=$dev_root}\""
      printf 'export GOTG_DEV_ROOT\n'
    } >>"$launcher"
  fi

  # Where sync leaves the picker, baked in as a path under the state
  # directory: the symlink moves with every sync, the path to it does not.
  {
    printf '\n# The root gotg sync keeps current; see gotg steam picker.\n'
    printf 'gotg_ui_root=%s\n' "$(printf '%q' "$GOTG_UI_ROOT")"
  } >>"$launcher"

  cat >>"$launcher" <<'LAUNCHER'

# The synced root first: the build `gotg sync` last made, whatever PATH says.
# Then by name, so a machine without a synced root still follows an upgrade;
# then the places a Nix profile puts it, because Steam's PATH has none.
for gotg_ui in \
  "$gotg_ui_root/bin/gotg-ui" \
  "$(command -v gotg-ui 2>/dev/null)" \
  "$HOME/.nix-profile/bin/gotg-ui" \
  "$HOME/.local/state/nix/profile/bin/gotg-ui" \
  "/nix/var/nix/profiles/default/bin/gotg-ui"; do
  [ -n "$gotg_ui" ] && [ -x "$gotg_ui" ] && exec "$gotg_ui" "$@"
done

printf '%(%FT%T)T: no gotg-ui on PATH (%s) or in any Nix profile.\n' -1 "$PATH"
printf 'Install it with: nix profile add github:dscrawford/GamesOnTheGo#gotg-ui\n'
exit 127
LAUNCHER
  chmod +x "$launcher"
}

steam_add() {
  local want="${1:-}" variant=""
  [[ -n "$want" ]] || die "usage: gotg steam add <id> [variant]"
  shift
  if [[ $# -gt 0 && "$1" != -* ]]; then
    variant="$1"
    shift
  fi

  manifest_ensure
  STEAM_QUEUED=0
  _steam_add_one "$want" "$variant"
  ((STEAM_QUEUED == 0)) || return 0

  log ""
  log "Restart Steam and it will be in your library — it reads its shortcut"
  log "file once, at startup, so a Steam that is already open will not see it."
}

# One game's shortcut, without the closing paragraph, so a sync says it once.
# Sets STEAM_QUEUED=1 when the change was queued rather than written.
_steam_add_one() {
  local want="$1" variant="${2:-}" named="${3:-}"

  local game launcher
  game="$(manifest_find "$want")"
  variant="$(steam_entry_build "$game" "$(game_variant "$game" "$variant")")"
  local why
  why="$(env_variant_hidden_why "$(manifest_field "$game" platform)" "$(manifest_field "$game" id)" "$variant")"
  [[ -z "$why" ]] ||
    die "$(sanitize_title "$(manifest_field "$game" title)")'s $variant $why, not offered in Steam; play it by name: gotg play $(manifest_field "$game" id) $variant"
  # env_attr validates the variant, so a typo is caught here rather than
  # becoming a Steam entry that fails at launch.
  local attr
  if [[ "$variant" == plain ]]; then attr="$(env_attr "$game")"; else attr="$(env_attr "$game" "$variant")"; fi
  # And neither does a mod no version here can run. It would add cleanly, take
  # its place in the library with artwork, and refuse the moment it is pressed
  # — from inside Steam, where the sentence explaining why has nowhere to go.
  versions_variant_runnable "$game" "$attr" ||
    die "$(steam_display_name "$game" "$variant") $(versions_variant_why "$attr"),
     and that is not what is installed. See: gotg versions $(manifest_field "$game" id)"

  # Everything above is worth doing while Steam is up: a typo, a game that is
  # not here, a mod no version suits are all answered now rather than saved up
  # and reported minutes later, out of context.
  if steam_defer add "$want" "$variant"; then
    STEAM_QUEUED=1
    return 0
  fi

  launcher="$(launcher_path "$game" "$variant")"
  # Rewritten every time: one written before the chooser may name another build.
  launcher="$(launcher_write "$game" "$variant")"

  local name="$named"
  [[ -n "$name" ]] || name="$(steam_display_name "$game" "$variant")"

  local result
  result="$(steam_helper --file "$(steam_shortcuts_file)" add \
    --name "$name" --exe "$launcher" --start-dir "$(dirname "$launcher")" \
    --tag "$(manifest_field "$game" platform)")" ||
    die "could not write the Steam shortcut"

  log "$(jq -r '"\(.action): \(.name)"' <<<"$result")"
  log "  $launcher"

  local new_appid
  new_appid="$(jq -r '.appid' <<<"$result")"
  steam_fetch_artwork "$name" "$new_appid" "$game"
  steam_attach_icon "$launcher" "$(steam_icon_path "$new_appid")"
  [[ "$(steam_input off "$new_appid")" == 0 ]] || log "  Steam Input: off for this game"
}

steam_remove() {
  local want="${1:-}" variant=""
  [[ -n "$want" ]] || die "usage: gotg steam remove <id> [variant]"
  shift
  if [[ $# -gt 0 && "$1" != -* ]]; then
    variant="$1"
    shift
  fi

  local game launcher result
  if [[ "$want" == picker ]]; then
    # The picker's own entry, which `gotg steam picker` wrote and no game id
    # names. What uninstall.sh asks for.
    launcher="$(steam_picker_launcher)"
  else
    manifest_ensure
    steam_variant_ok "$variant"
    game="$(manifest_find "$want")"
    variant="$(game_variant "$game" "$variant")"
    [[ "$variant" != --plain ]] || variant=plain
    launcher="$(launcher_path "$game" "$variant")"
  fi

  ! steam_defer remove "$want" "$variant" || return 0

  local picker_appid=""
  [[ "$want" != picker ]] || picker_appid="$(steam_picker_appid)"
  result="$(steam_helper --file "$(steam_shortcuts_file)" remove --exe "$launcher")" ||
    die "could not rewrite the Steam shortcuts"
  steam_remove_picker_art "$picker_appid"
  steam_input forget "$(jq -r '.appid // empty' <<<"$result")" >/dev/null

  case "$(jq -r '.action' <<<"$result")" in
    removed) log "removed: $(jq -r '.name' <<<"$result")" ;;
    *) log "not in Steam: $launcher" ;;
  esac
}

steam_list() {
  local file result
  file="$(steam_shortcuts_file)"
  result="$(steam_helper --file "$file" list)" || die "could not read $file"

  if [[ "$(jq 'length' <<<"$result")" == "0" ]]; then
    log "no non-Steam games."
    return 0
  fi
  jq -r --arg h "$C_HEAD" --arg m "$C_MUTED" --arg r "$C_RESET" \
    '.[] | "\($h)\(.name)\($r)\n  \($m)\(.exe)\($r)"' <<<"$result" >&2
}

# platform/id of a launcher gotg wrote (<games>/<platform>/play-<id>[-<variant>].sh);
# ids hold no dash. A deleted one still counts: Steam open at uninstall kept it.
steam_launcher_key() {
  local exe="$1" base platform id
  base="$(basename -- "$exe")"
  platform="$(basename -- "$(dirname -- "$exe")")"
  [[ "$base" =~ ^play-([^-]+)(-[a-z0-9][a-z0-9_-]*)?\.sh$ ]] || return 1
  id="${BASH_REMATCH[1]}"
  [[ "$id" =~ $GOTG_ID_RE && "$platform" =~ $GOTG_PLATFORM_RE ]] || return 1
  if [[ -e "$exe" ]]; then
    head -n 5 -- "$exe" 2>/dev/null | grep -F 'generated by gotg' >/dev/null || return 1
  fi
  printf '%s/%s' "$platform" "$id"
}

# Whether the game's own entry asks which build (two or more are offered).
steam_asks() {
  local builds=()
  mapfile -t builds < <(builds_offered "$1")
  ((${#builds[@]} > 1))
}

# The entry a build goes in Steam as: "" the game's own (it asks, or runs the
# only build), "plain" the plain build beside it, else the mod. Asked for with
# no build, a game with one build is that build.
steam_entry_build() {
  local game="$1" build="${2:-}" builds=()
  [[ "$build" != --plain ]] || build=plain
  [[ -z "$build" || "$build" == plain ]] || {
    printf '%s' "$build"
    return 0
  }
  mapfile -t builds < <(builds_offered "$game")
  if ((${#builds[@]} > 1)); then
    printf '%s' "$build"
  elif [[ -z "$build" && ${#builds[@]} -eq 1 && "${builds[0]}" != plain ]]; then
    printf '%s' "${builds[0]}"
  elif [[ -z "$build" && ${#builds[@]} -eq 0 ]]; then
    env_default_variant "$(manifest_field "$game" platform)" "$(manifest_field "$game" id)"
  fi
}

# The builds here, one "<platform>/<id>\t<build>" per root under games/
# ("plain" the game's own), each of a game the catalog still has; a hidden
# build is left out though rooted (GTA VI's larp, there for its saves).
steam_rooted_builds() {
  local attr platform rest id variant
  while IFS= read -r attr; do
    platform="${attr%%.*}"
    rest="${attr#*.}"
    # region.name[.variant]: neither a region nor a name holds a dot.
    id="${rest%%.*}.$(cut -d. -f2 <<<"$rest")"
    variant="${rest#"$id"}"
    variant="${variant#.}"
    manifest_find "$platform/$id" >/dev/null 2>&1 || continue
    ! env_variant_hidden "$platform" "$id" "$variant" || continue
    printf '%s/%s\t%s\n' "$platform" "$id" "${variant:-plain}"
  done < <(library_root_attrs)
}

# Shortcuts gotg did not write, the picker's included, are never touched. With
# Steam open the sync itself is queued, to be worked out again when it closes.
#
# Steam holds, for each installed game: its own entry when it has two or more
# builds (it asks which, or runs the star), and one for each build here -- a
# root under games/. A game with one build has that one, built or not.
steam_sync() {
  [[ $# -eq 0 ]] || die "usage: gotg steam sync"
  manifest_ensure

  local file listing key exe name build game title
  local -A wanted=() names=() taken=() kept=() games=() appids=()
  local missing=() stale=() renamed=()
  file="$(steam_shortcuts_file)"
  while IFS=$'\t' read -r key build; do
    games[$key]+=" $build"
  done < <(steam_rooted_builds)
  while IFS= read -r key; do
    [[ -z "$key" || -n "${games[$key]+x}" ]] || games[$key]=""
  done < <(manifest_installed_keys)

  local -a builds
  for key in "${!games[@]}"; do
    game="$(manifest_find "$key")"
    read -ra builds <<<"${games[$key]}"
    if ((${#builds[@]} == 0)) || steam_asks "$game"; then
      builds+=("")
    fi
    for build in "${builds[@]+"${builds[@]}"}" ; do
      build="$(steam_entry_build "$game" "$build")"
      exe="$(launcher_path "$game" "$build")"
      [[ -z "${wanted[$exe]:-}" ]] || continue
      wanted[$exe]="$key"$'\t'"${build:-*}"
      names[$exe]="$(steam_display_name "$game" "$build" 2>/dev/null)" || names[$exe]=""
    done
  done

  if [[ -s "$file" ]]; then
    listing="$(steam_helper --file "$file" list)" || die "could not read $file"
    while IFS=$'\t' read -r exe name appid; do
      key="$(steam_launcher_key "$exe")" || continue
      appids[$exe]="$appid"
      if [[ -z "${wanted[$exe]:-}" ]]; then
        stale+=("$exe")
        continue
      fi
      kept[$exe]=1
      # A name gotg gave under older rules goes; one given in Steam stays.
      title="$(sanitize_title "$(manifest_field "$(manifest_find "$key")" title)")"
      if [[ -n "${names[$exe]}" && "$name" != "${names[$exe]}" &&
        ("$name" == "$title" || "$name" == "$title (native)") ]]; then
        renamed+=("$exe")
      else
        taken[$name]=1
      fi
    done < <(jq -r '.[] | [.exe, .name, .appid] | @tsv' <<<"$listing")
  fi
  while IFS= read -r exe; do
    [[ -n "$exe" && -z "${kept[$exe]:-}" ]] && missing+=("$exe")
  done < <(printf '%s\n' "${!wanted[@]}" | LC_ALL=C sort)
  missing+=("${renamed[@]+"${renamed[@]}"}")

  # Entries Steam already has keep Steam Input off too; a new one gets it on add.
  local -a kept_ids=()
  for exe in "${!kept[@]}"; do
    [[ -z "${appids[$exe]:-}" ]] || kept_ids+=("${appids[$exe]}")
  done
  local inputs
  inputs="$(steam_input off --dry-run ${kept_ids[@]+"${kept_ids[@]}"})"

  local entries=${#wanted[@]}
  if ((${#missing[@]} + ${#stale[@]} + inputs == 0)); then
    log "Steam sync: already matches the $(steam_entries "$entries") installed."
    return 0
  fi

  if steam_running; then
    steam_queue sync all ""
    local also=""
    ((inputs == 0)) || also=", Steam Input off for $(steam_entries "$inputs")"
    log "Steam sync: $(steam_entries "${#missing[@]}") to add, ${#stale[@]} to remove$also, once Steam closes."
    log ""
    log "Steam rewrites its shortcut file when it exits, so the sync waits for"
    log "that. Close Steam and run any gotg steam command, then start Steam."
    return 0
  fi

  local added=0 removed=0 failed=0 result code
  ((inputs == 0)) || log "Steam Input: off for $(steam_entries "$(steam_input off ${kept_ids[@]+"${kept_ids[@]}"})") already in Steam"
  # Out first, so an entry going frees its name for the one replacing it.
  for exe in "${stale[@]+"${stale[@]}"}"; do
    if result="$(steam_helper --file "$file" remove --exe "$exe")"; then
      [[ "$(jq -r '.action' <<<"$result")" != removed ]] || log "removed: $(jq -r '.name' <<<"$result")"
      steam_input forget "$(jq -r '.appid // empty' <<<"$result")" >/dev/null
      removed=$((removed + 1))
    else
      warn "could not remove $exe from Steam"
      failed=$((failed + 1))
    fi
  done
  for exe in "${missing[@]+"${missing[@]}"}"; do
    IFS=$'\t' read -r key build <<<"${wanted[$exe]}"
    [[ "$build" != '*' ]] || build=""
    # Two entries of one name would be one appid: the second says which build it is.
    name="${names[$exe]}"
    [[ -z "$name" || -z "${taken[$name]:-}" ]] || name+=" [${build:-$key}]"
    [[ -z "$name" ]] || taken[$name]=1
    # errexit off out here and on in the subshell: tested by `if` or `||`, a
    # subshell ignores set -e, and a die in a substitution would walk on.
    set +e
    (
      set -e
      _steam_add_one "$key" "$build" "$name"
    )
    code=$?
    set -e
    if ((code == 0)); then
      added=$((added + 1))
    else
      warn "could not add $key${build:+ $build} to Steam"
      failed=$((failed + 1))
    fi
  done

  log ""
  local summary="Steam sync: $added added, $removed removed"
  ((failed == 0)) || summary+=", $failed failed"
  log "$summary."
  log "Restart Steam to see the change: it reads its shortcut file at startup."
  ((failed == 0))
}

steam_entries() { [[ "$1" == 1 ]] && printf '1 entry' || printf '%s entries' "$1"; }

