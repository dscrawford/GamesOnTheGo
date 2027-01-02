#!/usr/bin/env bats
# `gotg steam` — putting a game in Steam's own shortcut file.
#
# The file is Steam's, not ours: it holds every non-Steam game the user has, so
# the things worth pinning are that an existing entry survives, that adding the
# same game twice does not duplicate it, and that a removal leaves the rest
# readable — Steam keys entries by position and drops everything after a gap.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  add_game n64 usa.legend_of_zelda_majoras_mask.z64 "rom" "Majora's Mask"
  # Sunshine, because it is the game that actually has variants.
  add_game gamecube usa.super_mario_sunshine.rvz "iso" "Super Mario Sunshine"

  export SHORTCUTS="$TEST_TMP/steam/userdata/1234/config/shortcuts.vdf"
  mkdir -p "$(dirname "$SHORTCUTS")"

  # The helper straight out of the package, and a Steam that is never running.
  export GOTG_STEAM_HELPER="$(dirname "$GOTG_BIN")/../share/gotg/steam/shortcuts.py"
}

teardown() { stop_saves_service; }

helper() { python3 "$GOTG_STEAM_HELPER" --file "$SHORTCUTS" "$@"; }

# A picker on PATH, since a shortcut to it is what `gotg steam picker` writes.
fake_picker() {
  mkdir -p "$TEST_TMP/pickerbin"
  printf '#!%s\nexit 0\n' "$BASH" >"$TEST_TMP/pickerbin/gotg-ui"
  chmod +x "$TEST_TMP/pickerbin/gotg-ui"
  export PATH="$TEST_TMP/pickerbin:$PATH"
}

# An entry in exactly the shape Steam writes, quoting and all.
seed_existing() {
  helper add --name "Someone Else's Game" --exe "/opt/other/game.sh" \
    --start-dir "/opt/other" >/dev/null
}

@test "an added shortcut has the fields Steam writes" {
  run helper add --name "Majora's Mask" --exe "/home/x/Games/n64/play.sh" \
    --start-dir "/home/x/Games/n64"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"action": "added"'* ]]

  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Majora's Mask" ]
  # Steam stores the executable quoted; list strips it back off.
  [ "$(jq -r '.[0].exe' <<<"$output")" = "/home/x/Games/n64/play.sh" ]
}

@test "an icon given to add is stored on the shortcut and survives an update" {
  helper add --name "Zelda" --exe "/games/play.sh" --start-dir "/games" \
    --icon "/grid/123_icon.ico" >/dev/null
  run helper list
  [ "$(jq -r '.[0].icon' <<<"$output")" = "/grid/123_icon.ico" ]

  # An update that says nothing about the icon must not blank it.
  helper add --name "Zelda HD" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  run helper list
  [ "$(jq -r '.[0].icon' <<<"$output")" = "/grid/123_icon.ico" ]
}

@test "set-icon touches only the icon — name and appid survive" {
  helper add --name "Steam's Own Name" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  local before
  before="$(helper list | jq -r '.[0].appid')"

  helper set-icon --exe "/games/play.sh" --icon "/grid/9_icon.ico" >/dev/null
  run helper list
  [ "$(jq -r '.[0].icon' <<<"$output")" = "/grid/9_icon.ico" ]
  [ "$(jq -r '.[0].name' <<<"$output")" = "Steam's Own Name" ]
  [ "$(jq -r '.[0].appid' <<<"$output")" = "$before" ]
}

@test "set-icon on a shortcut that is not there is a no-op" {
  run helper set-icon --exe "/nope.sh" --icon "/grid/9_icon.ico"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"absent"'* ]]
}

@test "set-icon rides Steam's own fields through untouched" {
  helper add --name "Zelda" --exe "/games/play.sh" --start-dir "/games" \
    --tag n64 >/dev/null
  python3 - "$SHORTCUTS" <<'EOF'
import sys, vdf
with open(sys.argv[1], "rb") as f:
    data = vdf.binary_load(f)
for e in data["shortcuts"].values():
    e["IsHidden"] = 1
    e["LastPlayTime"] = 1700000000
with open(sys.argv[1], "wb") as f:
    vdf.binary_dump(data, f)
EOF

  helper set-icon --exe "/games/play.sh" --icon "/grid/123_icon.ico" >/dev/null
  run helper list
  [ "$(jq -r '.[0].icon' <<<"$output")" = "/grid/123_icon.ico" ]
  [ "$(jq -r '.[0].tags | join(",")' <<<"$output")" = "n64" ]
  python3 - "$SHORTCUTS" <<'EOF'
import sys, vdf
with open(sys.argv[1], "rb") as f:
    e = list(vdf.binary_load(f)["shortcuts"].values())[0]
assert e["IsHidden"] == 1, e
assert e["LastPlayTime"] == 1700000000, e
EOF
}

@test "steam_icon_path files under the unsigned 32-bit appid, whichever spelling" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  load_client_libs
  source "$GOTG_LIB/cmd-steam.sh"

  local pair got want
  for pair in \
    "0:0" \
    "2147483647:2147483647" \
    "4294967295:4294967295" \
    "-1:4294967295" \
    "-1874645127:2420322169"; do
    got="$(steam_icon_path "${pair%%:*}")"
    want="$(dirname "$SHORTCUTS")/grid/${pair##*:}_icon.ico"
    [ "$got" = "$want" ] || {
      echo "appid ${pair%%:*}: got $got, want $want" >&2
      false
    }
  done
  # A vdf is another tool's to write too: a non-numeric appid must come back
  # empty, never reach arithmetic.
  [ -z "$(steam_icon_path 'x[$(true)]')" ]
}

