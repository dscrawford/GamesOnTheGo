#!/usr/bin/env bats
# A game started by gotg runs under danstick.
#
# Two things have to be true and neither may stop a launch: the daemon is
# asked for once, and the emulator is exec'd through danstick so SDL is told
# about the pads before it reads its database -- which it does once, at
# startup.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  load_client_libs
  source "$GOTG_LIB/danstick.sh"

  # Stand-ins that record how they were called rather than touching uinput.
  export FAKE_BIN="$TEST_TMP/bin"
  mkdir -p "$FAKE_BIN"
  export DANSTICK_LOG="$TEST_TMP/danstick.log"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "danstick %%s\\n" "$*" >>"$DANSTICK_LOG"\n'
    printf 'printf "env DANSTICK_NO_AUTOSETUP=%%s DANSTICK_NO_AUTOATTACH=%%s DANSTICK_HOLD_SECONDS=%%s DANSTICK_SLOTS=%%s\\n" "${DANSTICK_NO_AUTOSETUP-unset}" "${DANSTICK_NO_AUTOATTACH-unset}" "${DANSTICK_HOLD_SECONDS-unset}" "${DANSTICK_SLOTS-unset}" >>"$DANSTICK_LOG"\n'
    printf 'exit "${FAKE_DANSTICK_EXIT:-0}"\n'
  } >"$FAKE_BIN/danstick"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "danstick-rs %%s\\n" "$*" >>"$DANSTICK_LOG"\n'
    printf 'while [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done; shift\n'
    printf 'exec "$@"\n'
  } >"$FAKE_BIN/danstick-rs"
  # Where the stand-ins below write what they saw.
  export SEAT_LOG="$TEST_TMP/seat.log"
  chmod +x "$FAKE_BIN/danstick" "$FAKE_BIN/danstick-rs"
  export PATH="$FAKE_BIN:$PATH"
  # Named rather than found: the packaged client puts the real danstick first on
  # PATH, where a stand-in in this directory could never win.
  export GOTG_DANSTICK="$FAKE_BIN/danstick"
  export GOTG_DANSTICK_RS="$FAKE_BIN/danstick-rs"
  unset DANSTICK_SKIP_DAEMON_CHECK
  use_library
}

teardown() { stop_saves_service; }

@test "the daemon is asked for before a launch, unseated and following this shell" {
  # Nobody is seated when a game opens, and the daemon goes when the game
  # does. The pid is this shell's, which the emulator inherits by exec.
  run danstick_ensure
  [ "$status" -eq 0 ]
  grep -q "danstick ensure-daemon --fresh --follow [0-9]" "$DANSTICK_LOG"
  # And told the two rules before it started: no session of its own, and no
  # seat but by a hold.
  grep -q "env DANSTICK_NO_AUTOSETUP=1 DANSTICK_NO_AUTOATTACH=1 DANSTICK_HOLD_SECONDS=1.5" "$DANSTICK_LOG"
}

@test "the daemon is started with fixed slots, unless somebody chose otherwise" {
  # Four controllers from the start, which any pad can take at any point in
  # any game: the emulators are bound to them before anybody sits down.
  run danstick_ensure
  grep -q "DANSTICK_SLOTS=fixed" "$DANSTICK_LOG"
  : >"$DANSTICK_LOG"
  DANSTICK_SLOTS=on-demand run danstick_ensure
  grep -q "DANSTICK_SLOTS=on-demand" "$DANSTICK_LOG"
}

@test "a launch readies danstick and asks nobody anything" {
  # Pairing is the overlay's, over the game. A launch still owes the game a
  # daemon and its published pads: the bindings written after this read them.
  danstick_launch_ready
  grep -q "danstick ensure-daemon" "$DANSTICK_LOG"
}

@test "a seat takes a hold long enough to be deliberate, not a quarter second" {
  # danstick's own default claims a seat in 0.25s, which is short enough that
  # picking a controller up takes one. The overlay asks for the
  # length on every `seating`; a session -- danstick's wizard -- takes what the
  # daemon was started with, so it is set here too.
  run danstick_ensure
  [ "$status" -eq 0 ]
  grep -q "DANSTICK_HOLD_SECONDS=1.5" "$DANSTICK_LOG"
}

@test "a hold length somebody set by hand is left alone" {
  DANSTICK_HOLD_SECONDS=0.4 danstick_ensure
  grep -q "DANSTICK_HOLD_SECONDS=0.4" "$DANSTICK_LOG"
}

@test "it is asked for once, not once per launch" {
  danstick_ensure
  danstick_ensure
  [ "$(grep -c "ensure-daemon" "$DANSTICK_LOG")" = 1 ]
}

@test "a daemon that has just started is given a moment to publish" {
  # ensure-daemon returns before the first publish. A launch that started
  # the daemon read the mappings file a moment before it existed and handed
  # the game no controllers at all.
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  # A daemon that publishes half a second after it is asked to start.
  cat >"$FAKE_BIN/danstick" <<EOF
#!$(command -v bash)
echo "\$*" >>"$DANSTICK_LOG"
if [ "\$1" = ensure-daemon ]; then
  echo "no daemon running; starting one"; echo "daemon up, build test"
  (sleep 0.5; echo 'export X=1' >"$GOTG_DANSTICK_RUNTIME/env.sh") &
fi
exit 0
EOF
  chmod +x "$FAKE_BIN/danstick"
  run --separate-stderr danstick_ensure
  [ "$status" -eq 0 ]
  [ -s "$GOTG_DANSTICK_RUNTIME/env.sh" ]
  [[ "$stderr" != *"published no controllers"* ]]
}

@test "a daemon that never publishes is waited on only so long" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-never"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  printf '#!%s\necho "daemon up, build test"\n' "$BASH" >"$FAKE_BIN/danstick"
  chmod +x "$FAKE_BIN/danstick"
  GOTG_DANSTICK_PUBLISH_WAIT=3 run --separate-stderr danstick_ensure
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"published no controllers"* ]]
}

