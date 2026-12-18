#!/usr/bin/env bash
# Real service from the PR branch, a small catalog, then `gotg admin art warm --verbose` from master and from the branch, against the real libretro server and GitHub.
set -euo pipefail
BRANCH=$1 MASTER=$2 OUT=$3
T=$(mktemp -d); PORT=18431; URL=http://127.0.0.1:$PORT
mkdir -p "$T/lib" "$T/state" "$T/cfg" "$T/statedir"
PYTHONPATH=$BRANCH/src GOTG_PROXY_TOKEN=test-token GOTG_LIBRARY_ROOTS=$T/lib GOTG_CATALOG_DB=$T/state/catalog.db \
  GOTG_INDEX_TOKEN=index-token GOTG_ART_DIR=$T/art PORT=$PORT python3 -m gotg.service.cli >"$T/service.log" 2>&1 &
PID=$!; trap 'kill $PID' EXIT
for _ in $(seq 50); do curl -s -o /dev/null $URL/healthz && break; sleep 0.2; done
add() { # platform id title
  mkdir -p "$T/lib/$1"; printf rom >"$T/lib/$1/$2.bin"; local f=$T/lib/$1/$2.bin
  jq -n --arg t "$3" --arg n "$2.bin" --arg p "$f" --argjson s 3 --argjson m "$(stat -c %Y "$f")" \
    '{handler: "single_file", title: $t, files: [{name: $n, path: $p, size_bytes: $s, mtime: $m, sha256: null}]}' |
    curl -gfsS -X PUT -H "Authorization: Bearer index-token" --data-binary @- "$URL/catalog/$1/$2" >/dev/null
}
art() { printf '\x89PNG\r\n\x1a\nx' | curl -fsS -X PUT -H "Authorization: Bearer index-token" --data-binary @- "$URL/art/$1" >/dev/null; }
miss() { curl -fsS -X PUT -H "Authorization: Bearer index-token" "$URL/art/$1?miss=1" >/dev/null; }
add gb usa.a_mazing_tater "A-mazing Tater"
add gb usa.chessmaster "Chessmaster"
add 3ds eur.mario_and_luigi_dream_team_bros_rev1 "Mario & Luigi - Dream Team Bros."
add 3ds eur.35_classic_games "35 Classic Games"
add nds usa.new_super_mario_bros "New Super Mario Bros."
add nds usa.nobody_has_this_game "Nobody Has This Game"
jq -n --arg url "$URL" '{url: $url, token: "test-token"}' >"$T/cfg/api.json"; chmod 700 "$T/cfg"; chmod 600 "$T/cfg/api.json"
for side in master branch branch-no-github; do
  root=$MASTER; [[ $side == branch* ]] && root=$BRANCH; gh=; [[ $side == *no-github ]] && gh=http://127.0.0.1:1
  rm -rf "$T/statedir" "$T/art"; mkdir -p "$T/statedir"
  { echo '$ gotg admin art warm --verbose'
    GOTG_CONFIG_DIR=$T/cfg GOTG_STATE_DIR=$T/statedir GOTG_INDEX_TOKEN=index-token \
      env ${gh:+GOTG_LIBRETRO_GITHUB_API=$gh GOTG_LIBRETRO_GITHUB_RAW=$gh} "$root/src/client/bin/gotg" admin art warm --rate 0 --verbose 2>&1 | sed "s|$T|\$TMP|g"; } >"$OUT/warm-$side.txt" || true
done
cat "$OUT"/warm-*.txt