@test "adding the same game twice updates rather than duplicating" {
  helper add --name "Old Name" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  helper add --name "New Name" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0].name' <<<"$output")" = "New Name" ]
}

@test "the appid follows the name, as Steam ROM Manager and EmuDeck do" {
  # It is computed from exe and name rather than kept, which is the convention
  # those tools set so artwork can be filed under a predictable id. The cost is
  # that renaming a game is a new id — they accept that and re-place the art.
  # Unchanged inputs give an unchanged id, which is the property that matters:
  # see steam-conventions.bats.
  run helper add --name "First" --exe "/games/play.sh" --start-dir "/games"
  local first
  first="$(jq -r '.appid' <<<"$output")"
  run helper add --name "Second" --exe "/games/play.sh" --start-dir "/games"
  [ "$(jq -r '.appid' <<<"$output")" != "$first" ]

  run helper add --name "Second" --exe "/games/play.sh" --start-dir "/games"
  local again
  again="$(jq -r '.appid' <<<"$output")"
  run helper add --name "Second" --exe "/games/play.sh" --start-dir "/games"
  [ "$(jq -r '.appid' <<<"$output")" = "$again" ]
}

@test "shortcuts that are not ours are left alone" {
  seed_existing
  helper add --name "Ours" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 2 ]
  [[ "$output" == *"Someone Else's Game"* ]]
}

@test "removing one leaves the others readable" {
  seed_existing
  helper add --name "Ours" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  helper remove --exe "/games/play.sh" >/dev/null

  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 1 ]
  [ "$(jq -r '.[0].name' <<<"$output")" = "Someone Else's Game" ]
}

@test "removing something absent is not an error" {
  seed_existing
  run helper remove --exe "/nothing/here.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"action": "absent"'* ]]
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 1 ]
}

@test "the previous file is kept before every write" {
  seed_existing
  helper add --name "Ours" --exe "/games/play.sh" --start-dir "/games" >/dev/null
  [ -f "$(dirname "$SHORTCUTS")/shortcuts.vdf.gotg-bak" ]
}

@test "a first shortcut works with no file there at all" {
  [ ! -e "$SHORTCUTS" ]
  run helper add --name "First" --exe "/games/play.sh" --start-dir "/games"
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 1 ]
}

@test "gotg steam add writes the launcher and registers it" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"added"* ]]
  [ -x "$GOTG_GAMES_DIR/n64/play-usa.legend_of_zelda_majoras_mask.sh" ]
}

@test "a variant gets its own launcher and its own entry" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam add usa.super_mario_sunshine bse
  [ "$status" -eq 0 ]
  [ -x "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine-bse.sh" ]
  # Named so the two are told apart in a library list.
  [[ "$stderr" == *"(bse)"* ]]
}

@test "a variant and the plain game are separate entries" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam add usa.super_mario_sunshine
  gotg steam add usa.super_mario_sunshine bse
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 2 ]
  # The game's own entry is the one that asks which build (docs/builds.md).
  grep -qF 'play "usa.super_mario_sunshine" --ask "$@"' "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine.sh"
  grep -qF 'play "usa.super_mario_sunshine" "bse" "$@"' "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine-bse.sh"
}

@test "a variant environment's own title names the Steam entry, and says which mod" {
  # A Steam library sorts by name, so a mod sits beside the game it is a mod
  # of and has to say which mod it is. The environment chooses the words; the
  # parentheses are not its to forget.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.hd.nix"
  fake_env env-gamecube-usa_super_mario_sunshine-hd "[]" "[]" "Sunshine HD Remaster"

  gotg steam add usa.super_mario_sunshine hd
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Sunshine HD Remaster (hd)" ]
}

@test "a title that already names the mod is not made to say it twice" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.hd.nix"
  fake_env env-gamecube-usa_super_mario_sunshine-hd "[]" "[]" "Super Mario Sunshine (hd)"

  gotg steam add usa.super_mario_sunshine hd
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Super Mario Sunshine (hd)" ]
}

@test "a variant without a title of its own keeps the parenthesised default" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.hd.nix"
  fake_env env-gamecube-usa_super_mario_sunshine-hd

  gotg steam add usa.super_mario_sunshine hd
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Super Mario Sunshine (hd)" ]
}

@test "a variant that does not exist is refused before Steam is touched" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam add usa.super_mario_sunshine nosuchvariant
  [ "$status" -ne 0 ]
  [ ! -e "$SHORTCUTS" ]
}

# --- a change asked for while Steam is running ------------------------------
#
# Queued rather than refused, and applied once Steam is gone; cmd-steam.sh says
# why it cannot simply be written. These pin the queue's own behaviour: what is
# validated up front, what survives, and what is dropped.

pending_file() { printf '%s/steam-pending.json' "$GOTG_STATE_DIR"; }

@test "adding while Steam runs writes nothing and says why" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"waiting for it"* ]]
  [[ "$stderr" == *"restarted"* ]]
  [ ! -f "$SHORTCUTS" ]
  [ "$(jq -r '.[0].id' "$(pending_file)")" = "usa.legend_of_zelda_majoras_mask" ]
  [ "$(jq -r '.[0].op' "$(pending_file)")" = "add" ]
}