@test "a leftover mappings file from an earlier daemon does not count as published" {
  # The file survives its daemon within a login session, so an existence
  # test passed on a leftover while the new daemon had said nothing yet.
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-stale"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  echo 'export STALE=1' >"$GOTG_DANSTICK_RUNTIME/env.sh"
  touch -d '1 minute ago' "$GOTG_DANSTICK_RUNTIME/env.sh"
  printf '#!%s\necho "daemon up, build test"\n' "$BASH" >"$FAKE_BIN/danstick"
  chmod +x "$FAKE_BIN/danstick"
  GOTG_DANSTICK_PUBLISH_WAIT=3 run --separate-stderr danstick_ensure
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"published no controllers"* ]]
}

@test "a daemon that was already current is not waited on" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-current"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  printf '#!%s\necho "daemon is current (build test)"\n' "$BASH" >"$FAKE_BIN/danstick"
  chmod +x "$FAKE_BIN/danstick"
  # No mappings file at all -- nobody seated yet -- and no waiting for one:
  # that would be waiting on a button press.
  local before after
  before=$(date +%s)
  GOTG_DANSTICK_PUBLISH_WAIT=30 run --separate-stderr danstick_ensure
  after=$(date +%s)
  [ "$status" -eq 0 ]
  [ $((after - before)) -lt 2 ]
  [[ "$stderr" != *"published no controllers"* ]]
}

@test "a check that failed is asked again next time" {
  # The latch used to be set on the way out regardless, so one bad start at
  # the picker disabled the check for every game launched from it.
  FAKE_DANSTICK_EXIT=1 run danstick_ensure
  [ "$status" -eq 0 ]
  FAKE_DANSTICK_EXIT=1 danstick_ensure
  [ -z "${DANSTICK_SKIP_DAEMON_CHECK:-}" ]
  danstick_ensure
  [ "${DANSTICK_SKIP_DAEMON_CHECK:-}" = 1 ]
}

# --- the keeper ---

# A stand-in daemon whose --check answer is scripted: one line per call.
keeper_daemon() {
  export CHECK_SCRIPT="$TEST_TMP/check-script"
  export CHECK_COUNT="$TEST_TMP/check-count"
  printf '%s\n' "$@" >"$CHECK_SCRIPT"
  : >"$CHECK_COUNT"
  cat >"$FAKE_BIN/danstick" <<EOF
#!$(command -v bash)
echo "\$*" >>"$DANSTICK_LOG"
if [ "\$1" = ensure-daemon ] && [ "\$2" = --check ]; then
  n=\$(wc -l <"$CHECK_COUNT"); echo x >>"$CHECK_COUNT"
  line=\$(sed -n "\$((n + 1))p" "$CHECK_SCRIPT")
  [ -n "\$line" ] || line="daemon is current"
  echo "\$line"
  case "\$line" in *current*) exit 0 ;; *) exit 1 ;; esac
fi
exit 0
EOF
  chmod +x "$FAKE_BIN/danstick"
}

@test "the keeper starts a daemon that has gone, once" {
  keeper_daemon "no daemon running" "daemon is current"
  sleep 1.2 &
  local game=$!
  GOTG_DANSTICK_KEEPER_INTERVAL=0.2 danstick_keeper_start "$game"
  local keeper=$!
  wait "$game"
  wait_for 5 has_exited "$keeper"
  # Following the game's pid, and not fresh: the seats it had are the ones
  # the level is being played with.
  [ "$(grep -c "^ensure-daemon --follow $game\$" "$DANSTICK_LOG")" -eq 1 ]
}

@test "a picker waiting on the launch keeps the daemon on its pid" {
  # The picker spawns the client and waits: the seats are the picker's, and
  # outlive the game. $PPID is this test's shell's parent, an ancestor.
  DANSTICK_FOLLOW="$PPID" run danstick_ensure
  [ "$status" -eq 0 ]
  grep -q "danstick ensure-daemon --fresh --follow $PPID\$" "$DANSTICK_LOG"
}

@test "a DANSTICK_FOLLOW that is no ancestor is from another evening" {
  sleep 5 &
  local stranger=$!
  DANSTICK_FOLLOW="$stranger" run danstick_ensure
  kill "$stranger"
  [ "$status" -eq 0 ]
  ! grep -q "follow $stranger" "$DANSTICK_LOG"
  grep -q "danstick ensure-daemon --fresh --follow [0-9]" "$DANSTICK_LOG"
}

@test "the keeper starts a daemon that has gone on the waiting picker's pid" {
  keeper_daemon "no daemon running" "daemon is current"
  sleep 1.2 &
  local game=$!
  DANSTICK_FOLLOW="$PPID" GOTG_DANSTICK_KEEPER_INTERVAL=0.2 danstick_keeper_start "$game"
  local keeper=$!
  wait "$game"
  wait_for 5 has_exited "$keeper"
  [ "$(grep -c "^ensure-daemon --follow $PPID\$" "$DANSTICK_LOG")" -eq 1 ]
}

@test "the keeper leaves a daemon running older code alone" {
  # That is a sync's business; swapping the daemon mid-level would drop the
  # clones the game is using.
  keeper_daemon "daemon is running older code:" "daemon is running older code:"
  sleep 1.0 &
  local game=$!
  GOTG_DANSTICK_KEEPER_INTERVAL=0.2 danstick_keeper_start "$game"
  local keeper=$!
  wait "$game"
  wait_for 5 has_exited "$keeper"
  [ "$(grep -c '^ensure-daemon --follow' "$DANSTICK_LOG")" -eq 0 ]
  [ "$(grep -c 'ensure-daemon --check' "$DANSTICK_LOG")" -ge 1 ]
}

@test "the keeper stops when the game does" {
  keeper_daemon "daemon is current"
  sleep 0.5 &
  local game=$!
  GOTG_DANSTICK_KEEPER_INTERVAL=0.2 danstick_keeper_start "$game"
  local keeper=$!
  wait "$game"
  wait_for 5 has_exited "$keeper"
}

