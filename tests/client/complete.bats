#!/usr/bin/env bats
# `gotg complete` — the lists shell completion asks for.
#
# These run on a keypress, so the two properties that matter most are that they
# never reach the network and never fail loudly: a tab that blocks, or that
# prints an error over a half-typed command, is worse than no completion.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  use_library
}

teardown() { stop_saves_service; }

@test "ids come from the cached catalog" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  add_game n64 usa.legend_of_zelda_majoras_mask.z64 "rom" "Majora's Mask"
  gotg refresh
  gotg complete ids
  [ "$status" -eq 0 ]
  [[ "$output" == *"world.super_metroid"* ]]
  [[ "$output" == *"usa.legend_of_zelda_majoras_mask"* ]]
  # The id, not the filename: the extension is what distinguishes them.
  [[ "$output" != *".sfc"* ]]
}

@test "a poisoned catalog cannot reach the shell through completion" {
  # The platform list lands in compgen -W, which word-expands: an entry like
  # x$(cmd) would run cmd in the user's shell on TAB. Only contract-shaped
  # values may leave the completer.
  mkdir -p "$GOTG_STATE_DIR" "$TEST_TMP/proof"
  jq -n '{version: 2, games: [
    {id: "usa.zelda", platform: "n64", handler: "single_file", title: "Zelda",
     files: [{name: "usa.zelda.z64", size_bytes: 1, sha256: null}]},
    {id: "usa.evil", platform: "x$(touch /tmp/completion-pwned)",
     handler: "single_file", title: "Evil",
     files: [{name: "usa.evil.z64", size_bytes: 1, sha256: null}]},
    {id: "usa.evil2$(touch /tmp/completion-pwned)", platform: "n64",
     handler: "single_file", title: "Evil2",
     files: [{name: "usa.evil2.z64", size_bytes: 1, sha256: null}]}
  ]}' >"$GOTG_CACHE_FILE"

  gotg complete platforms
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64"* ]]
  [[ "$output" != *'$(touch'* ]]

  gotg complete ids
  [ "$status" -eq 0 ]
  [[ "$output" == *"usa.zelda"* ]]
  [[ "$output" != *'$(touch'* ]]
  [ ! -e /tmp/completion-pwned ]
}

@test "with no catalog it completes nothing, quietly" {
  # The first tab on a fresh machine must not look like a broken install.
  gotg complete ids
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "it never fetches — a dead server still completes from cache" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  gotg refresh
  stop_saves_service
  gotg complete ids
  [ "$status" -eq 0 ]
  [[ "$output" == *"world.super_metroid"* ]]
}

@test "platforms are offered too, deduplicated" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  add_game snes world.other.sfc "rom" "Other"
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  gotg complete platforms
  [ "$(grep -c snes <<<"$output")" -eq 1 ]
  [[ "$output" == *"n64"* ]]
}

@test "variants are the ones that exist for that game" {
  add_game gamecube usa.super_mario_sunshine.rvz "iso" "Super Mario Sunshine"
  gotg refresh
  gotg complete variants usa.super_mario_sunshine
  [ "$status" -eq 0 ]
  # Both Sunshine variants ship in the package.
  [[ "$output" == *"bse"* ]]
  [[ "$output" == *"bsmso"* ]]
}

@test "a game with no variants completes nothing" {
  add_game gamecube usa.pikmin.iso "rom" "Pikmin"
  gotg refresh
  gotg complete variants usa.pikmin
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a half-typed or unknown id is not an error" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  gotg refresh
  gotg complete variants world.super_met
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  gotg complete variants ""
  [ "$status" -eq 0 ]
}

@test "an unknown list is not an error either" {
  gotg complete nonsense
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the completion script is shipped where bash looks for it" {
  local root
  root="$(cd "$(dirname "$GOTG_BIN")/.." && pwd)"
  [ -f "$root/share/bash-completion/completions/gotg" ]
  grep -q "complete -F _gotg gotg" "$root/share/bash-completion/completions/gotg"
}

