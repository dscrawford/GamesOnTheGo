# shellcheck shell=bash
# `gotg` for test_leaving.py: the real client's danstick and overlay wiring
# (lib/danstick.sh, lib/killswitch.sh, in the order play_launch runs them)
# around a stand-in game. Run as `bash stub_gotg.sh play|saves ...`.
#
#   E2E_DIR           where the game says it started and a push says it finished
#   E2E_PUSH_SECONDS  how long `saves push` takes
#   E2E_ASK_DAEMON=1  ask danstick past the picker's latch, as a launch whose
#                     identity differs does: the follow has to be the picker's
set -euo pipefail

lib="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../src/client/lib" && pwd)"
# shellcheck disable=SC2034 # killswitch_start colours its log line
C_DIM="" C_RESET=""
log() { printf '%s\n' "$*" >&2; }
warn() { log "warning: $*"; }
# shellcheck source=/dev/null
source "$lib/danstick.sh"
# shellcheck source=/dev/null
source "$lib/killswitch.sh"
# No environment behind the stand-in: no named controller, identity or states.
danstick_controller() { :; }
danstick_identity() { :; }
saves_states_spec() { :; }

case "${1:-}" in
  saves)
    # The overlay's way out: `CLIENT saves push ENV`.
    [[ "${2:-}" == push ]] || exit 0
    sleep "${E2E_PUSH_SECONDS:-0}"
    date +%s.%N >"$E2E_DIR/pushed"
    exit 0
    ;;
  play) ;;
  *) exit 2 ;;
esac

[[ "${E2E_ASK_DAEMON:-}" != 1 ]] || unset DANSTICK_SKIP_DAEMON_CHECK
danstick_ensure
# The overlay pushes through the client it is given; this one.
export GOTG_ROOT="$E2E_DIR/root"
killswitch_start "$$" n64 env-e2e
printf '%s\n' "$$" >"$E2E_DIR/game"
exec sleep 600
