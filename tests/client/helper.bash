# shellcheck shell=bash
# Test harness: an isolated HOME plus the real GOTG service, so nothing here
# can reach the real cluster or touch the real ~/Games.

setup_env() {
  # Neither a terminal nor a display, which is how gotg runs under Steam and the
  # only way these can be deterministic: with a display inherited from whoever
  # ran bats, a download or a build waits on a zenity dialog nobody is watching.
  unset DISPLAY WAYLAND_DISPLAY

  export TEST_TMP="$BATS_TEST_TMPDIR"
  # A real busctl would put every test's launch in a real scope on the desk.
  export GOTG_BUSCTL="$TEST_TMP/no-busctl"
  # Nor a real inhibitor: an update under test would hold the desk awake.
  export GOTG_INHIBIT_BIN="$TEST_TMP/no-inhibit"
  unset GOTG_AWAKE
  export GOTG_CONFIG_DIR="$TEST_TMP/config"
  export GOTG_STATE_DIR="$TEST_TMP/state"
  export GOTG_GAMES_DIR="$TEST_TMP/Games"
  export GOTG_CONFIG_FILE="$GOTG_CONFIG_DIR/config.json"
  export GOTG_CACHE_FILE="$GOTG_STATE_DIR/manifest.json"
  export GOTG_PARTIAL_DIR="$GOTG_GAMES_DIR/.gotg-partial"
  export GOTG_ROOTS_DIR="$GOTG_STATE_DIR/roots"
  export GOTG_ENV_STATE_DIR="$GOTG_STATE_DIR/env"
  export GOTG_SAVES_DIR="$GOTG_STATE_DIR/saves"
  export GOTG_APP_ROOT="$GOTG_STATE_DIR/app"
  # Never the real one: login writes Nix's netrc-file there, and a test run
  # from a desk would otherwise reach the person's own nix.conf.
  export XDG_CONFIG_HOME="$TEST_TMP/xdg-config"
  # Never the real Steam library: a test that ran `steam picker` without a
  # file of its own, outside the sandbox, put "Games On The Go" pointing at
  # a bats tmpdir into a real shortcuts.vdf. Tests that want a particular
  # file still set this themselves.
  export GOTG_STEAM_SHORTCUTS="$TEST_TMP/steam-shortcuts.vdf"
  export GOTG_LOG_DIR="$GOTG_STATE_DIR/logs"

  # A backstop, not a setting: every path above is already under TEST_TMP, and
  # this is for the one that is not -- a new code path that falls back to
  # $HOME/... would otherwise write into the real home of whoever ran bats.
  # (nix.conf, ~/Games, ~/.config are all reached that way.)
  export HOME="$TEST_TMP/home"
  mkdir -p "$HOME"

  # Artwork has a source that needs no key, so it is reached on any `steam add`
  # — including from tests that are not about artwork at all. Pointed at a
  # closed port by default: refused instantly, and no test can quietly depend
  # on the internet. The ones that mean to override it.
  export GOTG_LIBRETRO_URL="http://127.0.0.1:1"
  # And its fallback, GitHub, for the same reason.
  export GOTG_LIBRETRO_GITHUB_API="http://127.0.0.1:1"
  export GOTG_LIBRETRO_GITHUB_RAW="http://127.0.0.1:1"

  # A host with GL of its own, as NixOS is, whatever machine runs the tests:
  # the build sandbox has no /run/opengl-driver, and every launch and sync
  # there would go fetching mesa. foreign-gl.bats moves it where it means to.
  export GOTG_HOST_GL="$TEST_TMP"

  # Never the session's: sockets a test makes (danstick's, a stream's) stay its own.
  export XDG_RUNTIME_DIR="$TEST_TMP/xdg-runtime"
  # Its sleep would hold bats' output open past every launch.
  export GOTG_VIEW_CHECK=0
  mkdir -p -m 700 "$XDG_RUNTIME_DIR" "$TEST_TMP/ready"
  # Unique across parallel tests and copies of the suite: name anything another
  # run can see (a session id in /proc, a lock) after it, never a constant like s1.
  export GOTG_TEST_ID="t$BASHPID-${BATS_SUITE_TEST_NUMBER:-0}-$RANDOM"

  mkdir -p "$GOTG_GAMES_DIR"
}