@test "the queue is applied by the next command once Steam is closed" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ "$(helper list | jq -r '.[0].name')" = "Majora's Mask" ]
  [ ! -f "$(pending_file)" ]
}

@test "a typo is refused while Steam runs rather than queued" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add not_a_game
  [ "$status" -ne 0 ]
  [ ! -f "$(pending_file)" ]
}

@test "asking twice queues one change, and the last word wins" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$(jq -r 'length' "$(pending_file)")" = "1" ]

  GOTG_STEAM_RUNNING=1 gotg steam remove usa.legend_of_zelda_majoras_mask
  [ "$(jq -r 'length' "$(pending_file)")" = "1" ]
  [ "$(jq -r '.[0].op' "$(pending_file)")" = "remove" ]
}

@test "a variant is queued as its own entry, not as the game" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.super_mario_sunshine
  GOTG_STEAM_RUNNING=1 gotg steam add usa.super_mario_sunshine bse
  [ "$(jq -r 'length' "$(pending_file)")" = "2" ]

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$(helper list | jq -r 'length')" = "2" ]
}

@test "pending says what is waiting, and says so when nothing is" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam pending
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"nothing is waiting"* ]]

  GOTG_STEAM_RUNNING=1 gotg steam add usa.super_mario_sunshine bse
  GOTG_STEAM_RUNNING=1 gotg steam pending
  [ "$status" -eq 0 ]
  [[ "$output" == *"add  usa.super_mario_sunshine bse"* ]]
}

@test "help does not empty the queue" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.super_mario_sunshine
  GOTG_STEAM_RUNNING=0 gotg steam help
  [ "$status" -eq 0 ]
  [ -s "$(pending_file)" ]
}

@test "a queued entry that stopped being addable does not jam the queue" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.super_mario_sunshine
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask

  # Poison the first one by taking its catalog entry away.
  jq '.games |= map(select(.id != "usa.super_mario_sunshine"))' \
    "$GOTG_CACHE_FILE" >"$GOTG_CACHE_FILE.t" && mv "$GOTG_CACHE_FILE.t" "$GOTG_CACHE_FILE"

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ ! -f "$(pending_file)" ]
  [ "$(helper list | jq -r '.[0].name')" = "Majora's Mask" ]
}

# --- a queue file that is not what steam_queue left there --------------------

@test "queuing over a file that is no longer JSON says so instead of losing it" {
  # The one failure this feature cannot afford: a change accepted with a
  # reassuring paragraph and written nowhere.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  mkdir -p "$GOTG_STATE_DIR"
  printf '{ this is not json' >"$(pending_file)"

  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no longer readable as JSON"* ]]
  [[ "$stderr" != *"waiting for it"* ]]
}

@test "an unreadable queue is discarded out loud, not quietly" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  mkdir -p "$GOTG_STATE_DIR"
  printf '{ this is not json' >"$(pending_file)"

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"nothing readable"* ]]
  [ ! -f "$(pending_file)" ]
}

@test "a queue holding something that is not a record does not take the command down" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  jq '. + [5]' "$(pending_file)" >"$(pending_file).t" && mv "$(pending_file).t" "$(pending_file)"

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ "$(helper list | jq -r 'length')" = "1" ]
}

# --- what the queue does with two requests about one game -------------------

@test "artwork queued behind an add does not replace it" {
  # Keyed on the operation as well as the game: these are two things to do, not
  # one person changing their mind, and dropping the add left the art to fail
  # for a game that was never put in Steam.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  GOTG_STEAM_RUNNING=1 gotg steam art usa.legend_of_zelda_majoras_mask
  [ "$(jq -r 'length' "$(pending_file)")" = "2" ]
  [ "$(jq -r '.[0].op' "$(pending_file)")" = "add" ]
  [ "$(jq -r '.[1].op' "$(pending_file)")" = "art" ]
}

@test "a remove cancels an add that has not happened yet" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  GOTG_STEAM_RUNNING=1 gotg steam remove usa.legend_of_zelda_majoras_mask
  [ "$(jq -r 'length' "$(pending_file)")" = "1" ]
  [ "$(jq -r '.[0].op' "$(pending_file)")" = "remove" ]
}

# --- art, which cannot always wait ------------------------------------------

@test "a typo in steam art is refused while Steam runs, as it is for add" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam art not_a_game_at_all
  [ "$status" -ne 0 ]
  [ ! -f "$(pending_file)" ]
}

@test "a picture chosen by hand is refused rather than queued" {
  # The queue remembers the game and the variant and nothing else, so a queued
  # --from would come back as whatever the search finds — which is not what was
  # asked for, and worse than saying no.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam art usa.legend_of_zelda_majoras_mask --from /tmp/mine.png
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"cannot wait for Steam"* ]]
  [ ! -f "$(pending_file)" ]
}

@test "a variant that could never name a launcher is refused by remove and art" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam remove usa.super_mario_sunshine ../../../etc/passwd
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"invalid variant name"* ]]

  gotg steam art usa.super_mario_sunshine ../../../etc/passwd
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"invalid variant name"* ]]
}

# --- the queue outlives what goes wrong around it ---------------------------

