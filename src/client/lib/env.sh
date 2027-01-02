# shellcheck shell=bash
# Which environment runs a game, and where it is.
#
# An environment is a nix derivation — see src/client/env — that wraps one emulator
# together with the arguments and settings a platform, or one particular game,
# needs, and always exposes the same binary, bin/gotg-play. Nix builds it as a
# dependency of the game's library output (docs/nix-games.md); nothing here
# builds one.
#
# Working out *which* environment a game wants never evaluates nix: it comes from
# the catalog entry and the names of the files in src/client/env -- the same rule
# as gotg.lib.catalog's, which checks.resolver holds them to. That keeps `list`,
# `info`, saves and configure working offline.

# A seam for the tests, which run where there is no nix.
nix_bin() { printf '%s' "${GOTG_NIX:-nix}"; }

# Per-game overrides are the one thing a person tweaks per machine, so a copy in
# the config directory wins over the one shipped in the store.
overrides_json() {
  if [[ -f "$GOTG_CONFIG_DIR/overrides.json" ]]; then
    printf '%s/overrides.json' "$GOTG_CONFIG_DIR"
  else
    printf '%s/overrides.json' "$GOTG_DATA"
  fi
}

# Per-game overrides, looked up by "platform/id" first then bare id.
override_field() {
  local game="$1" field="$2" id platform
  id="$(manifest_field "$game" id)"
  platform="$(manifest_field "$game" platform)"
  # "<platform>/*" is every game on a platform: each PS4 game is a tree.
  jq -r --arg k1 "$platform/$id" --arg k2 "$id" --arg k3 "$platform/*" --arg f "$field" \
    '(.[$k1][$f] // .[$k2][$f] // .[$k3][$f]) // empty' "$(overrides_json)"
}

# The variant a name stands for: its own file's, or the one <id>.json renames
# ("names": {"pc": "native"}), a split of a renamed build following it
# (native-2p is pc-2p). The files keep the old names because saves, installs and
# Steam's launchers are keyed by them. Anything else comes back as it was.
env_variant_of() {
  local platform="$1" id="$2" name="$3" json found="" of
  json="$GOTG_ENV_DIR/games/$platform/$id.json"
  if [[ -z "$name" || -f "$GOTG_ENV_DIR/games/$platform/$id.$name.nix" || ! -f "$json" ]]; then
    printf '%s' "$name"
    return 0
  fi
  # shellcheck disable=SC2016 # jq's $n
  local renamed='[(.names // {}) | to_entries[] | select(.value == $n) | .key][0] // empty'
  found="$(jq -r --arg n "$name" "$renamed" "$json" 2>/dev/null || true)"
  if [[ -z "$found" && "$name" =~ ^(.+)-([2-9])p$ ]]; then
    local screens="${BASH_REMATCH[2]}"
    of="$(jq -r --arg n "${BASH_REMATCH[1]}" "$renamed" "$json" 2>/dev/null || true)"
    [[ -z "$of" ]] || found="$of-${screens}p"
  fi
  printf '%s' "${found:-$name}"
}

# Whether a game's plain build runs: its <id>.json says plain_runs false when not.
env_plain_runs() {
  local json="$GOTG_ENV_DIR/games/$1/$2.json"
  [[ -f "$json" ]] || return 0
  [[ "$(jq -r '.plain_runs != false' "$json" 2>/dev/null || echo true)" == true ]]
}

# A build played only when named: <id>.json's hidden_variants, kept for the
# save set it owns (GTA VI's larp), or variants_for_gpus naming other cards
# than this one (GTA VI's PengVIn, which crashed NVIDIA's driver).
env_variant_hidden() {
  [[ -n "$(env_variant_hidden_why "$@")" ]]
}

# Why env_variant_hidden holds, as the end of a sentence about the build; nothing when it doesn't.
env_variant_hidden_why() {
  local json="$GOTG_ENV_DIR/games/$1/$2.json" cards
  [[ -n "$3" && -f "$json" ]] || return 0
  if [[ "$(jq -r --arg v "$3" '(.hidden_variants // []) | index($v) != null' "$json" 2>/dev/null)" == true ]]; then
    printf 'is kept for its saves'
    return 0
  fi
  cards="$(jq -r --arg v "$3" '.variants_for_gpus[$v] // empty | join(" ")' "$json" 2>/dev/null || true)"
  [[ -n "$cards" && " $cards " != *" $(env_gpu_vendor) "* ]] || return 0
  printf 'is offered on %s cards only' "${cards// / or }"
}