@test "the keeper can be switched off" {
  keeper_daemon "no daemon running"
  sleep 0.6 &
  local game=$!
  GOTG_DANSTICK_KEEPER=0 GOTG_DANSTICK_KEEPER_INTERVAL=0.2 danstick_keeper_start "$game"
  # No keeper: $! is still the game, so this waits on nothing.
  local keeper=$!
  wait "$game"
  wait_for 5 has_exited "$keeper"
  [ ! -s "$DANSTICK_LOG" ]
}

@test "a daemon that will not start does not stop the game" {
  # A machine where danstick cannot reach uinput still plays games, with
  # whatever SDL finds by itself.
  FAKE_DANSTICK_EXIT=1 run --separate-stderr danstick_ensure
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"whatever SDL finds"* ]]
}

@test "the game is exec'd through danstick-rs" {
  # SDL reads its controller database once, at startup, so the mapping has to
  # be in the environment before the emulator is -- not written a second later.
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/danstick.sh"; danstick_exec echo played'
  [ "$status" -eq 0 ]
  [[ "$output" == *"played"* ]]
  grep -q "danstick-rs exec --" "$DANSTICK_LOG"
}

@test "a session that owns its compositor is launched outside the sandbox" {
  # danstick's sandbox is a user namespace, where every root-owned file reads as
  # `nobody`. wlroots then refuses /tmp/.X11-unix, Xwayland never starts, and
  # a split-screen game opens to a black screen saying nothing about sandboxes.
  export GOTG_STATE_DIR="$TEST_TMP/state"
  mkdir -p "$GOTG_STATE_DIR/roots/env-split/share/gotg"
  touch "$GOTG_STATE_DIR/roots/env-split/share/gotg/owns-session"
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/env.sh"
    source "$GOTG_LIB/danstick.sh"; PLAY_ATTR=env-split danstick_exec \
    sh -c "echo isolate=\''${DANSTICK_NO_ISOLATE:-unset}"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"isolate=1"* ]]
}

@test "an ordinary game keeps the sandbox" {
  export GOTG_STATE_DIR="$TEST_TMP/state"
  mkdir -p "$GOTG_STATE_DIR/roots/env-plain/share/gotg"
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/env.sh"
    source "$GOTG_LIB/danstick.sh"; PLAY_ATTR=env-plain danstick_exec \
    sh -c "echo isolate=\''${DANSTICK_NO_ISOLATE:-unset}"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"isolate=unset"* ]]
}

@test "no danstick installed still launches the game" {
  rm -f "$FAKE_BIN/danstick" "$FAKE_BIN/danstick-rs"
  export GOTG_DANSTICK="$FAKE_BIN/danstick" GOTG_DANSTICK_RS="$FAKE_BIN/danstick-rs"
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/danstick.sh"; danstick_exec echo played'
  [ "$status" -eq 0 ]
  [[ "$output" == *"played"* ]]
}

@test "play runs the emulator under danstick" {
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  make_stub "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play" 'echo "emulator ran"'

  gotg play usa.zelda
  [ "$status" -eq 0 ]
  [[ "$output" == *"emulator ran"* ]]
  grep -q "danstick-rs exec --" "$DANSTICK_LOG"
}

@test "play readies danstick before it runs the emulator" {
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  make_stub "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play" 'echo "emulator ran"'

  gotg play usa.zelda
  [ "$status" -eq 0 ]
  grep -q "danstick ensure-daemon" "$DANSTICK_LOG"
}

# --- danstick's configs, into the environment rather than the home ----------------
#
# The daemon writes Ryujinx, Cemu and Dolphin configuration -- bindings, and
# since motion arrived, where to find its DSU server -- under ~/.config. Every
# emulator gotg runs is isolated, so `danstick-rs emit` is pointed at the
# environment's own files, and told every other destination too, because an
# unnamed one means the home.

