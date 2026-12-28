#!/usr/bin/env bash
# Copies what PR jobs rebuild, less what cache.nixos.org has, into a file cache.
#
#   deps-cache.sh <dir> [nix build flags...]
set -euo pipefail

dir="$1"
shift
system="${SYSTEM:-x86_64-linux}"
attrs=(
  "checks.$system.client-tests.runner"
  "checks.$system.stream-session.runner"
  "checks.$system.stream-host.runner"
  "packages.$system.gotg-ui"
  "packages.$system.gotg-test-controllers"
  "packages.$system.controllers-image"
)
nix build --no-link "$@" "${attrs[@]/#/.#}"

mapfile -t drvs < <(nix path-info --derivation "${attrs[@]/#/.#}")
nix-store -qR --include-outputs "${drvs[@]}" | grep -v '\.drv$' | while read -r p; do
  if [[ -e "$p" ]]; then echo "$p"; fi
done | grep -v -- '-gotg-controllers\.tar\.gz$' >"$dir.all"
# Paths cache.nixos.org serves are fetched from there anyway.
# shellcheck disable=SC2016 # expanded by the inner sh
sed -E 's|^/nix/store/([a-z0-9]{32}).*|\1 &|' "$dir.all" |
  xargs -P 32 -n 2 sh -c '[ "$(curl -s -o /dev/null -w "%{http_code}" "https://cache.nixos.org/$0.narinfo")" = 200 ] || echo "$1"' \
    >"$dir.ours"
echo "$(wc -l <"$dir.ours") of $(wc -l <"$dir.all") paths are not on cache.nixos.org"
rm -rf "$dir"
# One path at a time: a path that will not copy is a miss, not a failed job.
# shellcheck disable=SC2016 # expanded by the inner sh
xargs -P 8 -I{} sh -c 'nix copy --no-recursive --to "file://$0?compression=zstd" {} || echo "not cached: {}"' "$dir" <"$dir.ours"
du -sh "$dir"
