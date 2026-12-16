# shellcheck shell=bash
# Saves: what to bundle, what a generation is, and which side wins.
#
# The unit of sync is the environment, not the game. env-snes is shared by every
# SNES title and its state directory holds all their memory saves at once;
# splitting them per game would need a second source of truth about which file
# belongs to which title, and getting that wrong loses saves. A game id is
# accepted and resolved the same way `play` resolves it, and then the commands
# say plainly which environment they are actually working on.
#
# One zstd tar per environment rather than a file at a time. A save set is only
# meaningful whole — Dolphin's NAND tree, ares' memory save beside its state —
# and per-file transfer lets two machines interleave halves of two saves. It is
# also one sha256 over the tar that *is* the generation's identity and the
# entire conflict detector.
#
# Every member of a bundle is relative to the environment's state directory.
# That is what lets machines with different homes share one save: the remote
# holds no path from any machine, and where the files land is decided by the
# machine extracting them, at the moment it extracts them.

# One temporary directory per process, cleaned up however the command exits.
#
# Created by the command rather than on first use: everything here reaches for
# it as "$(saves_tmp)", and making it there would put both the directory and its
# cleanup trap inside a command substitution — so the subshell would delete the
# directory on its way out and hand back a path to nothing.
SAVES_TMP=""

saves_tmp_init() {
  [[ -n "$SAVES_TMP" ]] && return 0
  SAVES_TMP="$(mktemp -d "${TMPDIR:-/tmp}/gotg-saves.XXXXXX")"
  # shellcheck disable=SC2064 # expand the path now, not at exit
  trap "rm -rf '$SAVES_TMP'" EXIT
}

saves_tmp() { printf '%s' "$SAVES_TMP"; }

saves_hash() { sha256sum "$1" | cut -d' ' -f1; }

# This machine, as it appears in the metadata a person reads when choosing
# between two saves. Not the hostname: hostnames repeat, and "steamdeck" is not
# unique to one Steam Deck.
device_id() {
  local file="$GOTG_CONFIG_DIR/device"
  if [[ -n "${GOTG_DEVICE_ID:-}" ]]; then
    printf '%s' "$GOTG_DEVICE_ID"
    return 0
  fi
  if [[ ! -f "$file" ]]; then
    mkdir -p "$GOTG_CONFIG_DIR"
    chmod 700 "$GOTG_CONFIG_DIR"
    od -An -tx1 -N4 /dev/urandom | tr -d ' \n' >"$file"
  fi
  cat "$file"
}

# This machine as a person names it: the name its login carries (`gotg login`
# writes api.json with it -- "daniel-deck", "daniel-desktop"), which is what
# somebody choosing between two saves needs to read. The random id stands in
# for a machine that was set up before logins had names.
device_name() {
  local file name=""
  if [[ -n "${GOTG_DEVICE_NAME:-}" ]]; then
    printf '%s' "$GOTG_DEVICE_NAME"
    return 0
  fi
  file="$(saves_api_file 2>/dev/null)" || file=""
  if [[ -n "$file" && -f "$file" ]]; then
    name="$(jq -r '.name // empty' "$file" 2>/dev/null)" || name=""
  fi
  # Printable and short: it goes into a header and back out of the service.
  name="$(printf '%s' "$name" | tr -cd '[:alnum:]._ -' | cut -c1-32)"
  if [[ -n "$name" ]]; then
    printf '%s' "$name"
  else
    device_id
  fi
}

# When the saves here last changed, as an ISO time; empty for no saves.
#
# The newest file's own time, with one exception. A bundle is built with every
# time zeroed (so the same files hash the same), and a pull lays the files down
# with those times -- a save untouched since it arrived reads as 1970. Those do
# not count, and a save that has not changed since the last sync is as old as
# the generation it is: the journal keeps that generation's time.
saves_local_updated() {
  local attr="$1" state newest=0 file mtime
  state="$(env_state_dir "$attr")"
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    mtime="$(stat -c '%Y' "$state/$file" 2>/dev/null)" || continue
    ((mtime > newest)) && newest="$mtime"
  done < <(saves_members "$attr")
  if ((newest > 86400)); then
    date -u -d "@$newest" +%Y-%m-%dT%H:%M:%SZ
  else
    saves_journal_get "$attr" base_written_at
  fi
}

