#!/usr/bin/env bash
# What each env-n64* runs, from its gotg-play derivation's inputs: <attr> <emulator>
set -euo pipefail
cd "$1"
attrs=$(nix eval --json .#packages.x86_64-linux --apply 'ps: builtins.filter (n: builtins.match "env-n64-usa_mario_party_3-combo.*" n != null) (builtins.attrNames ps)' 2>/dev/null | jq -r '.[]')
for a in $attrs; do
  play=$(nix eval --json ".#$a" --apply 'd: builtins.filter (p: builtins.match ".*-gotg-play.drv" p != null) (builtins.attrNames (builtins.getContext (toString d.buildCommand)))' 2>/dev/null | jq -r '.[0]')
  ins=$(nix derivation show "$play" 2>/dev/null | jq -r '.derivations[].inputs.drvs | keys[]' | xargs -n1 basename)
  if grep -q -- '-retroarch\.drv$\|retroarch-bare' <<<"$ins"; then e=retroarch
  elif grep -q -- '-ares\.drv$\|-ares-[0-9.]*\.drv$' <<<"$ins"; then e=ares
  else e="native port"; fi
  echo "$a|$e"
done