@test "a flush that cannot reach a catalog keeps the queue for next time" {
  # manifest_ensure dies when there is no cache and nothing answers — an
  # ordinary offline moment — and it used to die after the file was deleted.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ -s "$(pending_file)" ]

  # No cache, and the service moved: manifest_ensure has nowhere to go.
  rm -f "$GOTG_CACHE_FILE"
  cp "$GOTG_CONFIG_DIR/api.json" "$TEST_TMP/api.json.real"
  jq '.url = "http://127.0.0.1:1"' "$TEST_TMP/api.json.real" >"$GOTG_CONFIG_DIR/api.json"

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -ne 0 ]
  [ -s "$(pending_file)" ]

  cp "$TEST_TMP/api.json.real" "$GOTG_CONFIG_DIR/api.json"
  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ "$(helper list | jq -r 'length')" = "1" ]
}

@test "two adds at once both survive" {
  # A read-modify-write with no lock reproducibly lost one of these.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 "$GOTG_BIN" steam add usa.legend_of_zelda_majoras_mask >/dev/null 2>&1 &
  local first=$!
  GOTG_STEAM_RUNNING=1 "$GOTG_BIN" steam add usa.super_mario_sunshine >/dev/null 2>&1 &
  local second=$!
  wait "$first"
  wait "$second"

  jq -e '.' "$(pending_file)" >/dev/null
  [ "$(jq -r 'length' "$(pending_file)")" = "2" ]
}

@test "an unknown subcommand still empties the queue before it complains" {
  # Deliberate: only the help spellings are exempt, and a typo is not one.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  GOTG_STEAM_RUNNING=0 gotg steam bogus-command
  [ "$status" -ne 0 ]
  [ ! -f "$(pending_file)" ]
  [ "$(helper list | jq -r 'length')" = "1" ]
}


@test "gotg steam picker puts GOTG itself in the library" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker

  gotg steam picker
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"added"* ]]

  run helper list
  [[ "$output" == *"Games On The Go"* ]]
}

