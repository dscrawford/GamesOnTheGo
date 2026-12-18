# shellcheck shell=bash
# Whose host this is: `host --as <api file>` registers it, and has the gate ask
# about tickets, as a user other than `gotg login`'s (docs/stream-personal-host.md).

stream_owner_file() { printf '%s' "$GOTG_CONFIG_DIR/stream-owner.json"; }

# The GOTG_API_FILE a drop-in on the heartbeat gives it: how this was done by hand.
stream_owner_dropin() {
  local dir
  dir="$(stream_units_dir)/gotg-stream-heartbeat.service.d"
  [[ -d "$dir" ]] || return 0
  sed -n 's/^Environment="\{0,1\}GOTG_API_FILE=\([^"]*\)"\{0,1\}$/\1/p' "$dir"/*.conf 2>/dev/null | tail -n 1
}

# The host's credential file, or nothing for api.json: what `host` stored,
# else what a drop-in gives the heartbeat.
stream_api_file() {
  if [[ -f "$(stream_owner_file)" ]]; then
    jq -r '.api_file // empty' "$(stream_owner_file)"
  else
    stream_owner_dropin
  fi
}

# The service as the host's owner, unless the caller already chose a file.
stream_use_owner() {
  local file
  [[ -z "${GOTG_API_FILE:-}" ]] || return 0
  file="$(stream_api_file)"
  [[ -z "$file" ]] || export GOTG_API_FILE="$file"
}

# The service as the host's owner, whatever this process was started with:
# for the registry and the inbox from a process that also plays as the
# desk's own login (`stream game`). Meant for a subshell.
stream_as_owner() {
  local file
  if [[ -f "$(stream_owner_file)" ]]; then
    file="$(jq -r '.api_file // empty' "$(stream_owner_file)")"
    if [[ -n "$file" ]]; then
      export GOTG_API_FILE="$file"
    else
      unset GOTG_API_FILE
    fi
  else
    stream_use_owner
  fi
}

# `host --as <file>|default`, or what was set before; exported for the rest of host.
stream_owner_setup() {
  local as="$1" file dropin
  STREAM_OWNER_WAS="$(stream_api_file)"
  if [[ -z "$as" ]]; then
    file="$(stream_api_file)"
    [[ -n "$file" || -f "$(stream_owner_file)" ]] || file="${GOTG_API_FILE:-}"
    dropin="$(stream_owner_dropin)"
    [[ -f "$(stream_owner_file)" || -z "$dropin" ]] ||
      log "the host stays the one $dropin signs in as (a drop-in on gotg-stream-heartbeat set it)"
  elif [[ "$as" == default ]]; then
    file=""
  else
    [[ -f "$as" ]] || die "--as: no such file: $as (make one with: GOTG_API_FILE=$as gotg login --claim <url>)"
    file="$(cd "$(dirname "$as")" && pwd)/$(basename "$as")"
    jq -e '.url and .token' "$file" >/dev/null 2>&1 || die "--as: $file has no url and token; it is made by: GOTG_API_FILE=$file gotg login"
  fi
  [[ -z "$file" ]] || config_check_perms "$file"
  mkdir -p "$GOTG_CONFIG_DIR"
  jq -n --arg f "$file" '{api_file: $f}' >"$(stream_owner_file)"
  if [[ -n "$file" ]]; then
    export GOTG_API_FILE="$file"
  else
    unset GOTG_API_FILE
  fi
}

# The unit line that makes a unit act as the owner; nothing for api.json.
stream_owner_env() {
  local file
  file="$(stream_api_file)"
  [[ -z "$file" ]] || printf 'Environment=GOTG_API_FILE=%s\n' "$file"
}

# A drop-in that names another file overrides what host wrote; say so.
stream_owner_check_dropins() {
  local file unit conf said
  file="$(stream_api_file)"
  for unit in gotg-stream-heartbeat.service "$STREAM_BRIDGE_UNIT"; do
    for conf in "$(stream_units_dir)/$unit.d"/*.conf; do
      [[ -f "$conf" ]] || continue
      said="$(sed -n 's/^Environment="\{0,1\}GOTG_API_FILE=\([^"]*\)"\{0,1\}$/\1/p' "$conf" | tail -n 1)"
      [[ -n "$said" ]] || continue
      if [[ "$said" == "$file" ]]; then
        log "$conf says what $unit now does itself; it can be removed"
      else
        warn "$conf sets GOTG_API_FILE=$said, which overrides ${file:-api.json} for $unit; remove it or pass --as $said"
      fi
    done
  done
}

# `status`'s line: who the service takes this host's credential for.
stream_owner_line() {
  local said user
  said="$(service_curl -sS --max-time 20 "$(service_url)/auth/whoami" 2>/dev/null)" || said=""
  user="$(jq -r '.user // .name // empty' <<<"$said" 2>/dev/null || true)"
  printf '%s (%s)\n' "$(printable "${user:-unknown}")" "${GOTG_API_FILE:-$GOTG_CONFIG_DIR/api.json}"
}

# Takes <name> off the list as the owner it had before this run.
stream_unlist_as_before() {
  (
    if [[ -n "$STREAM_OWNER_WAS" ]]; then export GOTG_API_FILE="$STREAM_OWNER_WAS"; else unset GOTG_API_FILE; fi
    stream_unlist "$1"
  )
}