stub_emit() {
  export EMIT_ARGS="$TEST_TMP/emit.args" EMIT_STDIN="$TEST_TMP/emit.stdin"
  export EMIT_WRITES="${1:-}"
  {
    printf '#!%s\n' "$(command -v bash)"
    cat <<'SHIM'
[[ "$1" == emit ]] || exit 1
shift
printf '%s\n' "$@" >"$EMIT_ARGS"
cat >"$EMIT_STDIN"
# Say which file was written, the way the real one does.
for ((i = 1; i <= $#; i++)); do
  [[ "${!i}" == "--ryujinx-config" ]] && { j=$((i + 1)); printf '%s\n' "${!j}"; }
done
[[ -z "$EMIT_WRITES" ]] || eval "$EMIT_WRITES"
SHIM
  } >"$FAKE_BIN/danstick-rs"
  chmod +x "$FAKE_BIN/danstick-rs"
}

# What the daemon leaves in its runtime directory after seating two pads.
published_two() {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-runtime"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  cat >"$GOTG_DANSTICK_RUNTIME/env.sh" <<'EOS'
# Written by danstick on every republish.
SDL_GAMECONTROLLERCONFIG='0300724dde2800000413000001000000,danstick Player 1,a:b0,b:b1,platform:Linux,
0300724dde2800000413000002000000,danstick Player 2,a:b0,b:b1,platform:Linux,'
export SDL_GAMECONTROLLERCONFIG
EOS
}

ryujinx_env() {
  mkdir -p "$GOTG_ROOTS_DIR/env-switch/share/gotg"
  jq -n '{emulator: "ryujinx"}' >"$GOTG_ROOTS_DIR/env-switch/share/gotg/pads.json"
}

@test "the pads danstick published are read off its env.sh, by player" {
  published_two
  run danstick_published
  [ "$status" -eq 0 ]
  [ "$(jq 'length' <<<"$output")" = 2 ]
  [ "$(jq -r '.[1].player' <<<"$output")" = 2 ]
  [ "$(jq -r '.[0].guid' <<<"$output")" = 0300724dde2800000413000001000000 ]
  [ "$(jq -r '.[0].name' <<<"$output")" = "danstick Player 1" ]
  [[ "$(jq -r '.[1].sdl_line' <<<"$output")" == "0300724dde2800000413000002000000,danstick Player 2,"* ]]
}

@test "no daemon output means nothing to emit" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/nowhere"
  stub_emit
  ryujinx_env
  run danstick_emit env-switch
  [ "$status" -ne 0 ]
  [ ! -e "$EMIT_ARGS" ]
}

@test "danstick writes into the environment's own Ryujinx config, and nothing into the home" {
  published_two
  stub_emit
  ryujinx_env
  run danstick_emit env-switch
  [ "$status" -eq 0 ]
  local state="$GOTG_STATE_DIR/env/env-switch"
  grep -qxF -- "--ryujinx-config" "$EMIT_ARGS"
  grep -qxF -- "$state/config/Ryujinx/Config.json" "$EMIT_ARGS"
  # Every other destination is named too, and none of them is under the home.
  for flag in --cemu-dir --dolphin-dir --ares-settings --env-file --retroarch-dir; do
    grep -qxF -- "$flag" "$EMIT_ARGS"
  done
  ! grep -q "$HOME/.config" "$EMIT_ARGS"
  # RetroArch is danstick's sixth: on a machine where it has ever run, an
  # unnamed one is ~/.config/retroarch. gotg runs no RetroArch, so scratch.
  grep -A1 -xF -- "--retroarch-dir" "$EMIT_ARGS" | grep -xF "$state/danstick-scratch/retroarch" >/dev/null
  [ ! -e "$state/danstick-scratch" ]
  [ "$(jq 'length' "$EMIT_STDIN")" = 2 ]
  [ "$(jq -r '.[0].name' "$EMIT_STDIN")" = "danstick Player 1" ]
}

@test "a Dolphin environment gets its own config directory" {
  published_two
  stub_emit
  mkdir -p "$GOTG_ROOTS_DIR/env-gamecube/share/gotg"
  jq -n '{emulator: "dolphin"}' >"$GOTG_ROOTS_DIR/env-gamecube/share/gotg/pads.json"
  EMIT_WRITES='printf "%s\n" "$GOTG_STATE_DIR/env/env-gamecube/config/dolphin-emu/DSUClient.ini"' \
    run danstick_emit env-gamecube
  [ "$status" -eq 0 ]
  grep -A1 -xF -- "--dolphin-dir" "$EMIT_ARGS" | grep -xF "$GOTG_STATE_DIR/env/env-gamecube/config/dolphin-emu" >/dev/null
}

@test "an isolated Cemu environment gets its own profiles directory" {
  published_two
  stub_emit
  mkdir -p "$GOTG_ROOTS_DIR/env-wiiu/share/gotg"
  jq -n '{emulator: "cemu", isolate: true}' >"$GOTG_ROOTS_DIR/env-wiiu/share/gotg/pads.json"
  EMIT_WRITES='printf "%s\n" "$GOTG_STATE_DIR/env/env-wiiu/config/Cemu/controllerProfiles/controller0.xml"' \
    run danstick_emit env-wiiu
  [ "$status" -eq 0 ]
  grep -A1 -xF -- "--cemu-dir" "$EMIT_ARGS" | grep -xF "$GOTG_STATE_DIR/env/env-wiiu/config/Cemu/controllerProfiles" >/dev/null
}

@test "an emulator danstick does not write for is left to gotg" {
  published_two
  stub_emit
  mkdir -p "$GOTG_ROOTS_DIR/env-n64/share/gotg"
  jq -n '{emulator: "ares"}' >"$GOTG_ROOTS_DIR/env-n64/share/gotg/pads.json"
  run danstick_emit env-n64
  [ "$status" -ne 0 ]
  [ ! -e "$EMIT_ARGS" ]
}

@test "a Steam launch reaches the game with Steam's blindfold off" {
  # Steam is its own environment: a sparse PATH, SDL told to ignore the very
  # pads danstick publishes, and its overlay preloaded into everything. The
  # launcher it runs is the one `gotg steam add` writes, and this runs that
  # launcher under those conditions and reads what reached the game.
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  export ORDER_LOG="$TEST_TMP/order"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo game >>"$ORDER_LOG"\n'
    printf 'printf "env SDL_GAMECONTROLLER_IGNORE_DEVICES=%%s LD_PRELOAD=%%s\\n" "${SDL_GAMECONTROLLER_IGNORE_DEVICES-unset}" "${LD_PRELOAD-unset}" >>"$SEAT_LOG"\n'
    printf 'echo "emulator ran"\n'
  } >"$GOTG_ROOTS_DIR/env-n64/bin/gotg-play"
  chmod +x "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play"

  export GOTG_STEAM_SHORTCUTS="$TEST_TMP/shortcuts.vdf"
  gotg steam add usa.zelda
  [ "$status" -eq 0 ]
  local launcher="$GOTG_GAMES_DIR/n64/play-usa.zelda.sh"
  [ -x "$launcher" ]

  # Where the launcher looks for gotg: a stable path under the state dir,
  # never PATH -- and under Steam, never the store.
  local xdg="$TEST_TMP/steam-xdg"
  mkdir -p "$xdg/gotg/app/bin"
  ln -s "$GOTG_BIN" "$xdg/gotg/app/bin/gotg"

  run env XDG_STATE_HOME="$xdg" \
      SDL_GAMECONTROLLER_IGNORE_DEVICES="0x28de/0x1142,0x045e/0x028e" \
      SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT="0x0000/0x0000" \
      LD_PRELOAD="/opt/steam/ubuntu12_64/gameoverlayrenderer.so" \
      bash "$launcher"
  [ "$status" -eq 0 ]
  # Steam swallows stdout; the launcher keeps its own log.
  grep -q "emulator ran" "$xdg/gotg/logs/usa.zelda.log"
  [ "$(paste -sd, "$ORDER_LOG")" = "game" ]
  grep -q "env SDL_GAMECONTROLLER_IGNORE_DEVICES=unset LD_PRELOAD=unset" "$SEAT_LOG"
}