# --- the completion script itself -------------------------------------------
#
# Above this line the tests cover the lists `gotg complete` produces. What was
# never covered is the script that asks for them — which case fires for which
# command line — and that is exactly where the two commands drifted from the
# CLI without anything noticing.
#
# So: source the shipped script and drive its function the way bash does, by
# setting COMP_WORDS and COMP_CWORD and reading COMPREPLY back.

# Complete the given command line. A trailing "" argument means the cursor sits
# on an empty word, which is what pressing tab after a space does.
comp() {
  local root
  root="$(cd "$(dirname "$GOTG_BIN")/.." && pwd)"

  # The script calls `gotg`; give it the one under test rather than whatever is
  # installed on the machine running the suite.
  gotg() { "$GOTG_BIN" "$@"; }
  export -f gotg 2>/dev/null || true

  # shellcheck source=/dev/null
  source "$root/share/bash-completion/completions/gotg"

  COMP_WORDS=("$@")
  COMP_CWORD=$(($# - 1))
  COMPREPLY=()
  _gotg
  printf '%s\n' "${COMPREPLY[@]}"
}

@test "steam add completes game ids" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  add_game snes usa.metroid.sfc "rom" "Metroid"
  gotg refresh
  run comp gotg steam add ""
  [[ "$output" == *"usa.zelda"* ]]
  [[ "$output" == *"usa.metroid"* ]]
}

@test "steam add narrows to what has been typed" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  add_game snes usa.metroid.sfc "rom" "Metroid"
  gotg refresh
  run comp gotg steam add "usa.z"
  [[ "$output" == *"usa.zelda"* ]]
  [[ "$output" != *"usa.metroid"* ]]
}

@test "port completes ids and variants with --windows anywhere" {
  add_game gamecube usa.super_mario_sunshine.rvz "iso" "Super Mario Sunshine"
  gotg refresh
  run comp gotg port push --windows ""
  [[ "$output" == *"usa.super_mario_sunshine"* ]]
  run comp gotg port push --windows usa.super_mario_sunshine ""
  [[ "$output" == *"bse"* ]]
  run comp gotg port rm usa.super_mario_sunshine --windows ""
  [[ "$output" == *"bse"* ]]
  run comp gotg port pull -o out.zip usa.super_mario_sunshine ""
  [[ "$output" == *"bse"* ]]
  run comp gotg port pull "-"
  [[ "$output" == *"--windows"* && "$output" == *"-o"* ]]
  run comp gotg port push "--"
  [ "$output" = "--windows" ]
  run comp gotg port list ""
  [ -z "$output" ]
}

@test "steam art offers its own options" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  run comp gotg steam art usa.zelda "--"
  [[ "$output" == *"--from"* ]]
  [[ "$output" == *"--force"* ]]
}

@test "--as offers the five names a picture can be" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  run comp gotg steam art usa.zelda --as ""
  [[ "$output" == *"tile"* ]]
  [[ "$output" == *"capsule"* ]]
  [[ "$output" == *"hero"* ]]
  [[ "$output" == *"logo"* ]]
  [[ "$output" == *"icon"* ]]
}

@test "saves setup wants a url, so it does not offer game ids" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  run comp gotg saves setup ""
  [[ "$output" != *"usa.zelda"* ]]
}

@test "an id matches on any part of it, not just the front" {
  # Nobody remembers whether a game is usa. or world., and with thousands of
  # ids a prefix match on an empty prefix offers everything and helps nobody.
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  add_game n64 usa.legend_of_zelda_majoras_mask.z64 "rom" "Majora's Mask"
  gotg refresh
  run comp gotg steam add "metroid"
  [[ "$output" == *"world.super_metroid"* ]]
}

@test "matching anywhere still narrows — it is not just everything" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  add_game n64 usa.legend_of_zelda_majoras_mask.z64 "rom" "Majora's Mask"
  gotg refresh
  run comp gotg steam add "metroid"
  # Non-empty first: a matcher that found nothing would satisfy the line below.
  [[ "$output" == *"world.super_metroid"* ]]
  [[ "$output" != *"majoras_mask"* ]]
}

@test "a substring match works for play and install too" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  gotg refresh
  run comp gotg install "metroid"
  [[ "$output" == *"world.super_metroid"* ]]
}

# --- ready: the UI's pre-exec question ------------------------------------------