@test "the picker shortcut points at a launcher, not into the nix store" {
  # Steam remembers the path it was given, and a profile upgrade moves the
  # store path -- so an entry pointing into the store dies at the next sync,
  # in Game Mode, where there is nothing to read an error on.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker

  gotg steam picker
  run helper list
  local exe
  exe="$(jq -r '.[0].exe' <<<"$output" | tr -d '"')"
  [[ "$exe" != /nix/store/* ]]
  [ -x "$exe" ]
  grep -q 'exec "$gotg_ui"' "$exe"
}

@test "a picker added from a checkout carries the checkout with it" {
  # The picker on a development machine is a wrapper that finds its source by
  # asking git about the current directory. Steam starts the launcher in the
  # launchers directory, where that question has no answer, so the wrapper
  # exited before drawing anything -- and the entry looked like it opened and
  # closed. It only ever worked when Steam had inherited the variable from a
  # terminal in the checkout.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  mkdir -p "$TEST_TMP/checkout/src/ui/gotg_ui"

  GOTG_DEV_ROOT="$TEST_TMP/checkout" gotg steam picker || true
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  [ -f "$launcher" ]
  grep -q "GOTG_DEV_ROOT:=$TEST_TMP/checkout" "$launcher"
  # A default, not an override: a machine that sets its own still wins.
  grep -q 'GOTG_DEV_ROOT:=' "$launcher"
}

@test "the picker launcher drops Steam's overlay preload and nothing else" {
  # On a Deck the picker died before drawing anything: Steam preloads its
  # overlay into everything it starts, and a nix-wrapped program cannot load
  # it ("libGL.so.1: cannot open shared object file").
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  # A picker that reports what it was handed.
  printf '#!%s\necho "preload=${LD_PRELOAD-unset}"\n' "$BASH" >"$TEST_TMP/pickerbin/gotg-ui"
  gotg steam picker || true
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  [ -x "$launcher" ]

  run env LD_PRELOAD="/steam/ubuntu12_64/gameoverlayrenderer.so:/mine/keep.so" \
    XDG_STATE_HOME="$TEST_TMP/xdg" HOME="$TEST_TMP/home" "$BASH" "$launcher"
  [ "$status" -eq 0 ]
  local log="$TEST_TMP/xdg/gotg/logs/gotg-ui.log"
  [ -f "$log" ]
  grep -q "preload=/mine/keep.so" "$log"
}

@test "a picker added from a packaged install carries no checkout" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  # Somewhere that is neither a checkout nor inside one.
  cd "$TEST_TMP"

  GOTG_DEV_ROOT="" gotg steam picker || true
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  [ -f "$launcher" ]
  ! grep -q 'GOTG_DEV_ROOT' "$launcher"
}

@test "gotg steam picker with no picker installed says how to get one" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  # Named rather than hidden: the packaged client puts a real gotg-ui on PATH,
  # where removing a stand-in would prove nothing.
  # No outer `run`: the helper already runs, and wrapping it again captures
  # run's own status rather than gotg's.
  GOTG_PICKER="$TEST_TMP/no-such-picker" gotg steam picker
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg update"* ]]
}

@test "gotg steam remove picker takes GOTG out again" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  [ "$status" -eq 0 ]

  gotg steam remove picker
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"removed"* ]]
  run helper list
  [[ "$output" != *"Games On The Go"* ]]

  # And again, when it is already gone, is not an error.
  gotg steam remove picker
  [ "$status" -eq 0 ]
}

@test "asking twice leaves one picker entry, not two" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker

  gotg steam picker
  gotg steam picker
  run helper list
  [ "$(jq '[.[] | select(.name == "Games On The Go")] | length' <<<"$output")" -eq 1 ]
}

# --- the launcher Steam presses ------------------------------------------------
#
# Steam's environment carries none of Nix's profile directories. `exec gotg-ui`
# therefore exited 127 before anything was drawn -- from Game Mode that is an
# entry that opens and closes with nothing to read anywhere.

@test "the picker is found even when Steam's PATH knows nothing of Nix" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  [ "$status" -eq 0 ]

  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  [ -x "$launcher" ]
  # Steam's own environment: no nix profile, no gotg on PATH. The picker is
  # where the profile put it, and the launcher has to look there.
  mkdir -p "$TEST_TMP/home/.nix-profile/bin"
  cp "$TEST_TMP/pickerbin/gotg-ui" "$TEST_TMP/home/.nix-profile/bin/gotg-ui"
  run env -i HOME="$TEST_TMP/home" PATH=/usr/bin:/bin "$BASH" "$launcher"
  [ "$status" -eq 0 ]
}

@test "the launcher is rewritten even while Steam is open" {
  # Only the shortcut has to wait for Steam to close. The launcher is our
  # file, read fresh each press -- and on a Deck, where Steam is up from boot
  # to shutdown, deferring it too meant every fix to it sat in the queue.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  mkdir -p "$(dirname "$launcher")"
  printf '#!/bin/sh\necho stale\n' >"$launcher"

  GOTG_STEAM_RUNNING=1 gotg steam picker
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam is running"* ]]
  ! grep -q "echo stale" "$launcher"
  grep -q "gotg_ui_root" "$launcher"
}

@test "the launcher runs the synced picker before anything on PATH" {
  # Three builds of the picker were live on one machine at once: the one
  # sync had just made, the one direnv had loaded, and the one Steam had
  # inherited at startup. The Steam entry ran the oldest. The root sync
  # keeps is the one it runs now.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"

  mkdir -p "$GOTG_STATE_DIR/picker/bin"
  # A builtin, not touch: the launcher runs on a PATH with almost nothing on
  # it, and that is the point of the test.
  printf '#!%s\n: >"%s/ran-synced-root"\n' "$BASH" "$TEST_TMP" \
    >"$GOTG_STATE_DIR/picker/bin/gotg-ui"
  chmod +x "$GOTG_STATE_DIR/picker/bin/gotg-ui"
  # PATH still holds the stand-in picker; it must not be the one chosen.
  run env -i HOME="$TEST_TMP/home" PATH="$TEST_TMP/pickerbin:/usr/bin:/bin" "$BASH" "$launcher"
  [ "$status" -eq 0 ]
  [ -e "$TEST_TMP/ran-synced-root" ]
}

@test "a picker that is nowhere says so, on a PATH with almost nothing on it" {
  # Not even mkdir: the first draft died setting up the log it would have
  # written the reason to, which is the one thing it had to say.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local launcher="$GOTG_STATE_DIR/launchers/gotg-ui.sh"

  # An empty directory, not /usr/bin:/bin: an Ubuntu host has mkdir there, so
  # the reason went to the log instead of the terminal.
  mkdir -p "$TEST_TMP/empty-path"
  # 127, as a shell says of a command it cannot find.
  run -127 env -i HOME="$TEST_TMP/empty-home" PATH="$TEST_TMP/empty-path" "$BASH" "$launcher"
  [[ "$output" == *"no gotg-ui"* ]]
  [[ "$output" == *"nix profile add"* ]]
}

@test "what the picker says under Steam is kept where it can be read later" {
  # Game Mode has nowhere to print: the log is the only place a launch that
  # went wrong can be read afterwards.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local home="$TEST_TMP/logged-home"
  mkdir -p "$home"
  run env -i HOME="$home" PATH="$PATH" "$BASH" "$GOTG_STATE_DIR/launchers/gotg-ui.sh"
  [ "$status" -eq 0 ]
  grep -q "launched by Steam" "$home/.local/state/gotg/logs/gotg-ui.log"
}

@test "the Steam entry asks for a fullscreen picker" {
  # Pressed from Game Mode it is the whole screen, not a window in a corner.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  grep -q "GOTG_UI_FULLSCREEN=1" "$GOTG_STATE_DIR/launchers/gotg-ui.sh"
}

# --- GOTG's own artwork ------------------------------------------------------

GRID_NAMES=(p.png .png _hero.png _logo.png _icon.ico)

picker_appid() {
  local appid
  appid="$(helper list | jq -r --arg e "$GOTG_STATE_DIR/launchers/gotg-ui.sh" \
    '.[] | select(.exe == $e) | .appid')"
  ((appid < 0)) && appid=$((appid + 4294967296))
  printf '%s' "$appid"
}

grid() { printf '%s/grid' "$(dirname "$SHORTCUTS")"; }
built_art() { printf '%s/../share/gotg/art' "$(dirname "$GOTG_BIN")"; }

assert_picker_art() {
  local appid="$1" suffix
  for suffix in "${GRID_NAMES[@]}"; do
    [ -f "$(grid)/$appid$suffix" ] || { echo "missing $appid$suffix" >&2; return 1; }
  done
  cmp "$(grid)/${appid}p.png" "$(built_art)/capsule.png"
  cmp "$(grid)/$appid.png" "$(built_art)/wide.png"
  cmp "$(grid)/${appid}_hero.png" "$(built_art)/hero.png"
  cmp "$(grid)/${appid}_logo.png" "$(built_art)/logo.png"
  cmp "$(grid)/${appid}_icon.ico" "$(built_art)/icon.ico"
}

@test "gotg steam picker gives the entry GOTG's own artwork, under its appid" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  [ "$status" -eq 0 ]
  local appid
  appid="$(picker_appid)"
  [[ "$appid" =~ ^[0-9]+$ ]]
  assert_picker_art "$appid"
  # Copies, writable: a link into the store dies with the next gc.
  [ ! -L "$(grid)/${appid}p.png" ] && [ -w "$(grid)/${appid}p.png" ]
  # The list icon is read off the shortcut, not found by name.
  [ "$(helper list | jq -r '.[0].icon')" = "$(grid)/${appid}_icon.ico" ]
}

@test "with Steam open the pictures land now and the icon field waits" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local appid
  appid="$(picker_appid)"
  rm -rf "$(grid)"
  helper set-icon --exe "$GOTG_STATE_DIR/launchers/gotg-ui.sh" --icon "" >/dev/null
  cp "$SHORTCUTS" "$TEST_TMP/before.vdf"

  GOTG_STEAM_RUNNING=1 gotg steam picker
  [ "$status" -eq 0 ]
  assert_picker_art "$appid"
  cmp "$SHORTCUTS" "$TEST_TMP/before.vdf"
  [ "$(jq -r '.[0].op' "$(pending_file)")" = picker ]

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ ! -f "$(pending_file)" ]
  [ "$(helper list | jq -r '.[0].icon')" = "$(grid)/${appid}_icon.ico" ]
}

@test "a picker queued before it was ever in Steam gets its art when Steam closes" {
  # The queued row is not a game: the flush used to look it up in the
  # catalog, fail, and drop it.
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  GOTG_STEAM_RUNNING=1 gotg steam picker
  [ "$status" -eq 0 ]
  [ ! -d "$(grid)" ]

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"dropped"* ]]
  assert_picker_art "$(picker_appid)"
}

@test "gotg steam art picker puts the artwork back" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local appid
  appid="$(picker_appid)"
  printf 'stale' >"$(grid)/${appid}_hero.png"
  rm "$(grid)/${appid}p.png"

  gotg steam art picker
  [ "$status" -eq 0 ]
  assert_picker_art "$appid"
}

@test "gotg steam art picker while Steam is open queues only the icon field" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local appid
  appid="$(picker_appid)"
  rm -rf "$(grid)"

  # The icon is already attached, so nothing needs Steam closed.
  GOTG_STEAM_RUNNING=1 gotg steam art picker
  [ "$status" -eq 0 ]
  assert_picker_art "$appid"
  [ ! -f "$(pending_file)" ]

  helper set-icon --exe "$GOTG_STATE_DIR/launchers/gotg-ui.sh" --icon "" >/dev/null
  GOTG_STEAM_RUNNING=1 gotg steam art picker
  [ "$(jq -c '[.[] | [.op, .id]]' "$(pending_file)")" = '[["art","picker"]]' ]
  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$(helper list | jq -r '.[0].icon')" = "$(grid)/${appid}_icon.ico" ]
}

@test "gotg steam art picker with no entry says how to add one" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam art picker
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg steam picker"* ]]
}

@test "the update's refresh says nothing where there is no Steam or no entry" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  gotg steam art picker --if-present
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [ ! -d "$(grid)" ]

  unset GOTG_STEAM_SHORTCUTS
  HOME="$TEST_TMP/no-steam" gotg steam art picker --if-present
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "gotg steam remove picker takes its artwork with it, and nobody else's" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  gotg steam picker
  local appid suffix
  appid="$(picker_appid)"
  printf 'other' >"$(grid)/12345p.png"

  # Queued while Steam is open: the entry is still there, so are its pictures.
  GOTG_STEAM_RUNNING=1 gotg steam remove picker
  [ "$status" -eq 0 ]
  assert_picker_art "$appid"

  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ "$(helper list | jq 'length')" = 0 ]
  for suffix in "${GRID_NAMES[@]}"; do
    [ ! -e "$(grid)/$appid$suffix" ]
  done
  [ -f "$(grid)/12345p.png" ]
}

# `gotg steam sync`: Steam's list made to match what is installed.

install_here() {
  mkdir -p "$GOTG_GAMES_DIR/$1"
  printf 'rom' >"$GOTG_GAMES_DIR/$1/$2"
}

@test "sync adds every installed game and nothing that is not here" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  install_here n64 usa.legend_of_zelda_majoras_mask.z64
  gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam sync: 1 added, 0 removed."* ]]
  [ "$(helper list | jq -r '[.[].name] | join(",")')" = "Majora's Mask" ]
  [ -x "$GOTG_GAMES_DIR/n64/play-usa.legend_of_zelda_majoras_mask.sh" ]
}

@test "sync takes out gotg's games that are gone, and nothing else" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  fake_picker
  seed_existing
  gotg steam picker
  install_here n64 usa.legend_of_zelda_majoras_mask.z64
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam add usa.legend_of_zelda_majoras_mask
  gotg steam add usa.super_mario_sunshine
  # Gone without its uninstall reaching Steam: Steam was open at the time.
  rm "$GOTG_GAMES_DIR/gamecube/usa.super_mario_sunshine.rvz" \
    "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine.sh"

  gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam sync: 0 added, 1 removed."* ]]
  run helper list
  [ "$(jq 'length' <<<"$output")" -eq 3 ]
  [ "$(jq '[.[] | select(.name == "Super Mario Sunshine")] | length' <<<"$output")" -eq 0 ]
  [ "$(jq '[.[] | select(.exe == "/opt/other/game.sh")] | length' <<<"$output")" -eq 1 ]
}

@test "sync leaves a launcher somebody else wrote alone" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  mkdir -p "$GOTG_GAMES_DIR/n64"
  printf '#!/bin/sh\n# mine\n' >"$GOTG_GAMES_DIR/n64/play-usa.not_a_game_here.sh"
  helper add --name "Mine" --exe "$GOTG_GAMES_DIR/n64/play-usa.not_a_game_here.sh" \
    --start-dir "$GOTG_GAMES_DIR/n64" >/dev/null
  gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"already matches"* ]]
  [ "$(helper list | jq 'length')" -eq 1 ]
}

@test "a game with mods and nothing built is its own entry, which asks, not a mod's" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam add usa.super_mario_sunshine bse
  gotg steam sync
  [ "$status" -eq 0 ]
  [ "$(helper list | jq -r '[.[].name] | join(",")')" = "Super Mario Sunshine" ]
  grep -qF 'play "usa.super_mario_sunshine" --ask "$@"' "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine.sh"
  gotg steam sync
  [[ "$stderr" == *"already matches the 1 entry installed"* ]]
}

# docs/builds.md: the game's own entry, and one per root under games/.
root_here() {
  mkdir -p "$GOTG_STATE_DIR/games/$1/bin"
  printf '%s' library >"$GOTG_STATE_DIR/games/$1.by"
}

@test "every build here gets its own entry beside the game's, and goes when its root does" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  install_here gamecube usa.super_mario_sunshine.rvz
  root_here gamecube.usa.super_mario_sunshine
  root_here gamecube.usa.super_mario_sunshine.bse
  gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam sync: 3 added, 0 removed."* ]]
  run helper list
  [ "$(jq -r '[.[].name] | sort | join(",")' <<<"$output")" = \
    "Super Mario Sunshine,Super Mario Sunshine (bse),Super Mario Sunshine (emulate)" ]
  grep -qF -- '--plain' "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine-plain.sh"
  [ "$(jq '[.[].name] | unique | length' <<<"$output")" -eq 3 ]

  rm -rf "$GOTG_STATE_DIR/games/gamecube.usa.super_mario_sunshine.bse"
  gotg steam sync
  [[ "$stderr" == *"Steam sync: 0 added, 1 removed."* ]]
  run helper list
  [ "$(jq '[.[] | select(.name == "Super Mario Sunshine (bse)")] | length' <<<"$output")" -eq 0 ]
}

@test "a build here of a game with no files here still gets its entry" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  root_here gamecube.usa.super_mario_sunshine.bse
  gotg steam sync
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '[.[].name] | sort | join(",")' <<<"$output")" = "Super Mario Sunshine,Super Mario Sunshine (bse)" ]
}

# A Steam entry says what it opens: "Grand Theft Auto VI" ran plain larp, which
# crashed, while the picker offered vodka.
default_variant_here() {
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.bse.nix"
  printf '{"plain_runs": false, "default_variant": "bse"}' >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.json"
  fake_env env-gamecube-usa_super_mario_sunshine-bse
}

@test "a game whose plain build does not run goes in Steam as its default variant" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  default_variant_here
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam sync
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '[.[].name] | join(",")' <<<"$output")" = "Super Mario Sunshine (bse)" ]
  [[ "$(jq -r '.[0].exe' <<<"$output")" == */play-usa.super_mario_sunshine-bse.sh ]]
}