@test "the bindings are written again once danstick has published" {
  # The ones play_prepare wrote were from before the daemon was up. On a
  # real launch the Steam Controller was seated, published, and dead in the
  # game, because ares' port 1 named the raw Xbox pad the sandbox then hid.
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  export ORDER_LOG="$TEST_TMP/order"
  make_stub "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play" 'echo game >>"$ORDER_LOG"'
  # An environment with pads to bind, and an enumerator that says so -- and
  # records how it was asked, since how it is asked decides what it can see.
  echo '{"emulator":"ares","console":"Nintendo64"}' >"$GOTG_ROOTS_DIR/env-n64/share/gotg/pads.json"
  export GOTG_PADS="$FAKE_BIN/gotg-pads"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo pads >>"$ORDER_LOG"\n'
    printf 'echo "pads hidapi=${SDL_JOYSTICK_HIDAPI-unset} steam=${SDL_JOYSTICK_HIDAPI_STEAM-unset} config=${SDL_GAMECONTROLLERCONFIG:+set}" >>"$SEAT_LOG"\n'
    printf 'echo "[]"\n'
  } >"$GOTG_PADS"
  chmod +x "$GOTG_PADS"
  # The daemon publishes when it starts: its fixed slots exist from then.
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "danstick %%s\\n" "$*" >>"$DANSTICK_LOG"\n'
    printf '[ "$1" = ensure-daemon ] || exit 0\n'
    printf 'echo ready >>"$ORDER_LOG"\n'
    printf "cat '%s' >\"\$GOTG_DANSTICK_RUNTIME/env.sh\"\n" "$BATS_TEST_DIRNAME/fixtures/danstick-env-one-player.sh"
  } >"$FAKE_BIN/danstick"
  chmod +x "$FAKE_BIN/danstick"
  mkdir -p "$TEST_TMP/data"
  cp "$(dirname "$GOTG_BIN")/../share/gotg/data/ares-pads.json" "$TEST_TMP/data/"
  export GOTG_DATA="$TEST_TMP/data"

  gotg play usa.zelda
  [ "$status" -eq 0 ]
  # Before the daemon, the daemon, again after it, then the game.
  [ "$(paste -sd, "$ORDER_LOG")" = "pads,ready,pads,game" ]
  # Before the daemon nothing was published, so the enumerator ran as it
  # always has. After it, danstick's mapping in hand and hidapi off, or the
  # clone of a Steam Controller is not in the list at all.
  [ "$(grep -c '^pads ' "$SEAT_LOG")" -eq 2 ]
  [ "$(sed -n '1{/^pads /p}' <(grep '^pads ' "$SEAT_LOG"))" = "pads hidapi=unset steam=unset config=" ]
  [ "$(grep '^pads ' "$SEAT_LOG" | sed -n 2p)" = "pads hidapi=0 steam=0 config=set" ]
}

@test "the publish is waited for, and a daemon that published is not warned about" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  export ORDER_LOG="$TEST_TMP/order"
  cat >"$FAKE_BIN/danstick" <<EOF
#!$(command -v bash)
echo "\$*" >>"$DANSTICK_LOG"
if [ "\$1" = ensure-daemon ]; then
  echo "no daemon running; starting one"; echo "daemon up, build test"
  echo ready >>"$ORDER_LOG"
  echo "export SDL_GAMECONTROLLERCONFIG=x" >"$GOTG_DANSTICK_RUNTIME/env.sh"
fi
exit 0
EOF
  chmod +x "$FAKE_BIN/danstick"
  GOTG_DANSTICK_PUBLISH_WAIT=20 run --separate-stderr danstick_launch_ready
  [ "$status" -eq 0 ]
  [ "$(paste -sd, "$ORDER_LOG")" = "ready" ]
  [[ "$stderr" != *"published no controllers"* ]]
}

@test "controllers list --as-game enumerates the way a game is launched" {
  # Inside the sandbox, hidapi off, Steam's ignore list gone: the view a
  # port gets, which is not the view `list` gets from the desktop.
  export GOTG_PADS="$FAKE_BIN/gotg-pads"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo "pads hidapi=${SDL_JOYSTICK_HIDAPI-unset} ignore=${SDL_GAMECONTROLLER_IGNORE_DEVICES-unset}" >>"$SEAT_LOG"\n'
    printf 'echo "[]"\n'
  } >"$GOTG_PADS"
  chmod +x "$GOTG_PADS"
  SDL_GAMECONTROLLER_IGNORE_DEVICES="0x28de/0x1142" gotg controllers list --as-game
  [ "$status" -eq 0 ]
  grep -q "danstick-rs exec -- " "$DANSTICK_LOG"
  grep -q "pads hidapi=0 ignore=unset" "$SEAT_LOG"
  [[ "$stderr" == *"no controllers visible"* ]]
}

# --- which pad identity a game's clones get ---------------------------------

pads_manifest() {
  local attr="$1"
  mkdir -p "$GOTG_ROOTS_DIR/$attr/share/gotg"
  cat >"$GOTG_ROOTS_DIR/$attr/share/gotg/pads.json"
}

@test "an environment that asks for nothing gets danstick's default" {
  # Mirror, which is what nearly everything wants: an emulator told to bind
  # a controller expects to find that controller.
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"ares","console":"Nintendo64"}'
  run danstick_identity env-plain
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a decompiled port's environment asks for the Xbox 360 identity" {
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","console":"Nintendo64","identity":"xbox360"}'
  run danstick_identity env-dk64
  [ "$status" -eq 0 ]
  [ "$output" = "xbox360" ]
}

@test "the overlay walks a port's pad as the generic one, not its console's" {
  # DK64's recompilation reads an Xbox pad: told "n64", danstick drove its
  # clone from the N64 walk -- no X, Y, right trigger or Select -- and a
  # third of the game's controls went with the rebind chord.
  source "$GOTG_LIB/killswitch.sh"
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","console":"Nintendo64","identity":"xbox360"}'
  run killswitch_console env-dk64 n64
  [ "$output" = "generic" ]
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"ares","console":"Nintendo64"}'
  run killswitch_console env-plain n64
  [ "$output" = "n64" ]
  run killswitch_console "" n64
  [ "$output" = "n64" ]
}

