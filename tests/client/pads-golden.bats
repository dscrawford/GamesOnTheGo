#!/usr/bin/env bats
# Every game's controller bindings, exactly as the client writes them for one
# and for four danstick clones, against tests/client/golden/pads/<attr>.txt.
#
# A binding that moves, vanishes or changes device fails here, for every
# environment the flake has, until someone looks at the diff and regenerates:
#   nix run .#pads-golden

bats_require_minimum_version 1.5.0

setup() {
  [[ -n "${GOTG_PADS_MANIFESTS:-}" ]] || skip "needs the flake's manifests: nix build .#checks.x86_64-linux.client-tests"
  GOLDEN="$BATS_TEST_DIRNAME/golden/pads"
}

@test "every environment with bindings has a golden, and no golden outlives its environment" {
  run diff <(jq -r 'keys[] | . + ".txt"' "$GOTG_PADS_MANIFESTS" | LC_ALL=C sort) <(cd "$GOLDEN" && ls | LC_ALL=C sort)
  [ "$status" -eq 0 ] || {
    echo "$output (< no golden yet, > no such environment): nix run .#pads-golden"
    false
  }
}

@test "every environment's bindings are what its golden says" {
  bash "$BATS_TEST_DIRNAME/pads-golden.sh" "$GOTG_PADS_MANIFESTS" "$BATS_TEST_TMPDIR/now"
  run diff -ru "$GOLDEN" "$BATS_TEST_TMPDIR/now"
  [ "$status" -eq 0 ] || {
    echo "$output"
    echo "A controller binding changed. If that was meant: nix run .#pads-golden"
    false
  }
}
