#!/usr/bin/env bash
set -e
cd /workspace/viz/gc
R=$HOME/.local/state/gotg/qa/runs; F=/nix/store/nq6mpmxaqgkr374a3sxhlf1h9jsy2rgh-dejavu-fonts-2.37/share/fonts/truetype; PY=$(cat py.path)
while read n slug run src; do
  m=$(gh pr view $n -R dscrawford/GamesOnTheGo --json mergeCommit,title --jq '"\(.mergeCommit.oid)\t\(.title)"'); merge=${m%%$'\t'*}; title=${m#*$'\t'}
  f=$(git -C /workspace/wt/star-fox-adventures show --name-only --format= $merge | grep "env/games/gamecube/.*\.pc\.nix$" | head -1); id=$(basename $f .pc.nix)
  port=$(echo "$title" | sed -E 's/.* on (.*)$/\1/')
  [ "$run" = - ] && runp="" || runp="$R/$run"
  [ "$src" = run ] && fsrc="sandbox gotg qa run $run" || fsrc="$src"
  spec=$(jq -nc --arg pr $n --arg title "$title" --arg merge $merge --arg id $id --arg port "$port" --arg frame pick/$slug.png --arg fs "$fsrc" --arg run "$runp" '{pr:$pr,title:$title,merge:$merge,id:$id,port:$port,frame:$frame,frame_src:$fs,run:(if $run=="" then null else $run end)}')
  $PY -I render.py $F "$spec" out/pr-$n.png && echo "$n ok $id"
done < specs.txt