@test "a port read as an Xbox pad keeps its walks under its own game" {
  # Its buttons are the port's, not the console's: a walk filed under
  # console:generic would reach every other port too.
  source "$GOTG_LIB/killswitch.sh"
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","console":"Nintendo64","identity":"xbox360"}'
  run killswitch_game env-dk64
  [ "$output" = "env-dk64" ]
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"ares","console":"Nintendo64"}'
  run killswitch_game env-plain
  [ -z "$output" ]
  fake_env env-fsa
  pads_manifest env-fsa <<<'{"emulator":"dolphin","identity":"xbox360","controller":"gba"}'
  run killswitch_game env-fsa
  [ -z "$output" ]
  run killswitch_game ""
  [ -z "$output" ]
}

@test "an environment that names its controller is drawn with that one" {
  # Four Swords is a GameCube disc, and every player holds a Game Boy
  # Advance: the overlay showed a GameCube pad for a GBA's buttons.
  source "$GOTG_LIB/killswitch.sh"
  fake_env env-fsa
  pads_manifest env-fsa <<<'{"emulator":"dolphin","reserve":4,"controller":"gba"}'
  run killswitch_console env-fsa gamecube
  [ "$output" = "gba" ]
  # Named outright beats the identity's fallback to the generic pad.
  pads_manifest env-fsa <<<'{"emulator":"dolphin","identity":"xbox360","controller":"gba"}'
  run killswitch_console env-fsa gamecube
  [ "$output" = "gba" ]
  # A name that is not a platform's cannot reach the overlay's command line.
  pads_manifest env-fsa <<<'{"emulator":"dolphin","controller":"../etc"}'
  run killswitch_console env-fsa gamecube
  [ "$output" = "gamecube" ]
}

@test "Ryujinx never gets it, whatever the environment says" {
  # Every clone is 045e:028e under it and Ryujinx blanks the name CRC to
  # make its device id, so four players would land on one id and one seat.
  fake_env env-switch
  pads_manifest env-switch <<<'{"emulator":"ryujinx","identity":"xbox360"}'
  run --separate-stderr danstick_identity env-switch
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"Ryujinx cannot tell two clones apart"* ]]
}

@test "applying it exports the identity and asks past the daemon latch" {
  # The picker started its daemon mirrored and latched the check on its way
  # here; without clearing it nothing would ask, and the game would get the
  # picker's clones.
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","identity":"xbox360"}'
  export DANSTICK_SKIP_DAEMON_CHECK=1
  danstick_identity_apply env-dk64
  [ "$DANSTICK_PAD_IDENTITY" = "xbox360" ]
  [ -z "${DANSTICK_SKIP_DAEMON_CHECK:-}" ]
}

@test "under fixed slots no identity is applied: the slots are 360 pads already" {
  # Applying one clears the latch, and a daemon of another identity is
  # replaced -- every seat taken in the picker gone at the launch.
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","identity":"xbox360"}'
  export DANSTICK_SLOTS=fixed DANSTICK_SKIP_DAEMON_CHECK=1
  danstick_identity_apply env-dk64
  [ -z "${DANSTICK_PAD_IDENTITY:-}" ]
  [ "$DANSTICK_SKIP_DAEMON_CHECK" = 1 ]
}

@test "applying nothing leaves the latch and the environment alone" {
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"ares"}'
  export DANSTICK_SKIP_DAEMON_CHECK=1
  danstick_identity_apply env-plain
  [ -z "${DANSTICK_PAD_IDENTITY:-}" ]
  [ "$DANSTICK_SKIP_DAEMON_CHECK" = 1 ]
}

@test "somebody who set the identity themselves keeps it" {
  fake_env env-dk64
  pads_manifest env-dk64 <<<'{"emulator":"ares","identity":"xbox360"}'
  export DANSTICK_PAD_IDENTITY=mirror DANSTICK_SKIP_DAEMON_CHECK=1
  danstick_identity_apply env-dk64
  [ "$DANSTICK_PAD_IDENTITY" = mirror ]
  [ "$DANSTICK_SKIP_DAEMON_CHECK" = 1 ]
}

@test "a launch hands the identity to the daemon before it is asked after" {
  add_game n64 "usa.dk64.z64" "rom" "DK64"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  pads_manifest env-n64 <<<'{"emulator":"ares","console":"Nintendo64","identity":"xbox360"}'
  make_stub "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play" 'echo "emulator ran"'
  mkdir -p "$TEST_TMP/data"
  cp "$(dirname "$GOTG_BIN")/../share/gotg/data/ares-pads.json" "$TEST_TMP/data/"
  export GOTG_DATA="$TEST_TMP/data"
  # The launch that a pick from the grid is: the picker's latch already set.
  export DANSTICK_SKIP_DAEMON_CHECK=1
  cat >"$FAKE_BIN/danstick" <<EOF
#!$(command -v bash)
echo "\$* identity=\${DANSTICK_PAD_IDENTITY-unset}" >>"$DANSTICK_LOG"
exit 0
EOF
  chmod +x "$FAKE_BIN/danstick"

  gotg play usa.dk64
  [ "$status" -eq 0 ]
  grep -q "ensure-daemon --fresh --follow [0-9]* identity=xbox360" "$DANSTICK_LOG"
}

@test "a published clone turns SDL's Steam driver off for the rest of the launch" {
  # SDL3's triton driver claims 28de:* whether the device behind them is
  # hidraw or not, and danstick's clone of a Steam Controller wears them.
  # Measured with a uinput pad at 28de:1304: listed with the hint off, absent
  # with it on. Four Swords Adventures bound its first GBA to the keyboard
  # for this while danstick was saying it had seated the pad.
  export SDL_JOYSTICK_HIDAPI_STEAM=1
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-steam"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  echo "export SDL_GAMECONTROLLERCONFIG=03000000de2800000413,danstick Player 1,a:b0," \
    >"$GOTG_DANSTICK_RUNTIME/env.sh"
  danstick_launch_ready
  [ "$SDL_JOYSTICK_HIDAPI_STEAM" = 0 ]
  [ "$SDL_JOYSTICK_HIDAPI" = 0 ]
}

