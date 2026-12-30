# shellcheck shell=bash
# `gotg play` through a library flake (docs/nix-games.md).
#
# With a library configured -- the `library` config key, or GOTG_LIBRARY -- a
# game is its Nix output: `<library>#<platform>.<region>.<name>[.<variant>]`,
# built into a GC root of its own under games/ and run. The picker and Steam
# both run `gotg play`, so they play games this way without knowing it. That
# output runs `gotg launch --spec`, which is play's own path from there.
#
# The catalog is still the client's cache -- what the picker searches, and
# what turns an id into its platform here. The library pins its own copy, so a
# game newer than the pin updates the library's `catalog` input, once, first.
# A root is kept for the couch: a game already built launches from its root
# with no evaluation and no network, and is rebuilt only when the library has
# moved since -- its flake.lock, stamped beside the root (library_stamp).
# `gotg update` rebuilds them all.

# The environment, then the config, then the library this client was run
# from (`nix run <library>#ui` sets GOTG_LIBRARY_DEFAULT to its own store
# copy): a configured one wins over that, because a pin can only be moved in
# a writable copy.
gotg_library() {
  local library="${GOTG_LIBRARY:-}"
  [[ -n "$library" ]] || library="$(config_get library 2>/dev/null || true)"
  [[ -n "$library" ]] || library="${GOTG_LIBRARY_DEFAULT:-}"
  printf '%s' "$library"
}

library_games_dir() { printf '%s/games' "$GOTG_STATE_DIR"; }

# What a root's name under games/ may be: platform.region.name, a variant
# after it. The one gate between a directory listing or a cache file and the
# Nix expression updates.sh evaluates, so it is named once.
GOTG_ROOT_ATTR_RE='^[a-z0-9][a-z0-9_-]*\.[a-z]{3,5}\.[a-z0-9][a-z0-9_]*(\.[a-z0-9][a-z0-9_-]*)?$'

# What a library is, as of now: its flake.lock's hash for a directory, the
# reference itself for anything else (a URL is re-resolved by `update`).
library_stamp() {
  local library="$1"
  if [[ -f "$library/flake.lock" ]]; then
    printf '%s %s' "$library" "$(sha256sum "$library/flake.lock" | cut -d' ' -f1)"
  else
    printf '%s' "$library"
  fi
}

# Built here, from the library as it is now: launch it as it is.
library_current() {
  local library="$1" attr="$2" root
  root="$(library_games_dir)/$attr"
  library_exe "$root" >/dev/null || return 1
  [[ "$(cat "$root.by" 2>/dev/null)" == "$(library_stamp "$library")" ]]
}

# The attribute a game is in a library: platform.region.name, and a variant
# after it. An id is region.name already.
library_attr() {
  local game="$1" variant="${2:-}" platform id
  platform="$(manifest_field "$game" platform)"
  id="$(manifest_field "$game" id)"
  validate_platform "$platform"
  validate_id "$id"
  variant="$(env_variant_of "$platform" "$id" "$variant")"
  [[ -z "$variant" || "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "invalid variant name: $variant"
  printf '%s.%s%s' "$platform" "$id" "${variant:+.$variant}"
}

# Build one game into its root; 3 when the library no longer has it.
library_build() {
  local library="$1" attr="$2" root answer kind="" out="" drv=""
  root="$(library_games_dir)/$attr"
  mkdir -p "$(library_games_dir)"
  # Resolved first, so the root is the game's gotgRoot -- what an update and
  # the check expect it to be -- rather than the output that carries a client.
  answer="$(_library_resolve_or_follow "$library" "" "$attr")"
  IFS=$'\t' read -r kind out drv < <(jq -r --arg k "$attr" '
    .games[$k] // {}
    | if .gone == true then ["gone", "", ""]
      elif (.out | type) == "string" and (.drv | type) == "string" then ["build", .out, .drv]
      else ["alone", "", ""] end
    | join("\t")' <<<"$answer") || true
  case "$kind" in
    gone) return 3 ;;
    build) _library_build_from "$library" "$attr" "$drv^out" "$root" ;;
    *) _library_build_from "$library" "$attr" "$library#$attr" "$root" ;;
  esac
}

# One build of <ref> into the root. A game newer than the pinned catalog, or a
# catalog the server has moved past (narHash mismatch), moves the catalog once.
_library_build_from() {
  local library="$1" attr="$2" ref="$3" root="$4" err rc=0
  err="$(mktemp)"
  (library_build_once "$ref" "$root" "$attr") 2>"$err" || rc=$?
  if ((rc != 0)) && grep -q "does not provide attribute\|mismatch in field 'narHash'" "$err"; then
    log "$attr is newer than the library's catalog, or the catalog has moved on; updating it"
    "$(nix_bin)" flake update catalog --flake "$library" >&2 || true
    rc=0
    (library_build_once "$ref" "$root" "$attr") 2>"$err" || rc=$?
  fi
  # Still missing after the catalog moved: the library no longer has it at
  # all -- a variant replaced, as PaperBoat replaced Paper Mario's recut.
  # Gone is not broken, and says so with its own status.
  if ((rc != 0)) && grep -q "does not provide attribute" "$err"; then
    rm -f "$err"
    return 3
  fi
  ((rc != 0)) || library_stamp "$library" >"$root.by"
  # What nix and the dialog said, whatever came of it: a dialog that could
  # not start is worth knowing about on a build that worked.
  cat "$err" >&2
  # Cancelled by the person watching: that is an answer, not a build to fall
  # back from.
  if grep -q "build stopped: the progress dialog was cancelled" "$err"; then
    rm -f "$err"
    exit 1
  fi
  rm -f "$err"
  return "$rc"
}