# This machine's graphics card vendor, by the rule the launchers embed (env/gpu.sh).
env_gpu_vendor() {
  (
    # shellcheck source=env/gpu.sh
    source "$GOTG_ROOT/env/gpu.sh"
    gotg_gpu_vendor
  )
}

# Whether <variant> is a build of the game that can be asked for by name.
env_variant_exists() {
  local platform="$1" id="$2" variant="$3"
  [[ "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || return 1
  [[ -f "$GOTG_ENV_DIR/games/$platform/$id.$variant.nix" ]] ||
    env_variant_names "$platform" "$id" | grep -xF -- "$variant" >/dev/null
}

# The variant a game plays when none is asked for: the user's star (stars.sh),
# else its <id>.json's default_variant_by_gpu for this machine's card, then its
# default_variant, when plain_runs is false (the picker's rule, gotg_ui/variants.py;
# /ports knows no card and keeps default_variant), else none. A star or default naming
# a build that is not here or is hidden is passed over. GOTG_PLAIN_ASKED (set by --plain,
# never exported) passes over the star alone: a plain build that does not run
# still gets the default.
env_default_variant() {
  local platform="$1" id="$2" json default star
  if [[ -z "${GOTG_PLAIN_ASKED:-}" ]] && star="$(star_of "$platform" "$id")"; then
    if [[ -z "$star" ]]; then
      env_plain_runs "$platform" "$id" && return 0
    elif env_variant_exists "$platform" "$id" "$star" && ! env_variant_hidden "$platform" "$id" "$star"; then
      printf '%s' "$star"
      return 0
    fi
  fi
  json="$GOTG_ENV_DIR/games/$platform/$id.json"
  [[ -f "$json" ]] || return 0
  local by_gpu=""
  if [[ "$(jq -r '.plain_runs == false and (.default_variant_by_gpu | type) == "object"' "$json" 2>/dev/null)" == true ]]; then
    by_gpu="$(jq -r --arg v "$(env_gpu_vendor)" '.default_variant_by_gpu[$v] // "" | strings' "$json" 2>/dev/null || true)"
  fi
  default="$(jq -r 'if .plain_runs == false then .default_variant // "" else "" end' "$json" 2>/dev/null || true)"
  if [[ "$by_gpu" =~ ^[a-z0-9][a-z0-9_-]*$ && -f "$GOTG_ENV_DIR/games/$platform/$id.$by_gpu.nix" ]] &&
    ! env_variant_hidden "$platform" "$id" "$by_gpu"; then
    printf '%s' "$by_gpu"
  elif [[ "$default" =~ ^[a-z0-9][a-z0-9_-]*$ && -f "$GOTG_ENV_DIR/games/$platform/$id.$default.nix" ]] &&
    ! env_variant_hidden "$platform" "$id" "$default"; then
    printf '%s' "$default"
  elif ! env_plain_runs "$platform" "$id"; then
    # No default declared: the first mod by name, where the picker starts too.
    local file
    for file in "$GOTG_ENV_DIR/games/$platform/$id".*.nix; do
      [[ -e "$file" ]] || continue
      default="${file##*/}"
      default="${default#"$id".}"
      default="${default%.nix}"
      [[ "$default" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || continue
      ! env_variant_hidden "$platform" "$id" "$default" || continue
      printf '%s' "$default"
      return 0
    done
  fi
}

# The other way: the name each variant on stdin goes by, one per line.
env_variant_names_shown() {
  local platform="$1" id="$2" json
  json="$GOTG_ENV_DIR/games/$platform/$id.json"
  if [[ ! -f "$json" ]]; then
    cat
    return 0
  fi
  jq -Rr --slurpfile said "$json" '
    ($said[0].names // {}) as $names
    | if $names[.] then $names[.]
      elif test("^.+-[2-9]p$") then (capture("^(?<of>.+)-(?<n>[2-9])p$") | (($names[.of] // .of) + "-" + .n + "p"))
      else . end' 2>/dev/null || cat
}

# env_variant_of for <platform>/<id>, which may have come off the network.
stream_variant_of() {
  local game="$1" variant="${2:-}" platform="${1%%/*}" id="${1#*/}"
  if [[ -n "$variant" && "$platform" =~ $GOTG_PLATFORM_RE && "$id" =~ $GOTG_ID_RE ]]; then
    env_variant_of "$platform" "$id" "$variant"
  else
    printf '%s' "$variant"
  fi
}

# env_variant_of for a catalog entry.
game_variant() {
  [[ -n "${2:-}" ]] || return 0
  env_variant_of "$(manifest_field "$1" platform)" "$(manifest_field "$1" id)" "$2"
}

# The flake attribute for a game: its own environment when src/client/env has a file
# for it, otherwise its platform's. A dot is an attribute path separator in a
# flake reference and an id always holds one, so it becomes an underscore — the
# same rule src/client/env/default.nix names the attributes by.
env_attr() {
  local game="$1" variant="${2:-}" id platform emulator="${GOTG_EMULATOR:-}" attr
  id="$(manifest_field "$game" id)"
  platform="$(manifest_field "$game" platform)"
  validate_id "$id"
  validate_platform "$platform"
  variant="$(env_variant_of "$platform" "$id" "$variant")"

  # Another emulator for the whole platform (env/alternatives/), as a variant
  # of its own or for every game on this machine. Every environment of such a
  # platform has its twin, "<attr>-<emulator>".
  if [[ -n "$variant" && -f "$GOTG_ENV_DIR/alternatives/$platform/$variant.nix" &&
    ! -f "$GOTG_ENV_DIR/games/$platform/$id.$variant.nix" ]]; then
    emulator="$variant" variant=""
  fi
  attr="$(_env_attr_own "$id" "$platform" "$variant")" || exit 1
  if [[ -n "$emulator" && -f "$GOTG_ENV_DIR/alternatives/$platform/$emulator.nix" ]]; then
    attr="$attr-$emulator"
  fi
  printf '%s' "$attr"
}

_env_attr_own() {
  local id="$1" platform="$2" variant="$3"

  # A named variant of one game: a different engine, a mod, a second way to run
  # it. The file is "<id>.<variant>.nix", which cannot be confused with a plain
  # game file because an id holds exactly one dot.
  if [[ -n "$variant" ]]; then
    [[ "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "invalid variant name: $variant"
    if [[ -f "$GOTG_ENV_DIR/games/$platform/$id.$variant.nix" ]]; then
      printf 'env-%s-%s-%s' "$platform" "${id/./_}" "$variant"
      return 0
    fi
    # `emulate`, reserved: the platform's own emulator, for a game whose
    # ordinary launch is something else. More and more of them are -- a native
    # port off a decompilation, which is better nearly always and not always:
    # a port is younger than the emulator, and when one of them has the bug
    # this is how you find out which.
    #
    # It is the platform environment itself rather than a file per game,
    # because that is precisely what it means: the way this platform runs a
    # game nobody wrote anything special for. A real <id>.emulate.nix, if one
    # ever existed, is checked above and wins -- this is the fallback.
    if [[ "$variant" == emulate ]]; then
      [[ -f "$GOTG_ENV_DIR/$platform.nix" ]] ||
        die "no emulator for platform '$platform', so there is nothing to fall back to"
      if [[ ! -f "$GOTG_ENV_DIR/games/$platform/$id.nix" ]]; then
        die "$id already runs on $platform's emulator; 'emulate' would change nothing"
      fi
      printf 'env-%s' "$platform"
      return 0
    fi
    local available
    available="$(env_variants "$platform" "$id")"
    die "no '$variant' variant of $id.
     ${available:-There are no variants of this game.}
     A variant is src/client/env/games/$platform/$id.<name>.nix — then: gotg sync"
  fi

  if [[ -f "$GOTG_ENV_DIR/games/$platform/$id.nix" ]]; then
    printf 'env-%s-%s' "$platform" "${id/./_}"
  elif [[ -f "$GOTG_ENV_DIR/$platform.nix" ]]; then
    printf 'env-%s' "$platform"
  else
    die "no environment for platform '$platform'.
     Add one at src/client/env/$platform.nix — the existing ones are three lines
     each — then run: gotg sync"
  fi
}

# The variants a game has, for an error message worth reading.
# One variant name per line, and nothing at all when a game has none. Separate
# from the sentence below it because completion wants the names and a person
# wants the sentence.
env_variant_names() {
  local platform="$1" id="$2" file name
  # The reserved one, offered only where it would do something. Which is not
  # "this game has an environment of its own": most of those are the platform's
  # emulator with settings added, and swapping one for the bare platform would
  # only drop the settings. The environment says whether it replaces the
  # emulator, with a marker its derivation carries, so this is the built root
  # rather than the source file -- and a game with nothing built yet is a game
  # nobody is choosing how to run. See nativePort in env/lib.nix.
  if [[ -e "$(env_root "env-$platform-${id/./_}")/share/gotg/native-port" &&
    -f "$GOTG_ENV_DIR/$platform.nix" &&
    ! -f "$GOTG_ENV_DIR/games/$platform/$id.emulate.nix" ]]; then
    printf 'emulate\n'
  fi
  for file in "$GOTG_ENV_DIR/alternatives/$platform"/*.nix; do
    [[ -e "$file" ]] || continue
    name="$(basename "$file" .nix)"
    [[ -f "$GOTG_ENV_DIR/games/$platform/$id.$name.nix" ]] || printf '%s\n' "$name"
  done
  for file in "$GOTG_ENV_DIR/games/$platform/$id".*.nix; do
    [[ -e "$file" ]] || continue
    name="$(basename "$file" .nix)"
    name="${name#"$id".}"
    # Only what env_attr accepts: a stray second dot in a filename makes a
    # name play rejects, and advertising it in info or completion is a lie.
    [[ "$name" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || continue
    printf '%s\n' "$name"
  done
}

env_variants() {
  local names=()
  mapfile -t names < <(env_variant_names "$1" "$2" | env_variant_names_shown "$1" "$2")
  [[ ${#names[@]} -gt 0 ]] || return 0
  printf 'Available: %s' "${names[*]}"
}

# Where an environment is. For the one a `gotg launch` spec names
# (cmd-launch.sh), the store path Nix built it at. Otherwise, the one a game
# built here through the library names in its spec (share/gotg/spec.json under
# games/) -- which is what lets saves, configure, steam and controllers find an
# environment with no evaluation. Failing both, the GC root an older client
# built.
env_root() {
  if [[ -n "${GOTG_PINNED_ATTR:-}" && "$1" == "$GOTG_PINNED_ATTR" ]]; then
    printf '%s' "$GOTG_PINNED_ENV"
    return 0
  fi
  local env
  local -a specs=()
  # One jq over every spec, not one per spec: a jq per game per attribute
  # was 2.7 s of a no-op update with 25 games.
  for env in "$GOTG_STATE_DIR"/games/*/share/gotg/spec.json; do [[ -f "$env" ]] && specs+=("$env"); done
  if ((${#specs[@]} > 0)); then
    while IFS= read -r env; do
      if [[ -n "$env" && -d "$env" ]]; then
        printf '%s' "$env"
        return 0
      fi
    done < <(jq -r --arg a "$1" 'select(.attr == $a) | .env // empty' "${specs[@]}" 2>/dev/null)
  fi
  printf '%s/%s' "$GOTG_ROOTS_DIR" "$1"
}
# Every environment built here, one attr per line: those the games' specs name,
# then any left in the roots directory from before libraries. What `--all`
# walks (saves, controllers) and what sync keeps GL for.
env_built_attrs() {
  local spec root name
  {
    local -a specs=()
    for spec in "$GOTG_STATE_DIR"/games/*/share/gotg/spec.json; do [[ -f "$spec" ]] && specs+=("$spec"); done
    ((${#specs[@]} == 0)) || jq -r '.attr // empty' "${specs[@]}" 2>/dev/null || true
    for root in "$GOTG_ROOTS_DIR"/*; do
      [[ -e "$root" ]] || continue
      name="$(basename "$root")"
      printf '%s\n' "$name"
    done
  } | awk '!seen[$0]++' | while IFS= read -r name; do
    # An environment's name, and nothing else: the build-key file beside
    # every old root (`env-n64.by`) starts with env- too.
    [[ "$name" =~ $GOTG_ATTR_RE && -e "$(env_root "$name")" ]] && printf '%s\n' "$name"
  done | awk '!seen[$0]++'
}
env_bin() { printf '%s/bin/gotg-play' "$(env_root "$1")"; }
env_is_built() { [[ -x "$(env_bin "$1")" ]]; }

# The writable directory an environment keeps its settings and saves in. The
# generated wrapper computes the same path and prefers GOTG_ENV_STATE, which
# cmd_play exports from here, so the two cannot drift apart.
env_state_dir() {
  validate_attr "$1"
  printf '%s/%s' "${GOTG_ENV_STATE_DIR:-$GOTG_STATE_DIR/env}" "$1"
}

# What an environment says is worth backing up, emitted by its derivation and
# read straight from the GC root — a file read, not a nix evaluation.
env_saves_manifest() {
  validate_attr "$1"
  printf '%s/share/gotg/saves.json' "$(env_root "$1")"
}

# Which ares console this environment's bindings belong to, if any. Absent for
# an environment whose bindings are not generated.
env_pads_manifest() {
  validate_attr "$1"
  printf '%s/share/gotg/pads.json' "$(env_root "$1")"
}

# nix can take a long time the first time a platform is used. Under Steam there
# is no terminal for it to say so in, and a game that shows no window for twenty
# minutes reads as a crash, so pulse a dialog for as long as the build runs.
_env_build_zenity() {
  local ref="$1" root="$2" attr="$3"
  shift 3
  # A dialog that never came up is not a cancellation: build without it.
  zenity_supervise "building $attr" "build stopped" -- \
    --progress --title="GOTG" --text="Preparing $attr…" --pulsate --auto-close -- \
    "$(nix_bin)" build "$ref" -o "$root" "$@" -- \
    "$(nix_bin)" build "$ref" -o "$root" "$@"
}

# nix's progress, as the lines the picker draws.
#
# A build run for the picker printed nothing while nix evaluated, fetched and
# compiled: the loader showed a clock, and a minute of evaluation looked the
# same as a hang. `--log-format internal-json` has nix say what it is doing;
# this turns that into
#
#     stage <eval|fetch|build> <done> <total> <what>
#
# (tab-separated; eval counts files, with no total) and passes a build's own
# output and nix's errors through as text, so a failure still reads on the
# TV. A figure is said once, not once per event: nix repeats itself.
# shellcheck disable=SC2016 # a jq program: its $ are jq's
_NIX_STAGES='
def store_name: tostring | sub("^/nix/store/[a-z0-9]+-"; "") | sub("\\.drv$"; "");
def quoted: (try (capture("\u0027(?<q>[^\u0027]+)\u0027").q) catch "");
def plain: gsub("\u001b\\[[0-9;]*[A-Za-z]"; "");
foreach inputs as $raw (
  {kinds: {}, eval: 0, what: "", last: null, out: null};
  .out = null
  | if ($raw | startswith("@nix ")) then
      (try ($raw[5:] | fromjson) catch null) as $e
      | if ($e | type) != "object" then .
        elif $e.action == "msg" then
          if ($e.msg // "" | startswith("evaluating file")) then
            .eval += 1
            | if (.eval % 40) == 1 then .out = "stage\teval\t\(.eval)\t0\t\(.what)" else . end
          elif ($e.level // 9) <= 1 then .out = ($e.msg | plain)
          else . end
        elif $e.action == "start" then
          if $e.type == 104 then .kinds[$e.id | tostring] = "build"
          elif $e.type == 103 then .kinds[$e.id | tostring] = "fetch"
          elif $e.type == 105 then .what = ($e.text // "" | quoted | store_name)
          elif $e.type == 108 then .what = ($e.fields[0] // "" | store_name)
          elif $e.type == 0 and ($e.text // "" | startswith("evaluating derivation")) then
            .what = ($e.text | quoted | split("#") | last)
            | .out = "stage\teval\t\(.eval)\t0\t\(.what)"
          else . end
        elif $e.action == "result" and $e.type == 105 and .kinds[$e.id | tostring] != null then
          .out = "stage\t\(.kinds[$e.id | tostring])\t\($e.fields[0])\t\($e.fields[1])\t\(.what)"
        elif $e.action == "result" and $e.type == 101 then .out = ($e.fields[0] // "" | tostring | plain)
        else . end
    else .out = ($raw | plain) end
  | if .out != null and .out == .last then .out = null
    elif .out != null then .last = .out
    else . end;
  .out | select(. != null)
)'

nix_stages() { jq -Rrn --unbuffered "$_NIX_STAGES"; }

# A nix command, drawn for the picker when it asked (GOTG_PROGRESS_LINES=1)
# and left exactly as nix prints it anywhere else. nix's own status is what
# returns, whatever the caller's pipefail: the filter always succeeds.
_nix_drawn() {
  if [[ "${GOTG_PROGRESS_LINES:-}" == "1" ]]; then
    local -a status
    "$(nix_bin)" "$@" --log-format internal-json -v 2>&1 >/dev/null | nix_stages >&2
    status=("${PIPESTATUS[@]}")
    return "${status[0]}"
  else
    "$(nix_bin)" "$@"
  fi
}

# The environment build `gotg install` started beside the download, if any:
# waited for by whatever needs the built root (a recipe, the launcher).
GOTG_ENV_BUILD_PID=""

env_build_wait() {
  [[ -n "$GOTG_ENV_BUILD_PID" ]] || return 0
  local pid="$GOTG_ENV_BUILD_PID"
  GOTG_ENV_BUILD_PID=""
  wait "$pid" || die "the game is downloaded, but its emulator did not build (above)"
}

# The file handed to the emulator. Directory games need a glob (Wii U wants the
# .rpx inside code/, a PS4 game its eboot.bin), single-file games are just themselves.
resolve_target() {
  local game="$1" path pattern match
  path="$(game_installed_path "$game")" ||
    die "not installed: $(game_local_path "$game")"

  pattern="$(override_field "$game" target)"
  if [[ -z "$pattern" && -d "$path" ]]; then
    # A recipe's bundle: the game is <id>.<ext> inside, its extras beside it.
    local id bundled
    id="$(manifest_field "$game" id)"
    bundled=("$path/$id".*)
    if [[ -f "${bundled[0]}" ]]; then
      printf '%s' "${bundled[0]}"
      return 0
    fi
  fi
  if [[ -z "$pattern" || ! -d "$path" ]]; then
    printf '%s' "$path"
    return 0
  fi

  # shellcheck disable=SC2086 # the pattern is a glob on purpose
  match="$(find "$path" -ipath "$path/$pattern" -type f 2>/dev/null | first_line)"
  [[ -n "$match" ]] || die "no file matching '$pattern' under $path"
  printf '%s' "$match"
}

# The variable an environment finds another game's file in: GOTG_GAME_ then the
# game as platform/id, upper-cased with anything but letters and digits an
# underscore. machinery/lib.nix's requiresVar must agree (tests/client/requires.bats).
requires_var() {
  local v="${1^^}"
  printf 'GOTG_GAME_%s' "${v//[!A-Z0-9]/_}"
}

# Other catalog games an environment is built from (`requires` in lib.nix,
# share/gotg/requires.json): each downloaded like the game itself and its file
# exported for the environment's preLaunch. The spec of a `gotg launch` carries
# their catalog entries; `gotg play` finds them in the catalog.
requires_prepare() {
  local list
  list="$(env_root "$1")/share/gotg/requires.json"
  [[ -f "$list" ]] || return 0
  local want entry
  while IFS= read -r want; do
    validate_platform "${want%%/*}"
    validate_id "${want#*/}"
    entry="$(GOTG_PINNED_GAME="" requires_entry "$want")" || die "$want is needed by $1 and is not in the catalog"
    download_game "$entry"
    export "$(requires_var "$want")=$(resolve_target "$entry")"
  done < <(jq -r '.[].game' "$list")
}

requires_entry() {
  local want="$1" found=""
  if [[ -n "${GOTG_PINNED_REQUIRES:-}" ]]; then
    found="$(jq -c --arg w "$want" 'map(select((.platform + "/" + .id) == $w))[0] // empty' <<<"$GOTG_PINNED_REQUIRES")"
    if [[ -n "$found" ]]; then
      local member
      validate_id "$(manifest_field "$found" id)"
      while IFS= read -r member; do validate_filename "$member"; done < <(jq -r '.files[].name' <<<"$found")
      printf '%s' "$found"
      return 0
    fi
  fi
  manifest_cached || manifest_ensure
  manifest_find "$want"
}
