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
mkdir -p "$dir/nar"
printf 'StoreDir: /nix/store\nWantMassQuery: 1\nPriority: 10\n' >"$dir/nix-cache-info"
# A NAR and a narinfo per path, written here because `nix copy` refuses a path
# whose references (bash, python) the cache lacks; a job takes those from
# cache.nixos.org as it would anyway.
xargs nix path-info --json <"$dir.ours" >"$dir.json"
jq -r 'if type == "array" then .[] else to_entries[] | .value + {path: .key} end
       | [.path, .narHash, (.narSize | tostring), ((.references // []) | map(split("/")[-1]) | join(" "))] | @tsv' \
  "$dir.json" | while IFS=$'\t' read -r path narhash narsize refs; do
  hash="$(basename "$path" | cut -c1-32)"
  nix-store --dump "$path" | zstd -q -T0 >"$dir/nar/$hash.nar.zst"
  filehash="$(nix hash file --type sha256 --base32 "$dir/nar/$hash.nar.zst")"
  mv "$dir/nar/$hash.nar.zst" "$dir/nar/$filehash.nar.zst"
  printf 'StorePath: %s\nURL: nar/%s.nar.zst\nCompression: zstd\nFileHash: sha256:%s\nFileSize: %s\nNarHash: %s\nNarSize: %s\nReferences: %s\n' \
    "$path" "$filehash" "$filehash" "$(stat -c %s "$dir/nar/$filehash.nar.zst")" "$narhash" "$narsize" "$refs" \
    >"$dir/$hash.narinfo"
done
du -sh "$dir"