# A stand-in says it is up by touching its ready file; the test waits on that,
# not on time:
#   make_stub "$bin" "touch '$(ready_file sunshine)'" 'exec sleep 300'
#   wait_ready 5 sunshine
ready_file() { printf '%s/ready/%s\n' "$TEST_TMP" "$1"; }
wait_ready() { wait_for "$1" test -e "$(ready_file "$2")"; }

# Whether <pid>'s argv[0] is <name>: an `exec -a` has happened.
argv0_is() {
  local first
  IFS= read -r -d '' first <"/proc/$1/cmdline" 2>/dev/null || [[ -n "${first:-}" ]] || return 1
  [[ "$first" == "$2" ]]
}

has_exited() { ! kill -0 "$1" 2>/dev/null; }

# Whether <pid> has a handler in for <signal> (TERM, USR1): sent before, the
# signal's default action ends the process and the test proves nothing.
handles_signal() {
  local num caught
  num="$(kill -l "$2")" || return 1
  caught="$(awk '/^SigCgt:/ { print $2 }' "/proc/$1/status" 2>/dev/null)"
  [[ -n "$caught" ]] && (((16#$caught >> (num - 1)) & 1))
}

# Poll for a condition instead of sleeping for as long as it might take:
#
#   wait_for <seconds> <command...>
#
# Returns as soon as the command succeeds, and 1 if it still fails after the
# time is up. Every fixed `sleep N` before an assertion is either too long (a
# slow suite) or too short (a flaky one, on a loaded machine); the condition
# the test is waiting for is nearly always something it can ask about.
wait_for() {
  local tries=$(($1 * 10)) i
  shift
  for ((i = 0; i < tries; i++)); do
    if "$@"; then return 0; fi
    sleep 0.1
  done
  "$@"
}

# A script standing in for a program: its shebang is this machine's bash (the
# build sandbox has no /usr/bin/env) and each argument after the path is one
# line of its body. Single-quote the lines, so that what is written is what is
# typed here and `$1`, `$*` and `$LOG` are read when the stub runs.
make_stub() {
  local path="$1"
  shift
  mkdir -p "$(dirname "$path")"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf '%s\n' "$@"
  } >"$path"
  chmod +x "$path"
}

# start_mock <command...>: a background stand-in that binds port 0 and prints
# its port; sets MOCK_PID and MOCK_PORT. A port picked before the bind can be
# taken by a parallel test first (#395). Not in $(...): stop_mock waits on it.
start_mock() {
  local out i
  out="$(mktemp "$TEST_TMP/mock.XXXXXX")"
  # Its stdout to a file: a mock left holding the test's stdout hangs bats.
  "$@" >"$out" &
  MOCK_PID=$!
  MOCK_PORT=""
  for ((i = 0; i < 100; i++)); do
    # read fails until the whole line, newline included, is there.
    if read -r MOCK_PORT <"$out" && [[ "$MOCK_PORT" =~ ^[0-9]+$ ]]; then return 0; fi
    if ! kill -0 "$MOCK_PID" 2>/dev/null; then break; fi
    sleep 0.1
  done
  echo "$1 did not say its port" >&2
  return 1
}

# The old one gone before anything new starts, so no two run at once.
stop_mock() {
  [[ -n "${1:-}" ]] || return 0
  kill "$1" 2>/dev/null || true
  wait "$1" 2>/dev/null || true
}

# hold_port [--lend]: a port bound but never listened on while MOCK_PID lives.
# Bare, it refuses everything: an upstream that is down. --lend lets a
# SO_REUSEADDR server (http.server) listen there, for a port named up front.
hold_port() {
  start_mock python3 -c '
import signal, socket, sys
s = socket.socket()
if sys.argv[1:] == ["--lend"]:
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("0.0.0.0", 0))
print(s.getsockname()[1], flush=True)
signal.pause()
' "$@"
}

# The GOTG service itself, real rather than mocked: the saves conflict rules
# live server-side now, and a stand-in would only ever test a copy of them.
start_saves_service() {
  export SAVES_DATA_DIR="$TEST_TMP/service-saves"
  export SERVICE_FILES_DIR="$TEST_TMP/service-files"
  export SERVICE_LIBRARY_DIR="$TEST_TMP/library"
  mkdir -p "$SERVICE_FILES_DIR" "$SERVICE_LIBRARY_DIR" "$TEST_TMP/service-state"
  export SERVICE_PORT SERVICE_ADMIN_PORT=""
  # SERVICE_SPLIT_ADMIN=1: administration on a listener of its own, as the
  # deployment has it. Both ports are named up front, so both are lent.
  local split=() lenders=() port=0
  if [[ -n "${SERVICE_SPLIT_ADMIN:-}" ]]; then
    hold_port --lend || return 1
    lenders+=("$MOCK_PID") port=$MOCK_PORT
    hold_port --lend || { stop_mock "${lenders[0]}"; return 1; }
    lenders+=("$MOCK_PID") SERVICE_ADMIN_PORT=$MOCK_PORT
    split=(GOTG_ADMIN_PORT="$SERVICE_ADMIN_PORT" GOTG_ADMIN_URL="http://127.0.0.1:$SERVICE_ADMIN_PORT"
      GOTG_PUBLIC_URL="http://127.0.0.1:$port")
  fi
  # There before the poll reads it: sed on a missing file exits 2, and errexit ends setup.
  : >"$TEST_TMP/service.log"
  env "${split[@]}" PYTHONUNBUFFERED=1 GOTG_PROXY_TOKEN="test-token" GOTG_SAVES_DIR="$SAVES_DATA_DIR" \
    GOTG_FILES_DIR="$SERVICE_FILES_DIR" \
    GOTG_LIBRARY_ROOTS="$SERVICE_LIBRARY_DIR" \
    GOTG_CATALOG_DB="$TEST_TMP/service-state/catalog.db" \
    GOTG_INDEX_TOKEN="index-token" \
    GOTG_ART_DIR="$TEST_TMP/service-art" \
    GOTG_LOGS_DIR="$TEST_TMP/service-logs" \
    GOTG_PORTS_DIR="$TEST_TMP/service-ports" \
    GOTG_ADMIN_TOKEN="admin-token" \
    GOTG_LIBRARY_TOKEN="library-token" \
    GOTG_TOKENS_DB="$TEST_TMP/service-state/tokens.db" \
    GOTG_HOSTS_DB="$TEST_TMP/service-state/hosts.db" \
    GOTG_MACHINES_DB="$TEST_TMP/service-state/machines.db" \
    GOTG_PLAYED_DB="$TEST_TMP/service-state/played.db" \
    GOTG_STREAM_TOKEN="stream-token" \
    GOTG_STREAM_ALLOW_NETWORKS="127.0.0.0/8,::1/128" \
    PORT="$port" \
    "${GOTG_SERVICE_BIN:-gotg-proxy}" >"$TEST_TMP/service.log" 2>&1 &
  export SERVICE_PID=$!

  local i said lender
  for ((i = 0; i < 100; i++)); do
    said="$(sed -n 's/^gotg service on :\([0-9]*\),.*/\1/p' "$TEST_TMP/service.log")"
    [[ -z "$said" ]] || break
    kill -0 "$SERVICE_PID" 2>/dev/null || break
    sleep 0.1
  done
  for lender in "${lenders[@]}"; do stop_mock "$lender"; done
  if [[ -n "$said" ]]; then
    SERVICE_PORT=$said
    export GOTG_SERVICE_URL="http://127.0.0.1:$SERVICE_PORT"
    return 0
  fi
  echo "the gotg service did not start:" >&2
  cat "$TEST_TMP/service.log" >&2
  return 1
}

stop_saves_service() { stop_mock "${SERVICE_PID:-}"; }

# What `gotg saves setup` writes: the one config that carries both artwork
# and saves to the one service.
write_api_config() {
  mkdir -p "$GOTG_CONFIG_DIR"
  chmod 700 "$GOTG_CONFIG_DIR"
  jq -n --arg url "$GOTG_SERVICE_URL" --arg token "${1:-test-token}" \
    '{url: $url, token: $token}' >"$GOTG_CONFIG_DIR/api.json"
  chmod 600 "$GOTG_CONFIG_DIR/api.json"
}

# One file already in the service library, published as its own entry; with
# UNHASHED=1 the row has no sha256, as `--allow-unhashed` publishes it.
_publish_member() {
  local platform="$1" name="$2" title="$3" handler="$4" file="$5" sha
  sha="\"$(sha256sum "$file" | cut -d' ' -f1)\""
  [[ -z "${UNHASHED:-}" ]] || sha=null
  jq -n --arg h "$handler" --arg t "$title" --arg n "$name" --arg p "$file" \
    --argjson s "$(stat -c '%s' "$file")" --argjson m "$(stat -c '%Y' "$file")" --argjson sha "$sha" \
    '{handler: $h, title: $t,
      files: [{name: $n, path: $p, size_bytes: $s, mtime: $m, sha256: $sha}]}' |
    curl -gfsS -X PUT -H "Authorization: Bearer index-token" \
      --data-binary @- "$GOTG_SERVICE_URL/catalog/$platform/${name%.*}" >/dev/null
}

