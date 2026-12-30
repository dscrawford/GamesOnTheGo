#!/usr/bin/env bash
# A GOTG server for the installer's distro jobs: this checkout's service, an
# empty catalog, and an invite for the machine. Prints the claim url.
#   install-server.sh <state-dir> <port> <machine-name> <public-host>
set -euo pipefail
state="$1" port="$2" name="$3" host="$4"
mkdir -p "$state/library"
here="$(cd "$(dirname "$0")/../.." && pwd)"
PYTHONPATH="$here/src" PYTHONUNBUFFERED=1 PORT="$port" \
  GOTG_PROXY_TOKEN="ci-client-token" GOTG_ADMIN_TOKEN="ci-admin-token" \
  GOTG_TOKENS_DB="$state/tokens.db" GOTG_CATALOG_DB="$state/catalog.db" \
  GOTG_LIBRARY_ROOTS="$state/library" GOTG_PUBLIC_URL="http://$host:$port" \
  nohup python3 -c 'import sys; from gotg.service.cli import main; sys.exit(main())' \
  >"$state/service.log" 2>&1 &
for _ in $(seq 100); do
  grep -q '^gotg service on' "$state/service.log" 2>/dev/null && break
  sleep 0.2
done
grep -q '^gotg service on' "$state/service.log" || { cat "$state/service.log" >&2; exit 1; }
code="$(curl -fsS -X POST -H 'Authorization: Bearer ci-admin-token' -H 'Content-Type: application/json' \
  -d "{\"name\": \"$name\", \"ttl_days\": 1}" "http://127.0.0.1:$port/admin/invites" | jq -r .code)"
printf 'http://%s:%s/claim/%s\n' "$host" "$port" "$code"
