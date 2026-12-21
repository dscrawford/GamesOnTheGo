# shellcheck shell=bash
# A host's own display for its sessions (a sway headless output, or KWin's
# virtual one, stream-kwin.sh), and the rule that Sunshine never streams a
# real monitor instead (docs/streaming-per-game.md, §1).

stream_headless_file() { printf '%s' "$GOTG_STATE_DIR/stream-headless"; }
# The sunshine.conf the running backend started with: what it captures.
stream_running_conf() { printf '%s' "$GOTG_STATE_DIR/stream-running-conf"; }
# The running backend's conf, else the one it will start with.
stream_live_conf() {
  if [[ -f "$(stream_running_conf)" ]]; then
    stream_running_conf
  else
    printf '%s/sunshine.conf' "$(stream_sunshine_dir)"
  fi
}
# What `host` set when the running backend started, to tell a change by.
stream_running_settings() { printf '%s' "$GOTG_STATE_DIR/stream-running-settings"; }
stream_settings_hash() { cat "$(stream_file)" "$(stream_local_file)" 2>/dev/null | sha256sum | cut -d' ' -f1; }
# Why the last session was refused, for `status` and the browser bridge.
stream_refusal_file() { printf '%s' "$GOTG_STATE_DIR/stream-refusal.json"; }

stream_valid_output() { [[ "$1" =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; }

stream_outputs_json() { "$1" -t get_outputs -r 2>/dev/null || echo '[]'; }

stream_output_names() { stream_outputs_json "$1" | jq -r '.[].name' 2>/dev/null || true; }

# The sessions' own output, if this sway still has it; KWin's exists only
# during a session, so it is there whenever its holder is.
stream_headless() {
  local swaymsg name
  [[ -f "$(stream_headless_file)" ]] || return 0
  name="$(first_line <"$(stream_headless_file)")"
  stream_valid_output "$name" || return 0
  if [[ "$name" == "$(stream_kwin_output)" ]]; then
    [[ ! -x "$(stream_kwin_holder)" ]] || printf '%s' "$name"
    return 0
  fi
  swaymsg="$(stream_swaymsg)"
  [[ -n "$swaymsg" ]] || return 0
  if grep -qxF "$name" < <(stream_output_names "$swaymsg"); then
    printf '%s' "$name"
  fi
}

# Made once per sway session, its name read back (wlroots never reuses a
# number); configured first, so it is born disabled, far from the desk (E1).
stream_headless_make() {
  local swaymsg before after name n
  if stream_kwin_desktop; then
    stream_kwin_make
    return 0
  fi
  swaymsg="$(stream_swaymsg)"
  [[ -n "$swaymsg" && "$(stream_capture)" == wlr ]] || return 0
  [[ -z "$(stream_headless)" ]] || return 0
  for n in $(seq 1 16); do
    "$swaymsg" -q "output HEADLESS-$n disable pos 20000 0" >/dev/null 2>&1 || true
  done
  before="$(stream_output_names "$swaymsg" | LC_ALL=C sort)"
  "$swaymsg" -q create_output >/dev/null 2>&1 || {
    warn "sway would not make a headless output for the stream"
    return 0
  }
  after="$(stream_output_names "$swaymsg" | LC_ALL=C sort)"
  name="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | first_line)"
  if ! stream_valid_output "$name"; then
    warn "sway made a headless output but listed no new name"
    return 0
  fi
  printf '%s\n' "$name" >"$(stream_headless_file)"
  "$swaymsg" -q "workspace gotg-stream output $name" >/dev/null 2>&1 || true
  log "the stream's own display is $name, disabled until a session starts"
}

stream_client_mode() {
  local w="${SUNSHINE_CLIENT_WIDTH:-1920}" h="${SUNSHINE_CLIENT_HEIGHT:-1080}" r="${SUNSHINE_CLIENT_FPS:-60}"
  [[ "$w" =~ ^[0-9]{3,5}$ ]] || w=1920
  [[ "$h" =~ ^[0-9]{3,5}$ ]] || h=1080
  [[ "$r" =~ ^[0-9]{2,3}$ ]] || r=60
  printf '%s %s %s' "$w" "$h" "$r"
}

stream_headless_disable() {
  local hl swaymsg
  stream_kwin_release
  hl="$(stream_headless)"
  if [[ "$hl" == "$(stream_kwin_output)" ]]; then
    stream_kwin_unplace
    return 0
  fi
  swaymsg="$(stream_swaymsg)"
  [[ -n "$hl" && -n "$swaymsg" ]] || return 0
  "$swaymsg" -q "output $hl disable" >/dev/null 2>&1 || true
}

stream_refuse() {
  local reason="$1"
  jq -n --argjson at "$(date +%s)" --arg reason "$reason" '{at: $at, reason: $reason}' \
    >"$(stream_refusal_file)" 2>/dev/null || true
  die "$reason"
}

# Before a session's capture starts: the output the running Sunshine names,
# enabled (a headless one at the client's mode) and there. wlgrab quietly
# takes monitor 0 when it is not, which streamed the owner's main screen.
stream_screen_ready() {
  local swaymsg conf capture name host hl w h r state
  swaymsg="$(stream_swaymsg)"
  conf="$(stream_live_conf)"
  capture="$(sed -n 's/^capture = //p' "$conf" 2>/dev/null)"
  [[ "$capture" == kwin || ("$capture" == wlr && -n "$swaymsg") ]] || return 0
  name="$(sed -n 's/^output_name = //p' "$conf" | first_line)"
  host="$(jq -r .name "$(stream_file)" 2>/dev/null || echo "this host")"
  [[ -n "$name" ]] || stream_refuse "$host cannot stream: it names no screen of its own, and Sunshine would take a monitor"
  # A backend started before --output retired may still name a monitor.
  [[ "$name" == "$(first_line 2>/dev/null <"$(stream_headless_file)")" ]] ||
    stream_refuse "$host cannot stream: its Sunshine captures $name, not a screen of its own; run: systemctl --user restart gotg-stream-backend"
  hl="$(stream_headless)"
  if [[ "$capture" == kwin ]]; then
    [[ "$name" == "$hl" ]] || stream_refuse "$host cannot stream: it has no gotg-kwin-output to make its screen $name"
    read -r w h r <<<"$(stream_client_mode)"
    stream_kwin_hold "$w" "$h" ||
      stream_refuse "$host cannot stream: KWin would not make its screen $name ($(stream_kwin_why))"
    rm -f "$(stream_refusal_file)"
    return 0
  fi
  if [[ "$name" == "$hl" ]]; then
    read -r w h r <<<"$(stream_client_mode)"
    "$swaymsg" -q "output $hl enable mode ${w}x${h}@${r}Hz pos 20000 0" >/dev/null 2>&1 ||
      stream_refuse "$host cannot stream: sway would not turn on its screen $hl"
  fi
  state="$(stream_outputs_json "$swaymsg" | jq -r --arg n "$name" '.[] | select(.name == $n) | .active' | first_line)"
  case "$state" in
    true) ;;
    "") stream_refuse "$host cannot stream: its screen $name is off" ;;
    *) stream_refuse "$host cannot stream: its screen $name is disabled" ;;
  esac
  rm -f "$(stream_refusal_file)"
}

