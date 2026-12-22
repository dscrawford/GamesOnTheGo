# shellcheck shell=bash
# `gotg qa <id> --settings`: each row of the game's settings table that this
# machine offers, every choice carried out by `gotg-killswitch --apply` while
# the run records, then graded on its read-back and a frame of the recording
# (docs/overlay-settings.md, section 4).
#
# The walk writes settings/plan.jsonl (every row, and why one is skipped) and
# settings/walk.jsonl (what each apply said, and when); grading reads them
# after the session, so `--grade` can grade a walk again.

# Whether this session has a row's backend, decided as the overlay decides
# it (main.rs, settings::Session): gamescope's display, RetroArch's command
# port, a state directory for Dolphin's FIFO.
qa_settings_have() {
  local table="$1" via="$2"
  case "$via" in
    gamescope) [[ -n "${GAMESCOPE_WAYLAND_DISPLAY:-}" ]] ;;
    retroarch) jq -e '.retroarch.port // empty' "$table" >/dev/null 2>&1 ;;
    pipe) [[ -n "${GOTG_ENV_STATE:-}" ]] ;;
    # Pressed on cage's Xwayland, which every qa session has (session.sh).
    keys) return 0 ;;
    *) return 1 ;;
  esac
}

# One line per row: its choices, what its frame should show (`observe`: bbox,
# colors or none), how long a choice may take, and why it is skipped here
# (empty when it is walked).
qa_settings_plan() {
  local table="$1" row via why
  while IFS= read -r row; do
    via="$(jq -r .via <<<"$row")"
    why=""
    if ! qa_settings_have "$table" "$via"; then
      case "$via" in
        gamescope) why="no gamescope here" ;;
        retroarch) why="no RetroArch command port" ;;
        pipe) why="no state directory" ;;
        *) why="$via: not live" ;;
      esac
    fi
    jq -c --arg why "$why" '. + {why: $why}' <<<"$row"
  done < <(
    # A pipe waits up to 20 s for Dolphin's FIFO, then 5 s a screenshot
    # (settings_apply.rs); every other step has 2 s, and a choice settles.
    jq -c '.rows[] | {id, default, via: .apply.via, read: (.read.via // "stored"), observe: (.observe // "none"),
      choices: [.choices[].value],
      budget: (if .apply.via == "pipe"
               then (if .apply.cycle then 25 + 5 * .apply.length else 35 end)
               elif .apply.via == "keys" then 15
               else 5 end)}' "$table"
  )
}

# Seconds the walk of a plan on stdin may take.
qa_settings_budget() {
  jq -s '[.[] | select(.why == "") | .budget * (.choices | length)] | add // 0'
}

# Seconds since the recording started ($1, `date +%s.%N`): a time in it.
_qa_settings_since() {
  awk -v start="$1" -v now="$(date +%s.%N)" 'BEGIN { printf "%.2f", now - start }'
}

# The walk itself, beside the session: waits for the recording, then the
# boot wait, then applies every choice of every walked row in the table's
# order. $1 run directory, $2 the table, $3 the boot wait.
qa_settings_walk() {
  local rundir="$1" table="$2" boot_wait="$3" dir="$1/settings"
  local ks start row id via value pre t0 t1 said status
  local settle="${GOTG_QA_SETTINGS_SETTLE:-1}"
  ks="$(killswitch_bin)" || return 0
  while [[ ! -s "$rundir/recording.start" ]]; do
    [[ ! -f "$rundir/status" ]] || return 0
    sleep 0.2
  done
  start="$(cat "$rundir/recording.start")"
  sleep "$boot_wait"
  local display
  display="$(cat "$rundir/display" 2>/dev/null)" || display=""
  while IFS= read -r row; do
    [[ -z "$(jq -r .why <<<"$row")" ]] || continue
    id="$(jq -r .id <<<"$row")"
    via="$(jq -r .via <<<"$row")"
    # The frame the row starts from, which its first choice is compared to.
    jq -nc --arg id "$id" --argjson at "$(_qa_settings_since "$start")" \
      '{id: $id, before: $at}' >>"$dir/walk.jsonl"
    while IFS= read -r value; do
      [[ ! -f "$rundir/status" ]] || return 0
      pre="$(_qa_settings_since "$start")"
      t0="$(date +%s%N)"
      status=0
      if [[ "$via" == keys ]]; then
        said="$(DISPLAY="$display" "$ks" --apply "$table" "$id=$value" 2>&1 </dev/null)" || status=$?
      else
        said="$("$ks" --apply "$table" "$id=$value" 2>&1 </dev/null)" || status=$?
      fi
      t1="$(date +%s%N)"
      sleep "$settle"
      jq -nc --arg id "$id" --arg value "$value" --arg said "$said" \
        --argjson status "$status" --argjson ms "$(((t1 - t0) / 1000000))" \
        --argjson pre "$pre" --argjson at "$(_qa_settings_since "$start")" \
        '{id: $id, value: $value, said: $said, status: $status, ms: $ms, pre: $pre, at: $at}' >>"$dir/walk.jsonl"
    done < <(jq -r '.choices[]' <<<"$row")
  done <"$dir/plan.jsonl"
  touch "$dir/done"
}

