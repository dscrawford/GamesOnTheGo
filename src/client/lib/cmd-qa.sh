# shellcheck shell=bash
# qa — run a game headlessly for a minute and grade the recording.
#
# Assembles a virtual pad, a null audio sink, and a headless cage compositor
# recorded by wf-recorder; qa-analyze.sh does the grading.
#
# GOTG_ENV_STATE_DIR is pointed into the run directory before play_prepare, so
# settings, bindings and saves all land in scratch — a QA run must never be
# able to push button-mash progress over a person's save.

qa_tools_root() { printf '%s/qa/tools' "$GOTG_STATE_DIR"; }

# Every binary a run needs, named once — also how a stale qa-tools root is
# detected: a root built before gotg-qa-python was split out passed a check
# for cage alone, then died on the virtual pad.
QA_TOOLS=(cage wf-recorder ffmpeg ffprobe magick parecord pactl pulseaudio gotg-qa-python)

qa_tools_have_all() {
  local prefix="${1:-}" tool
  for tool in "${QA_TOOLS[@]}"; do
    if [[ -n "$prefix" ]]; then
      [[ -x "$prefix/$tool" ]] || return 1
    else
      command -v "$tool" >/dev/null 2>&1 || return 1
    fi
  done
}

qa_tools_ensure() {
  # Already provided — the container image carries them, and a pod has no
  # writable nix store to build into anyway. Checked by asking for the tools
  # rather than for the GC root, so any way of supplying them counts.
  qa_tools_have_all && return 0

  local root
  root="$(qa_tools_root)"
  local library
  library="$(gotg_library)"
  if ! qa_tools_have_all "$root/bin"; then
    [[ -n "$library" ]] || die "no library configured to build the QA tools from: gotg library <ref>"
    log "building QA tools from $library#qa-tools"
    "$(nix_bin)" build "$library#qa-tools" -o "$root" ||
      die "could not build qa-tools from $library"
  fi
  export PATH="$root/bin:$PATH"

  qa_tools_have_all ||
    die "qa-tools is missing something a run needs — rebuild it with:
     nix build ${library:-<library>}#qa-tools -o $root"
}

qa_golden_path() {
  local platform="$1" id="$2"
  printf '%s/qa/golden/%s/%s.png' "$GOTG_STATE_DIR" "$platform" "$id"
}

# Carry a game's ROM-derived assets into the run's isolated state.
#
# The HarbourMasters ports extract a multi-megabyte .o2r from the ROM on first
# run, behind a zenity "Generate now?" dialog drawn as a second window the
# headless kiosk cannot route input to. The archive depends on the ROM, not on
# play, so copying the machine's own into scratch skips the dialog without
# changing what is graded. None to copy means never bootstrapped —
# qa_require_bootstrap turns that into one clear sentence rather than a hang.
#
# scratch mirrors the real state dir's layout, <scratch>/<attr>, so a path
# relative to one maps straight onto the other.
qa_seed_bootstrap() {
  local attr="$1" scratch="$2" real o2r dest derived
  real="$GOTG_STATE_DIR/env/$attr"
  [[ -d "$real" ]] || return 0
  # The version stamp travels with the archive: the ports' preLaunch removes
  # any archive whose stamp is missing, so an archive copied without it would
  # be deleted before the game started, and the run would sit at the wizard.
  while IFS= read -r -d '' o2r; do
    dest="$scratch/$attr/${o2r#"$real"/}"
    mkdir -p "$(dirname "$dest")"
    cp -f "$o2r" "$dest"
  done < <(find "$real" \( -name '*.o2r' -o -name .gotg-archive-version \) -print0 2>/dev/null)

  # The same idea for the ports that make a directory rather than one
  # archive, and for the same reason: Pikmin's assets are 642MB and take
  # minutes to unpack, and a run that redoes that spends itself on it
  # instead of on playing. Linked rather than copied: read-only to the game.
  while IFS= read -r -d '' derived; do
    dest="$scratch/$attr/${derived#"$real"/}"
    mkdir -p "$(dirname "$dest")"
    [[ -e "$dest" ]] || ln -s "$derived" "$dest"
  done < <(
    find "$real" -maxdepth 2 -type d \( -name assets -o -name rom \) -print0 2>/dev/null
  )

  # A Wine prefix is the third shape of the same problem: wineboot costs the
  # best part of a minute and the run would pay it every time. Copied rather
  # than linked, because unlike the other two the game writes to it -- and a
  # few hundred megabytes of copy is still much faster than making one.
  if [[ -d "$real/prefix" && ! -e "$scratch/$attr/prefix" ]]; then
    mkdir -p "$scratch/$attr"
    cp -a "$real/prefix" "$scratch/$attr/prefix"
  fi
}

