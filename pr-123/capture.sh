#!/usr/bin/env bash
# Usage: capture.sh <repo>  -> the terminal capture for that checkout
repo="$1"
T=$(mktemp -d); printf '#!/bin/sh\necho "$@"\n' >"$T/br"; chmod +x "$T/br"; echo tok >"$T/token"
echo '$ GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_EXTRA_ADDRESSES=100.74.183.90 \'
echo '    gotg-stream-host bridge          # what it runs:'
GOTG_STREAM_USER=alice GOTG_STREAM_HOST_TOKEN_FILE="$T/token" XDG_RUNTIME_DIR="$T" GOTG_STREAM_BRIDGE="$T/br" \
  GOTG_BRIDGE_STATE="$T/st" GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_EXTRA_ADDRESSES=100.74.183.90 \
  GOTG_SERVICE_URL=http://x bash "$repo/src/stream-host/host.sh" bridge 2>/dev/null | grep -o -- '--address [^ ]*' | sed 's/^/  gotg-stream-bridge serve … /'
echo
echo '$ bridge_config(address="192.168.0.6,100.74.183.90")["webrtc"]["nat_1to1"]'
python3 -I -c 'import sys,json; sys.path.insert(0, sys.argv[1]+"/src/bridge"); import gotg_stream_bridge as b; print("  "+json.dumps(b.bridge_config((48299,48308),48290,sys.argv[2])["webrtc"].get("nat_1to1")))' "$repo" 192.168.0.6,100.74.183.90
echo
echo '$ the page, when the connection fails (app.js)'
python3 -I - "$repo/src/gotg/service/static/stream/app.js" <<'PY'
import re, sys, textwrap
s = open(sys.argv[1]).read()
block = s[s.index('state === "failed"'):]
block = block[block.index("stop("):]
block = block[:block.index(");")]
parts = re.findall(r'`([^`]*)`|"([^"]*)"', block)
msg = "".join(a or b for a, b in parts)
msg = msg.replace("${host}", "cluster").replace("${ports}", "UDP 48299-48308")
for line in textwrap.wrap("“" + msg + "”", 66):
    print("  " + line)
PY