# What a frame shows: "<bbox> <colors> <detail>". The bbox of what is not
# background, as `magick -trim` finds it; the colour count, 1 for a blank
# frame; and its fine detail, the spread of its edges (x1000), which a
# filter or shader moves where a colour count does not: on SM64's title the
# count wandered 20% by itself and could not tell nearest from bilinear,
# while detail went 112-160 sharp, 51-65 smooth, 227-230 CRT.
# Nothing for a frame that could not be read.
qa_settings_measure() {
  local bbox colors detail
  colors="$(magick "$1" -format '%k' info: 2>/dev/null)" || return 0
  bbox="$(magick "$1" -fuzz 10% -trim -format '%wx%h' info: 2>/dev/null)" || return 0
  detail="$(magick "$1" -colorspace gray -edge 1 -format '%[fx:int(standard_deviation*1000)]' info: 2>/dev/null)" ||
    return 0
  printf '%s %s %s' "$bbox" "$colors" "$detail"
}

# The frame check of one choice: whether $4 (measured after) differs from $3
# (before) as the row's `observe` ($1) says it should when the choice moved
# ($2 = 1) or did not. Prints "ok <words>" or "bad <words>".
qa_settings_frame_check() {
  local observe="$1" moved="$2" before="$3" after="$4"
  if [[ -z "$after" ]]; then
    printf 'bad no frame'
    return 0
  fi
  local bbox colors detail was_bbox="" was_detail=""
  read -r bbox colors detail <<<"$after"
  [[ -z "$before" ]] || read -r was_bbox _ was_detail <<<"$before"
  if ((colors <= 1)); then
    printf 'bad blank frame'
    return 0
  fi
  if [[ "$moved" != 1 || "$observe" == none || -z "$before" ]]; then
    case "$observe:$moved" in
      none:*) printf 'ok drawn, no change expected' ;;
      *:0) printf 'ok same choice, %s' "$([[ "$observe" == bbox ]] && echo "$bbox" || echo "detail $detail")" ;;
      *) printf 'bad no frame before to compare' ;;
    esac
    return 0
  fi
  case "$observe" in
    bbox)
      if [[ "$bbox" != "$was_bbox" ]]; then
        printf 'ok bbox %s -> %s' "$was_bbox" "$bbox"
      else
        printf 'bad bbox unchanged %s' "$bbox"
      fi
      ;;
    colors)
      # A fifth either way: a title that animates moves it a little by itself.
      if ((detail * 5 >= was_detail * 6 || detail * 6 <= was_detail * 5)); then
        printf 'ok detail %s -> %s' "$was_detail" "$detail"
      else
        printf 'bad detail unchanged %s -> %s' "$was_detail" "$detail"
      fi
      ;;
    *) printf 'bad unknown observe %s' "$observe" ;;
  esac
}

