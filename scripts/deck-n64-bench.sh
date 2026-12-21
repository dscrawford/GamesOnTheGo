#!/usr/bin/env bash
# shellcheck disable=SC2016,SC1091,SC2012
# Frame pacing of an N64 game on a Steam Deck, one setting at a time:
# RetroArch's (the default, on Mario Party 3) or, with --emulator ares, ares'
# (on the Mario Party 3 combo, which runs on ares).
#
# Run over ssh on the Deck, in Game Mode, with nobody playing. Each run starts
# the game through its own Steam shortcut (only a Steam launch is shown in
# Game Mode), with one setting changed. It records MangoHud frame times, the
# PipeWire xruns of the emulator's audio stream, its CPU and the GPU's load
# for a fixed window, then quits the game. The Steam launcher is swapped for
# a copy with the change during the run and put back afterwards, even on
# Ctrl-C.
#
# For the same scene every run, make a save state once, in a board scene, in
# slot 1 (F2 on RetroArch, F5 on ares, or the GOTG menu's Save state) and
# leave --state at its default: each run loads it. Without one, runs measure
# the title screen.
#
#   scripts/deck-n64-bench.sh                     every variant, RetroArch
#   scripts/deck-n64-bench.sh --emulator ares     every variant, ares
#   scripts/deck-n64-bench.sh --only base,uhd     just these
#   scripts/deck-n64-bench.sh --list              the variants and what they set
#
# Results: ~/gotg-bench/<time>/summary.tsv, plus a directory per run with
# the frame-time CSV, the command line and the audio/GPU samples.
set -euo pipefail

game=usa.mario_party_3
variant=-
warmup=25
duration=60
state=1
only=""
gameid=""
launcher=""
mangohud=""
out="$HOME/gotg-bench/$(date +%Y%m%d-%H%M%S)"

emulator=retroarch

# name|settings (space separated; mupen64plus-* are core options)|what it tests
retroarch_variants=(
  "base||whatever the launcher sets today"
  "sd|mupen64plus-parallel-rdp-upscaling=1x|native resolution"
  "hd|mupen64plus-parallel-rdp-upscaling=2x|2x internal resolution"
  "uhd|mupen64plus-parallel-rdp-upscaling=4x|4x internal resolution"
  "rsp|mupen64plus-rsp-plugin=parallel|ParaLLEl-RSP instead of HLE"
  "async|mupen64plus-parallel-rdp-synchronous=False|ParaLLEl-RDP without waiting on the GPU each frame"
  "threaded|video_threaded=true|RetroArch's video on its own thread"
  "swap2|video_max_swapchain_images=2|two swapchain images: less latency, less slack"
  "swap3|video_max_swapchain_images=3|three swapchain images"
  "delay|video_frame_delay_auto=true|automatic frame delay"
  "lat32|audio_latency=32|smaller audio buffer"
  "lat96|audio_latency=96|larger audio buffer"
  "norate|audio_rate_control=false|no dynamic rate control"
  "gliden|mupen64plus-rdp-plugin=gliden64 video_driver=glcore|GLideN64 on OpenGL, for comparison"
  "base2||the baseline again, for run-to-run noise"
)

# name|ares settings (space separated)|what it tests
ares_variants=(
  "base||whatever the launcher passes today"
  "lat20|Audio/Latency=20|smaller audio buffer: shorter bursts of emulation"
  "lat40|Audio/Latency=40|smaller audio buffer"
  "lat80|Audio/Latency=80|larger audio buffer"
  "dyn|Audio/Dynamic=true|dynamic rate control, still paced by audio"
  "vsync|Video/Blocking=true|paced by vsync as well as audio"
  "vsync-dyn|Video/Blocking=true Audio/Dynamic=true|what ares sets after fast-forward: vsync + blocking audio + dynamic rate"
  "nothread|Video/ThreadedRenderer=false|paraLLEl-RDP on the emulation thread"
  "flush|Video/Flush=true|glFinish after each frame"
  "sdl|Audio/Driver=SDL|SDL's audio driver instead of PulseAudio's"
  "sd|Video/Quality=SD|native 320x240"
  "hd|Video/Quality=HD|2x internal resolution"
  "uhd|Video/Quality=UHD|4x internal resolution"
  "vi_on|Video/DisableVideoInterfaceProcessing=false|the console's VI filter back on (its cost)"
  "base2||the baseline again, for run-to-run noise"
)