# Publish a game into the real service's library and catalog, the way the
# indexer would: bytes in the library root, a row through the index token.
add_game() {
  local platform="$1" name="$2" content="$3" title="${4:-A Game}"
  local handler="${5:-single_file}"
  mkdir -p "$SERVICE_LIBRARY_DIR/$platform"
  printf '%s' "$content" >"$SERVICE_LIBRARY_DIR/$platform/$name"

  local file="$SERVICE_LIBRARY_DIR/$platform/$name"
  _publish_member "$platform" "$name" "$title" "$handler" "$file"
}

# Publish a binary file into the service library and catalog. add_game pipes
# content through "$()", which drops NUL bytes — a zip cannot travel that way.
add_binary_game() {
  local platform="$1" src="$2" name="$3" title="${4:-A Game}" handler="${5:-single_file}"
  mkdir -p "$SERVICE_LIBRARY_DIR/$platform"
  cp "$src" "$SERVICE_LIBRARY_DIR/$platform/$name"

  local file="$SERVICE_LIBRARY_DIR/$platform/$name"
  _publish_member "$platform" "$name" "$title" "$handler" "$file"
}

# The harkinian shape end to end: a zipped ROM published under the handler the
# importer stamps, and the override that marks it. Merges into overrides.json
# so one test can publish several.
publish_unzip_game() {
  local id="$1" handler="${2:-no_intro_set}" inner="${3:-Zelda (USA).z64}"
  local mk="$TEST_TMP/mkzip-$id"
  mkdir -p "$mk"
  printf 'rom bytes' >"$mk/$inner"
  (cd "$mk" && zip -q "$id.zip" "$inner")
  add_binary_game n64 "$mk/$id.zip" "$id.zip" "Zelda" "$handler"

  local overrides="$GOTG_CONFIG_DIR/overrides.json"
  [ -f "$overrides" ] || echo '{}' >"$overrides"
  jq --arg k "n64/$id" '. + {($k): {unzip: true, target: "*.z64"}}' \
    "$overrides" >"$overrides.tmp"
  mv "$overrides.tmp" "$overrides"
}

