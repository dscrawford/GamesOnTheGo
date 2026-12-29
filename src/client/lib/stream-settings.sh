# shellcheck shell=bash
# Stream settings chosen in the overlay's Stream section: presets, the choice
# saved per display, and the directory the overlay and `stream play` share
# while a stream runs (docs/stream-settings.md).

STREAM_PRESETS=(low balanced sharp auto)
# The host keeps the game this long while Moonlight reconnects (the service caps it at 30).
# shellcheck disable=SC2034 # read by stream_play_moonlight, in stream-client.sh
STREAM_RECONNECT_HOLD="${GOTG_STREAM_RECONNECT_HOLD:-30}"

stream_settings_file() { printf '%s/client-settings.json' "$(stream_conf_dir)"; }
# Found by the overlay beside the picker, which started before this stream: a fixed place.
# Never a guessable /tmp path, which another user could make first; the
# overlay reads only XDG_RUNTIME_DIR's.
stream_live_dir() {
  if [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then
    printf '%s/gotg/stream' "$XDG_RUNTIME_DIR"
  else
    printf '%s/stream-live' "$GOTG_STATE_DIR"
  fi
}

stream_display_kind() { if stream_external_display; then echo docked; else echo handheld; fi; }

stream_valid_preset() { [[ " ${STREAM_PRESETS[*]} " == *" $1 "* ]]; }

# <WxH> <height>: no taller than <height>, its shape kept, even.
stream_scaled() {
  local w h max="$2"
  [[ "$1" =~ ^([0-9]+)x([0-9]+)$ ]] || {
    printf '%s' "$1"
    return
  }
  w="${BASH_REMATCH[1]}" h="${BASH_REMATCH[2]}"
  ((h > max)) && w=$(((w * max / h + 1) / 2 * 2)) h="$max"
  printf '%sx%s' "$w" "$h"
}

# This screen at its full size, whatever cap stream_screen applies.
stream_native() { GOTG_STREAM_MAX_HEIGHT=100000 stream_screen; }

# <preset> <native WxH>: the resolution it streams at. Auto is stream_screen's choice.
stream_preset_mode() {
  case "$1" in
    low) stream_scaled "$2" 720 ;;
    balanced) stream_scaled "$2" 1080 ;;
    sharp) stream_scaled "$2" 1440 ;;
    *) stream_screen ;;
  esac
}

# <preset>: its bitrate in kbps; nothing for Moonlight's own default.
stream_preset_bitrate() {
  case "$1" in
    low) echo 10000 ;;
    balanced) echo 20000 ;;
    sharp) echo 40000 ;;
  esac
}

# <kind>: "preset fps bitrate" saved for this display; fps and bitrate 0 when the preset decides.
stream_settings_load() {
  local said
  said="$(jq -r --arg k "$1" '.[$k] // {} | "\(.preset // "auto") \(.fps // 0) \(.bitrate // 0)"' \
    "$(stream_settings_file)" 2>/dev/null)" || said=""
  [[ "$said" =~ ^([a-z]+)\ ([0-9]{1,3})\ ([0-9]{1,6})$ ]] && stream_valid_preset "${BASH_REMATCH[1]}" ||
    said="auto 0 0"
  printf '%s' "$said"
}

# <kind> <preset> <fps> <bitrate>
stream_settings_save() {
  local file old
  file="$(stream_settings_file)"
  mkdir -p "$(dirname "$file")"
  old="$(jq -c 'objects' "$file" 2>/dev/null)" || old=""
  [[ -n "$old" ]] || old="{}"
  jq -n --argjson old "$old" --arg k "$1" --arg p "$2" --argjson f "$3" --argjson b "$4" \
    '$old + {($k): {preset: $p, fps: $f, bitrate: $b}}' >"$file.tmp" && mv "$file.tmp" "$file"
}

