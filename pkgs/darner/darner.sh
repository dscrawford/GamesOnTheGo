#!/usr/bin/env bash
# darner.exe under Proton. Paths given as Linux paths (arguments, and the
# DARNER_* folder variables) are handed to it as Z:\ paths.
set -euo pipefail

home="${DARNER_LINUX_HOME:?darner: set DARNER_LINUX_HOME to a writable folder}"
: "${WINEPREFIX:?darner: set WINEPREFIX}"

# Darner writes D3D12\ and native\ beside its exe on the first start, which
# the store cannot hold: it runs from a copy.
exe="$home/bin/darner.exe"
mkdir -p "$home/bin"
cmp -s "$DARNER_STORE_EXE" "$exe" || install -m644 "$DARNER_STORE_EXE" "$exe"

winpath() { printf 'Z:%s' "${1//\//\\}"; }

export DARNER_HOME="${DARNER_HOME:-$home}"
for var in DARNER_HOME DARNER_DATA_DIR DARNER_CACHE_DIR DARNER_PIPELINE_CACHE_DIR \
  DARNER_DLSS_PATH DARNER_FSR_PATH DARNER_SDL_PATH; do
  val="${!var:-}"
  if [[ "$val" == /* ]]; then
    export "$var=$(winpath "$val")"
  fi
done

args=()
for arg in "$@"; do
  if [[ -d "$arg" ]]; then
    dir="$arg"
    for candidate in "$dir/game_scarlett_master.exe" "$dir/game/game_scarlett_master.exe"; do
      if [[ -f "$candidate" ]]; then
        arg="$candidate"
        break
      fi
    done
    if [[ "$arg" == "$dir" ]]; then
      printf 'darner: no game_scarlett_master.exe in %s or its game/\n' "$dir" >&2
      exit 2
    fi
  fi
  [[ "$arg" == /* ]] && arg="$(winpath "$arg")"
  args+=("$arg")
done

export GAMEID="${GAMEID:-umu-default}"

if [[ -e /proc/driver/nvidia/version ]]; then
  # DLSS needs NVAPI, which Proton leaves off unless asked.
  export PROTON_FORCE_NVAPI="${PROTON_FORCE_NVAPI:-1}"
  # The game's driver cache (~1.7 GB) is over the driver's default limit;
  # trimmed, every start compiles again.
  export __GL_SHADER_DISK_CACHE="${__GL_SHADER_DISK_CACHE:-1}"
  export __GL_SHADER_DISK_CACHE_SIZE="${__GL_SHADER_DISK_CACHE_SIZE:-4294967295}"
  export __GL_SHADER_DISK_CACHE_SKIP_CLEANUP="${__GL_SHADER_DISK_CACHE_SKIP_CLEANUP:-1}"
  export __GL_SHADER_DISK_CACHE_PATH="${__GL_SHADER_DISK_CACHE_PATH:-$home/gl-shader-cache}"
fi

# FidelityFX frame generation reads the Windows build and refuses the
# Windows 10 a Proton prefix reports. Once per prefix, for darner.exe alone.
mark="$WINEPREFIX/.darner-win11"
if [[ ! -e "$mark" ]]; then
  if umu-run reg add 'HKCU\Software\Wine\AppDefaults\darner.exe' /v Version /t REG_SZ /d win11 /f; then
    touch "$mark"
  else
    printf 'darner: could not report Windows 11 to darner.exe; FSR frame generation may not start\n' >&2
  fi
fi

exec umu-run "$exe" "${args[@]}"