# The old manifest-shaped seeding, kept for the suites that only need a row
# to exist: the entry lands in the service catalog, bytes optional.
add_manifest_entry() {
  local platform="$1" path="$2" type="$3" size="$4" sha="$5" title="$6"
  local name id
  name="$(basename "$path")"
  id="${name%.*}"
  [[ "$type" == "dir" ]] && id="$name"
  jq -n --arg t "$title" --arg n "$name" \
    --arg p "$SERVICE_LIBRARY_DIR/$platform/$name" \
    --argjson s "$size" --arg sha "$sha" \
    '{handler: "single_file", title: $t,
      files: [{name: $n, path: $p, size_bytes: $s, mtime: 1,
               sha256: (if $sha == "" then null else $sha end)}]}' |
    curl -gfsS -X PUT -H "Authorization: Bearer index-token" \
      --data-binary @- "$GOTG_SERVICE_URL/catalog/$platform/$id" >/dev/null
}

# One member added to an existing entry (or a fresh multi-member entry): the
# scene sets and trees. Callers build the entry JSON themselves when the shape
# matters; this covers the common cases.
add_member_game() {
  local platform="$1" id="$2" title="$3" handler="$4" files_json="$5"
  jq -n --arg h "$handler" --arg t "$title" --argjson f "$files_json" \
    '{handler: $h, title: $t, files: $f}' |
    curl -gfsS -X PUT -H "Authorization: Bearer index-token" \
      --data-binary @- "$GOTG_SERVICE_URL/catalog/$platform/$id" >/dev/null
}