# Moonlight's lines since <from>, as the overlay's stats.json: what the stream is now.
stream_stats_from_log() {
  tail -n "+$(($1 + 1))" "$(stream_client_log)" 2>/dev/null | awk '
    # <line> <name>: the "name: N ms" in it, or null.
    function ms(line, name) {
      if (!match(line, name ": [0-9.]+ ms")) return "null"
      return substr(line, RSTART + length(name) + 2, RLENGTH - length(name) - 5) + 0
    }
    function hex(s, i, n) {
      n = 0
      for (i = 1; i <= length(s); i++) n = n * 16 + index("0123456789abcdef", tolower(substr(s, i, 1))) - 1
      return n
    }
    match($0, /Video stream is [0-9]+x[0-9]+x[0-9]+ \(format 0x[0-9a-fA-F]+\)/) {
      split(substr($0, RSTART + 16, RLENGTH - 16), m, " ")
      split(m[1], d, "x"); res = d[1] "x" d[2]; fps = d[3]
      f = hex(substr(m[3], 3, length(m[3]) - 3))
      codec = f >= 4096 ? "AV1" : f >= 256 ? "HEVC" : "H.264"
    }
    match($0, /Video bitrate: [0-9]+ kbps/) { bitrate = substr($0, RSTART + 15, RLENGTH - 20) + 0 }
    match($0, /net latency: [0-9]+ ms \| packet loss: [0-9.]+% \| fps/) {
      split(substr($0, RSTART, RLENGTH), m, /[: %|]+/); latency = m[3]; loss = m[7]; seen = 1
      host = ms($0, "host"); decode = ms($0, "decode"); queue = ms($0, "queue"); render = ms($0, "render")
    }
    /IDR frame request sent/ { idr++ }
    END {
      printf "{\"resolution\": \"%s\", \"fps\": %d, \"bitrate\": %d, \"codec\": \"%s\", ", res, fps, bitrate, codec
      if (seen) printf "\"latency_ms\": %d, \"loss_pct\": %.2f, ", latency, loss
      else printf "\"latency_ms\": null, \"loss_pct\": null, "
      if (!seen) host = decode = queue = render = "null"
      printf "\"host_ms\": %s, \"decode_ms\": %s, \"queue_ms\": %s, \"render_ms\": %s, ", host, decode, queue, render
      printf "\"idr_requests\": %d}\n", idr
    }'
}

# <from>: where a stream's input lag went, as Moonlight last measured it, for the log.
stream_latency_summary() {
  local said
  said="$(stream_stats_from_log "$1" | jq -r 'select(.latency_ms != null) |
    "stream latency: network \(.latency_ms) ms round trip" +
    ([["host", .host_ms], ["decode", .decode_ms], ["queue", .queue_ms], ["render", .render_ms]]
      | map(select(.[1] != null) | ", \(.[0]) \(.[1]) ms") | join(""))' 2>/dev/null)" || said=""
  [[ -z "$said" ]] || log "$said"
}

# <file> <json>: written whole, then put in place, so a reader never sees half.
stream_live_put() {
  printf '%s\n' "$2" >"$1.part" && mv "$1.part" "$1"
}

# stream.json: what is in effect, each preset's mode here, the size the host started at.
# <host> <kind> <native> <preset> <WxH> <fps> <kbps> <launched> <reconnecting> ["<fps> <kbps>" picked] [1: an automatic step]
stream_live_state() {
  local dir presets="{}" p pick_fps pick_bitrate
  read -r pick_fps pick_bitrate <<<"${10:-0 0}"
  dir="$(stream_live_dir)"
  mkdir -p "$dir"
  chmod 700 "$dir"
  for p in "${STREAM_PRESETS[@]}"; do
    presets="$(jq -c --arg p "$p" --arg m "$(stream_preset_mode "$p" "$3")" --arg b "$(stream_preset_bitrate "$p")" \
      '. + {($p): {resolution: $m, bitrate: ($b | tonumber? // 0)}}' <<<"$presets")"
  done
  stream_live_put "$dir/stream.json" "$(jq -nc --argjson pid "$$" --arg host "$1" --arg kind "$2" --arg native "$3" \
    --arg preset "$4" --arg res "$5" --argjson fps "$6" --argjson bitrate "${7:-0}" --arg launched "$8" \
    --argjson reconnecting "${9:-0}" --argjson presets "$presets" \
    --argjson pick_fps "${pick_fps:-0}" --argjson pick_bitrate "${pick_bitrate:-0}" --argjson auto "${11:-0}" \
    '{pid: $pid, host: $host, display: $kind, native: $native, preset: $preset, resolution: $res, fps: $fps,
      bitrate: $bitrate, launched: $launched, reconnecting: ($reconnecting == 1), presets: $presets,
      pick_fps: $pick_fps, pick_bitrate: $pick_bitrate, auto: ($auto == 1)}')"
}

# The overlay's apply.json, taken: "preset fps bitrate save" once, then it is gone.
stream_live_take_apply() {
  local file said
  file="$(stream_live_dir)/apply.json"
  [[ -f "$file" ]] || return 1
  said="$(jq -r '"\(.preset) \(.fps // 0) \(.bitrate // 0) \(.save != false)"' "$file" 2>/dev/null)" || said=""
  rm -f "$file"
  [[ "$said" =~ ^([a-z]+)\ ([0-9]{1,3})\ ([0-9]{1,6})\ (true|false)$ ]] && stream_valid_preset "${BASH_REMATCH[1]}" || return 1
  printf '%s' "$said"
}

stream_live_clear() { rm -rf "$(stream_live_dir)"; }

# <request id> <seconds>: ask the host to keep the game while nobody watches.
stream_request_hold() {
  stream_service_send POST "/stream/requests/$1" /dev/null "{\"hold\": $2}" >/dev/null
}