# What `--apply` said a choice now is: the value, `set` where the row has no
# read-back, or `failed: why`.
qa_settings_readback() {
  local id="$1" value="$2" said="$3" status="$4" line
  line="$(grep -F -- "$id=$value " <<<"$said" | tail -1)" || true
  if [[ "$line" =~ \ now=([^ ]+) ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  elif [[ "$line" == *" failed: "* ]]; then
    printf 'failed: %s' "${line#* failed: }"
  else
    printf 'failed: %s' "$(printf '%s' "$said" | tr '\n' ' ' | cut -c1-80)"
    [[ "$status" == 0 ]] || printf ' (exit %s)' "$status"
  fi
}

# Grade a walk: settings/results.jsonl, one line per choice (and one per
# skipped row), each {row, choice, ms, readback, frame, grade}.
qa_settings_grade() {
  local rundir="$1" dir="$1/settings" row id observe via read default choice entry pre
  local prev_value prev_measure measure moved readback frame grade at
  mkdir -p "$dir/frames"
  : >"$dir/results.jsonl"
  while IFS= read -r row; do
    id="$(jq -r .id <<<"$row")"
    if [[ -n "$(jq -r .why <<<"$row")" ]]; then
      jq -c '{row: .id, choice: "-", ms: null, readback: "-", frame: "-", grade: "skip", why: .why}' \
        <<<"$row" >>"$dir/results.jsonl"
      continue
    fi
    observe="$(jq -r .observe <<<"$row")"
    via="$(jq -r .via <<<"$row")"
    read="$(jq -r .read <<<"$row")"
    default="$(jq -r .default <<<"$row")"
    prev_value="$default"
    prev_measure=""
    at="$(jq -rs --arg id "$id" 'map(select(.id == $id and .before != null)) | first | .before // empty' \
      "$dir/walk.jsonl" 2>/dev/null)" || at=""
    if [[ -n "$at" ]]; then
      qa_frame "$rundir/video.mkv" "$at" "$dir/frames/$id-before.png" </dev/null 2>/dev/null || true
      prev_measure="$(qa_settings_measure "$dir/frames/$id-before.png")"
    fi
    while IFS= read -r choice; do
      entry="$(jq -cs --arg id "$id" --arg v "$choice" \
        'map(select(.id == $id and .value == $v)) | first // empty' "$dir/walk.jsonl" 2>/dev/null)" || entry=""
      if [[ -z "$entry" ]]; then
        jq -nc --arg id "$id" --arg v "$choice" \
          '{row: $id, choice: $v, ms: null, readback: "-", frame: "-", grade: "fail", why: "not reached before the run ended"}' \
          >>"$dir/results.jsonl"
        continue
      fi
      readback="$(qa_settings_readback "$id" "$choice" "$(jq -r .said <<<"$entry")" "$(jq -r .status <<<"$entry")")"
      # Measured against a frame just before its own apply where there is one:
      # a title that animates moves less in a second than across a whole step.
      # Half a second before, as the recording runs a little ahead of the walk.
      pre="$(jq -r '.pre // empty | . - 0.5 | if . < 0 then 0 else . end' <<<"$entry")"
      if [[ -n "$pre" ]]; then
        qa_frame "$rundir/video.mkv" "$pre" "$dir/frames/$id=$choice-pre.png" </dev/null 2>/dev/null || true
        prev_measure="$(qa_settings_measure "$dir/frames/$id=$choice-pre.png")"
      fi
      # ffmpeg reads stdin, and stdin here is the list of choices.
      qa_frame "$rundir/video.mkv" "$(jq -r .at <<<"$entry")" "$dir/frames/$id=$choice.png" </dev/null 2>/dev/null || true
      measure="$(qa_settings_measure "$dir/frames/$id=$choice.png")"
      moved=0
      [[ "$choice" == "$prev_value" ]] || moved=1
      frame="$(qa_settings_frame_check "$observe" "$moved" "$prev_measure" "$measure")"
      # gamescope scales what it composites, and the recording is cage's
      # output inside it: there is nothing of a gamescope row to see in it.
      [[ "$via" != gamescope ]] || frame="ok not in the recording (gamescope is outside cage)"
      if [[ "$readback" == failed:* ]]; then
        grade=fail
      elif [[ "$readback" == set && "$read" != stored ]]; then
        # A row that reads back and said nothing: not the same as one that cannot.
        readback="none" grade=fail
      elif [[ "$readback" == set ]]; then
        grade=set-only
      elif [[ "$readback" == "$choice" && "$frame" == ok\ * ]]; then
        grade=pass
      else
        grade=fail
      fi
      jq -nc --arg id "$id" --arg v "$choice" --argjson ms "$(jq .ms <<<"$entry")" \
        --arg readback "$readback" --arg frame "${frame#* }" --arg grade "$grade" \
        '{row: $id, choice: $v, ms: $ms, readback: $readback, frame: $frame, grade: $grade}' \
        >>"$dir/results.jsonl"
      # Where the read-back says the choice did not take, the frame before
      # the next one is still of the old value; compare with what is seen.
      prev_value="$choice"
      [[ "$readback" == "$choice" || "$readback" == set ]] || prev_value="$readback"
      prev_measure="$measure"
    done < <(jq -r '.choices[]' <<<"$row")
  done <"$dir/plan.jsonl"
}

# The settings axis of verdict.json: graded now, failing on any `fail`, and
# no opinion when nothing here could be walked.
qa_settings_verdict() {
  local rundir="$1"
  qa_settings_grade "$rundir"
  jq -s '{
      pass: (if all(.[]; .grade == "skip") then null else all(.[]; .grade != "fail") end),
      pass_n: map(select(.grade == "pass")) | length,
      set_only: map(select(.grade == "set-only")) | length,
      fail: map(select(.grade == "fail")) | length,
      skip: map(select(.grade == "skip")) | length
    } + (if all(.[]; .grade == "skip") then {why: "no row is offered here"} else {} end)' \
    "$rundir/settings/results.jsonl"
}

# The table a person reads: row, choice, apply time, read-back, frame check.
qa_settings_table() {
  local results="$1"
  printf '  %-18s %-10s %7s  %-12s %-9s %s\n' row choice apply read-back grade frame
  jq -r '[.row, .choice, (if .ms == null then "-" else "\(.ms / 1000 * 10 | round / 10)s" end),
          .readback, .grade, (.why // .frame)] | @tsv' "$results" |
    while IFS=$'\t' read -r row choice ms readback grade frame; do
      printf '  %-18s %-10s %7s  %-12s %-9s %s\n' "$row" "$choice" "$ms" "$readback" "$grade" "$frame"
    done
}

# Before the session: the table this launch gives the overlay, the walk's
# plan, and a run long enough for it. Sets QA_SETTINGS_TABLE and may raise
# QA_DURATION. $1 the run directory.
_qa_settings_prepare() {
  local rundir="$1" budget need
  killswitch_bin >/dev/null || die "--settings needs gotg-killswitch, and there is none on PATH or in GOTG_KILLSWITCH_BIN"
  local -a overlay=()
  mapfile -t overlay < <(settings_overlay "$PLAY_ATTR" "$QA_PLATFORM")
  QA_SETTINGS_TABLE="${overlay[0]:-}"
  [[ -n "$QA_SETTINGS_TABLE" ]] || die "--settings: $PLAY_ATTR has no settings table"
  mkdir -p "$rundir/settings"
  : >"$rundir/settings/walk.jsonl"
  qa_settings_plan "$QA_SETTINGS_TABLE" >"$rundir/settings/plan.jsonl"
  budget="$(qa_settings_budget <"$rundir/settings/plan.jsonl")"
  need=$((10#$QA_BOOT_WAIT + budget + 5))
  if ((need > 10#$QA_DURATION)); then
    log "the settings walk needs up to ${budget}s after the boot wait: running for ${need}s"
    QA_DURATION="$need"
    jq --argjson d "$need" '.duration = $d' "$rundir/run.json" >"$rundir/run.json.part" &&
      mv "$rundir/run.json.part" "$rundir/run.json"
  fi
}