@test "sync replaces the plain entry of a game whose plain build does not run" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam add usa.super_mario_sunshine
  default_variant_here
  gotg steam sync
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '[.[].name] | join(",")' <<<"$output")" = "Super Mario Sunshine (bse)" ]
}

# GTA VI's larp: rooted on the desktop for the saves it owns, never an entry.
@test "a hidden build gets no Steam entry, rooted or asked for" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  default_variant_here
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.larp.nix"
  printf '{"plain_runs": false, "default_variant": "bse", "hidden_variants": ["larp"]}' \
    >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.json"
  fake_env env-gamecube-usa_super_mario_sunshine-larp
  install_here gamecube usa.super_mario_sunshine.rvz
  root_here gamecube.usa.super_mario_sunshine.larp
  gotg steam sync
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '[.[].name] | join(",")' <<<"$output")" = "Super Mario Sunshine (bse)" ]
  gotg steam add usa.super_mario_sunshine larp
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"larp is kept for its saves, not offered in Steam"* ]]
}

@test "a native port says so in its Steam name, and sync renames the bare one" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.nix"
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam add usa.super_mario_sunshine
  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Super Mario Sunshine" ]

  fake_env env-gamecube-usa_super_mario_sunshine
  : >"$GOTG_ROOTS_DIR/env-gamecube-usa_super_mario_sunshine/share/gotg/native-port"
  gotg steam sync
  [ "$status" -eq 0 ]
  run helper list
  [ "$(jq -r '[.[].name] | join(",")' <<<"$output")" = "Super Mario Sunshine (native)" ]
}

