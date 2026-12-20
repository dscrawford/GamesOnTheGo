#!/usr/bin/env bash
# Times gotg update on a local library: N rooted games over a 5,000-row catalog.
#   run.sh <label> <git ref of GamesOnTheGo> [N]
set -euo pipefail
label="$1" ref="$2" n="${3:-25}"
B=/workspace/bench
D="$B/$label"
rm -rf "$D"
mkdir -p "$D"
git clone -q /workspace/GamesOnTheGo "$D/gotg-src"
git -C "$D/gotg-src" checkout -q -B bench "$ref"
git -C "$D/gotg-src" config user.name bench
git -C "$D/gotg-src" config user.email bench@example

mkdir -p "$D/library"
cat >"$D/library/flake.nix" <<EOF
{
  inputs = {
    gotg.url = "git+file://$D/gotg-src?ref=bench";
    catalog = { url = "path:$B/catalog.json"; flake = false; };
  };
  outputs = { self, gotg, catalog, ... }:
    gotg.lib.mkLibrary { server = "https://gotg.example"; inherit catalog; library = self; };
}
EOF
(cd "$D/library" && nix flake lock 2>/dev/null)

export GOTG_LIBRARY="$D/library" GOTG_STATE_DIR="$D/state" GOTG_CONFIG_DIR="$D/config"
export GOTG_NIX="$B/nix-rec" GOTG_NO_DIALOG=1 GOTG_INHIBIT_BIN=/nonexistent GOTG_HOST_GL=/
export NIX_CONFIG="max-jobs = 2
cores = 4"
mkdir -p "$GOTG_STATE_DIR/games" "$GOTG_CONFIG_DIR"

plats=(nes snes gb gba genesis)
attrs=()
for ((i = 0; i < n; i++)); do attrs+=("${plats[i % 5]}.usa.bench_game_$(printf %04d "$i")"); done

# Prime: the client, the picker and every game root, as a machine that has updated once.
nix build "$GOTG_LIBRARY#gotg" -o "$GOTG_STATE_DIR/app"
nix build "$GOTG_LIBRARY#gotg-ui" -o "$GOTG_STATE_DIR/picker"
for a in "${attrs[@]}"; do nix build "$GOTG_LIBRARY#$a" -o "$GOTG_STATE_DIR/games/$a"; done
gotg="$GOTG_STATE_DIR/app/bin/gotg"
"$gotg" update >/dev/null 2>&1 || true

timed() {
  local name="$1"
  shift
  export NIX_REC_LOG="$D/$name.calls"
  : >"$NIX_REC_LOG"
  local s e
  s=$(date +%s.%N)
  "$@" >"$D/$name.out" 2>&1 || echo "($name exited $?)" >>"$D/$name.out"
  e=$(date +%s.%N)
  printf '%s\t%.1f s\t%s nix calls\n' "$name" "$(echo "$e - $s" | bc)" "$(wc -l <"$NIX_REC_LOG")" | tee -a "$D/summary.tsv"
}

timed noop-update "$GOTG_STATE_DIR/app/bin/gotg" update
timed noop-update-self "$GOTG_STATE_DIR/app/bin/gotg" update self

# A gotg-only commit: the client changes, no environment does.
echo "# bench $(date +%s%N)" >>"$D/gotg-src/src/client/lib/cmd-qa.sh"
git -C "$D/gotg-src" commit -qam "bench: a gotg-only change"
timed gotg-commit-update "$GOTG_STATE_DIR/app/bin/gotg" update
grep -c 'gotg-game-\|building' "$D/gotg-commit-update.out" >/dev/null || true
cat "$D/summary.tsv"