# `ready` is the one complete subcommand whose exit code is the answer, because
# the caller is the grid deciding between exec-now and a loader screen.

ready_env() {
  # The platform's environment, and the game's root built from the library
  # (root_game) -- what library_current checks.
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  root_game n64.usa.zelda
}

@test "ready answers 0 only when the game's root is built and its files are here" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env

  gotg complete ready n64/usa.zelda
  [ "$status" -ne 0 ]

  gotg download usa.zelda
  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]
}

@test "a game with no root is not ready even with its files downloaded" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda
  rm -rf "$GOTG_STATE_DIR/games/n64.usa.zelda"

  gotg complete ready n64/usa.zelda
  [ "$status" -ne 0 ]
}

@test "a root the library has moved past is not ready, because launching rebuilds it" {
  # The picker execs into a launch it believes is ready, and the launch then
  # rebuilt with nothing on screen: a black Deck in Game Mode after every
  # update. Not ready means the picker's own loading screen.
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda
  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]

  printf 'a library as it was yesterday' >"$GOTG_STATE_DIR/games/n64.usa.zelda.by"
  gotg complete ready n64/usa.zelda
  [ "$status" -ne 0 ]
}

@test "ready resolves a bare id, and the qualified form pins the platform" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda

  gotg complete ready usa.zelda
  [ "$status" -eq 0 ]
  # The other platform's copy is not the one that is ready.
  gotg complete ready snes/usa.zelda
  [ "$status" -ne 0 ]
}

@test "ready is quiet about nonsense, like the rest of complete" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  gotg complete ready usa.nonesuch
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  gotg complete ready
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "ready never touches the network" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda
  stop_saves_service

  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]
}

@test "GOTG_NO_DIALOG turns has_display off at the one choke point" {
  load_client_libs
  DISPLAY=":0" has_display
  GOTG_NO_DIALOG=1 DISPLAY=":0" run --separate-stderr bash -c '
    source "$GOTG_LIB/color.sh"; source "$GOTG_LIB/common.sh"; has_display'
  [ "$status" -ne 0 ]
}

# --- ready: the variant argument, and the shapes that must stay quiet -----------

@test "ready checks the variant's own environment, not the platform's" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  gotg download usa.zelda
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/n64.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.hd.nix"

  # The plain game's root is built, but "hd" is a different root.
  fake_env env-n64
  root_game n64.usa.zelda
  gotg complete ready n64/usa.zelda hd
  [ "$status" -ne 0 ]

  fake_env env-n64-usa_zelda-hd
  root_game n64.usa.zelda.hd
  gotg complete ready n64/usa.zelda hd
  [ "$status" -eq 0 ]

  # Each attr is its own answer.
  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]
}

@test "a variant answers to the name <id>.json gives it, and its splits follow" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  gotg download usa.zelda
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/n64.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.pc.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.pc-2p.nix"
  echo '{"names": {"pc": "native"}}' >"$GOTG_ENV_DIR/games/n64/usa.zelda.json"

  # The root keeps the file's name: what was installed as pc is native now.
  fake_env env-n64-usa_zelda-pc
  root_game n64.usa.zelda.pc
  fake_env env-n64-usa_zelda-pc-2p
  root_game n64.usa.zelda.pc-2p
  for name in native pc native-2p pc-2p; do
    gotg complete ready n64/usa.zelda "$name"
    [ "$status" -eq 0 ]
  done
  gotg complete ready n64/usa.zelda native-3p
  [ "$status" -ne 0 ]

  # And completion offers the names, not the files'.
  gotg complete variants n64/usa.zelda
  [ "$(sort <<<"$output")" = $'native\nnative-2p' ]
}

@test "ready with an unknown variant is not ready, quietly" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda

  gotg complete ready n64/usa.zelda nosuchvariant
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "an invalid variant cannot be used to probe outside the env directory" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda

  gotg complete ready n64/usa.zelda "../../etc/passwd"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "ready is not ready when the environment sources are absent, not just unbuilt" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  gotg download usa.zelda
  export GOTG_ENV_DIR="$TEST_TMP/empty-env"
  mkdir -p "$GOTG_ENV_DIR"

  gotg complete ready n64/usa.zelda
  [ "$status" -ne 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "ready turns false again if the installed bytes disappear" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda
  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]

  rm -rf "$GOTG_GAMES_DIR/n64"
  gotg complete ready n64/usa.zelda
  [ "$status" -ne 0 ]
}