# ---------------------------------------------------------------- the journal

# What this machine believes about the remote: the generation it descends from,
# and the last thing it uploaded. base_generation and base_hash are the whole
# conflict model — everything else is presentation.
saves_journal_path() {
  validate_attr "$1"
  printf '%s/%s.json' "$GOTG_SAVES_DIR" "$1"
}

saves_journal_get() {
  local file
  file="$(saves_journal_path "$1")"
  [[ -f "$file" ]] || return 0
  jq -r --arg f "$2" '.[$f] // empty' "$file"
}

saves_journal_set() {
  local file
  file="$(saves_journal_path "$1")"
  mkdir -p "$GOTG_SAVES_DIR"
  json_merge_file "$file" "$2"
}

# --------------------------------------------------------------- the manifest

# Its own, or for an environment not built here, the manifest of one built
# here that plays its saves (savesOf).
saves_manifest() {
  local attr="$1" file name
  file="$(env_saves_manifest "$attr")"
  if [[ ! -f "$file" ]]; then
    while IFS= read -r name; do
      [[ "$name" != "$attr" ]] || continue
      local other
      other="$(env_saves_manifest "$name")"
      [[ -f "$other" ]] || continue
      if [[ "$(jq -r '.savesOf // empty' "$other")" == "$attr" ]]; then
        file="$other"
        break
      fi
    done < <(env_built_attrs)
  fi
  [[ -f "$file" ]] || die "$attr is not built here, so there is nothing that knows what its saves are.
     Build it with: gotg install <id>"
  cat "$file"
}

# The environment whose save set this one plays: itself, or its savesOf.
saves_owner() {
  local attr="$1" file owner=""
  file="$(env_saves_manifest "$attr")"
  [[ -f "$file" ]] && owner="$(jq -r '.savesOf // empty' "$file")"
  if [[ -n "$owner" ]]; then
    validate_attr "$owner"
    printf '%s' "$owner"
  else
    printf '%s' "$attr"
  fi
}

# Every glob a bundle may hold: the saves, then what rides along with them.
saves_globs() {
  jq -r '(.saves // []) + (.settings // []) | .[]' <<<"$1"
}

# The files a bundle would hold, relative to the state directory. Regular files
# only: directories are recreated by extraction, and a symlink is something we
# never write and never accept.
saves_member_list() {
  local state="$1"
  shift
  (
    cd "$state" 2>/dev/null || return 0
    shopt -s globstar nullglob dotglob
    local glob match
    for glob in "$@"; do
      # shellcheck disable=SC2086 # the manifest entry is a glob on purpose
      for match in $glob; do
        [[ -f "$match" && ! -L "$match" ]] && printf '%s\n' "$match"
      done
    done
  ) | LC_ALL=C sort -u
}