die() { echo "deck-n64-bench: $*" >&2; exit 1; }
log() { printf '[%(%T)T] %s\n' -1 "$*" >&2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --game) game="$2"; shift 2 ;;
    --variant) variant="$2"; shift 2 ;;
    --warmup) warmup="$2"; shift 2 ;;
    --duration) duration="$2"; shift 2 ;;
    --state) state="$2"; shift 2 ;;
    --only) only="$2"; shift 2 ;;
    --emulator) emulator="$2"; shift 2 ;;
    --gameid) gameid="$2"; shift 2 ;;
    --launcher) launcher="$2"; shift 2 ;;
    --mangohud) mangohud="$2"; shift 2 ;;
    --out) out="$2"; shift 2 ;;
    --list)
      list="${emulator}_variants[@]"
      for v in "${!list}"; do IFS='|' read -r n s d <<<"$v"; printf '%-10s %-45s %s\n' "$n" "${s:--}" "$d"; done
      exit 0 ;;
    -h | --help) sed -n '3,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown argument $1 (see --help)" ;;
  esac
done

# The combos run on ares by default, so ares' own name is theirs.
case "$emulator" in
  retroarch) variants=("${retroarch_variants[@]}") proc=retroarch suffix="" default= ;;
  ares) variants=("${ares_variants[@]}") proc=ares suffix=-ares default=combo-mp2 ;;
  *) die "--emulator is retroarch or ares" ;;
esac
[[ "$variant" != - ]] || variant="$default"
[[ "$emulator" != ares || "$variant" != combo* ]] || suffix=""

[[ "$(id -u)" != 0 ]] || die "run as the Deck's user, not root"
pgrep -x steam >/dev/null || die "Steam is not running; start Game Mode first"
! pgrep -x "$proc" >/dev/null || die "$proc is already running: somebody is playing"
command -v python3 >/dev/null || die "needs python3 (SteamOS has it)"
export DISPLAY="${DISPLAY:-:0}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

env_name="env-n64-${game//./_}${variant:+-$variant}$suffix"
env_state="${XDG_STATE_HOME:-$HOME/.local/state}/gotg/env/$env_name"

# The Steam shortcut for this game: its launcher path and its id, read out of
# shortcuts.vdf, unless given.
shortcut="$(python3 -I - "$game" "$variant" <<'PY'
import glob, os, sys
game, variant = sys.argv[1], sys.argv[2]
for vdf in glob.glob(os.path.expanduser("~/.local/share/Steam/userdata/*/config/shortcuts.vdf")):
    data = open(vdf, "rb").read()
    for chunk in data.split(b"\x02appid\x00")[1:]:
        appid = int.from_bytes(chunk[:4], "little")
        low = chunk.lower()
        at = low.find(b"\x01exe\x00")
        if at < 0:
            continue
        exe = chunk[at + 5:].split(b"\x00", 1)[0].decode(errors="replace").strip('"')
        name = os.path.basename(exe)
        want = f"play-{game}-{variant}.sh" if variant else f"play-{game}.sh"
        if name == want:
            print(f"{(appid << 32) | 0x02000000}\t{exe}")
            sys.exit(0)
PY
)" || true
[[ -n "$gameid" ]] || gameid="${shortcut%%$'\t'*}"
[[ -n "$launcher" ]] || launcher="${shortcut#*$'\t'}"
[[ -n "$gameid" && -n "$launcher" ]] || die "no Steam shortcut for $game $variant found; pass --gameid and --launcher"
[[ -f "$launcher" ]] || die "launcher $launcher does not exist"
grep -q '^exec "\$GOTG" play' "$launcher" || die "$launcher is not a gotg launcher"
log "shortcut $gameid -> $launcher"

# MangoHud from nixpkgs: the emulator is a Nix build, and a host MangoHud's libraries
# do not resolve under Nix's loader.
if [[ -z "$mangohud" ]]; then
  mangohud="$(nix build --no-link --print-out-paths nixpkgs#mangohud 2>/dev/null | head -1)/bin/mangohud" || true
fi
[[ -x "$mangohud" ]] || { log "no MangoHud: frame times will be missing"; mangohud=""; }

save_state=()
if [[ "$state" != none ]]; then
  if [[ "$emulator" == ares ]] && compgen -G "$env_state/saves/*/*.bs$state" >/dev/null; then
    save_state=(--save-state "$state")
  elif [[ "$emulator" == retroarch ]] && compgen -G "$env_state/states/*.state$state" >/dev/null; then
    save_state=(--entryslot "$state")
  else
    log "no save state in slot $state under $env_state: measuring from boot"
  fi
fi