@test "a ready answer is the word, not just the code" {
  # The protocol's other half: an older client's catch-all answers unknown
  # subcommands with exit 0 and no output, so the UI requires "ready" printed.
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  gotg refresh
  ready_env
  gotg download usa.zelda
  gotg complete ready n64/usa.zelda
  [ "$status" -eq 0 ]
  [ "$output" = "ready" ]
}

@test "installed lists what is here as platform/id, and nothing else" {
  add_game snes world.super_metroid.sfc "rom" "Super Metroid"
  add_game n64 usa.legend_of_zelda_majoras_mask.z64 "rom" "Majora's Mask"
  gotg refresh
  mkdir -p "$GOTG_GAMES_DIR/snes"
  printf 'rom' >"$GOTG_GAMES_DIR/snes/world.super_metroid.sfc"
  gotg complete installed
  [ "$status" -eq 0 ]
  [ "$output" = "snes/world.super_metroid" ]
}

@test "installed is silent with no catalog" {
  gotg complete installed
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "installed never turns a catalog string into a path" {
  # A nested member name can point game_installed_path at an existing tree;
  # nothing installs nested, so it must not read as installed either. In the
  # cache directly — the service refuses such a row, and the cache is what
  # the client trusts.
  mkdir -p "$GOTG_STATE_DIR"
  jq -n '{version: 2, games: [{id: "nes.mario64", platform: "heroic",
          handler: "single_file", title: "Mario",
          files: [{name: "Prefixes/default", size_bytes: 1, sha256: null}]}]}' \
    >"$GOTG_CACHE_FILE"
  mkdir -p "$GOTG_GAMES_DIR/heroic/Prefixes/default"
  gotg complete installed
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "installed sees a recipe's id.<ext> install" {
  mkdir -p "$GOTG_STATE_DIR"
  jq -n '{version: 2, games: [{id: "usa.sunshine", platform: "gamecube",
          handler: "single_archive", title: "Sunshine",
          files: [{name: "sunshine.7z", size_bytes: 1, sha256: null}]}]}' \
    >"$GOTG_CACHE_FILE"
  mkdir -p "$GOTG_GAMES_DIR/gamecube"
  printf 'disc' >"$GOTG_GAMES_DIR/gamecube/usa.sunshine.rvz"
  gotg complete installed
  [ "$output" = "gamecube/usa.sunshine" ]
}

@test "installed excludes a row whose platform tries to escape" {
  mkdir -p "$GOTG_STATE_DIR" "$TEST_TMP/VICTIM"
  jq -n '{version: 2, games: [
    {id: "usa.zelda", platform: "n64", handler: "single_file", title: "Zelda",
     files: [{name: "usa.zelda.z64", size_bytes: 1, sha256: null}]},
    {id: "usa.evil", platform: "../../VICTIM", handler: "single_file",
     title: "Evil", files: [{name: "usa.evil.z64", size_bytes: 1, sha256: null}]}
  ]}' >"$GOTG_CACHE_FILE"
  mkdir -p "$GOTG_GAMES_DIR/n64"
  printf 'rom' >"$GOTG_GAMES_DIR/n64/usa.zelda.z64"
  gotg complete installed
  [ "$status" -eq 0 ]
  [ "$output" = "n64/usa.zelda" ]
}

@test "installed excludes a row whose id is not the shape a completion may print" {
  mkdir -p "$GOTG_STATE_DIR"
  jq -n '{version: 2, games: [{id: "usa.evil2$(touch /tmp/completion-pwned)",
          platform: "n64", handler: "single_file", title: "Evil2",
          files: [{name: "usa.evil2.z64", size_bytes: 1, sha256: null}]}]}' \
    >"$GOTG_CACHE_FILE"
  mkdir -p "$GOTG_GAMES_DIR/n64"
  printf 'rom' >"$GOTG_GAMES_DIR/n64/usa.evil2.z64"
  gotg complete installed
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e /tmp/completion-pwned ]
}
