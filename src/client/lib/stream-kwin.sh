# shellcheck shell=bash
# A Plasma host's own display for its sessions: a KWin virtual output that
# gotg-kwin-output makes at the client's size when a session starts and drops
# when it ends (docs/streaming-per-game.md, §1; E4).

STREAM_KWIN_NAME=gotg
STREAM_KWIN_SCRIPT=gotg-stream-place

stream_kwin_output() { printf 'Virtual-%s' "$STREAM_KWIN_NAME"; }
stream_kwin_holder() { printf '%s' "${GOTG_KWIN_OUTPUT:-$(stream_root)/bin/gotg-kwin-output}"; }
stream_kwin_pid_file() { printf '%s' "$GOTG_STATE_DIR/stream-kwin-output.pid"; }
stream_kwin_log() { printf '%s' "$GOTG_STATE_DIR/stream-kwin-output.log"; }
stream_kwin_desktop() {
  local desk="${XDG_CURRENT_DESKTOP:-}"
  [[ "${desk,,}" == *kde* ]]
}
stream_busctl() { command -v "${GOTG_BUSCTL:-busctl}" 2>/dev/null || true; }
stream_applications_dir() { printf '%s' "${XDG_DATA_HOME:-$HOME/.local/share}/applications"; }

# KWin offers its screencast protocol only to an executable a .desktop file
# names, matched against /proc/<pid>/exe: a nix wrapper's real program.
stream_kwin_real_exe() {
  local exe wrapped
  exe="$(readlink -f "$1")"
  wrapped="$(dirname "$exe")/.$(basename "$exe")-wrapped"
  [[ ! -x "$wrapped" ]] || exe="$(readlink -f "$wrapped")"
  printf '%s' "$exe"
}

# Grants <program> the protocol; true when the file changed, since KWin
# takes a moment to read a new one.
stream_kwin_grant() {
  local id="$1" exe file body
  exe="$(stream_kwin_real_exe "$2")"
  file="$(stream_applications_dir)/gotg-$id.desktop"
  body="$(printf '[Desktop Entry]\nType=Application\nName=GOTG %s\nNoDisplay=true\nExec=%s\nX-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1\n' "$id" "$exe")"
  [[ "$(cat "$file" 2>/dev/null)" != "$body" ]] || return 1
  mkdir -p "$(dirname "$file")"
  printf '%s\n' "$body" >"$file"
}

# Whether KWin will make outputs for the holder. Sunshine's own capture is
# granted the same way: the file it writes for itself was not read in time
# for its first start (E4: "restart Sunshine once").
stream_kwin_allowed() {
  local holder="$1" changed=0 tries err
  ! stream_kwin_grant kwin-output "$holder" || changed=1
  [[ ! -x "$(stream_root)/bin/sunshine" ]] || ! stream_kwin_grant sunshine "$(stream_root)/bin/sunshine" || changed=1
  tries=1
  ((changed)) && tries="${GOTG_KWIN_GRANT_WAIT:-10}"
  while ((tries-- > 0)); do
    err="$("$holder" check 2>&1)" && return 0
    ((tries == 0)) || sleep 0.5
  done
  warn "KWin will not make a display for the stream, so this host streams no games: ${err:-no answer}"
  return 1
}

# `run`: the name Sunshine's kwin capture will be given, once KWin allows
# the holder; the output itself is made per session, at the client's size.
stream_kwin_make() {
  local holder
  holder="$(stream_kwin_holder)"
  stream_kwin_release
  if [[ -x "$holder" ]] && stream_kwin_allowed "$holder"; then
    stream_kwin_output >"$(stream_headless_file)"
    printf '\n' >>"$(stream_headless_file)"
    log "the stream's own display is $(stream_kwin_output), made by KWin while a session runs"
  else
    rm -f "$(stream_headless_file)"
  fi
}

# The holder this host started, if it is still that process; matched by its
# pid and argv, never by argv alone.
stream_kwin_holder_pid() {
  local pid argv
  pid="$(first_line 2>/dev/null <"$(stream_kwin_pid_file)")" || return 1
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  argv="$(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline")" || return 1
  [[ "$argv" == *"gotg-kwin-output hold "* ]] || return 1
  printf '%s' "$pid"
}