# bats prints a test's own output only when it fails, so this trace costs
# nothing on a pass and, on a failure, says which call failed and why --
# --print-output-on-failure shows $output alone, never $stderr.
gotg() {
  run --separate-stderr "$GOTG_BIN" "$@"
  printf '$ gotg %s  [exit %s]\n' "$*" "$status"
  [[ -z "$stderr" ]] || printf '%s\n' "$stderr"
}

# Source the client's own libraries into the test shell.
#
# The blob layer has no command of its own, and reaching it through `gotg saves`
# would confound a backend fault with a conflict-model one — so these are called
# directly. Set up exactly as bin/gotg sets them up, from the installed package
# rather than the checkout, so what is tested is what is shipped.
load_client_libs() {
  local root
  # The packaged client's libraries are under share/gotg; a checkout's are
  # beside bin/, which is what a run from a desk has.
  root="$(cd "$(dirname "$GOTG_BIN")/../share/gotg" 2>/dev/null && pwd)" ||
    root="$(cd "$(dirname "$GOTG_BIN")/.." && pwd)"
  export GOTG_ROOT="$root"
  export GOTG_LIB="$root/lib"
  export GOTG_DATA="${GOTG_DATA:-$root/data}"
  export GOTG_TEMPLATES="$root/templates"
  export GOTG_ENV_DIR="${GOTG_ENV_DIR:-$root/env}"

  # shellcheck source=/dev/null
  source "$GOTG_LIB/all.sh"
}

# Play through a library, as `gotg play` does now (docs/nix-games.md), with
# nix stood in for (library-nix): a game's root runs the real `gotg launch
# --spec` against the fake environment fake_env made. NIX_LOG has the calls.
use_library() {
  export GOTG_LIBRARY="$TEST_TMP/library" NIX_LOG="${NIX_LOG:-$TEST_TMP/nix.log}"
  mkdir -p "$GOTG_LIBRARY"
  : >"$GOTG_LIBRARY/flake.nix"
  # With this machine's bash: the build sandbox has no /usr/bin/env.
  mkdir -p "$TEST_TMP/bin"
  sed "1s|.*|#!$(command -v bash)|" "$BATS_TEST_DIRNAME/library-nix" >"$TEST_TMP/bin/library-nix"
  chmod +x "$TEST_TMP/bin/library-nix"
  export GOTG_NIX="$TEST_TMP/bin/library-nix"
}

