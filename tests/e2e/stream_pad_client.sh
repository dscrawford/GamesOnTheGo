#!/usr/bin/env bash
# The client's stream loop as `gotg stream play` runs it, with no service
# (test_stream_pad.py): the overlay beside Moonlight, then Moonlight on the seated clones.
set -euo pipefail
# shellcheck source=/dev/null
source "$GOTG_LIB/all.sh"
stream_request_hold() { :; }
# shellcheck disable=SC2034 # read by the stream library
STREAM_LIVE=(127.0.0.1 docked 1280x800 balanced "" 0 0)
stream_client_overlay_start n64/e2e ""
: >"$GOTG_STATE_DIR/overlay-started"
stream_play_moonlight 127.0.0.1:47989 1280x800 60 0
