#!/usr/bin/env bash
# The paths the controller e2e exercises, one per line (a directory ends in /),
# traced from tests/e2e rather than listed by hand:
#   - the client libraries its stand-in client sources, the libraries defining
#     what those call (killswitch.sh calling env_root, which the stand-in never
#     loads, broke only the e2e), and the client code the stand-in mirrors;
#   - the Nix files its image, the overlay and the N64 RetroArch it runs are
#     built from, following every relative path they name;
#   - the Rust crates whose programs the traced libraries run, with the
#     workspace manifests;
#   - the picker's python (PYTHONPATH), config/, the suite, its runner, the
#     flake and its lock (danstick's pin).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

declare -A seen=()
out() { [[ -n "${seen[$1]:-}" ]] || { seen[$1]=1; printf '%s\n' "$1"; }; }

for p in tests/e2e/ k8s/controllers/ src/ui/gotg_ui/ config/ flake.nix flake.lock \
  nix/packages.nix .github/workflows/e2e.yml .github/scripts/e2e-needed.sh .github/scripts/e2e-paths.sh; do
  out "$p"
done

# Shell: what tests/e2e/*.sh source, the libraries defining what those call,
# and the client code the stand-in mirrors: whatever calls the same entry points.
lib=src/client/lib
declare -A def=() stubbed=() shell=()
while IFS=: read -r file fn; do def[$fn]="$file"; done < <(grep -oE '^[a-z_][a-z0-9_]*\(\)' "$lib"/*.sh | sed 's/()$//')
while IFS= read -r fn; do stubbed[$fn]=1; done < <(grep -hoE '^[a-z_][a-z0-9_]*\(\)' tests/e2e/*.sh | sed 's/()$//')
words() { sed 's/#.*//' "$@" | grep -oE '[a-z_][a-z0-9_]*' | sort -u; }
loaded=()
# shellcheck disable=SC2016 # a literal $lib, as the stand-in writes it
while IFS= read -r name; do loaded+=("$lib/$name"); done < <(grep -hoE 'source "\$lib/[a-z0-9_-]+\.sh"' tests/e2e/*.sh | sed -E 's|.*/||; s|"$||')
for file in "${loaded[@]}"; do
  shell[$file]=1
  out "$file"
done
for file in "${loaded[@]}"; do
  while IFS= read -r word; do
    [[ -n "${def[$word]:-}" && -z "${stubbed[$word]:-}" ]] && out "${def[$word]}"
  done < <(words "$file")
done
while IFS= read -r word; do
  if [[ -n "${def[$word]:-}" && -n "${shell[${def[$word]}]:-}" ]]; then
    while IFS= read -r caller; do out "$caller"; done < <(grep -lw -- "$word" "$lib"/*.sh src/client/bin/gotg)
  fi
done < <(words tests/e2e/*.sh)

# Nix: the attributes of nix/packages.nix the suite runs, and what they name.
nix_attr() { awk -v a="$1" '$0 ~ "^  "a" =" {on=1; print; next} on && /^  [A-Za-z][A-Za-z0-9-]* =/ {exit} on' nix/packages.nix; }
declare -A nixdone=()
trace_nix() {
  local from="$1" text="$2" rel path
  while IFS= read -r rel; do
    path="$(realpath -m --relative-to=. "$from/$rel")"
    [[ "$path" != ..* && -e "$path" ]] || continue
    if [[ -d "$path" ]]; then
      out "$path/"
    else
      out "$path"
      if [[ "$path" == *.nix && -z "${nixdone[$path]:-}" ]]; then
        nixdone[$path]=1
        trace_nix "$(dirname "$path")" "$(sed 's/#.*//' "$path")"
      fi
    fi
  done < <(grep -oE '(^|[^A-Za-z0-9_.])\.\.?(/[A-Za-z0-9._+-]+)+' <<<"$text" | sed -E 's|^[^.]*||')
}
for attr in gotg-killswitch retroarch-states-e2e gotg-test-controllers; do
  trace_nix nix "$(nix_attr "$attr")"
done
trace_nix tests/e2e "$(sed 's/#.*//' tests/e2e/image.nix)"
trace_nix . "$(sed 's/#.*//' flake.nix | grep -E 'image\.nix|controllers-cluster')"

# Rust: a crate whose program a traced library runs, with the workspace it builds in.
for crate in rust/crates/*/; do
  name="$(basename "$crate")"
  for file in "${!shell[@]}"; do
    if grep -qw -- "$name" "$file"; then
      out "$crate"
      out rust/Cargo.toml
      out rust/Cargo.lock
      out rust/source.nix
      out rust/default.nix
      break
    fi
  done
done
