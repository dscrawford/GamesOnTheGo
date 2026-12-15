#!/usr/bin/env bash
# Captures real command output for the PR visuals into out/*.txt.
set -u
cd /workspace/viz
R=/workspace/GamesOnTheGo
run() { printf '$ %s\n' "$1"; (cd "$2" && bash -c "$1" 2>&1); printf '\n'; }

# PR 30
{ run "ruff format --check src/gotg/indexer/classify.py" wt-before
  run "grep -c '^load helper' tests/client/install.bats" wt-before
  printf '$ gh run view 49138406129 --log-failed | grep "not ok\\|wait_for"\n'
  (cd $R && gh run view 49138406129 --log-failed 2>&1 | cut -f3- | sed 's/^[0-9TZ:.-]* //' | grep -E "not ok 396|wait_for: command" | head -2)
} > out/30-before.txt
{ run "ruff format --check src/gotg/indexer/classify.py" wt-after
  run "grep -n '^load helper' tests/client/install.bats" wt-after
  printf '$ gh pr checks 30 | grep -E "ruff|client-tests|ci ok"\n'
  (cd $R && gh pr checks 30 2>&1 | grep -E "^(ruff|client-tests|ci ok)\s" | cut -f1-3)
} > out/30-after.txt

# PR 33
OLD=$(cd $R && git show master:pkgs/larp/default.nix | grep -oE 'https://[^"]+/download/"' | tr -d '"')
NEW=$(grep -oE 'https://[^"]+/download/"' $R/pkgs/larp/default.nix | tr -d '"')
F=v1.3.1/larp-v1.3.1-linux-linux-FULL.zip
PIN=$(grep -oE 'sha256-[^"]+' $R/pkgs/larp/default.nix)
{ printf '$ curl -sI %s%s | head -1\n' "$OLD" "$F"; curl -sI -m 30 "$OLD$F" | grep -E '^HTTP/[0-9.]+ [0-9]' | tail -1; echo
  printf '$ gh run view 49634553634 --log-failed | grep "cannot download"\n'
  (cd $R && gh run view --job=152865056279 --log 2>&1 | cut -f3- | sed 's/^[0-9TZ:.-]* //' | grep -E "cannot download larp" | head -1)
} > out/33-before.txt
{ printf '$ curl -sI %s%s | head -1\n' "$NEW" "$F"; curl -sI -m 30 "$NEW$F" | grep -E '^HTTP/[0-9.]+ [0-9]' | tail -1; echo
  printf '$ nix store prefetch-file --json %s%s | jq -r .hash\n' "$NEW" "$F"; nix store prefetch-file --json "$NEW$F" 2>/dev/null | nix run nixpkgs#jq -- -r .hash; echo
  printf '$ grep -o "sha256-.*=" pkgs/larp/default.nix\n%s\n' "$PIN"
} > out/33-after.txt
