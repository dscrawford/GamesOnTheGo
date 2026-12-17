#!/usr/bin/env bash
# nix.settings for hosts/local/nvidia.nix + shared/common.nix from one dotfiles
# checkout, and what Nix plans for GOTG's NVENC backend under those substituters.
#   capture78.sh <dotfiles checkout> <outfile>
set -euo pipefail
dot="$1" out="$2"
settings="$(cd "$dot" && nix eval --json --impure --expr '
let f = builtins.getFlake (toString ./.);
    sys = f.inputs.nixpkgs.lib.nixosSystem { system = "x86_64-linux"; modules = [ ./hosts/local/nvidia.nix ./shared/common.nix { nixpkgs.config.allowUnfree = true; boot.loader.grub.enable = false; fileSystems."/" = { device = "none"; fsType = "tmpfs"; }; _module.args.hostname = "local"; } ]; };
in sys.config.nix.settings' 2>/dev/null)"
subs="$(jq -r '[.substituters[], (.["extra-substituters"] // [])[]] | join(" ")' <<<"$settings")"
keys="$(jq -r '[.["trusted-public-keys"][], (.["extra-trusted-public-keys"] // [])[]] | join(" ")' <<<"$settings")"
{
  echo "--- nix.settings (hosts/local/nvidia.nix + shared/common.nix) ---"
  jq -r '"substituters        = \(.substituters | join(" "))",
         "extra-substituters  = \((.["extra-substituters"] // []) | join(" "))",
         "extra-trusted-keys  = \((.["extra-trusted-public-keys"] // []) | map(.[0:40] + "...") | join(" "))"' <<<"$settings"
  echo
  echo '$ nix build gotg#stream-backend-nvidia --dry-run'
  (cd /workspace/GamesOnTheGo && nix build .#stream-backend-nvidia --dry-run --option substituters "$subs" \
    --option trusted-public-keys "$keys" 2>&1) | grep -v '^warning' | sed 's|/nix/store/[a-z0-9]*-||' |
    grep -E 'will be|fetched|sunshine|cuda_nvcc-12' | sed 's/^  /  /'
} >"$out"