mkdir -p "$out"
cp -p "$launcher" "$out/launcher.orig"
# RetroArch writes core options back into the file it read them from.
options="$env_state/config/retroarch/core-options.cfg"
[[ ! -f "$options" ]] || cp -p "$options" "$out/core-options.orig"
restore() {
  cp -p "$out/launcher.orig" "$launcher"
  [[ ! -f "$out/core-options.orig" ]] || cp -p "$out/core-options.orig" "$options"
  pkill -TERM -x "$proc" 2>/dev/null || true
}
trap restore EXIT
trap 'exit 130' INT TERM

{
  echo "date: $(date -Is)"
  echo "product: $(cat /sys/devices/virtual/dmi/id/product_name 2>/dev/null)"
  echo "bios: $(cat /sys/devices/virtual/dmi/id/bios_version 2>/dev/null)"
  echo "os: $(. /etc/os-release && echo "$PRETTY_NAME $VERSION_ID $BUILD_ID")"
  echo "kernel: $(uname -r)"
  for s in /sys/class/drm/card*-*/status; do
    [[ "$(cat "$s")" == connected ]] || continue
    c="$(dirname "$s")"; echo "connector: $(basename "$c") $(head -1 "$c/modes" 2>/dev/null)"
  done
  echo "gamescope: $(tr '\0' ' ' </proc/"$(pgrep -x gamescope | head -1)"/cmdline 2>/dev/null)"
  if command -v xprop >/dev/null; then
    DISPLAY=:0 xprop -root 2>/dev/null | grep -E 'GAMESCOPE_(FPS_LIMIT|.*REFRESH|VRR|ALLOW_TEARING|DISPLAY_IS_EXTERNAL|.*TARGET_FRAMERATE)' || true
  fi
  journalctl --user -b --no-pager 2>/dev/null | grep -iE 'gamescope.*(refresh|mode|hz)' | tail -5 || true
  echo "save state: ${save_state[*]:-none}"
  echo "mangohud: ${mangohud:-none}"
} >"$out/machine.txt"
cat "$out/machine.txt" >&2

gpu_busy="$(ls /sys/class/drm/card*/device/gpu_busy_percent 2>/dev/null | head -1)"

# The emulator's audio stream in pw-top: QUANT and ERR (xruns) for its node.
audio_line() {
  local pid="$1" id
  id="$(pw-dump 2>/dev/null | python3 -I -c '
import json, sys
pid = sys.argv[1]
for o in json.load(sys.stdin):
    p = (o.get("info") or {}).get("props") or {}
    if o.get("type", "").endswith("Node") and str(p.get("application.process.id")) == pid:
        print(o["id"]); break
' "$pid")" || true
  [[ -n "$id" ]] || return 0
  pw-top -b -n 2 2>/dev/null | awk -v id="$id" '$2 == id { line = $0 } END { print line }'
}

cpu_ticks() { awk '{ print $14 + $15 }' "/proc/$1/stat" 2>/dev/null || echo 0; }