@test "sync leaves a name somebody gave the entry in Steam" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  # The stand-in rename below gives the entry a new appid, which Steam's does not.
  export GOTG_STEAM_INPUT=keep
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gamecube"
  : >"$GOTG_ENV_DIR/games/gamecube/usa.super_mario_sunshine.nix"
  install_here gamecube usa.super_mario_sunshine.rvz
  gotg steam add usa.super_mario_sunshine
  helper add --name "Sunshine!" --exe "$GOTG_GAMES_DIR/gamecube/play-usa.super_mario_sunshine.sh" \
    --start-dir "$GOTG_GAMES_DIR/gamecube" >/dev/null
  fake_env env-gamecube-usa_super_mario_sunshine
  : >"$GOTG_ROOTS_DIR/env-gamecube-usa_super_mario_sunshine/share/gotg/native-port"
  gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"already matches"* ]]
  run helper list
  [ "$(jq -r '.[0].name' <<<"$output")" = "Sunshine!" ]
}

@test "sync while Steam runs queues one sync, worked out again when it closes" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS"
  install_here n64 usa.legend_of_zelda_majoras_mask.z64
  GOTG_STEAM_RUNNING=1 gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"1 entry to add, 0 to remove, once Steam closes"* ]]
  [ ! -f "$SHORTCUTS" ]
  [ "$(jq -c '[.[] | [.op, .id]]' "$(pending_file)")" = '[["sync","all"]]' ]

  # Installed while it waited: the queued sync sees it.
  install_here gamecube usa.super_mario_sunshine.rvz
  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$status" -eq 0 ]
  [ "$(helper list | jq 'length')" -eq 2 ]
  [ ! -f "$(pending_file)" ]
}

