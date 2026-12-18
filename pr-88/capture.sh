#!/usr/bin/env bash
# capture.sh <repo> <rev> <out>: the real beat at <rev> against a stub registry, replayed into hosts.HostStore.
set -uo pipefail
repo=$1 rev=$2 out=$3
rm -rf "$out"; mkdir -p "$out/home/.local/state/gotg/games/3ds.eur.horses_3d/bin" "$out/run"
printf '[gstreamer]\n' >"$out/defaults"
{ printf '#!/usr/bin/env bash\nset -euo pipefail\nWOLF_DEFAULTS=%s NVRTC_LIB=x NODES_PYTHON=x SESSION_MESA=x XPROP=x WLR_RANDR=x NODES_SCRIPT=x NOTICE_PYTHON=x NOTICE_SCRIPT=x EGL_PLATFORMS=x BRIDGE_BIN=x LIBRARY_TEMPLATE=x GOTG_REV=x\n' "$PWD/$out/defaults"
  git -C "$repo" show "$rev:src/stream-host/wolf.sh"; git -C "$repo" show "$rev:src/stream-host/host.sh"; } >"$out/host"
chmod +x "$out/host"; echo tok >"$out/token"; : >"$out/log"
git -C "$repo" show "$rev:tests/stream-host/stub.py" >"$out/stub.py"
export GOTG_STREAM_USER=dscrawford GOTG_STREAM_HOME="$PWD/$out/home" GOTG_STREAM_SHARED="$PWD/$out/run" \
  XDG_RUNTIME_DIR="$PWD/$out/run" GOTG_STREAM_HOST_TOKEN_FILE="$PWD/$out/token" \
  GOTG_SERVICE_URL=http://127.0.0.1:28111 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_SLOT=9 GOTG_STREAM_HEARTBEAT=0.5
STUB_GAMES=stale python3 "$out/stub.py" "$out/log" service 28111 & s1=$!
python3 "$out/stub.py" "$out/log" serverinfo 56989 & s2=$!
sleep 1
"$out/host" games-list 2>/dev/null
"$out/host" beat 2>/dev/null & b=$!
sleep 3; kill $b $s1 $s2 2>/dev/null; wait 2>/dev/null
{
  echo '$ # the pod has built 3ds/eur.horses_3d; what its beat sends the registry'
  jq -r 'select(.path|startswith("/stream/hosts")) | select(.method != "GET") | "\(.method) \(.path)  \(.body|fromjson|if has("name") then {protocol,platforms,games_hash} else . end|tojson)"' "$out/log" | sort -u | cut -c1-110
  echo
  echo '$ GET /stream/hosts?game=3ds/eur.horses_3d   # the website chooser asks this'
  mkdir -p "$out/db"; python3 -I - "$out/log" "$out/db" "$repo/src" <<'PY'
import json, sys
sys.path.insert(0, sys.argv[3])
from gotg.hosts import HostStore, parse_host
store = HostStore(sys.argv[2] + "/hosts.db")
for line in open(sys.argv[1]):
    r = json.loads(line)
    if r["method"] == "POST" and r["path"] == "/stream/hosts":
        store.beat("dscrawford", parse_host(json.loads(r["body"])), v2=True)
    elif r["method"] == "PUT":
        store.put_games("dscrawford", "cluster", json.loads(r["body"])["games"])
(h,) = store.visible("dscrawford", game="3ds/eur.horses_3d")
print(f'cluster  game: {json.dumps(h["game"])}  games_hash: {h["games_hash"] or "(none)"}'[:150])
PY
} >"$out/capture.txt"