@test "clones that are Xbox 360 pads put every other pad out of the game's sight" {
  # A grabbed pad is silent, not gone: SDL still lists the raw pad danstick
  # holds and Steam's copy of it, both before the clones on a Deck. ImGui's
  # SDL backend opens the first game controller only, so PaperBoat's Select
  # reached a pad that said nothing while the game played on.
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-360"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  cat >"$GOTG_DANSTICK_RUNTIME/env.sh" <<'EOF'
SDL_GAMECONTROLLERCONFIG='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,
0300324c5e0400008e02000002000000,danstick Player 2,a:b0,'
export SDL_GAMECONTROLLERCONFIG
EOF
  danstick_launch_ready
  [ "$SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT" = "0x045e/0x028e" ]
}

@test "mirrored clones hide nothing, since their ids are the pads' own" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-mirror"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  cat >"$GOTG_DANSTICK_RUNTIME/env.sh" <<'EOF'
SDL_GAMECONTROLLERCONFIG='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,
03000000de280000041300000a000000,danstick Player 2,a:b0,'
export SDL_GAMECONTROLLERCONFIG
EOF
  danstick_launch_ready
  [ -z "${SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT+x}" ]
}

@test "somebody who set the ignore list themselves keeps it" {
  export SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT="0x1234/0x5678"
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-360-kept"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  echo "export SDL_GAMECONTROLLERCONFIG=0300724d5e0400008e02000001000000,danstick Player 1,a:b0," \
    >"$GOTG_DANSTICK_RUNTIME/env.sh"
  danstick_launch_ready
  [ "$SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT" = "0x1234/0x5678" ]
}

@test "and a launch that met no danstick keeps it, because a raw puck needs it" {
  # The hint is the only reason a Steam Controller works at all without
  # danstick: it has no evdev node to fall back to.
  export SDL_JOYSTICK_HIDAPI_STEAM=1
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-nothing"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  danstick_launch_ready
  [ "$SDL_JOYSTICK_HIDAPI_STEAM" = 1 ]
}

# --- seats held open for a game that binds its players once ------------------

@test "an environment that binds its players at launch reserves their seats" {
  # Four Swords binds a GBA per player when it starts; a pad paired mid-game
  # had no binding and Start did nothing.
  fake_env env-fsa
  pads_manifest env-fsa <<<'{"emulator":"dolphin","reserve":4}'
  run danstick_reserve env-fsa
  [ "$status" -eq 0 ]
  [ "$output" = "--reserve 4" ]
}

@test "under fixed slots nothing is reserved: every slot is there already" {
  fake_env env-fsa
  pads_manifest env-fsa <<<'{"emulator":"dolphin","reserve":4}'
  DANSTICK_SLOTS=fixed run danstick_reserve env-fsa
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an environment that asks for no seats reserves none" {
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"dolphin"}'
  run danstick_reserve env-plain
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a reservation that is not a number of seats is ignored" {
  fake_env env-odd
  pads_manifest env-odd <<<'{"emulator":"dolphin","reserve":"all; rm -rf /"}'
  run danstick_reserve env-odd
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "Ryujinx never reserves: it needs the identity Ryujinx cannot use" {
  fake_env env-switch
  pads_manifest env-switch <<<'{"emulator":"ryujinx","reserve":4}'
  run --separate-stderr danstick_reserve env-switch
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"not reserving seats"* ]]
}

@test "the reservation rides on the exec that launches the game" {
  # On-demand seats only: under fixed slots there is nothing to reserve.
  export DANSTICK_SLOTS=on-demand
  fake_env env-fsa
  pads_manifest env-fsa <<<'{"emulator":"dolphin","reserve":2}'
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/env.sh"
    source "$GOTG_LIB/danstick.sh"; PLAY_ATTR=env-fsa danstick_exec echo played'
  [ "$status" -eq 0 ]
  [[ "$output" == *"played"* ]]
  grep -q "danstick-rs exec --reserve 2 -- echo played" "$DANSTICK_LOG"
}

@test "an ordinary game is exec'd with no reservation" {
  fake_env env-plain
  pads_manifest env-plain <<<'{"emulator":"dolphin"}'
  run bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/env.sh"
    source "$GOTG_LIB/danstick.sh"; PLAY_ATTR=env-plain danstick_exec echo played'
  [ "$status" -eq 0 ]
  grep -q "danstick-rs exec -- echo played" "$DANSTICK_LOG"
}

# --- SDL's pad discovery where no udevd runs ---------------------------------

@test "where no udevd runs, SDL watches /dev/input itself, so a pad seated mid-game reaches it" {
  # In the stream pod SDL's udev discovery heard of no clone made after the
  # game started: a seated pad that drove nothing.
  GOTG_UDEV_CONTROL="$TEST_TMP/no-udev" danstick_clear_steam_env
  [ "$SDL_JOYSTICK_DISABLE_UDEV" = 1 ]
}

@test "where udevd runs, Steam's udev opt-out is still undone" {
  export SDL_JOYSTICK_DISABLE_UDEV=1
  touch "$TEST_TMP/udev-control"
  GOTG_UDEV_CONTROL="$TEST_TMP/udev-control" danstick_clear_steam_env
  [ "$SDL_JOYSTICK_DISABLE_UDEV" = 0 ]
}

# --- input while another window has focus ------------------------------------

@test "a game hears its pads without keyboard focus" {
  # SDL drops presses while its window is unfocused. Open Nectar 0.9.2 on a
  # Deck, launched from the picker, opened all four clones and heard nothing.
  export SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=0
  danstick_clear_steam_env
  [ "$SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS" = 1 ]
}

# --- Steam Input's pads, out of the game's sight -----------------------------
#
# GTA VI on Darner, from Steam: Steam's `Microsoft X-Box 360 pad 0`
# (28de:11ff) and danstick's clone, two layouts for one Steam Controller.

clones_360() {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-game"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  cat >"$GOTG_DANSTICK_RUNTIME/env.sh" <<'VARS'
SDL_GAMECONTROLLERCONFIG='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,
0300324c5e0400008e02000002000000,danstick Player 2,a:b0,'
export SDL_GAMECONTROLLERCONFIG
VARS
}