# `stop`: the headless output unplugged.
stream_headless_unplug() {
  local swaymsg hl
  stream_kwin_release
  swaymsg="$(stream_swaymsg)"
  hl="$(stream_headless)"
  [[ "$hl" != "$(stream_kwin_output)" ]] || {
    stream_kwin_unplace
    hl=""
  }
  [[ -z "$hl" || -z "$swaymsg" ]] || "$swaymsg" -q "output $hl unplug" >/dev/null 2>&1 || true
  rm -f "$(stream_headless_file)"
}

# A session's gamescope (pid) sent to the output as it maps, never by focus.
stream_place() {
  local pid="$1" hl swaymsg
  hl="$(stream_headless)"
  [[ -n "$hl" ]] || return 0
  if [[ "$hl" == "$(stream_kwin_output)" ]]; then
    stream_kwin_place "$pid" "$hl"
    return 0
  fi
  swaymsg="$(stream_swaymsg)"
  [[ -n "$swaymsg" ]] || return 0
  "$swaymsg" -q "assign [pid=$pid] output $hl" >/dev/null 2>&1 || true
  "$swaymsg" -q "for_window [pid=$pid] fullscreen enable" >/dev/null 2>&1 || true
}

# Whether a session can be put on the host's own output.
stream_can_place() {
  local hl
  hl="$(stream_headless)"
  [[ -n "$hl" && ("$hl" == "$(stream_kwin_output)" || -n "$(stream_swaymsg)") ]]
}