run_one() {
  local name="$1" settings="$2" dir="$out/$1" args=() s pid="" t0 c0 c1 a0 a1 ra="" core=""
  mkdir -p "$dir"
  for s in $settings; do
    if [[ "$emulator" == ares ]]; then
      args+=(--setting "$s")
    elif [[ "$s" == mupen64plus-* ]]; then
      core+="${s%%=*} = \"${s#*=}\""$'\n'
    else
      ra+="${s%%=*} = \"${s#*=}\""$'\n'
    fi
  done
  args+=("${save_state[@]}")
  [[ ! -f "$out/core-options.orig" ]] || cp -p "$out/core-options.orig" "$options"

  local orig exec_line
  orig="$out/launcher.orig"
  exec_line="$(grep '^exec "\$GOTG" play' "$orig")"
  {
    grep -v '^exec "\$GOTG" play' "$orig"
    # The same shortcut runs ares' twin of the game (env.sh).
    [[ "$emulator" != ares ]] || echo 'export GOTG_EMULATOR=ares'
    [[ -z "$ra" ]] || printf 'export GOTG_RETROARCH_SET=%q\n' "$ra"
    [[ -z "$core" ]] || printf 'export GOTG_RETROARCH_CORE_SET=%q\n' "$core"
    if [[ -n "$mangohud" ]]; then
      printf 'export MANGOHUD_CONFIG=%q\n' "no_display,log_interval=0,autostart_log=$warmup,log_duration=$duration,output_folder=$dir"
      printf '%s' "${exec_line/#exec \"\$GOTG\"/exec $(printf %q "$mangohud") \"\$GOTG\"}"
    else
      printf '%s' "$exec_line"
    fi
    [[ ${#args[@]} -eq 0 ]] || printf ' %q' "${args[@]}"
    echo
  } >"$launcher"

  log "$name: ${settings:-(no change)}"
  steam "steam://rungameid/$gameid" >/dev/null 2>&1 &
  for _ in $(seq 1 180); do
    pid="$(pgrep -nx "$proc" || true)"
    [[ -z "$pid" ]] || break
    sleep 1
  done
  [[ -n "$pid" ]] || { log "$name: $proc never started; see the game's log in ~/.local/state/gotg/logs"; return 0; }
  tr '\0' '\n' <"/proc/$pid/cmdline" >"$dir/cmdline.txt"

  sleep "$warmup"
  kill -0 "$pid" 2>/dev/null || { log "$name: $proc exited during warmup"; return 0; }
  a0="$(audio_line "$pid")"; c0="$(cpu_ticks "$pid")"; t0=$SECONDS
  : >"$dir/gpu.txt"
  for _ in $(seq 1 "$duration"); do
    [[ -z "$gpu_busy" ]] || cat "$gpu_busy" >>"$dir/gpu.txt"
    sleep 1
  done
  a1="$(audio_line "$pid")"; c1="$(cpu_ticks "$pid")"
  top -H -b -n 1 -p "$pid" 2>/dev/null | sed -n '7,12p' >"$dir/threads.txt" || true
  printf '%s\n%s\n' "$a0" "$a1" >"$dir/audio.txt"
  echo "$(( (c1 - c0) * 100 / $(getconf CLK_TCK) / (SECONDS - t0) ))" >"$dir/cpu-percent.txt"

  sleep 3
  pkill -TERM -x "$proc" || true
  for _ in $(seq 1 20); do pgrep -x "$proc" >/dev/null || break; sleep 1; done
  pkill -KILL -x "$proc" 2>/dev/null || true
  sleep 6
}

summarize() {
  local dir="$1" name csv f
  name="$(basename "$dir")"
  csv=""
  for f in "$dir"/*.csv; do
    if [[ -f "$f" && "$f" != *summary* ]]; then csv="$f"; break; fi
  done
  local frames="-" a0 a1 err quant
  if [[ -n "$csv" ]]; then
    frames="$(awk -F, '
      !col { for (i = 1; i <= NF; i++) if ($i == "frametime") col = i; next }
      { ft[++n] = $col; sum += $col; sq += $col * $col
        if ($col > 25) hitch++; if ($col < 8) burst++
        d = $col - 16.683; if (d < 0) d = -d; if (d > 4) off++ }
      END {
        if (!n) { print "-"; exit }
        m = sum / n
        printf "%d\t%.2f\t%.2f\t%.2f\t%d\t%d\t%.1f", n, 1000 * n / sum, m, sqrt(sq / n - m * m), hitch, burst, 100 * off / n
      }' "$csv")"
    local p99
    p99="$(awk -F, '!col { for (i = 1; i <= NF; i++) if ($i == "frametime") col = i; next } { print $col }' "$csv" | sort -g | awk '{ a[NR] = $1 } END { if (NR) printf "%.2f", a[int(NR * 0.99)] }')"
    frames="$frames	$p99"
  else
    frames="-	-	-	-	-	-	-	-"
  fi
  a0="$(sed -n 1p "$dir/audio.txt" 2>/dev/null)"; a1="$(sed -n 2p "$dir/audio.txt" 2>/dev/null)"
  quant="$(awk '{ print $3 }' <<<"$a1")"
  err="-"
  [[ -z "$a0" || -z "$a1" ]] || err="$(( $(awk '{ print $9 }' <<<"$a1") - $(awk '{ print $9 }' <<<"$a0") ))"
  local gpu
  gpu="$(awk '{ s += $1 } END { if (NR) printf "%.0f", s / NR; else print "-" }' "$dir/gpu.txt" 2>/dev/null)"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$name" "$frames" "$(cat "$dir/cpu-percent.txt" 2>/dev/null || echo -)" "${gpu:--}" "${quant:--}" "$err"
}

for v in "${variants[@]}"; do
  IFS='|' read -r name settings _ <<<"$v"
  if [[ -n "$only" && ",$only," != *",$name,"* ]]; then continue; fi
  run_one "$name" "$settings"
done

{
  printf 'run\tframes\tfps\tmean_ms\tsd_ms\tover25ms\tunder8ms\toff_pace_pct\tp99_ms\tcpu_pct\tgpu_pct\taudio_quant\taudio_xruns\n'
  for v in "${variants[@]}"; do
    IFS='|' read -r name _ _ <<<"$v"
    [[ -d "$out/$name" ]] && summarize "$out/$name"
  done
} >"$out/summary.tsv"
column -t -s $'\t' "$out/summary.tsv"
log "results in $out (send summary.tsv and machine.txt)"
