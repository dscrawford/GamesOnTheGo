#!/usr/bin/env bash
# capture.sh <repo> <out>: run the real client against the real service of <repo>; record commands and output.
set -uo pipefail
repo="$1" out="$2"
t="$(mktemp -d)"; port=$((20000 + RANDOM % 20000))
export HOME="$t/home" XDG_CONFIG_HOME="$t/xdg" GOTG_CONFIG_DIR="$t/config" GOTG_STATE_DIR="$t/state"
mkdir -p "$HOME" "$GOTG_CONFIG_DIR"
GOTG_PROXY_TOKEN=test-token GOTG_TOKENS_DB="$t/tokens.db" GOTG_HOSTS_DB="$t/hosts.db" GOTG_STREAM_TOKEN=stream-token \
  GOTG_ADMIN_TOKEN=admin-token GOTG_LEGACY_USER=daniel PORT=$port PYTHONPATH="$repo/src" \
  python3 -m gotg.service.cli >"$t/svc.log" 2>&1 &
pid=$!
for _ in $(seq 50); do curl -s -o /dev/null "http://127.0.0.1:$port/healthz" && break; sleep 0.1; done
url="http://127.0.0.1:$port"
jq -n --arg url "$url" '{url: $url, token: "test-token"}' >"$GOTG_CONFIG_DIR/api.json"; chmod 600 "$GOTG_CONFIG_DIR/api.json"
printf '#!/bin/sh\nexit 0\n' >"$t/systemctl"; printf '#!/bin/sh\necho "x via y dev eth0 src 192.168.0.42 uid 1000"\n' >"$t/ip"
printf '#!/bin/sh\necho "01:00.0 VGA compatible controller: NVIDIA Corporation AD103 [GeForce RTX 4080]"\n' >"$t/lspci"
chmod +x "$t"/{systemctl,ip,lspci}
export GOTG_SYSTEMCTL="$t/systemctl" GOTG_IP="$t/ip" GOTG_LSPCI="$t/lspci" GOTG_STREAM_SESSION=gotg-stream-session
gotg="$repo/src/client/bin/gotg"
run() { printf '$ %s\n' "$1"; eval "$2" 2>&1 | sed "s#$url#https://gotg-api#g"; printf '\n'; }
{
  run "curl -X POST .../stream/hosts  (cluster host, stream token)" \
    "curl -sS -X POST -H 'Authorization: Bearer stream-token' $url/stream/hosts -d '{\"name\":\"gpu-node\",\"backend\":\"wolf\",\"address\":\"node3.lan\",\"port\":47989,\"gpu\":\"RTX A4000\",\"capacity\":4}' | jq -c 'if .error then . else {name,owner,shared,expires_at} end'"
  run "gotg stream host --name desk" "$gotg stream host --name desk"
  run "gotg stream hosts" "$gotg stream hosts | column -t -s \$'\t'"
  run "curl .../admin/hosts  (admin token)" "curl -sS -H 'Authorization: Bearer admin-token' $url/admin/hosts | jq -c '.hosts // . | if type == \"array\" then map({owner,name}) else . end'"
} >"$out"
kill $pid; wait $pid 2>/dev/null; rm -rf "$t"
