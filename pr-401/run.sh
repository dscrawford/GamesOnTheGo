#!/usr/bin/env bash
# usage: run.sh <python with PIL> <dejavu truetype dir>
set -e
cd /workspace/viz/ps2
PY=$1 F=$2 DEV=$(git -C /workspace/wt/orpheus rev-parse origin/development)
while read n merge check _ games; do
  title=$(gh pr view $n -R dscrawford/GamesOnTheGo --json title -q .title)
  ids=$(printf '%s\n' $games | sed 's/\.pc\.nix$//' | jq -R . | jq -sc .)
  spec=$(jq -c --arg n $n --arg t "$title" --arg m $merge --arg c $check --arg d $DEV --argjson ids "$ids" '.[$n]+{pr:$n,title:$t,merge:$m,check:$c,dev:$d,ids:$ids}' specs.json)
  $PY -I render.py $F "$spec" out/pr-$n.png && echo "$n ok"
done < prs.txt