# [VAR=value...]: what a game exec'd the way play does finds in its environment.
game_env() {
  env "$@" bash -c 'source "$GOTG_LIB/common.sh"; source "$GOTG_LIB/danstick.sh"
    danstick_clear_steam_env; danstick_exec sh -c "
      echo ignore=\${SDL_GAMECONTROLLER_IGNORE_DEVICES-unset}
      echo allow=\${SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD-unset}
      echo info=\${SteamVirtualGamepadInfo-unset}
      echo hidraw=\${PROTON_DISABLE_HIDRAW-unset}"'
}

@test "a game launched from Steam never sees Steam Input's virtual pad beside the clones" {
  clones_360
  run game_env SDL_GAMECONTROLLER_IGNORE_DEVICES=0x28de/0x1205 \
    SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 \
    SteamVirtualGamepadInfo=/tmp/steam-vgp.txt
  [ "$status" -eq 0 ]
  [[ "$output" == *"ignore=0x28de/0x11ff"* ]]
  [[ "$output" == *"allow=unset"* ]]
  [[ "$output" == *"info=unset"* ]]
}

@test "a Proton game reads its pads through evdev, where the sandbox holds" {
  # exec covers every hidraw; winebus opening one beside the clone is the hole.
  clones_360
  run game_env
  [[ "$output" == *"hidraw=1"* ]]
}

@test "with nothing published, Steam's pad is the pad and stays" {
  # A Deck where Steam Input is how the controls arrive and no daemon runs.
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-none"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  run game_env SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1
  [[ "$output" == *"ignore=unset"* ]]
  [[ "$output" == *"allow=1"* ]]
  [[ "$output" == *"hidraw=unset"* ]]
}

@test "a clone that mirrors Steam's own pad is not hidden with it" {
  export GOTG_DANSTICK_RUNTIME="$TEST_TMP/danstick-rt-mirror-steam"
  mkdir -p "$GOTG_DANSTICK_RUNTIME"
  echo "export SDL_GAMECONTROLLERCONFIG=03000000de280000ff11000001000000,danstick Player 1,a:b0," \
    >"$GOTG_DANSTICK_RUNTIME/env.sh"
  run game_env SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1
  [[ "$output" == *"ignore=unset"* ]]
  [[ "$output" == *"allow=1"* ]]
}

@test "the Steam route's launch hides 28de:11ff from the game" {
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo "ignore=${SDL_GAMECONTROLLER_IGNORE_DEVICES-unset} allow=${SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD-unset}" >>"$SEAT_LOG"\n'
  } >"$GOTG_ROOTS_DIR/env-n64/bin/gotg-play"
  chmod +x "$GOTG_ROOTS_DIR/env-n64/bin/gotg-play"
  clones_360
  export GOTG_STEAM_SHORTCUTS="$TEST_TMP/shortcuts.vdf" GOTG_STEAM_INPUT=keep GOTG_VIEW_CHECK=0
  gotg steam add usa.zelda
  local xdg="$TEST_TMP/steam-xdg"
  mkdir -p "$xdg/gotg/app/bin"
  ln -s "$GOTG_BIN" "$xdg/gotg/app/bin/gotg"

  run env XDG_STATE_HOME="$xdg" \
    SDL_GAMECONTROLLER_IGNORE_DEVICES="0x28de/0x1142,0x045e/0x028e" \
    SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 \
    bash "$GOTG_GAMES_DIR/n64/play-usa.zelda.sh"
  [ "$status" -eq 0 ]
  grep -q "ignore=0x28de/0x11ff allow=unset" "$SEAT_LOG"
}

# A game's /dev and the /sys behind it, as /proc/<pid>/root shows them.
fake_view() {
  export GOTG_SYS="$TEST_TMP/sys" VIEW="$TEST_TMP/view"
  mkdir -p "$VIEW/dev/input"
  local node name id
  while IFS='|' read -r node name id; do
    mkdir -p "$GOTG_SYS/class/input/$node/device/id"
    printf '%s\n' "$name" >"$GOTG_SYS/class/input/$node/device/name"
    printf '%s\n' "${id%:*}" >"$GOTG_SYS/class/input/$node/device/id/vendor"
    printf '%s\n' "${id#*:}" >"$GOTG_SYS/class/input/$node/device/id/product"
    : >"$VIEW/dev/input/$node"
  done
}

@test "the launch says what the game can open, and a covered hidraw is not a hole" {
  fake_view <<'NODES'
event0|Valve Software Steam Controller Puck Mouse|28de:1304
event257|danstick Player 1|045e:028e
event258|danstick Player 2|045e:028e
NODES
  # exec binds /dev/null over each hidraw: the name is still there.
  ln -s /dev/null "$VIEW/dev/hidraw2"
  run danstick_view_of "$VIEW"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 danstick clone(s), and no Steam virtual pad"* ]]
  [[ "$output" != *"hidraw reachable"* ]]
  [[ "$output" == *"Valve keyboard/mouse nodes: event0"* ]]
}

@test "Steam's virtual pad or a real hidraw inside the game is a warning" {
  fake_view <<'NODES'
event256|Microsoft X-Box 360 pad 0|28de:11ff
event257|danstick Player 1|045e:028e
NODES
  ln -s /dev/zero "$VIEW/dev/hidraw2"
  run danstick_view_of "$VIEW"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Steam's virtual pad too: event256"* ]]
  [[ "$output" == *"hidraw reachable: hidraw2"* ]]
}

@test "a Proton environment is never launched outside danstick's sandbox" {
  # owns-session skips exec's bwrap, and with it the masking of 28de:11ff and hidraw.
  local file found=0
  while IFS= read -r file; do
    found=1
    ! grep -q ownsSession "$file" || { echo "$file runs Proton outside the sandbox"; false; }
  done < <(grep -rlE 'umu-run|umu-launcher|PROTONPATH' "$GOTG_ROOT/env")
  ((found))
}
