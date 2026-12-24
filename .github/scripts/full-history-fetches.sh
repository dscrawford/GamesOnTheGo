#!/usr/bin/env bash
# Fails on a deepClone/leaveDotGit git fetch that cache.nixos.org lacks: every
# device would clone its whole history itself (#320).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

mapfile -t pkgs < <(nix eval --json .#packages.x86_64-linux --apply builtins.attrNames | jq -r '.[] | ".#\(.)"')
mapfile -t fetches < <(nix derivation show -r "${pkgs[@]}" |
  jq -r '(.derivations // .) | to_entries[]
    | (.value | [.. | objects | select(.deepClone == true or .leaveDotGit == true)][0]) as $f
    | select($f) | "\(.key)\t\($f.url)"' | sort -u)

bad=0
for f in "${fetches[@]}"; do
  IFS=$'\t' read -r drv url <<<"$f"
  out="$(nix-store -q --outputs "/nix/store/${drv#/nix/store/}" | head -1)"
  hash="$(basename "$out" | cut -d- -f1)"
  if curl -sfI "https://cache.nixos.org/$hash.narinfo" >/dev/null; then
    echo "cached: $url"
  else
    echo "::error title=Full-history fetch::$url ($drv) clones its whole history on every device; fetch it shallow (pkgs/harbourmasters-src.nix)"
    bad=1
  fi
done
exit "$bad"