# A game's root, as library_build leaves it -- built from the library as it
# is -- with nothing downloaded: use_library's nix, and the stamp.
root_game() {
  local attr="$1" root="$GOTG_STATE_DIR/games/$1"
  mkdir -p "$GOTG_STATE_DIR/games"
  "$GOTG_NIX" build "$GOTG_LIBRARY#$attr" -o "$root" || return 1
  printf '%s' "$GOTG_LIBRARY" >"$root.by"
}

# A stand-in for a built environment: the GC root that `gotg play` execs, with no
# nix involved. Absolute shebang, because /usr/bin/env does not exist inside the
# nix build sandbox these run in.
fake_env() {
  local attr="$1"
  # A second word in the same `local` would expand $attr before it is assigned.
  local dir="$GOTG_ROOTS_DIR/$attr"
  local saves="${2:-[]}" excludes="${3:-[]}" title="${4:-}" states="${5:-null}"
  mkdir -p "$dir/bin" "$dir/share/gotg"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo "%s launched with: $*"\n' "$attr"
  } >"$dir/bin/gotg-play"
  chmod +x "$dir/bin/gotg-play"

  # The real derivation emits this beside the runnable; the saves commands read
  # it from the GC root rather than evaluating nix.
  jq -n --arg name "$attr" --argjson saves "$saves" --argjson excludes "$excludes" \
    --arg title "$title" --argjson states "$states" \
    '{version: 1, name: $name, saves: $saves, excludes: $excludes,
      legacy: [], states: $states}
     + (if $title != "" then {title: $title} else {} end)' \
    >"$dir/share/gotg/saves.json"
}

# The recipe a built harkinian env carries, on a root fake_env already made:
# unpack the zipped ROM into the bare destination directory.
stub_unzip_recipe() {
  local root="$GOTG_ROOTS_DIR/$1"
  {
    printf '#!%s\n' "$(command -v bash)"
    cat <<'SHIM'
handler="$1"; raw="$2"; dest="$3"
rm -rf "$dest"; mkdir -p "$dest"
unzip -q "$raw"/*.zip -d "$dest"
SHIM
  } >"$root/bin/gotg-recipe"
  chmod +x "$root/bin/gotg-recipe"
  jq -n '{handlers: ["single_file", "no_intro_set"]}' >"$root/share/gotg/recipe.json"
}

# A stand-in `nix`, so that building an environment can be tested where there is
# no nix to run. It records what it was asked to build and then produces the GC
# root, or — with "fail" — records it and gives up, as a build of a broken
# environment would.
stub_nix() {
  local mode="${1:-ok}"
  export NIX_LOG="$TEST_TMP/nix.log"
  export GOTG_FLAKE="$TEST_TMP/flake"
  export GOTG_NIX="$TEST_TMP/bin/nix"
  export SHIM_BASH
  SHIM_BASH="$(command -v bash)"
  mkdir -p "$GOTG_FLAKE" "$TEST_TMP/bin"
  : >"$GOTG_FLAKE/flake.nix"

  {
    printf '#!%s\n' "$SHIM_BASH"
    cat <<'SHIM'
printf '%s\n' "$*" >>"$NIX_LOG"
SHIM
    if [[ "$mode" == "fail" ]]; then printf 'exit 1\n'; fi
    # One environment whose build breaks, the rest fine.
    if [[ "$mode" == "fail-env" ]]; then printf '[[ "$*" != *"#env-broken"* ]] || exit 1\n'; fi
    cat <<'SHIM'
out=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "-o" ]]; then out="$arg"; fi
  prev="$arg"
done
[[ -n "$out" ]] || exit 1
mkdir -p "$out/bin"
{
  printf '#!%s\n' "$SHIM_BASH"
  printf 'echo "built launched with: $*"\n'
} >"$out/bin/gotg-play"
chmod +x "$out/bin/gotg-play"
exit 0
SHIM
  } >"$GOTG_NIX"
  chmod +x "$GOTG_NIX"
}
