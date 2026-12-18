#!/usr/bin/env bash
# capture.sh <repo> <rev> <outdir>: real stream-host script at <rev>, run for the PR #82 visual.
set -euo pipefail
repo=$1 rev=$2 out=$3
mkdir -p "$out"; printf "[gstreamer]\n" >"$out/defaults"
{ printf '#!/usr/bin/env bash\nset -euo pipefail\nWOLF_DEFAULTS=%s NVRTC_LIB=x NODES_PYTHON=x SESSION_MESA=x XPROP=x WLR_RANDR=x NODES_SCRIPT=x NOTICE_PYTHON=x NOTICE_SCRIPT=x EGL_PLATFORMS=x BRIDGE_BIN=x LIBRARY_TEMPLATE=x GOTG_REV=x\n' "$out/defaults"
  git -C "$repo" show "$rev:src/stream-host/wolf.sh"; git -C "$repo" show "$rev:src/stream-host/host.sh"; } >"$out/host"
chmod +x "$out/host"
export GOTG_STREAM_USER=dscrawford
{
  echo '$ gotg-stream-host wolf-config /etc/wolf   # a fresh pod'
  "$out/host" wolf-config "$PWD/$out/wolf"
  echo '$ grep -E "^(title|run_cmd)" /etc/wolf/cfg/config.toml'
  grep -E "^(title|run_cmd)" "$PWD/$out/wolf/cfg/config.toml" | sed "s|$PWD/$out|/etc|"
  echo
  echo '$ gotg-stream-host --help | grep -A1 -E "^  (session|game|gpu|beat) "'
  "$out/host" --help | grep -A1 -E '^  (session|game|gpu|beat) ' | grep -v '^--$' | grep -vE '^  (inputs|bridge|nodes) '
} >"$out/capture.txt"