# --- Steam Input, off for gotg's own shortcuts ------------------------------
#
# GTA VI under Steam read Steam Input's pad (28de:11ff, the shortcut's
# controller config) beside danstick's clone. The value is what Steam wrote
# when the owner ticked "Disable Steam Input": apps/<unsigned appid>.

localconfig() { printf '%s/localconfig.vdf' "$(dirname "$SHORTCUTS")"; }
steam_input_of() {
  python3 -c 'import sys, vdf
c = vdf.load(open(sys.argv[1]))["UserLocalConfigStore"]["apps"]
print(c.get(sys.argv[2], {}).get("UseSteamControllerConfig", "unset"))' "$(localconfig)" "$1"
}
appid_of() { helper list | jq -r --arg n "$1" '.[] | select(.name == $n) | .appid'; }
unsigned() { local a="$1"; ((a < 0)) && a=$((a + 4294967296)); printf '%s' "$a"; }

@test "an added game has Steam Input off, under its unsigned appid" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop
  cat >"$(localconfig)" <<'VDF'
"UserLocalConfigStore"
{
	"friends"
	{
		"PersonaName"		"dan"
	}
}
VDF
  gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam Input: off for this game"* ]]
  [ "$(steam_input_of "$(unsigned "$(appid_of "Majora's Mask")")")" = 0 ]
  # The rest of the file is the person's.
  grep -q '"PersonaName" "dan"' "$(localconfig)"
  [ -f "$(localconfig).gotg-bak" ]
}

@test "a Steam Input setting somebody chose in Steam is theirs" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop
  gotg steam add usa.legend_of_zelda_majoras_mask
  local id
  id="$(unsigned "$(appid_of "Majora's Mask")")"
  printf '"UserLocalConfigStore"\n{\n"apps"\n{\n"%s"\n{\n"UseSteamControllerConfig" "2"\n}\n}\n}\n' "$id" >"$(localconfig)"
  gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$(steam_input_of "$id")" = 2 ]
}

@test "a Deck keeps Steam Input: its built-in controls arrive through it" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=deck
  gotg steam add usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]
  [ ! -f "$(localconfig)" ]
}

@test "GOTG_STEAM_INPUT=keep leaves Steam's setting alone" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop GOTG_STEAM_INPUT=keep
  gotg steam add usa.legend_of_zelda_majoras_mask
  [ ! -f "$(localconfig)" ]
}

@test "while Steam runs Steam Input waits in the queue with the add" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop
  GOTG_STEAM_RUNNING=1 gotg steam add usa.legend_of_zelda_majoras_mask
  [ ! -f "$(localconfig)" ]
  GOTG_STEAM_RUNNING=0 gotg steam list
  [ "$(steam_input_of "$(unsigned "$(appid_of "Majora's Mask")")")" = 0 ]
}

@test "sync turns Steam Input off for a game added before it did, once Steam is closed" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop
  install_here n64 usa.legend_of_zelda_majoras_mask.z64
  GOTG_STEAM_INPUT=keep gotg steam add usa.legend_of_zelda_majoras_mask
  [ ! -f "$(localconfig)" ]

  GOTG_STEAM_RUNNING=1 gotg steam sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam Input off for 1 entry, once Steam closes"* ]]
  [ ! -f "$(localconfig)" ]

  gotg steam sync
  [ "$status" -eq 0 ]
  [ "$(steam_input_of "$(unsigned "$(appid_of "Majora's Mask")")")" = 0 ]
  gotg steam sync
  [[ "$stderr" == *"already matches"* ]]
}

@test "removing a game takes gotg's Steam Input setting with it" {
  export GOTG_STEAM_SHORTCUTS="$SHORTCUTS" GOTG_MACHINE=desktop
  gotg steam add usa.legend_of_zelda_majoras_mask
  local id
  id="$(unsigned "$(appid_of "Majora's Mask")")"
  gotg steam remove usa.legend_of_zelda_majoras_mask
  [ "$status" -eq 0 ]
  [ "$(steam_input_of "$id")" = unset ]
}