# Stop before a run that is only going to hang. A harkinian environment whose
# first-run extraction has never happened cannot start unattended; say so, and
# say the one command that fixes it.
#
# What is tested for is the handover, not the extracting. The dialog path is
# the one that stages the ROM as gotg-extract.z64 and hands the process to the
# port's own wizard -- that is the window nothing here can click. A port that
# ships a separate extractor and runs it itself, like BattleShip with Torch,
# also prints "first run: extracting", and grepping for that used to stop it
# from ever running headless.
qa_require_bootstrap() {
  local attr="$1" scratch="$2"
  grep -q 'gotg-extract.z64' "$(env_bin "$attr")" 2>/dev/null || return 0
  find "$scratch" -name '*.o2r' -print -quit 2>/dev/null | grep . >/dev/null && return 0
  die "this game extracts its assets on first run, behind a dialog no headless
     run can answer. Bootstrap it once with a real window:
       gotg play ${attr#env-}
     answer the extraction prompt, quit, then QA will reuse what it made."
}

# The rig must not outlive the run, however the run ends.
qa_cleanup() {
  [[ -n "${QA_PULSE_PID:-}" ]] && kill "$QA_PULSE_PID" 2>/dev/null
  [[ -n "${QA_PAD_PID:-}" ]] && kill "$QA_PAD_PID" 2>/dev/null
  [[ -n "${QA_PAD_PID:-}" ]] && wait "$QA_PAD_PID" 2>/dev/null
  [[ -n "${QA_ROUTER_PID:-}" ]] && kill "$QA_ROUTER_PID" 2>/dev/null
  # The walk has usually finished by now, and a failed kill must not end the run with 1.
  [[ -z "${QA_WALK_PID:-}" ]] || kill "$QA_WALK_PID" 2>/dev/null || true
  # Gone already with a pulseaudio of the run's own, killed above.
  [[ -z "${QA_SINK_MODULE:-}" ]] || pactl unload-module "$QA_SINK_MODULE" 2>/dev/null || true
  return 0
}

# Is $1 a descendant of $2, by walking /proc ppids.
#
# ppid cannot be taken as a field number. Field two is the process name, it can
# hold spaces and parentheses, and a name is the process's own to choose — so
# everything up to the *last* ") " is pid and name, and ppid is what follows.
# Taking $4 instead reads the tail of the name: measured here, `npm exec
# open-w` answers "open-w)" and `mt76-tx phy1` answers "S". That fails the walk
# and the emulator's audio is never moved onto the QA sink, which grades as a
# silent run — the audio axis failing on a name it had no business reading.
#
# The numeric test is the other half: a name can be chosen to look like a pid,
# so anything that is not a number ends the walk rather than being followed.
# A run directory of its own, named for when it started. Made by mktemp, not
# by the timestamp alone: two Jobs sharing one state volume started in the
# same second and wrote one another's verdicts.
qa_new_rundir() {
  local runs="$GOTG_STATE_DIR/qa/runs"
  mkdir -p "$runs"
  mktemp -d "$runs/$(date +%Y%m%d-%H%M%S)-XXXX"
}

qa_pid_under() {
  local pid="$1" root="$2" stat rest
  while [[ "$pid" =~ ^[0-9]+$ && "$pid" != 0 && "$pid" != 1 ]]; do
    [[ "$pid" == "$root" ]] && return 0
    read -r stat <"/proc/$pid/stat" 2>/dev/null || return 1
    # What follows the last ") " is the state letter, then ppid.
    rest="${stat##*') '}"
    rest="${rest#* }"
    pid="${rest%% *}"
  done
  return 1
}

# Herd the session's audio into the QA sink for as long as the run lasts.
#
# PULSE_SINK should be enough, and is not: pipewire's stream-restore remembers
# where an application played last and puts it back there — on this desktop
# that is the person's speakers, which both plays the run out loud and records
# silence. So every few seconds, any sink-input whose process lives under the
# session is moved onto the QA sink, whatever the server thinks it remembers.
qa_audio_route() {
  local rundir="$1" sink="$2"
  local session_pid=""
  while [[ -z "$session_pid" ]]; do
    sleep 1
    session_pid="$(cat "$rundir/session.pid" 2>/dev/null)" || session_pid=""
  done
  # The trailing || true is load-bearing: this subshell inherits set -e, and
  # the first sink-input that is NOT the session's would otherwise end the
  # whole router on the spot.
  while :; do
    pactl list sink-inputs 2>/dev/null |
      awk '/^Sink Input #/ {id = substr($3, 2)}
           /^[[:space:]]*application\.process\.id[[:space:]]*=/ {gsub(/"/, "", $3); print id, $3}' |
      while read -r input pid; do
        if qa_pid_under "$pid" "$session_pid"; then
          # Volume too: the stream arrives with whatever level the server
          # remembers for this app, and the RMS check needs a known one.
          pactl move-sink-input "$input" "$sink" 2>/dev/null &&
            pactl set-sink-input-volume "$input" 100% 2>/dev/null &&
            printf 'moved sink-input %s (pid %s)\n' "$input" "$pid" >>"$rundir/audio-route.log" || true
        fi
      done
    sleep 2
  done
}

# Where the machine profiles live: a table beside overrides.json, one entry
# per kind of machine a launch has to work on.
qa_machines_json() { printf '%s/qa-machines.json' "$GOTG_DATA"; }

qa_machine_names() { jq -r 'keys[] | select(. != "_")' "$(qa_machines_json)" | tr '\n' ' '; }

# The shell lines that turn this run into that machine, for the session to
# source right before it runs the game: `export` for what the profile sets,
# `unset` for what it takes away. Written rather than passed as one string
# because a value with a space in it is one export, not two.
qa_machine_env() {
  local machine="$1" bindir="${2:-}" file shim
  file="$(qa_machines_json)"
  jq -e --arg m "$machine" 'has($m) and $m != "_"' "$file" >/dev/null 2>&1 ||
    die "no such machine profile: $machine (known: $(qa_machine_names))"
  jq -r --arg m "$machine" '
    (.[$m].unset // [])[] | "unset " + .
  ' "$file"
  # {shims} in a value is where this run's shims are: a program the game
  # has to be told about by path, because its own PATH prefix would win.
  jq -r --arg m "$machine" --arg shims "$bindir" '
    (.[$m].env // {}) | to_entries[] | "export " + .key + "=" + (.value | gsub("\\{shims\\}"; $shims) | @sh)
  ' "$file"
  # Shims: a real machine's answer, verbatim, put first on the game's PATH --
  # for a difference in what a tool says rather than in what is installed.
  # The Deck's xrandr describes a portrait panel shown rotated, and nothing
  # else does. Only when given somewhere to put them.
  [[ -n "$bindir" ]] || return 0
  while IFS= read -r shim; do
    [[ -n "$shim" ]] || continue
    [[ -f "$GOTG_DATA/qa-shims/$machine/$shim" ]] ||
      die "machine profile $machine names a shim with no file: qa-shims/$machine/$shim"
    mkdir -p "$bindir"
    cp "$GOTG_DATA/qa-shims/$machine/$shim" "$bindir/$shim"
    chmod +x "$bindir/$shim"
    # shellcheck disable=SC2016  # $PATH is the session's to expand, not ours
    printf 'export PATH=%q:"$PATH"\n' "$bindir"
  done < <(jq -r --arg m "$machine" '(.[$m].shims // [])[]' "$file" | sort -u)
}

# Whether the run's tools -- the compositor, its Xwayland, the recorder --
# should use nixpkgs' mesa: only on a host with no GL of its own. The game
# follows the machine profile through its own launcher; the harness around
# it follows the host, because a profile cannot conjure a GPU. Pretending
# to be a Deck on an NVIDIA desktop gave cage nixpkgs' mesa, which drives no
# NVIDIA card, and the harness recorded twenty seconds of one frame.
qa_host_lacks_gl() {
  [[ ! -e "${GOTG_HOST_GL:-/run/opengl-driver}" ]]
}

# What a run was, written down beside what it produced.
#
# The artifacts were always kept and the invocation was not: the game
# survived only as the name of a directory under env-state, the timings only
# inside the video check, and "run that one again" meant reconstructing it
# from memory. A result is worth what the build behind it is, so the
# client's own path goes in too.
qa_record_run() {
  local rundir="$1" id="$2" variant="$3" machine="$4" duration="$5" boot_wait="$6" bless="$7" overlay_at="${8:-}" spec="${9:-}" pad="${10:-uinput}" settings="${11:-}"
  mkdir -p "$rundir"
  jq -n --arg id "$id" --arg variant "$variant" --arg machine "$machine" --arg spec "$spec" \
    --argjson duration "$duration" --argjson boot_wait "$boot_wait" \
    --argjson bless "$([[ -n "$bless" ]] && echo true || echo false)" \
    --argjson pad "$([[ "$pad" == none ]] && echo false || echo true)" \
    --argjson settings "$([[ -n "$settings" ]] && echo true || echo false)" \
    --arg overlay_at "$overlay_at" \
    --arg gotg "$GOTG_ROOT" --arg at "$(date -Is 2>/dev/null || true)" \
    '{version: 1, id: $id, variant: (if $variant == "" then null else $variant end),
      machine: $machine, duration: $duration, boot_wait: $boot_wait,
      bless: $bless, pad: $pad, gotg: $gotg, at: $at}
     + (if $overlay_at == "" then {} else {overlay_at: ($overlay_at | tonumber)} end)
     + (if $spec == "" then {} else {spec: $spec} end)
     + (if $settings then {settings: true} else {} end)' >"$rundir/run.json"
}

# One run directory, by name or `latest`.
qa_run_dir() {
  local want="$1" dir
  if [[ "$want" == latest ]]; then
    # By name, not by mtime: a run's name carries the moment it started, and
    # mtime moves whenever anything writes into an old run directory.
    local -a runs=("$GOTG_STATE_DIR"/qa/runs/*/)
    [[ -d "${runs[0]}" ]] || die "no runs yet; gotg qa <id> makes one"
    dir="$(printf '%s\n' "${runs[@]}" | sort | tail -1)"
    printf '%s' "${dir%/}"
    return 0
  fi
  dir="$GOTG_STATE_DIR/qa/runs/$want"
  [[ -d "$dir" ]] || die "no such run: $want (try --rerun latest, or look in $GOTG_STATE_DIR/qa/runs)"
  printf '%s' "$dir"
}

# The arguments that would run it again.
#
# Never --bless: blessing stores the golden frame later runs are graded
# against, and doing it again by accident moves the reference every time. A
# rerun meant to re-bless says so itself.
qa_rerun_args() {
  local rec="$1/run.json" id variant machine duration boot_wait
  [[ -f "$rec" ]] ||
    die "$1 was made before runs were written down; its game is the directory under $1/env-state"
  id="$(jq -r '.id' "$rec")"
  variant="$(jq -r '.variant // empty' "$rec")"
  machine="$(jq -r '.machine // "desktop"' "$rec")"
  duration="$(jq -r '.duration' "$rec")"
  boot_wait="$(jq -r '.boot_wait // empty' "$rec")"
  # A run from a spec is that spec again: the game Nix chose, not the
  # catalog's idea of the id today.
  if [[ -n "$(jq -r '.spec // empty' "$rec")" ]]; then
    printf -- '--spec %s' "$(jq -r '.spec' "$rec")"
  else
    printf '%s' "$id"
    [[ -z "$variant" ]] || printf ' %s' "$variant"
  fi
  printf ' --machine %s --duration %s' "$machine" "$duration"
  [[ -z "$boot_wait" ]] || printf ' --boot-wait %s' "$boot_wait"
  local overlay_at
  overlay_at="$(jq -r '.overlay_at // empty' "$rec")"
  [[ -z "$overlay_at" ]] || printf ' --overlay-at %s' "$overlay_at"
  [[ "$(jq -r '.settings // false' "$rec")" != true ]] || printf ' --settings'
}

# The real machine first, the stand-in second.
#
# A profile is a stand-in, and worth less than the thing it stands in for:
# the Deck is where these differences were found, and a pass there is a fact
# about a Deck where a pass here is a fact about a good impression of one. So
# a run that names a machine looks for the real one and only pretends when it
# cannot be had -- and says which it did either way, because the two are not
# the same result.
#
# The host is a person's own, not the repository's: GOTG_QA_HOST_DECK, and
# GOTG_QA_HOST_DECK_DESKTOP for the other. Nothing is configured by default,
# so a machine nobody has told gotg about is simply stood in for.
qa_ssh_bin() { printf '%s' "${GOTG_SSH:-ssh}"; }

qa_host_for() {
  local machine="$1" var
  var="GOTG_QA_HOST_$(printf '%s' "$machine" | tr '[:lower:]-' '[:upper:]_')"
  [[ -n "${!var:-}" ]] || return 1
  printf '%s' "${!var}"
}

# Whether it answers, cheaply. BatchMode so an unreachable machine costs
# seconds rather than a password prompt nobody is sitting in front of.
qa_host_reachable() {
  local host="$1"
  "$(qa_ssh_bin)" -o BatchMode=yes -o ConnectTimeout="${GOTG_QA_SSH_TIMEOUT:-5}" \
    "$host" true >/dev/null 2>&1
}

# The line a person reads to know what was exercised.
qa_where() {
  local machine="$1" host="${2:-}"
  if [[ -n "$host" ]]; then
    printf 'on the real %s at %s' "$machine" "$host"
  else
    printf 'here, standing in for a %s' "$machine"
  fi
}

# `gotg qa` is a sequence of steps, each its own function below, in the order
# cmd_qa runs them. They share a run through these globals rather than through
# a dozen arguments each (a step that sets one says so):
#
#   QA_WANT QA_VARIANT QA_DURATION QA_BOOT_WAIT QA_BLESS QA_MACHINE
#   QA_OVERLAY_AT QA_SPEC QA_SETTINGS
#                           what was asked for     (_qa_parse_args)
#   QA_HELP                 1 when --help was shown (_qa_parse_args)
#   QA_GAME                 the catalog entry       (_qa_resolve_game)
#   QA_PAD                  uinput, or none         (_qa_preflight)
#   QA_KILLSWITCH           the overlay binary      (_qa_preflight)
#   QA_ID QA_PLATFORM       of the game as prepared (_qa_prepare_game)
#   QA_AUDIO_PID            the parecord to stop    (_qa_start_audio)
#   QA_CAGE_STATUS          how the session ended   (_qa_run_session)
#   QA_SETTINGS_TABLE       the table walked        (_qa_settings_prepare)
#
# QA_PAD_PID, QA_SINK_MODULE, QA_ROUTER_PID, QA_WALK_PID and QA_PULSE_PID are the ones qa_cleanup reads
# from the EXIT trap; they are globals for that reason and no other.

# The arguments. Sets the QA_* request globals above; a typo is
# refused here, before anything is built. Separate from _qa_check_args because
# --rerun re-enters the loop with a recorded argument list.
_qa_parse_args() {
  QA_WANT="" QA_VARIANT="" QA_DURATION=60 QA_BOOT_WAIT="" QA_BLESS="" QA_MACHINE="desktop"
  QA_OVERLAY_AT="" QA_SPEC="" QA_HELP="" QA_GRADE="" QA_SETTINGS="" QA_ALLOW_STEAM=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help)
        cat <<'EOF'
usage: gotg qa <id> [variant] [--duration N] [--boot-wait N] [--bless] [--machine M] [--settings]
       gotg qa --spec <file> [...]    a game as its Nix output runs it

  Runs the game with no window, no speakers and no one holding the pad: a
  virtual controller mashes through it while the screen and the audio are
  recorded, then the recording is graded — did it boot, is there sound, did
  the inputs move anything, does the picture match the blessed frame.

    --spec F       the launch spec a library's game carries, instead of an
                   id: its environment as Nix built it (docs/nix-games.md)
    --grade R      grade the run R again from what it recorded, without
                   running anything: after the grader changed
    --rerun R      run the run R again -- a directory name under
                   ~/.local/state/gotg/qa/runs, or `latest`. Flags after it
                   still win, so a rerun can be longer than the original.
    --duration N   seconds to run the game for (default 60)
    --boot-wait N  seconds into the recording before the pad starts pressing
                   (default: the game's qaBootWait, else 15)
    --allow-steam  run even where Steam can see the virtual pad (Game Mode,
                   SteamOS): its presses then also drive Steam's own UI
    --bless        store this run's reference frame as the golden image
    --overlay-at N N seconds in, a pad joins through a stand-in danstick and
                   the virtual pad holds L+R+Start short of stopping the
                   game; grade whether gotg-killswitch's bar was drawn over it
    --settings     after the boot wait, walk every row of the game's settings
                   table this machine offers: each choice applied through
                   gotg-killswitch --apply, read back, and checked in a frame
                   of the recording (pass, set-only where nothing reads it
                   back, fail; skip for a row whose backend is not here,
                   or a shader row whose picture could not be paused).
                   The run is lengthened to fit the walk. No uinput needed.
    --machine M    pretend to be that machine: desktop (default), deck,
                   deck-desktop. A profile is the conditions that told a
                   machine apart when a launch worked here and failed there
                   — no host GL, X11 only, a C locale — applied to the game
                   and nothing else, so one box can stand in for several.

  Where there is no /dev/uinput at all (a container), the run has no pad:
  controller and overlay are skipped, the rest is graded. With no sound
  server or host GL either, it starts a pulseaudio of its own and draws
  with nixpkgs' mesa in software.

  Artifacts and verdict.json land under ~/.local/state/gotg/qa/runs.
EOF
        QA_HELP=1
        return 0
        ;;
      --duration) QA_DURATION="${2:-}"; shift 2 ;;
      --boot-wait) QA_BOOT_WAIT="${2:-}"; shift 2 ;;
      --bless) QA_BLESS=1; shift ;;
      --allow-steam) QA_ALLOW_STEAM=1; shift ;;
      --settings) QA_SETTINGS=1; shift ;;
      --machine) QA_MACHINE="${2:-}"; shift 2 ;;
      --overlay-at) QA_OVERLAY_AT="${2:-}"; shift 2 ;;
      --grade) QA_GRADE="${2:-latest}"; shift 2 ;;
      # A game as its Nix output runs it: the spec a library's game carries
      # (cmd-launch.sh), checked now, before anything is built or fetched.
      --spec)
        launch_spec_load "${2:-}"
        QA_SPEC="$2"
        QA_WANT="$LAUNCH_WANT"
        QA_VARIANT="$LAUNCH_VARIANT"
        shift 2
        ;;
      --rerun)
        # Whatever that run was, again -- and flags after it still win, so
        # `--rerun x --duration 90` is a longer run of the same thing.
        local rerun_args
        rerun_args="$(qa_rerun_args "$(qa_run_dir "${2:-latest}")")"
        log "running it again: gotg qa $rerun_args"
        # shellcheck disable=SC2086  # the recorded arguments, as arguments
        set -- $rerun_args "${@:3}"
        continue
        ;;
      -*) die "unknown option: $1 (gotg qa --help)" ;;
      *)
        if [[ -z "$QA_WANT" ]]; then QA_WANT="$1"
        elif [[ -z "$QA_VARIANT" ]]; then QA_VARIANT="$1"
        else die "unexpected argument: $1"; fi
        shift
        ;;
    esac
  done
}

# Whether what was asked makes sense: an id, whole seconds, an overlay
# that fits in the run, a machine that has a profile. All of it before
# anything is built or downloaded: a typo here is the cheapest thing to be
# wrong about after the id.
_qa_check_args() {
  [[ -n "$QA_WANT" ]] || die "usage: gotg qa <id> [variant] [--duration N] [--boot-wait N] [--bless]"
  [[ "$QA_DURATION" =~ ^[0-9]+$ && "$QA_BOOT_WAIT" =~ ^[0-9]*$ ]] ||
    die "--duration and --boot-wait take whole seconds"
  [[ -z "$QA_OVERLAY_AT" || "$QA_OVERLAY_AT" =~ ^[0-9]+$ ]] || die "--overlay-at takes whole seconds"
  # The join and the exit ring take six seconds from N (qa/session.sh); a run
  # that ends inside them grades a bar that was never finished.
  [[ -z "$QA_OVERLAY_AT" ]] || ((10#$QA_OVERLAY_AT + 8 <= 10#$QA_DURATION)) ||
    die "--overlay-at $QA_OVERLAY_AT leaves no room for the overlay in a ${QA_DURATION}s run (needs N + 8 <= duration)"
  qa_machine_env "$QA_MACHINE" >/dev/null
}

# Where the run happens. Prints the host of the real machine when the
# profile names one and it answers; prints nothing when the stand-in here is
# to do it (the machine is the desktop, no host is configured, or it did not
# answer -- which is said, because the run is then not what was asked for).
_qa_choose_host() {
  local host=""
  [[ "$QA_MACHINE" != desktop ]] || return 0
  host="$(qa_host_for "$QA_MACHINE")" || return 0
  if qa_host_reachable "$host"; then
    printf '%s' "$host"
    return 0
  fi
  warn "$host did not answer; $(qa_where "$QA_MACHINE")" >&2
}

# The arguments a remote `gotg qa` is given to repeat this run there. Its own
# function because it is the part a flag can be forgotten from.
_qa_remote_args() {
  local -a there=("$QA_WANT")
  [[ -z "$QA_VARIANT" ]] || there+=("$QA_VARIANT")
  there+=(--duration "$QA_DURATION")
  [[ -z "$QA_BOOT_WAIT" ]] || there+=(--boot-wait "$QA_BOOT_WAIT")
  [[ -z "$QA_BLESS" ]] || there+=(--bless)
  [[ -z "$QA_ALLOW_STEAM" ]] || there+=(--allow-steam)
  [[ -z "$QA_OVERLAY_AT" ]] || there+=(--overlay-at "$QA_OVERLAY_AT")
  [[ -z "$QA_SETTINGS" ]] || there+=(--settings)
  printf '%s\n' "${there[@]}"
}

# The run goes to the real machine at $1; its status is ours.
_qa_run_there() {
  local host="$1" arg
  local -a there=()
  log "running $(qa_where "$QA_MACHINE" "$host")"
  while IFS= read -r arg; do there+=("$arg"); done < <(_qa_remote_args)
  "$(qa_ssh_bin)" -o BatchMode=yes "$host" gotg qa "${there[@]}"
}

# The game, in the catalog. An id that is not there is the cheapest
# thing to be wrong about. A game imported since the cache was written is the
# usual thing a QA run is for, so one refresh before giving up on it.
# Sets QA_GAME, and QA_VARIANT to the file's name (`native` is recorded as pc).
_qa_resolve_game() {
  manifest_cached || manifest_ensure
  if ! QA_GAME="$(manifest_find "$QA_WANT" 2>/dev/null)"; then
    manifest_refresh || true
    QA_GAME="$(manifest_find "$QA_WANT")"
  fi
  QA_VARIANT="$(game_variant "$QA_GAME" "$QA_VARIANT")"
}

# What the machine must have, said before anything is built: the
# overlay's binary if it was asked for and nothing to draw it (not found
# later as a failed axis), the uinput node, the QA tools. Sets QA_KILLSWITCH.
_qa_preflight() {
  QA_PAD="$(qa_pad_mode)" || exit 1
  if [[ "$QA_PAD" == none ]]; then
    warn "no $(qa_uinput) here (a container?): running with no virtual pad; controller and overlay are skipped; check them on a desktop"
  else
    _qa_steam_check
  fi

  QA_KILLSWITCH=""
  [[ -z "$QA_OVERLAY_AT" || "$QA_PAD" == none ]] || QA_KILLSWITCH="$(killswitch_bin)" ||
    die "--overlay-at needs gotg-killswitch, and there is none on PATH or in GOTG_KILLSWITCH_BIN"

  qa_tools_ensure
}

qa_uinput() { printf '%s' "${GOTG_QA_UINPUT:-/dev/uinput}"; }

# Whether this user's Steam would act on the virtual pad: gamemode (Steam's
# gamepad UI, or Steam under gamescope), steamos (SteamOS's desktop, where
# Steam Input takes every pad too), desktop (a Steam that may), or nothing.
qa_steam_seat() {
  local uid cmd
  uid="$(id -u)"
  cmd="$(pgrep -u "$uid" -a -x steam 2>/dev/null)" || true
  [[ -n "$cmd" ]] || return 0
  if [[ "$cmd" == *-gamepadui* ]] || pgrep -u "$uid" -x 'gamescope(-wl)?' >/dev/null 2>&1; then
    printf 'gamemode'
  elif [[ "$cmd" == *-steamdeck* || "$cmd" == *-steamos3* ]]; then
    printf 'steamos'
  else
    printf 'desktop'
  fi
}

# The virtual pad is a kernel device of this user, so Steam opens it like
# any pad and nothing short of root hides it. On a Deck in Game Mode each
# run's first A launched the shortcut Steam's library had focused; a run
# there is refused unless --allow-steam says otherwise.
_qa_steam_check() {
  local seat
  seat="$(qa_steam_seat)"
  case "$seat" in
    "") ;;
    desktop)
      warn "Steam is running: with Steam Input on for Xbox pads, QA's virtual pad would drive Steam too"
      ;;
    *)
      local where="in Game Mode"
      [[ "$seat" == gamemode ]] || where="on SteamOS"
      if [[ -n "$QA_ALLOW_STEAM" ]]; then
        warn "Steam is running $where and will act on QA's virtual pad too (--allow-steam)"
      else
        die "Steam is running $where, and it reads QA's virtual pad like any pad:
     its presses would drive Steam's own UI (on a Deck, the first A launched
     the game the library had focused). Switch to Desktop Mode and quit
     Steam, then run it again; or pass --allow-steam to run anyway."
      fi
      ;;
  esac
}

# uinput when the virtual pad can be made; none where the node does not
# exist at all, as in a container that is never given it. A node that is
# there but not writable is a permission to fix, not a machine without pads.
qa_pad_mode() {
  local node
  node="$(qa_uinput)"
  if [[ -w "$node" ]]; then
    printf 'uinput'
  elif [[ ! -e "$node" ]]; then
    printf 'none'
  else
    die "cannot write $node — the virtual pad needs it.
     Add yourself to the group that owns it (usually 'input') and log in again."
  fi
}

# The virtual pad, started and waited for. The pad first:
# pads_configure inside play_prepare must see it, and the emulator must find
# it already present when SDL first scans /dev/input. Sets QA_PAD_PID.
# $1 the run directory.
_qa_start_pad() {
  local rundir="$1"
  # The QA python, not the client's: only one of them has evdev, and which
  # `python3` resolves to depends on how the two got onto PATH.
  local padlog="$rundir/pad.log"
  gotg-qa-python "$GOTG_ROOT/qa/pad.py" --ready-file "$rundir/pad-ready" \
    --boot-wait-file "$rundir/boot-wait" --recording-start-file "$rundir/recording.start" \
    --mash-buttons-file "$rundir/mash-buttons" --stick-hold-file "$rundir/stick-hold" \
    --chord-file "$rundir/chord" >"$padlog" 2>&1 &
  QA_PAD_PID=$!
  local waited=0
  while [[ ! -e "$rundir/pad-ready" ]]; do
    kill -0 "$QA_PAD_PID" 2>/dev/null || die "virtual pad died: $(cat "$padlog")"
    sleep 0.2
    waited=$((waited + 1))
    [[ "$waited" -lt 50 ]] || die "virtual pad never came up: $(cat "$padlog")"
  done
}

# The seat key ("identity/slot") of the virtual pad in gotg-pads' JSON list on
# stdin, or "null/null" when there is none. SDL renames the pad to its
# mapping's name, so it is matched on the GUID's vendor and product bytes
# instead (045e/028e little-endian); the last match wins, taking ours over a
# real wired pad with the same silicon.
_qa_pad_key() {
  jq -r '[.[] | select(.identity | test("^0300....5e0400008e02"))][-1] | "\(.identity)/\(.slot)"'
}

# Seat the virtual pad as player 1 for this run only; the machine's
# own controllers.json, likely pinned to a real pad, stays untouched.
# Every other pad is hidden, as danstick_launch_ready (which qa never reaches)
# does: Party Board seated the Deck's own controls, opened first, as player 1.
# $1 the run directory.
_qa_seat_pad() {
  local rundir="$1" pad_key
  pad_key="$("$(pads_bin)" 2>/dev/null | _qa_pad_key)"
  if [[ -n "$pad_key" && "$pad_key" != "null/null" ]]; then
    jq -n --arg key "$pad_key" '{order: [$key]}' >"$rundir/controllers.json"
    export GOTG_PADS_ORDER_FILE="$rundir/controllers.json"
    unset SDL_GAMECONTROLLER_IGNORE_DEVICES
    export SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT="0x045e/0x028e"
  else
    warn "could not find the virtual pad among SDL's controllers — bindings may go to a real one"
  fi
}

# The GOTG checkout this client runs from, or else the one it was run in
# (`nix run .#gotg -- qa`, whose client is in the store).
qa_checkout() {
  local from top
  for from in "$GOTG_ROOT" "$PWD"; do
    top="$(git -C "$from" rev-parse --show-toplevel 2>/dev/null)" || continue
    [[ -f "$top/templates/library/flake.nix" ]] || continue
    printf '%s' "$top"
    return 0
  done
  return 1
}

# A library for a machine with credentials and no library, a Scooter sandbox:
# the template pinned to this checkout, uncommitted changes included because
# they are what is being graded, and to the api file's server. Re-locked each
# run, so it follows the tree and the catalog. Prints its directory.
qa_scratch_library() {
  local top url dir
  top="$(qa_checkout)" || return 1
  service_have || return 1
  url="$(service_url)"
  [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || return 1
  dir="$GOTG_STATE_DIR/qa/library"
  mkdir -p "$dir"
  sed -e "s|tarball+https://gotg.dcraw.net/source/HEAD|git+file://$top|" -e "s|https://gotg.dcraw.net|$url|g" \
    "$top/templates/library/flake.nix" >"$dir/flake.nix"
  "$(nix_bin)" flake update --flake "$dir" --allow-dirty-locks >&2 || return 1
  printf '%s' "$dir"
}

# No library configured: the scratch one, when this is a checkout with
# credentials. Exports GOTG_LIBRARY for the rest of the run.
_qa_choose_library() {
  [[ -z "$(gotg_library)" ]] || return 0
  local library
  library="$(qa_scratch_library)" || return 0
  log "no library configured; building from this checkout: $library"
  export GOTG_LIBRARY="$library"
}

# An id is its game as the library builds it, graded as that -- built
# fresh rather than whatever root is here: a stale root was the first bug a
# real run ever caught. A spec (--spec) already is one. Sets QA_WANT to the
# built spec's.
_qa_build_game() {
  [[ -z "${GOTG_PINNED_ATTR:-}" ]] || return 0
  local library lattr
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: gotg qa runs a game as its library builds it.
     gotg library <ref>, or gotg qa --spec <file>"
  lattr="$(library_attr "$QA_GAME" "$QA_VARIANT")"
  library_build "$library" "$lattr" || die "could not build $lattr from $library"
  launch_spec_load "$(library_games_dir)/$lattr/share/gotg/spec.json"
  QA_WANT="$LAUNCH_WANT"
}

# The game's extra buttons for the pad's mash (qaMashButtons, in its built
# share/gotg/qa.json), one per line in the file the pad reads, and its stick
# hold (qaStickHold). Written before the boot wait, whose file is what the pad
# waits for. $1 the run directory.
_qa_resolve_mash() {
  local rundir="$1" qa="${GOTG_PINNED_ENV:-/nonexistent}/share/gotg/qa.json" unknown
  : >"$rundir/mash-buttons"
  : >"$rundir/stick-hold"
  [[ -f "$qa" ]] || return 0
  jq -r '.stickHold // empty' "$qa" >"$rundir/stick-hold" || die "unreadable $qa"
  unknown="$(jq -r --slurpfile known "$GOTG_ROOT/qa/buttons.json" \
    '(.mashButtons // []) - ($known[0] | keys) | join(", ")' "$qa")" ||
    die "unreadable $qa"
  [[ -z "$unknown" ]] ||
    die "qaMashButtons names $unknown, which QA's pad does not have (it has $(jq -r 'keys_unsorted | join(", ")' "$GOTG_ROOT/qa/buttons.json"))"
  jq -r '(.mashButtons // [])[]' "$qa" >"$rundir/mash-buttons"
  [[ ! -s "$rundir/mash-buttons" ]] || log "this game's extra mash buttons: $(paste -sd' ' "$rundir/mash-buttons")"
}

# The boot wait: --boot-wait, else the game's (qaBootWait, in its built
# share/gotg/qa.json), else 15. Known only once the game is built, so the pad,
# made before, is told through a file and run.json is corrected.
# Sets QA_BOOT_WAIT. $1 the run directory.
_qa_resolve_boot_wait() {
  local rundir="$1" own=""
  if [[ -z "$QA_BOOT_WAIT" ]]; then
    own="$(jq -r '.bootWait // empty' "${GOTG_PINNED_ENV:-/nonexistent}/share/gotg/qa.json" 2>/dev/null)" || own=""
    [[ "$own" =~ ^[0-9]+$ ]] || own=""
    QA_BOOT_WAIT="${own:-15}"
    [[ -z "$own" ]] || log "this game's boot wait: ${own}s"
  fi
  local tmp="$rundir/run.json.tmp"
  [[ ! -f "$rundir/run.json" ]] ||
    { jq --argjson b "$QA_BOOT_WAIT" '.boot_wait = $b' "$rundir/run.json" >"$tmp" && mv "$tmp" "$rundir/run.json"; }
  printf '%s\n' "$QA_BOOT_WAIT" >"$rundir/boot-wait"
}

# The game prepared as a launch would prepare it, into the run's
# scratch state. A machine without GL of its own -- a Deck -- has the game
# load nixpkgs' mesa (GOTG_FOREIGN_GL in its profile, applied inside the
# session), so the mesa it names is fetched here as a real Deck's launch
# would fetch it. Sets QA_ID, QA_PLATFORM (and play_prepare's PLAY_*).
# $1 the run directory.
_qa_prepare_game() {
  local rundir="$1"
  play_prepare "$QA_WANT" "$QA_VARIANT"
  # Also where the host has no GL at all (a container): foreign_gl_ensure
  # asks that itself.
  GOTG_FOREIGN_GL="$(jq -r --arg m "$QA_MACHINE" '.[$m].env.GOTG_FOREIGN_GL // "0"' "$(qa_machines_json)")" \
    foreign_gl_ensure "$PLAY_ATTR"
  QA_ID="$(manifest_field "$PLAY_GAME" id)"
  QA_PLATFORM="$(manifest_field "$PLAY_GAME" platform)"

  # A native port inherits its platform's setup, gotg.cfg included, but runs
  # no RetroArch: the grader must not ask it for RetroArch's log.
  [[ ! -e "$(env_root "$PLAY_ATTR")/share/gotg/native-port" ]] || touch "$rundir/native-port"

  qa_seed_bootstrap "$PLAY_ATTR" "$rundir/env-state"
  qa_require_bootstrap "$PLAY_ATTR" "$rundir/env-state"
}

# The null sink, the recorder on its monitor, and the router that
# moves the emulator onto it. Sets QA_SINK_MODULE, QA_AUDIO_PID and
# QA_ROUTER_PID. $1 the run directory.
_qa_start_audio() {
  local rundir="$1"
  _qa_ensure_pulse "$rundir"
  # A null sink of our own: the run is silent in the room, and the monitor
  # source is the recording. Unique per run so two runs cannot cross-record.
  QA_SINK_MODULE="$(pactl load-module module-null-sink "sink_name=gotgqa$$" rate=48000)" ||
    die "could not create a null audio sink (is pipewire-pulse or pulseaudio running?)"
  # A server the run started is its alone, so its default is the QA sink:
  # PULSE_SINK alone left SDL playing to the null sink pulseaudio began with.
  [[ -z "${QA_PULSE_PID:-}" ]] || pactl set-default-sink "gotgqa$$" >/dev/null

  # parecord, not ffmpeg's pulse input: measured on this pipewire, ffmpeg
  # attaches to a monitor source and captures pure zeros while parecord hears
  # it fine. Runs until the session is over and it is stopped.
  parecord --device="gotgqa$$.monitor" --file-format=wav "$rundir/audio.wav" &
  QA_AUDIO_PID=$!

  qa_audio_route "$rundir" "gotgqa$$" &
  QA_ROUTER_PID=$!
}

# A sound server for a run on a machine with none, a container's: a
# pulseaudio of the run's own, on a socket in the run directory, gone with
# the run. Where one answers (a desktop's pipewire-pulse) it is used as is.
# Sets QA_PULSE_PID when it starts one. $1 the run directory.
_qa_ensure_pulse() {
  local rundir="$1" sock
  pactl info >/dev/null 2>&1 && return 0
  sock="$rundir/pulse/native"
  mkdir -p "$rundir/pulse"
  log "no sound server answers; starting one for this run"
  pulseaudio --daemonize=no -n --exit-idle-time=-1 --log-target=stderr \
    --load="module-native-protocol-unix socket=$sock auth-anonymous=1" \
    >"$rundir/pulseaudio.log" 2>&1 &
  QA_PULSE_PID=$!
  export PULSE_SERVER="unix:$sock"
  local _
  for _ in $(seq 1 50); do
    pactl info >/dev/null 2>&1 && return 0
    kill -0 "$QA_PULSE_PID" 2>/dev/null || break
    sleep 0.1
  done
  die "could not start a sound server for the run — see $rundir/pulseaudio.log"
}

# cage refuses to start with no XDG_RUNTIME_DIR, and a container's shell has
# none; the run directory stands in for it. $1 the run directory.
_qa_ensure_runtime_dir() {
  [[ -z "${XDG_RUNTIME_DIR:-}" ]] || return 0
  mkdir -p "$1/xdg"
  chmod 700 "$1/xdg"
  export XDG_RUNTIME_DIR="$1/xdg"
}

# The machine this run pretends to be. Applied by the session, to
# the game alone: the recorder, the pad and cage itself stay what they are
# here -- except for GL, which the tools need too and a Deck does not have.
# $1 the run directory.
_qa_apply_machine() {
  local rundir="$1"
  if qa_host_lacks_gl; then
    log "the compositor and recorder use nixpkgs' mesa (no host GL)"
    eval "$(gotg-qa-gl-env)"
  fi
  qa_machine_env "$QA_MACHINE" "$rundir/machine-bin" >"$rundir/machine.env"
  printf '%s\n' "$QA_MACHINE" >"$rundir/machine"
}

# The recording itself: the game inside a headless cage, driven by
# qa/session.sh. Sets QA_CAGE_STATUS. $1 the run directory.
_qa_run_session() {
  local rundir="$1"
  log "running $(manifest_field "$PLAY_GAME" title) headless for ${QA_DURATION}s $(qa_where "$QA_MACHINE" "${QA_HOST:-}")"
  # SDL_AUDIODRIVER (and SDL3's spelling): route SDL-audio emulators through
  # libpulse, the one backend that honors PULSE_SINK — SDL's native-pipewire
  # pick plays to the person's speakers and records nothing here. The outer
  # timeout is the backstop for a session whose teardown wedges; the session
  # owns the graceful path.
  QA_CAGE_STATUS=0
  # GOTG_FULLSCREEN=0: with no tty the wrappers default to fullscreen, and
  # the fullscreen handoff through cage's XWayland WM is a coin toss — when it
  # loses, the viewport comes up black and stays black. Windowed is the one
  # behavior that lands every time, and a capture with the emulator's chrome
  # in it grades the same. Set by hand, it is the fullscreen path under test.
  # WLR_RENDERER is inherited on purpose. It is a person's choice for their
  # own compositor, and on the one desktop this was measured on it is also
  # the choice that works: sway on Vulkan handed cage Vulkan, and cage on
  # NVIDIA records fine that way, where its own pick -- GLES2 -- recorded
  # twenty seconds of one frame. A machine with no such choice, the Deck,
  # lets cage pick, and it picks right there.
  env -u DISPLAY -u WAYLAND_DISPLAY \
    WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 \
    GOTG_FULLSCREEN="${GOTG_FULLSCREEN:-0}" \
    PULSE_SINK="gotgqa$$" SDL_AUDIODRIVER=pulseaudio SDL_AUDIO_DRIVER=pulseaudio \
    GOTG_QA_DIR="$rundir" GOTG_QA_DURATION="$QA_DURATION" \
    GOTG_QA_OVERLAY_AT="$([[ "$QA_PAD" == none ]] || printf '%s' "$QA_OVERLAY_AT")" \
    GOTG_QA_KILLSWITCH="$QA_KILLSWITCH" \
    timeout -k 10 "$((QA_DURATION + 90))" \
    cage -- "$GOTG_ROOT/qa/session.sh" "$(env_bin "$PLAY_ATTR")" "$PLAY_TARGET" \
    >"$rundir/session.log" 2>&1 || QA_CAGE_STATUS=$?

  kill -INT "$QA_AUDIO_PID" 2>/dev/null || true
  wait "$QA_AUDIO_PID" 2>/dev/null || true

  [[ -f "$rundir/status" ]] ||
    die "the session never ran the emulator (cage exited $QA_CAGE_STATUS) — see $rundir/session.log"
}

# Whether the golden frame at $1 was blessed with this run's timings ($2
# duration, $3 boot-wait). The frame a game shows at second N is a function
# of when the pad started pressing, so a golden is only compared against a run
# with the same ones.
_qa_golden_matches() {
  local golden="$1" duration="$2" boot_wait="$3"
  local blessed wanted
  blessed="$(jq -c . "$golden.json" 2>/dev/null)"
  wanted="$(jq -nc --argjson d "$duration" --argjson b "$boot_wait" '{duration: $d, boot_wait: $b}')"
  [[ "$blessed" == "$wanted" ]]
}

# The golden frame, if this game has one, or this run's frame
# becoming it. Taken near the end of the run — the most-progressed,
# most-settled screen. A golden is put in the run directory only when its
# timings match; otherwise it is said not to be graded. $1 the run directory.
_qa_golden() {
  local rundir="$1" golden
  golden="$(qa_golden_path "$QA_PLATFORM" "$QA_ID")"
  if [[ -n "$QA_BLESS" ]]; then
    mkdir -p "$(dirname "$golden")"
    qa_frame "$rundir/video.mkv" "$((QA_DURATION - 2))" "$golden"
    jq -n --argjson d "$QA_DURATION" --argjson b "$QA_BOOT_WAIT" \
      '{duration: $d, boot_wait: $b}' >"$golden.json"
    log "blessed: $golden"
  fi
  if [[ -f "$golden" ]]; then
    if _qa_golden_matches "$golden" "$QA_DURATION" "$QA_BOOT_WAIT"; then
      cp "$golden" "$rundir/golden.png"
    else
      warn "golden for $QA_ID was blessed with different timings — graphics not graded (re-bless, or match its --duration/--boot-wait)"
    fi
  fi
}

# The per-axis lines of a verdict.json on stdin: name padded to ten, then
# pass, FAIL (the check said false, and why when it says) or skip (it did
# not run).
_qa_verdict_lines() {
  jq -r '.checks | to_entries[] |
    "  " + (.key + "          " | .[0:11]) +
    (if .value.pass == true then "pass" elif .value.pass == false then "FAIL" else "skip" end) +
    (if .value.pass == false and (.value.why | type) == "string" then ": " + .value.why else "" end)'
}

# Grade the recording and say how it went; the exit status is the
# verdict's. $1 the run directory.
_qa_report() {
  local rundir="$1" verdict_status=0
  qa_verdict "$rundir" "$QA_BOOT_WAIT" "$QA_DURATION" || verdict_status=$?

  log ""
  log "run:     $rundir"
  log "machine: $QA_MACHINE"
  _qa_verdict_lines <"$rundir/verdict.json" >&2
  if [[ -s "$rundir/settings/results.jsonl" ]]; then
    log ""
    qa_settings_table "$rundir/settings/results.jsonl" >&2
  fi
  if [[ "$verdict_status" -eq 0 ]]; then
    success "pass: $QA_ID"
  else
    log "$(jq -c '.checks' "$rundir/verdict.json")"
    die "FAIL: $QA_ID — captures and verdict.json are in $rundir"
  fi
}

# A recorded run graded again with this grader, as it was timed: nothing is
# launched, only the captures are read. $1 the run directory.
_qa_regrade() {
  local rundir="$1" rec="$1/run.json"
  [[ -f "$rec" && -f "$rundir/video.mkv" ]] || die "$rundir has no run.json or video.mkv to grade"
  qa_tools_ensure
  QA_ID="$(jq -r '.id' "$rec")"
  QA_MACHINE="$(jq -r '.machine // "desktop"' "$rec")"
  QA_DURATION="$(jq -r '.duration' "$rec")"
  QA_BOOT_WAIT="$(jq -r '.boot_wait' "$rec")"
  [[ "$QA_DURATION" =~ ^[0-9]+$ && "$QA_BOOT_WAIT" =~ ^[0-9]+$ ]] || die "$rec has no usable timings"
  _qa_report "$rundir"
}

# The run's own launch state, saves and danstick, exported before play_prepare
# so every helper that derives a path agrees on them. $1 the run directory.
qa_scratch_env() {
  local rundir="$1"
  export GOTG_ENV_STATE_DIR="$rundir/env-state"
  # Syncing a scratch state against the real journal made the next real
  # launch push a stale save over a newer one.
  export GOTG_SAVES_DIR="$rundir/saves" GOTG_SAVES_OFFLINE=1
  # The virtual pad is never seated through danstick. A desktop's env.sh, left
  # by any earlier session, has danstick_emit bind Dolphin's ports to
  # `danstick Player N` clones this run never made (#335).
  export GOTG_DANSTICK_RUNTIME="$rundir/danstick"
  # No zenity: this is a terminal (or CI) workflow even when a display exists.
  export GOTG_NO_DIALOG=1
}

cmd_qa() {
  _qa_parse_args "$@"
  [[ -z "$QA_HELP" ]] || return 0
  if [[ -n "$QA_GRADE" ]]; then
    _qa_regrade "$(qa_run_dir "$QA_GRADE")"
    return
  fi
  _qa_check_args

  # The real machine, if there is one and it answers. Everything after this
  # point is the stand-in.
  QA_HOST="$(_qa_choose_host)"
  if [[ -n "$QA_HOST" ]]; then
    _qa_run_there "$QA_HOST"
    return
  fi

  _qa_resolve_game
  _qa_choose_library
  _qa_preflight

  local rundir
  rundir="$(qa_new_rundir)"
  mkdir -p "$rundir/env-state"

  # What this run is, before it starts: one that dies half way is still one
  # somebody may want to repeat.
  qa_record_run "$rundir" "$QA_WANT" "$QA_VARIANT" "$QA_MACHINE" "$QA_DURATION" "${QA_BOOT_WAIT:-null}" "$QA_BLESS" "$QA_OVERLAY_AT" "$QA_SPEC" "$QA_PAD" "$QA_SETTINGS"

  qa_scratch_env "$rundir"

  # Not locals: the EXIT trap runs after this function's scope is gone.
  QA_PAD_PID="" QA_SINK_MODULE="" QA_PULSE_PID="" QA_WALK_PID=""
  trap qa_cleanup EXIT

  _qa_ensure_runtime_dir "$rundir"
  if [[ "$QA_PAD" != none ]]; then
    _qa_start_pad "$rundir"
    _qa_seat_pad "$rundir"
  fi
  _qa_build_game
  _qa_resolve_mash "$rundir"
  _qa_resolve_boot_wait "$rundir"
  _qa_prepare_game "$rundir"
  [[ -z "$QA_SETTINGS" ]] || _qa_settings_prepare "$rundir"
  _qa_start_audio "$rundir"
  _qa_apply_machine "$rundir"
  if [[ -n "$QA_SETTINGS" ]]; then
    qa_settings_walk "$rundir" "$QA_SETTINGS_TABLE" "$QA_BOOT_WAIT" &
    QA_WALK_PID=$!
  fi
  _qa_run_session "$rundir"
  [[ -z "$QA_WALK_PID" ]] || wait "$QA_WALK_PID" 2>/dev/null || true
  _qa_golden "$rundir"
  _qa_report "$rundir"
}