# The files a bundle holds: the manifest's globs less its excludes. An
# exclude is matched as tar matches one -- on any trailing run of path
# components -- so the two never disagree about what is a save; a state file
# that only tar dropped once made an empty bundle a generation.
saves_members() {
  local attr="$1" manifest state globs=() excludes=() member pattern keep
  manifest="$(saves_manifest "$attr")"
  state="$(env_state_dir "$attr")"
  mapfile -t globs < <(saves_globs "$manifest")
  mapfile -t excludes < <(jq -r '.excludes[]?' <<<"$manifest")
  [[ ${#globs[@]} -gt 0 && -d "$state" ]] || return 0
  while IFS= read -r member; do
    keep=1
    for pattern in "${excludes[@]}"; do
      # shellcheck disable=SC2053 # glob comparison is the point
      if [[ "$member" == $pattern || "$member" == */$pattern ]]; then
        keep=0
        break
      fi
    done
    ((keep)) && printf '%s\n' "$member"
  done < <(saves_member_list "$state" "${globs[@]}")
}

# Whether a path could be, or lead to, something a glob matches: compared
# segment by segment, with ** matching whatever is left.
saves_glob_reaches() {
  local path="$1" glob="$2" i
  local -a p g
  IFS=/ read -ra p <<<"$path"
  IFS=/ read -ra g <<<"$glob"
  for ((i = 0; i < ${#p[@]}; i++)); do
    ((i < ${#g[@]})) || return 1
    [[ "${g[i]}" == "**" ]] && return 0
    # shellcheck disable=SC2053 # glob comparison is the point
    [[ "${p[i]}" == ${g[i]} ]] || return 1
  done
  return 0
}

# The symlinks a saves glob crosses: a matched entry, a directory ** would not
# enter, or one on the way to the glob's root. saves_member_list skips them,
# so a save set behind one was bundled as if it did not exist.
saves_links() {
  local attr="$1" manifest state globs=() excludes=()
  manifest="$(saves_manifest "$attr")"
  state="$(env_state_dir "$attr")"
  [[ -d "$state" ]] || return 0
  mapfile -t globs < <(saves_globs "$manifest")
  mapfile -t excludes < <(jq -r '.excludes[]?' <<<"$manifest")
  (
    cd "$state" || exit 0
    local glob seg root link pattern
    for glob in "${globs[@]}"; do
      root=""
      local -a segs
      IFS=/ read -ra segs <<<"$glob"
      for seg in "${segs[@]}"; do
        [[ "$seg" == *[*?[]* ]] && break
        root="${root:+$root/}$seg"
        if [[ -L "$root" ]]; then
          printf '%s\n' "$root"
          continue 2
        fi
      done
      [[ -z "$root" || -d "$root" ]] || continue
      while IFS= read -r -d '' link; do
        link="${link#./}"
        saves_glob_reaches "$link" "$glob" || continue
        for pattern in "${excludes[@]}"; do
          # shellcheck disable=SC2053 # glob comparison is the point
          [[ "$link" == $pattern || "$link" == */$pattern ]] && continue 2
        done
        printf '%s\n' "$link"
      done < <(find "${root:-.}" -mindepth 1 -type l -print0 2>/dev/null)
    done
  ) | LC_ALL=C sort -u
}

# Refused rather than warned: a push without them looks whole, and a warning
# goes unread under Steam.
saves_links_say() {
  local attr="$1" state link out=""
  shift
  state="$(env_state_dir "$attr")"
  for link in "$@"; do
    out+="       $link -> $(readlink "$state/$link" 2>/dev/null || echo '?')"$'\n'
  done
  printf '%s: the saves cross a symlink, and nothing behind one is ever bundled:
%s
     Nothing was pushed. Put the real files there instead; for two environments
     sharing one save set, give one savesOf the other (src/client/env).' "$attr" "${out%$'\n'}"
}

# Whether a member is a save rather than something riding along with one.
# Without settings declared, everything a glob matches is a save.
saves_has_save() {
  local attr="$1" manifest globs=() member
  manifest="$(saves_manifest "$attr")"
  [[ "$(jq -r '.settings // [] | length' <<<"$manifest")" != "0" ]] || {
    [[ -n "$(saves_members "$attr")" ]]
    return
  }
  mapfile -t globs < <(jq -r '.saves[]?' <<<"$manifest")
  while IFS= read -r member; do
    saves_matches_globs "$member" "${globs[@]}" && return 0
  done < <(saves_members "$attr")
  return 1
}

# Refuse to bundle something enormous, naming what made it enormous. This is
# the guard that catches a glob which has quietly started matching a .o2r or a
# disc image, and it is worth more than the exclude list because it does not
# have to be complete in order to work.
saves_check_size() {
  local state="$1"
  shift
  local total=0 size file
  for file in "$@"; do
    size="$(stat -c '%s' "$state/$file" 2>/dev/null || echo 0)"
    total=$((total + size))
  done

  local max
  max="$(saves_max_bytes)"
  if ((total > max)); then
    local biggest
    biggest="$(for file in "$@"; do
      printf '%s\t%s\n' "$(stat -c '%s' "$state/$file" 2>/dev/null || echo 0)" "$file"
    done | sort -rn | sed -n 1,5p | while IFS=$'\t' read -r size file; do
      printf '       %10s  %s\n' "$(human_size "$size")" "$file"
    done)"
    die "the saves for this environment come to $(human_size "$total"), over the $(human_size "$max") limit.
     Nothing was uploaded. The largest are:
$biggest
     If one of those is not a save, exclude it in client/env; if they are all
     real, raise GOTG_SAVES_MAX_BYTES."
  fi
}

# Build the bundle. Returns 1 — not an error — when there is nothing to bundle.
#
# Deterministic on purpose: same files in, same bytes out, so "has anything
# changed?" is a hash comparison rather than a diff, and a push from a machine
# that has changed nothing uploads nothing. None of these emulators order saves
# by timestamp, so zeroing them costs nothing.
saves_bundle() {
  local attr="$1" out="$2" manifest state
  manifest="$(saves_manifest "$attr")"
  state="$(env_state_dir "$attr")"
  [[ -d "$state" ]] || return 1

  local excludes=() members=()
  mapfile -t excludes < <(jq -r '.excludes[]?' <<<"$manifest")
  mapfile -t members < <(saves_members "$attr")
  [[ ${#members[@]} -gt 0 ]] || return 1

  saves_check_size "$state" "${members[@]}"

  local exclude_args=() pattern
  for pattern in "${excludes[@]}"; do
    exclude_args+=("--exclude=$pattern")
  done

  # A tar that fails must not look like "there was nothing to send" — that is
  # the difference between a quiet no-op and a save that never left the machine.
  tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    --format=pax --pax-option='exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime' \
    "${exclude_args[@]}" \
    --zstd -C "$state" -cf "$out" -- "${members[@]}" ||
    die "could not bundle the saves for $attr"
}

saves_member_count() {
  saves_members "$1" | grep -c . || true
}

# ------------------------------------------------------------------- receiving

# Everything about a bundle that has to be true before tar is invoked at all.
saves_verify_bundle() {
  local attr="$1" bundle="$2" expect_hash="$3" manifest
  manifest="$(saves_manifest "$attr")"

  local got
  got="$(saves_hash "$bundle")"
  [[ "$got" == "$expect_hash" ]] ||
    die "the bundle downloaded for $attr is not the one the remote said it was.
     expected $expect_hash
     got      $got
     Nothing local has been touched."

  # Every member must be a regular file. Bundles are built from regular files
  # only, so anything else — a symlink, a hardlink, a device, a fifo — is either
  # corruption or an attempt at writing somewhere it should not. A symlink
  # followed by a write to it is the classic way out of an extraction directory.
  local kinds
  kinds="$(tar -tvf "$bundle" | cut -c1 | LC_ALL=C sort -u | tr -d '\n')"
  [[ "$kinds" == "-" ]] ||
    die "the bundle for $attr holds something that is not a plain file (types: $kinds).
     Refusing to extract it. Nothing local has been touched."

  local globs=()
  mapfile -t globs < <(saves_globs "$manifest")

  local name
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    [[ "$name" != /* ]] ||
      die "the bundle for $attr holds an absolute path ($name). Refusing to extract it."
    case "/$name/" in
      */../*) die "the bundle for $attr holds a path that climbs out of it ($name). Refusing to extract it." ;;
    esac
    saves_matches_globs "$name" "${globs[@]}" ||
      die "the bundle for $attr holds '$name', which is not something this environment declares as a save.
     Refusing to extract it."
  done < <(tar -tf "$bundle")
}

saves_matches_globs() {
  local name="$1"
  shift
  local glob
  for glob in "$@"; do
    # shellcheck disable=SC2053 # glob comparison is the point
    [[ "$name" == $glob ]] && return 0
  done
  return 1
}

# Extract to an empty directory and move the files in one at a time. This is
# where a save from another machine becomes files on this one, and the only
# thing that decides where they land is this machine's own state directory.
#
# Not a wholesale directory move: the state directory holds things that are not
# saves — a Harkinian .o2r among them — and replacing a subtree would take them
# with it. Nothing local is removed for being absent from the bundle either;
# for saves, the safe direction is always "keep both".
saves_extract() {
  local attr="$1" bundle="$2" state staging
  state="$(env_state_dir "$attr")"
  staging="$(saves_tmp)/extract"
  rm -rf "$staging"
  mkdir -p "$staging"

  tar --no-same-owner --no-same-permissions --no-overwrite-dir \
    --delay-directory-restore -C "$staging" -xf "$bundle"

  mkdir -p "$state"
  local file
  while IFS= read -r -d '' file; do
    file="${file#./}"
    mkdir -p "$state/$(dirname "$file")"
    mv -f "$staging/$file" "$state/$file"
  done < <(cd "$staging" && find . -type f -print0)
  rm -rf "$staging"
}

# -------------------------------------------------------------------- adopting

# Copy saves forward from wherever the emulator used to keep them.
#
# Telling an emulator to write somewhere new makes every save it already wrote
# invisible in one step, and the way you find out is that a game starts from the
# title screen. So the redirect and this arrive together.
#
# Copies, never moves: if the mapping is wrong the cost is disk, not a save. And
# nothing already in place is overwritten, so running it twice is harmless and
# it can never undo a sync.
saves_adopt() {
  local attr="$1" apply="${2:-no}" manifest state
  manifest="$(saves_manifest "$attr")"
  state="$(env_state_dir "$attr")"

  local found=0 from into match dest base
  while IFS=$'\t' read -r from into; do
    [[ -n "$from" ]] || continue
    from="${from//\$GAMES/$GOTG_GAMES_DIR}"
    from="${from//\$XDG_DATA/${XDG_DATA_HOME:-$HOME/.local/share}}"

    # shellcheck disable=SC2086 # the manifest entry is a glob on purpose
    for match in $from; do
      [[ -e "$match" ]] || continue
      base="$(basename "$match")"
      dest="$state/$into/$base"
      # Whatever is here now came from a pull or from play, and is newer than
      # anything being adopted.
      [[ -e "$dest" ]] && continue

      found=$((found + 1))
      if [[ "$apply" == "yes" ]]; then
        mkdir -p "$state/$into"
        cp -a "$match" "$dest"
        log "  copied $match"
      else
        log "  would copy $match -> $dest"
      fi
    done
  done < <(jq -r '.legacy[]? | "\(.from)\t\(.into)"' <<<"$manifest")

  printf '%s' "$found"
}

# The same thing, once, unattended, on the first launch after the redirect
# lands. A Steam-launched game is the only place many of these will ever be
# started from, so leaving adoption to a command nobody runs would mean finding
# out about it the hard way. It writes to the launch log and never interferes
# with the launch itself.
saves_adopt_once() {
  local attr="$1"
  [[ -f "$(env_saves_manifest "$attr")" ]] || return 0
  [[ "$(saves_journal_get "$attr" adopted)" == "true" ]] && return 0

  # Only into an environment that has nothing yet: once a save exists here, this
  # machine is the authority and older files must not be laid on top of it.
  [[ -n "$(jq -r '.saves[]?' <<<"$(saves_manifest "$attr")")" ]] || return 0
  [[ -z "$(saves_members "$attr")" ]] || {
    saves_journal_set "$attr" '{"adopted": true}'
    return 0
  }

  local found
  found="$(saves_adopt "$attr" yes)"
  if [[ "$found" != "0" ]]; then
    log "adopted $found save file(s) from where $attr used to keep them"
  fi
  saves_journal_set "$attr" '{"adopted": true}'
}

# Archive whatever is here before overwriting it. A pull is the one operation
# that can destroy local work, so it never happens without this first. The last
# few archives are kept; the rest are the retention policy doing its job.
saves_snapshot() {
  local attr="$1" tmp hash dir file
  tmp="$(saves_tmp)"
  saves_bundle "$attr" "$tmp/snapshot.tar.zst" || return 0

  hash="$(saves_hash "$tmp/snapshot.tar.zst")"
  dir="$GOTG_SAVES_DIR/local/$attr"
  mkdir -p "$dir"
  file="$dir/$(iso_now | tr -d ':')-${hash:0:12}.tar.zst"
  mv "$tmp/snapshot.tar.zst" "$file"
  log "archived the saves that were here: $file"
  saves_prune_local "$attr"
}

# The timestamp leads the archive name, so lexical order is age order.
saves_prune_local() {
  local attr="$1" keep files=()
  validate_attr "$attr"
  keep="$(saves_keep)"
  mapfile -t files < <(
    shopt -s nullglob
    printf '%s\n' "$GOTG_SAVES_DIR/local/$attr"/*.tar.zst
  )
  local excess=$((${#files[@]} - keep))
  ((excess > 0)) || return 0
  local file
  for file in "${files[@]:0:excess}"; do
    rm -f "$file"
  done
}