# Killing the holder is the whole undo: KWin drops a client's outputs with
# its connection.
stream_kwin_release() {
  local pid i
  if pid="$(stream_kwin_holder_pid)"; then
    kill -TERM "$pid" 2>/dev/null || true
    for ((i = 0; i < 20; i++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
    done
  fi
  rm -f "$(stream_kwin_pid_file)"
}

# `prep`: the output made at the client's size, before Sunshine's capture
# looks for it by name (missing, kwingrab streams the panel instead).
stream_kwin_hold() {
  local w="$1" h="$2" holder log pid i kscreen
  holder="$(stream_kwin_holder)"
  log="$(stream_kwin_log)"
  stream_kwin_release
  : >"$log"
  # Its own session: Sunshine waits on prep, not on what prep leaves running.
  "${GOTG_SETSID:-setsid}" "$holder" hold "$STREAM_KWIN_NAME" "${w}x${h}" </dev/null >>"$log" 2>&1 &
  pid=$!
  printf '%s\n' "$pid" >"$(stream_kwin_pid_file)"
  for ((i = 0; i < ${GOTG_KWIN_READY_TICKS:-100}; i++)); do
    if grep -qx "ready $(stream_kwin_output)" "$log"; then
      # Plasma puts a new output beside the panel, where the pointer can reach.
      kscreen="$(command -v "${GOTG_KSCREEN_DOCTOR:-kscreen-doctor}" 2>/dev/null || true)"
      [[ -z "$kscreen" ]] || "$kscreen" "output.$(stream_kwin_output).position.20000,0" >/dev/null 2>&1 || true
      return 0
    fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  stream_kwin_release
  return 1
}

# The last thing the holder said, for a refusal.
stream_kwin_why() {
  printable "$(sed -n 's/^gotg-kwin-output: //p' "$(stream_kwin_log)" 2>/dev/null | tail -n1)"
}

# A session's gamescope sent to the output by pid as it maps, fullscreen and
# off the taskbar. KWin activates a new window after windowAdded (the Deck:
# the game kept focus over a Konsole), so every activation of it is undone,
# back to the desk's last window, or its topmost one.
stream_kwin_place() {
  local pid="$1" output="$2" busctl script
  busctl="$(stream_busctl)"
  [[ -n "$busctl" ]] || {
    warn "no busctl to ask KWin to place the game on $output"
    return 0
  }
  script="$GOTG_STATE_DIR/stream-kwin-place.js"
  stream_kwin_unplace
  cat >"$script" <<JS
const pid = $pid, want = "$output";
const ours = w => !!w && w.pid === pid;
let desk = ours(workspace.activeWindow) ? null : workspace.activeWindow;
function deskTop() {
  return workspace.stackingOrder.filter(w => !ours(w) && w.normalWindow && !w.minimized &&
    !(w.output && w.output.name === want)).pop() || null;
}
function giveBack() {
  if (!ours(workspace.activeWindow)) return;
  const to = desk || deskTop();
  if (to) workspace.activeWindow = to;
}
function place(w) {
  if (!ours(w)) return;
  const out = workspace.screens.find(s => s.name === want);
  if (!out) return;
  workspace.sendClientToScreen(w, out);
  w.fullScreen = true;
  w.skipTaskbar = true;
  w.skipPager = true;
  w.skipSwitcher = true;
  giveBack();
}
workspace.windowActivated.connect(w => {
  if (ours(w)) giveBack();
  else if (w) desk = w;
});
workspace.windowRemoved.connect(w => {
  if (w === desk) desk = null;
});
workspace.windowList().forEach(place);
workspace.windowAdded.connect(place);
JS
  if ! "$busctl" --user call org.kde.KWin /Scripting org.kde.kwin.Scripting loadScript ss "$script" \
    "$STREAM_KWIN_SCRIPT" >/dev/null 2>&1 ||
    ! "$busctl" --user call org.kde.KWin /Scripting org.kde.kwin.Scripting start >/dev/null 2>&1; then
    warn "KWin would not take the script that places the game on $output"
  fi
}

stream_kwin_unplace() {
  local busctl
  busctl="$(stream_busctl)"
  [[ -n "$busctl" ]] || return 0
  "$busctl" --user call org.kde.KWin /Scripting org.kde.kwin.Scripting unloadScript s "$STREAM_KWIN_SCRIPT" \
    >/dev/null 2>&1 || true
}
