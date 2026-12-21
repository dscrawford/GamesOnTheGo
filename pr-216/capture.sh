#!/usr/bin/env bash
# capture.sh <pr> <branch> <bats file> <filter>: the branch's tests run against
# master's code (before) and the branch's (after), into /workspace/viz/pr-<pr>/.
set -uo pipefail
pr="$1" branch="$2" file="$3" filter="$4"
repo=/workspace/GamesOnTheGo
out=/workspace/viz/pr-$pr
mkdir -p "$out"
export PATH=/workspace/bin:$PATH
base="$(git -C "$repo" merge-base origin/master "$branch" 2>/dev/null || git -C "$repo" rev-parse origin/master)"
for side in before after; do
  wt=/workspace/viz/wt-$pr-$side
  rm -rf "$wt"; git -C "$repo" worktree prune
  if [[ $side == before ]]; then
    git -C "$repo" worktree add -q --detach "$wt" "$base"
    git -C "$wt" checkout -q "$branch" -- tests
  else
    git -C "$repo" worktree add -q --detach "$wt" "$branch"
  fi
  (
    cd "$wt"
    export GOTG_BIN=$PWD/src/client/bin/gotg
    rev="$(git -C "$wt" rev-parse --short HEAD)"
    echo "\$ bats $file -f '$filter'    # $([[ $side == before ]] && echo "master $rev + the PR's tests" || echo "PR branch $rev")"
    timeout 600 bats "$file" -f "$filter" 2>&1 | grep -E '^(ok|not ok)|^#   `' | sed 's/^#   /      /'
  ) >"$out/$side.txt"
  git -C "$repo" worktree remove --force "$wt"
done
cat "$out/before.txt" "$out/after.txt"