# One build, drawn where nobody can see a terminal: under Steam a first build
# that shows no window for twenty minutes reads as a crash, so a dialog pulses
# for as long as it runs (env.sh's, shared with the environment builds).
library_build_once() {
  local ref="$1" root="$2" attr="$3"
  if [[ -z "${GOTG_NO_DIALOG:-}" ]] && ! is_tty && has_display && have_zenity; then
    _env_build_zenity "$ref" "$root" "$attr"
  else
    # For the picker, nix's build log as the stage lines its loading screen
    # shows (env.sh).
    _nix_drawn build "$ref" -o "$root"
  fi
}

# The program a game's root runs: its one binary.
library_exe() {
  local root="$1" exe
  for exe in "$root"/bin/*; do
    [[ -x "$exe" ]] && {
      printf '%s' "$exe"
      return 0
    }
  done
  return 1
}

library_play() {
  local library="$1" want="$2" variant="$3" want_version="$4"
  shift 4
  manifest_cached || manifest_ensure
  local game attr root exe
  game="$(manifest_find "$want")"
  # GOTG_EMULATOR picks a platform's other emulator for every game on this
  # machine: the library's "<game>.<emulator>", when no variant was asked.
  local platform
  platform="$(manifest_field "$game" platform)"
  if [[ -n "${GOTG_EMULATOR:-}" && -f "$GOTG_ENV_DIR/alternatives/$platform/$GOTG_EMULATOR.nix" ]]; then
    if [[ -z "$variant" ]]; then
      variant="$GOTG_EMULATOR"
    elif [[ "$variant" != "$GOTG_EMULATOR" ]]; then
      warn "GOTG_EMULATOR=$GOTG_EMULATOR: the library has no $variant on $GOTG_EMULATOR; running $variant as it is"
    fi
  fi
  [[ -n "$variant" ]] || variant="$(env_default_variant "$platform" "$(manifest_field "$game" id)")"
  attr="$(library_attr "$game" "$variant")"
  root="$(library_games_dir)/$attr"
  if library_current "$library" "$attr"; then
    :
  elif ! library_build "$library" "$attr"; then
    exe="$(library_exe "$root")" ||
      die "could not build $attr from $library, and it has never been built here"
    warn "could not rebuild $attr from $library -- running the build already here"
  fi
  exe="$(library_exe "$root")" || die "$root has no program to run"
  # The game's root finds its client at run time (lib/library.nix): this one,
  # so what resolved the game is what launches it. The dev shell's wins.
  export GOTG_BIN="${GOTG_BIN:-${GOTG_SELF:-$GOTG_ROOT/bin/gotg}}"
  exec "$exe" ${want_version:+--version "$want_version"} "$@"
}

# The library's pinned catalog, as the cache: `nix flake update catalog`
# moves the pin to what the server has now (a library that is a store path,
# or not ours to write, keeps the pin it has), and the cache becomes a GC
# root to the file the lock names. Two catalogs -- the service's and the
# lock's -- were two answers to "what is there", and a launch builds from
# the lock's. Replacing the old cache file first: nix's -o over a regular
# file is an error, not a root.
library_catalog_refresh() {
  local library="$1"
  mkdir -p "$GOTG_STATE_DIR"
  if ! "$(nix_bin)" flake update catalog --flake "$library" 2>"$GOTG_STATE_DIR/catalog-update.log"; then
    warn "could not update the library's catalog; showing the one it has ($GOTG_STATE_DIR/catalog-update.log)"
    # A library nobody may write keeps its pin by design; only one that
    # could have moved is a server that did not answer (`refresh --strict`).
    # shellcheck disable=SC2034 # read by cmd_refresh (manifest.sh)
    ! library_writable "$library" || GOTG_CATALOG_UNMOVED=1
  fi
  # A cache that is a file (fetched from the service) waits aside until the
  # pin has built, so a build that fails leaves a catalog rather than none.
  local kept=""
  if [[ -e "$GOTG_CACHE_FILE" && ! -L "$GOTG_CACHE_FILE" ]]; then
    kept="$GOTG_CACHE_FILE.prev"
    mv -f "$GOTG_CACHE_FILE" "$kept"
  fi
  "$(nix_bin)" build "$library#catalog" -o "$GOTG_CACHE_FILE" || {
    [[ -z "$kept" ]] || mv -f "$kept" "$GOTG_CACHE_FILE"
    warn "could not read the catalog from $library"
    return 1
  }
  [[ -z "$kept" ]] || rm -f "$kept"
  manifest_cached || {
    warn "the catalog $library pins is not valid GOTG JSON"
    return 1
  }
  log "catalog updated: $(jq '.games | length' "$GOTG_CACHE_FILE") game(s)"
}

# `gotg library [ref]`: which library games are played from, or set it.
cmd_library() {
  case "${1:-}" in
    --branch)
      shift
      library_branch "$@"
      return
      ;;
    -*)
      command_help library >&2
      die "no such option: $1"
      ;;
  esac
  local ref="${1:-}"
  if [[ -z "$ref" ]]; then
    local library
    library="$(gotg_library)"
    [[ -n "$library" ]] || die "no library configured; gotg library <flake ref or directory>"
    printf '%s\n' "$library"
    return 0
  fi
  # A directory is taken as an absolute path: config is read from anywhere.
  if [[ -d "$ref" ]]; then
    ref="$(cd "$ref" && pwd)"
    [[ -f "$ref/flake.nix" ]] || die "$ref has no flake.nix; nix flake init -t <gotg>#library makes one"
  fi
  config_patch "$(jq -nc --arg l "$ref" '{library: $l}')"
  log "games are played from $ref"
  # And `gotg` in Nix's registry for this user, so it is `nix run gotg#ui`
  # and `nix search gotg zelda` from anywhere -- a path repeated on every
  # line was the whole of the interface's length. Best effort: a registry
  # Nix will not write leaves the long form, which still works.
  if "$(nix_bin)" registry add gotg "$ref" 2>/dev/null; then
    log "and \`gotg\` names it: nix run gotg#ui, nix search gotg zelda"
  else
    warn "could not add gotg to the flake registry; nix run $ref#ui still works"
  fi
}

# `gotg library --branch [name]`: the GOTG branch the library follows, or
# follow another (docs/ci-flow.md: the owner's machines follow development).
# The pin then moves to that branch's head and gotg and the picker rebuild;
# `update` and the picker's chip compare with it from then on.
library_branch() {
  local branch="${1:-}" library flake
  case "$branch" in
    -h | --help)
      command_help library
      return 0
      ;;
  esac
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured; gotg library <flake ref or directory>"
  flake="$library/flake.nix"
  if [[ -z "$branch" ]]; then
    branch="$(sed -nE -e 's|.*gotg\.url = "github:[^/"]+/[^/"]+/([^"]+)";.*|\1|p' \
      -e 's|.*gotg\.url = "tarball\+https?://[^"]*/source/([^"]+)";.*|\1|p' "$flake" 2>/dev/null | head -n1)"
    [[ -n "$branch" && "$branch" != HEAD ]] || branch="the repository's default branch"
    printf '%s\n' "$branch"
    return 0
  fi
  # A slash would need github:'s ?ref= form; a leading dash is an option.
  [[ "$branch" =~ ^[A-Za-z0-9._][A-Za-z0-9._-]*$ ]] || die "not a branch name this can follow: $branch"
  library_writable "$library" || die "the library at $library is not a directory this can write"
  if grep -qE 'gotg\.url = "tarball\+https?://[^"]*/source/[^"]*";' "$flake"; then
    sed -i -E "s|(gotg\.url = \"tarball\+https?://[^\"]*/source)/[^\"]*\";|\1/$branch\";|" "$flake"
  elif grep -qE 'gotg\.url = "github:[^/"]+/[^/"]+(/[^"]*)?";' "$flake"; then
    sed -i -E "s|(gotg\.url = \"github:[^/\"]+/[^/\"]+)(/[^\"]*)?\";|\1/$branch\";|" "$flake"
  else
    die "$flake does not name gotg as <server>/source or github:<owner>/<repo>; set its gotg.url by hand"
  fi
  log "the library follows $branch"
  library_update_self
}

# A library made before the repository was private pins it on GitHub, which
# its token cannot read: the same branch from its server's /source -- once
# that answers, so an update against an older server changes nothing.
library_off_github() {
  local library="$1" flake="$1/flake.nix" branch server
  [[ "${GOTG_KEEP_GITHUB:-0}" != 1 ]] || return 0
  grep -qE 'gotg\.url = "github:dscrawford/GamesOnTheGo(/[^"]*)?";' "$flake" 2>/dev/null || return 0
  library_writable "$library" || return 0
  server="$(sed -nE 's|^[[:space:]]*server = "(https?://[^"]+)";.*|\1|p' "$flake" | head -n1)"
  server="${server%/}"
  [[ "$server" =~ ^https?://[A-Za-z0-9.:-]+(/[A-Za-z0-9._/-]*)?$ ]] || return 0
  branch="$(sed -nE 's|.*gotg\.url = "github:dscrawford/GamesOnTheGo/([^"]+)";.*|\1|p' "$flake" | head -n1)"
  branch="${branch:-HEAD}"
  service_have && service_curl -fsS --max-time 30 -o /dev/null -I "$server/source/$branch" 2>/dev/null || return 0
  sed -i -E "s|gotg\.url = \"github:dscrawford/GamesOnTheGo(/[^\"]*)?\";|gotg.url = \"tarball+$server/source/$branch\";|" "$flake" ||
    return 0
  log "the library now fetches GOTG from $server/source/$branch"
  # A machine logged in before /source may have no netrc Nix itself reads
  # (root's /etc/nix/netrc was only warned about); a plain `nix flake update`
  # would 401 from here on. What login does, without a new login.
  local token
  token="$(jq -r '.token // empty' "$(saves_api_file)" 2>/dev/null)"
  [[ -z "$token" ]] || login_netrc "$server" "$token" || true
}

# The picker's chip: the pin moved to origin's head, then the client and the
# picker (and the stream roots) rebuilt; a failure or a TERM before they are
# placed puts the lock and both roots back. Games need no rebuild: a rooted
# game runs the app root's client.
library_update_self() {
  local library
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: set GOTG_LIBRARY, or \`library\` in $GOTG_CONFIG_FILE"
  library_writable "$library" ||
    die "the library at $library is not a directory this can write; its pin cannot be moved from here"
  [[ -f "$library/flake.lock" ]] || die "the library at $library has no flake.lock to move"
  local results
  results="$(mktemp)"
  with_lock "$GOTG_STATE_DIR/locks/library.lock" "" "" _library_update_cleaned "$library" 0 "$results"
  rm -f "$results"
  foreign_gl_sync
  library_refresh_picker_art
  clean_collect_after_update 1
}

# The picker's Steam artwork from the client just placed, which is the one
# that has the new pictures; nothing on a machine without the Steam entry.
library_refresh_picker_art() {
  local app="$GOTG_APP_ROOT/bin/gotg"
  [[ -x "$app" ]] || return 0
  "$app" steam art picker --if-present >&2 || warn "could not refresh GOTG's artwork in Steam"
}

library_writable() {
  [[ -d "$1" && -w "$1" && "$1" != /nix/store/* ]]
}

# What builtins.getFlake reads as `nix build <library>#…` would: a directory
# is a path flake, or a git one when it is a checkout.
library_flake_ref() {
  local library="$1"
  if [[ "$library" == /* && -d "$library" ]]; then
    if [[ -e "$library/.git" ]]; then
      printf 'git+file://%s' "$library"
    else
      printf 'path:%s' "$library"
    fi
  else
    printf '%s' "$library"
  fi
}

# Each package and game root as {out, drv}, {gone} or {error}; a game is its
# gotgRoot when its gotg has one. Names come in by the environment, not spliced.
# shellcheck disable=SC2016 # Nix, not shell
_LIBRARY_RESOLVE='
let
  args = builtins.fromJSON (builtins.getEnv "GOTG_EVAL_ROOTS");
  flake = builtins.getFlake args.ref;
  packages = flake.packages.${args.system} or { };
  legacy = flake.legacyPackages.${args.system} or { };
  answer = v:
    let
      got = builtins.tryEval (
        let r = if v == null then { gone = true; } else { out = v.outPath; drv = v.drvPath; };
        in builtins.deepSeq r r);
    in if got.success then got.value else { error = true; };
  walk = s: parts:
    if parts == [ ] then s
    else if builtins.isAttrs s && builtins.hasAttr (builtins.head parts) s
    then walk s.${builtins.head parts} (builtins.tail parts)
    else null;
  game = attr:
    let found = walk legacy (builtins.filter builtins.isString (builtins.split "[.]" attr));
    in if found == null then null else found.gotgRoot or found;
  each = f: names: builtins.listToAttrs (map (name: { inherit name; value = answer (f name); }) names);
in {
  packages = each (name: packages.${name} or null) args.packages;
  games = each game args.games;
}'

# library_resolve <library> "<package> ..." [game attr...]; empty on failure.
library_resolve() {
  local library="$1" names="$2" attr args
  shift 2
  for attr in "$@"; do
    [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || die "refusing to evaluate an attribute named $attr"
  done
  for attr in $names; do
    [[ "$attr" =~ ^[a-z][a-z0-9-]*$ ]] || die "refusing to evaluate a package named $attr"
  done
  mkdir -p "$GOTG_STATE_DIR"
  args="$(jq -nc --arg ref "$(library_flake_ref "$library")" --arg system "$(updates_system)" --arg names "$names" \
    '{ref: $ref, system: $system, packages: ($names | split(" ") | map(select(length > 0))), games: $ARGS.positional}' \
    --args "$@")"
  GOTG_EVAL_ROOTS="$args" timeout "${GOTG_UPDATE_EVAL_TIMEOUT:-600}" "$(nix_bin)" eval --json --impure \
    --expr "$_LIBRARY_RESOLVE" 2>"$GOTG_STATE_DIR/update-eval.log" || true
}

# Resolved again after the catalog moved, when the answer says a game is newer
# than the pinned catalog or the server has moved past the pin.
_library_resolve_or_follow() {
  local library="$1" names="$2" answer
  shift 2
  answer="$(library_resolve "$library" "$names" "$@")"
  if library_writable "$library" && {
    jq -e 'type == "object" and any(.games[]?; .gone == true)' <<<"$answer" >/dev/null 2>&1 ||
      grep -q "mismatch in field 'narHash'" "$GOTG_STATE_DIR/update-eval.log" 2>/dev/null
  }; then
    log "the library's catalog is behind a game here, or has moved on; updating it"
    "$(nix_bin)" flake update catalog --flake "$library" >&2 || true
    answer="$(library_resolve "$library" "$names" "$@")"
  fi
  jq -e 'type == "object"' <<<"$answer" >/dev/null 2>&1 || answer='{}'
  printf '%s' "$answer"
}

# "<package>\t<link>" for each root an update keeps besides the games.
library_tool_roots() {
  printf 'gotg\t%s\n' "$GOTG_APP_ROOT"
  printf 'gotg-ui\t%s\n' "$GOTG_UI_ROOT"
  # With the library mounted (QA in the cluster) the catalog is the service's.
  [[ -n "${GOTG_LIBRARY_MOUNT:-}" ]] || printf 'catalog\t%s\n' "$GOTG_CACHE_FILE"
  local attr
  if [[ -L "$(stream_root)" && -f "$(stream_local_file)" ]]; then
    attr="$(stream_local attr)"
    if [[ "$attr" == stream-backend || "$attr" == stream-backend-nvidia ]]; then
      printf '%s\t%s\n' "$attr" "$(stream_root)"
      [[ ! -L "$(stream_bridge_root)" ]] || printf 'gotg-stream-bridge\t%s\n' "$(stream_bridge_root)"
    fi
  fi
  [[ ! -L "$(stream_client_root)" ]] || printf 'stream-client\t%s\n' "$(stream_client_root)"
}

# Whether <link> is a root to <out>. One level first: the catalog's out is
# itself a symlink, which readlink -f follows past.
_library_root_is() {
  [[ -L "$1" ]] && { [[ "$(readlink "$1")" == "$2" ]] || [[ "$(readlink -f "$1")" == "$2" ]]; }
}

# <out> <link>: the link made a GC root to out, unless it already is one.
_library_place() {
  local out="$1" link="$2"
  _library_root_is "$link" "$out" && return 0
  "$(nix_bin)" build "$out" -o "$link"
}

# The cache may still be a plain file from the service: kept until replaced.
_library_place_catalog() {
  local out="$1" kept=""
  if [[ -e "$GOTG_CACHE_FILE" && ! -L "$GOTG_CACHE_FILE" ]]; then
    kept="$GOTG_CACHE_FILE.prev"
    mv -f "$GOTG_CACHE_FILE" "$kept"
  fi
  if ! _library_place "$out" "$GOTG_CACHE_FILE"; then
    [[ -z "$kept" ]] || mv -f "$kept" "$GOTG_CACHE_FILE"
    warn "could not place the library's catalog; showing the one it had"
    return 0
  fi
  [[ -z "$kept" ]] || rm -f "$kept"
  manifest_cached || warn "the catalog the library pins is not valid GOTG JSON"
}

# A backend missing what this client runs never replaces one that has it.
_library_place_stream() {
  local attr="$1" out="$2" link="$3" lacks
  lacks="$(stream_root_lacks "$out")"
  if [[ -n "$lacks" && -L "$link" && -z "$(stream_root_lacks "$link")" ]]; then
    warn "the library builds a $attr without $lacks: its gotg is older than this command; kept the backend already at $link"
    return 0
  fi
  _library_place "$out" "$link" || return 1
  [[ -z "$lacks" ]] || warn "the library builds a $attr without $lacks; no game can be streamed from here until: gotg update"
  log "$attr: up to date (the running host picks it up at the next login)"
}

# The update, then what it replaced kept or let go (clean.sh).
_library_update_cleaned() {
  local snapshot
  snapshot="$(clean_snapshot)"
  _library_update_locked "$@"
  clean_after_update "$snapshot"
}

# <library> <games: 0|1> <results>: one flake update, one evaluation, one
# build; "attr<TAB>same|built|gone|failed" per game to results.
_library_update_locked() {
  local library="$1" with_games="$2" results="$3" moved=0
  local app_was ui_was answer name link
  export GOTG_NO_DIALOG=1
  : >"$results"
  library_writable "$library" && [[ -f "$library/flake.lock" ]] && moved=1
  app_was="$(readlink "$GOTG_APP_ROOT" 2>/dev/null || true)"
  ui_was="$(readlink "$GOTG_UI_ROOT" 2>/dev/null || true)"
  _update_self_relink() {
    if [[ -n "$2" ]]; then
      ln -sfn "$2" "$1"
    elif [[ -L "$1" ]]; then
      rm -f "$1"
    fi
  }
  _update_self_undo() {
    trap - TERM INT HUP
    _update_self_relink "$GOTG_APP_ROOT" "$app_was"
    _update_self_relink "$GOTG_UI_ROOT" "$ui_was"
    [[ -f "$library/flake.lock.before-update" ]] || return 0
    mv -f "$library/flake.lock.before-update" "$library/flake.lock"
    warn "the library's lock is back as it was; nothing was changed"
  }
  _update_self_fail() {
    _update_self_undo
    die "$1"
  }
  if ((moved)); then
    library_off_github "$library"
    cp -f "$library/flake.lock" "$library/flake.lock.before-update"
    trap '_update_self_undo; exit 143' TERM INT HUP
    log "moving the library to the newest gotg"
    "$(nix_bin)" flake update gotg catalog --flake "$library" >&2 || _update_self_fail "could not move the library's pin"
  fi

  local -a names=() links=() attrs=()
  while IFS=$'\t' read -r name link; do
    names+=("$name")
    links+=("$link")
  done < <(library_tool_roots)
  mapfile -t attrs < <(library_root_attrs)
  # The catalog just moved with the pin; only an unmoved library follows it.
  if ((moved)); then
    answer="$(library_resolve "$library" "${names[*]}" "${attrs[@]}")"
    jq -e 'type == "object"' <<<"$answer" >/dev/null 2>&1 || answer='{}'
  else
    answer="$(_library_resolve_or_follow "$library" "${names[*]}" "${attrs[@]}")"
  fi

  # What moved, as one build. A root already at its answer is not asked for.
  local -A outs=() drvs=() placed=()
  local -a build=() games_built=() alone=()
  local i out drv kind root stamp
  stamp="$(library_stamp "$library")"
  local printed="$GOTG_STATE_DIR/update-built.txt"
  : >"$printed"
  # An abort no tryEval catches fails the whole evaluation: build each root alone.
  if [[ "$answer" == '{}' ]]; then
    warn "the library did not evaluate as a whole ($GOTG_STATE_DIR/update-eval.log); building each root alone"
    for i in "${!names[@]}"; do
      name="${names[$i]}"
      out="$("$(nix_bin)" build "$library#$name" --no-link --print-out-paths 2>>"$GOTG_STATE_DIR/update-eval.log" | tail -n1)" || true
      # With no pin to put back, straight into the root, as before batching.
      if [[ -z "$out" ]] && ((!moved)) && [[ "$name" != catalog ]] &&
        "$(nix_bin)" build "$library#$name" -o "${links[$i]}" 2>>"$GOTG_STATE_DIR/update-eval.log"; then
        out="$(readlink -f "${links[$i]}")"
        placed["$name"]=1
      fi
      [[ -z "$out" ]] || {
        outs["$name"]="$out"
        printf '%s\n' "$out" >>"$printed"
      }
    done
  fi
  while IFS=$'\t' read -r name out drv; do
    outs["$name"]="$out"
    drvs["$name"]="$drv"
  done < <(jq -r '.packages // {} | to_entries[] | select((.value.out | type) == "string" and (.value.drv | type) == "string")
                  | [.key, .value.out, .value.drv] | join("\t")' <<<"$answer")
  for i in "${!names[@]}"; do
    name="${names[$i]}"
    out="${outs[$name]:-}"
    [[ -n "$out" ]] || continue
    _library_root_is "${links[$i]}" "$out" || [[ -z "${drvs[$name]:-}" ]] ||
      build+=("${drvs[$name]}^out")
  done
  if ((with_games)); then
    while IFS=$'\t' read -r name kind out drv; do
      root="$(library_games_dir)/$name"
      case "$kind" in
        gone) printf '%s\tgone\n' "$name" >>"$results" ;;
        build)
          if [[ -e "$root" && "$(readlink -f "$root")" == "$out" ]]; then
            [[ "$(cat "$root.by" 2>/dev/null)" == "$stamp" ]] || printf '%s' "$stamp" >"$root.by"
            printf '%s\tsame\n' "$name" >>"$results"
          else
            build+=("$drv^out")
            games_built+=("$name")
            outs["game:$name"]="$out"
          fi
          ;;
        *) alone+=("$name") ;;
      esac
    done < <(
      for name in "${attrs[@]}"; do printf '%s\n' "$name"; done |
        jq -Rr --argjson a "$answer" '
          . as $k | ($a.games[$k] // {}) as $v
          | if $v.gone == true then [$k, "gone", "", ""]
            elif ($v.out | type) == "string" and ($v.drv | type) == "string" then [$k, "build", $v.out, $v.drv]
            else [$k, "alone", "", ""] end
          | join("\t")'
    )
  fi
  if ((${#build[@]} > 0)); then
    ((${#games_built[@]} == 0)) || log "rebuilding ${#games_built[@]} game(s)"
    local -a jobs=(--max-jobs 2 --cores 4)
    [[ -z "${GOTG_UPDATE_JOBS:-}" ]] || jobs=(--max-jobs "$GOTG_UPDATE_JOBS")
    # --keep-going: one root that does not build is that root's problem.
    _nix_drawn build --keep-going --no-link --print-out-paths "${jobs[@]}" "${build[@]}" >>"$printed" || true
  fi
  _library_built() { [[ -e "$1" ]] || grep -qxF "$1" "$printed"; }
  _library_place_tool() { [[ -n "${placed[$1]:-}" ]] || _library_place "$2" "$3"; }

  # The client and the picker first: the last things that may undo the lock.
  for i in "${!names[@]}"; do
    name="${names[$i]}"
    link="${links[$i]}"
    out="${outs[$name]:-}"
    case "$name" in
      gotg | gotg-ui)
        if [[ -z "$out" ]] || ! _library_built "$out" || ! _library_place_tool "$name" "$out" "$link"; then
          if ((moved)) || [[ "$name" == gotg ]]; then
            _update_self_fail "could not build $name from $library (see $GOTG_STATE_DIR/update-eval.log)"
          fi
          warn "$name: could not build; see $GOTG_STATE_DIR/update-eval.log"
          continue
        fi
        log "$name: up to date"
        ;;
    esac
  done
  trap - TERM INT HUP
  rm -f "$library/flake.lock.before-update"
  stamp="$(library_stamp "$library")"
  for i in "${!names[@]}"; do
    name="${names[$i]}"
    link="${links[$i]}"
    out="${outs[$name]:-}"
    case "$name" in
      gotg | gotg-ui) continue ;;
    esac
    if [[ -z "$out" ]] || ! _library_built "$out"; then
      case "$name" in
        catalog) warn "could not read the catalog from $library; showing the one it has" ;;
        *) warn "$name stayed where it was; it could not be built from $library" ;;
      esac
      continue
    fi
    case "$name" in
      catalog) _library_place_catalog "$out" ;;
      stream-backend | stream-backend-nvidia) _library_place_stream "$name" "$out" "$link" || warn "$name stayed where it was" ;;
      gotg-stream-bridge)
        if _library_place "$out" "$link"; then
          log "gotg-stream-bridge: up to date (the running bridge picks it up at the next login)"
          stream_bridge_readdress
        fi
        ;;
      *) _library_place_tool "$name" "$out" "$link" && log "$name: up to date" ;;
    esac
  done
  for name in "${games_built[@]}"; do
    root="$(library_games_dir)/$name"
    out="${outs["game:$name"]}"
    if _library_built "$out" && "$(nix_bin)" build "$out" -o "$root"; then
      printf '%s' "$stamp" >"$root.by"
      printf '%s\tbuilt\n' "$name" >>"$results"
    else
      printf '%s\tfailed\n' "$name" >>"$results"
    fi
  done
  for name in "${alone[@]}"; do
    local rc=0
    library_build "$library" "$name" || rc=$?
    case "$rc" in
      0) kind=built ;;
      3) kind=gone ;;
      *) kind=failed ;;
    esac
    printf '%s\t%s\n' "$name" "$kind" >>"$results"
  done
  rm -f "$printed"
  # What the check would work out, from the answer already in hand.
  if [[ "$answer" != '{}' ]]; then
    updates_record "$library" "$answer" "$moved"
  fi
}

# Writes "attr<TAB>same|built|gone|failed" per root to $2. Moved roots share
# one parallel `nix build --keep-going` of one evaluation; one the evaluation
# could not answer for is built alone, so its error is its own.
library_build_roots() {
  local library="$1" results="$2" answer stamp attr kind out drv root rc
  shift 2
  : >"$results"
  (($# > 0)) || return 0
  mkdir -p "$(library_games_dir)" "$GOTG_STATE_DIR"
  answer="$(_library_resolve_or_follow "$library" "" "$@")"
  stamp="$(library_stamp "$library")"
  local -a build=() alone=() attrs_built=()
  local -A outs=()
  while IFS=$'\t' read -r attr kind out drv; do
    root="$(library_games_dir)/$attr"
    case "$kind" in
      gone) printf '%s\tgone\n' "$attr" >>"$results" ;;
      build)
        if [[ -e "$root" && "$(readlink -f "$root")" == "$out" ]]; then
          [[ "$(cat "$root.by" 2>/dev/null)" == "$stamp" ]] || printf '%s' "$stamp" >"$root.by"
          printf '%s\tsame\n' "$attr" >>"$results"
        else
          build+=("$drv^out")
          attrs_built+=("$attr")
          outs["$attr"]="$out"
        fi
        ;;
      *) alone+=("$attr") ;;
    esac
  done < <(
    for attr in "$@"; do printf '%s\n' "$attr"; done |
      jq -Rr --argjson a "$answer" '
        . as $k | ($a.games[$k] // {}) as $v
        | if $v.gone == true then [$k, "gone", "", ""]
          elif ($v.out | type) == "string" and ($v.drv | type) == "string" then [$k, "build", $v.out, $v.drv]
          else [$k, "alone", "", ""] end
        | join("\t")'
  )
  if ((${#build[@]} > 0)); then
    log "rebuilding ${#build[@]} game(s)"
    local -a jobs=()
    [[ -z "${GOTG_UPDATE_JOBS:-}" ]] || jobs=(--max-jobs "$GOTG_UPDATE_JOBS")
    _nix_drawn build --keep-going --no-link "${jobs[@]}" "${build[@]}" >&2 || true
    for attr in "${attrs_built[@]}"; do
      root="$(library_games_dir)/$attr"
      out="${outs[$attr]}"
      if [[ -e "$out" ]] && "$(nix_bin)" build "$out" -o "$root"; then
        printf '%s' "$stamp" >"$root.by"
        printf '%s\tbuilt\n' "$attr" >>"$results"
      else
        printf '%s\tfailed\n' "$attr" >>"$results"
      fi
    done
  fi
  for attr in "${alone[@]}"; do
    rc=0
    library_build "$library" "$attr" || rc=$?
    case "$rc" in
      0) kind=built ;;
      3) kind=gone ;;
      *) kind=failed ;;
    esac
    printf '%s\t%s\n' "$attr" "$kind" >>"$results"
  done
}

# One game brought up to date: every root it has here -- the plain game and
# its variants, each an output of its own -- rebuilt from the library as it
# is, and then whatever its install lacks fetched (an update, DLC, a pack:
# download.sh's top-up). What Play would do on its way to the game, done
# now without playing; what the picker's Update row runs.
library_update_game() {
  local key="$1" library attr kind results found=0 failed=0 game
  [[ "$key" =~ ^[a-z0-9][a-z0-9_-]*/[a-z]{3,5}\.[a-z0-9][a-z0-9_]*$ ]] || die "usage: gotg update <platform>/<id>"
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: set GOTG_LIBRARY, or \`library\` in $GOTG_CONFIG_FILE"
  local -a attrs=()
  while IFS= read -r attr; do
    [[ -n "$attr" && "$(updates_attr_key "$attr")" == "$key" ]] || continue
    attrs+=("$attr")
  done < <(library_root_attrs)
  found=${#attrs[@]}
  results="$(mktemp)"
  local snapshot
  snapshot="$(clean_snapshot)"
  library_build_roots "$library" "$results" "${attrs[@]}"
  clean_after_update "$snapshot"
  clean_collect_after_update 0
  while IFS=$'\t' read -r attr kind; do
    case "$kind" in
      same | built) log "$attr: up to date" ;;
      gone) warn "$attr is no longer in the library; its last build still runs" ;;
      *)
        warn "$attr: could not rebuild; the build already here still runs"
        failed=$((failed + 1))
        ;;
    esac
  done <"$results"
  rm -f "$results"
  ((found > 0)) || log "$key has no build here yet; a play will make one"
  if manifest_cached && game="$(manifest_find "$key" 2>/dev/null)"; then
    _top_up_extras "$game"
  fi
  ((failed == 0)) || die "$failed build(s) of $key did not finish"
}

# The attributes with a root under games/: platform.region.name, a variant
# after it. A root's stamp and an install's spec sit beside them and are not
# games; nothing else is expected there, and anything else is left alone.
library_root_attrs() {
  local root attr
  for root in "$(library_games_dir)"/*; do
    [[ -e "$root" ]] || continue
    attr="$(basename "$root")"
    [[ "$attr" != *.by && "$attr" != *.spec ]] || continue
    [[ "$attr" =~ $GOTG_ROOT_ATTR_RE ]] || continue
    printf '%s\n' "$attr"
  done
}

# Every root here rebuilt from the library, following origin first when the
# library is writable, then the GL those roots name.
cmd_update() {
  local library root attr failed=0 offer=ask
  [[ "${1:-}" == --check ]] || updates_stay_awake
  case "${1:-}" in
    --check)
      shift
      updates_check "$@"
      updates_json
      return 0
      ;;
    */*)
      library_update_game "$1"
      return 0
      ;;
    self)
      shift
      [[ "${1:-}" != --all-machines ]] || offer=all
      library_update_self
      machines_offer "$offer"
      # The last line, for the picker: where the new picker is.
      printf 'picker\t%s\n' "$(readlink -f "$GOTG_UI_ROOT")"
      return 0
      ;;
    "") ;;
    --all-machines) offer=all ;;
    *) die "usage: gotg update [--check [--force] | self [--all-machines] | <platform>/<id> | --all-machines]" ;;
  esac
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: set GOTG_LIBRARY, or \`library\` in $GOTG_CONFIG_FILE"
  local kind results same=0
  local -a gone=()
  results="$(mktemp)"
  with_lock "$GOTG_STATE_DIR/locks/library.lock" "" "" _library_update_cleaned "$library" 1 "$results"
  while IFS=$'\t' read -r attr kind; do
    root="$(library_games_dir)/$attr"
    case "$kind" in
      same) same=$((same + 1)) ;;
      built) log "$attr: up to date" ;;
      # Not removed for the person: the last build still runs, saves and
      # all, and may be the one they wanted.
      gone)
        gone+=("$attr")
        warn "$attr is no longer in the library; its last build still runs. To let it go: gotg clean --gone"
        ;;
      *)
        warn "$attr: could not rebuild; the build already here still runs"
        failed=$((failed + 1))
        ;;
    esac
  done <"$results"
  rm -f "$results"
  clean_record_gone "${gone[@]}"
  ((same == 0)) || log "$same game(s) already up to date; nothing built for them"
  foreign_gl_sync
  library_refresh_picker_art
  machines_offer "$offer"
  clean_collect_after_update 0
  ((failed == 0)) || die "$failed game(s) did not rebuild"
}
