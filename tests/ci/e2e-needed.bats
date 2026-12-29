#!/usr/bin/env bats
# .github/scripts/e2e-needed.sh on the files real PRs changed (prs/<number>.txt),
# with the image's derivations stubbed: the real evaluation is e2e-drvs.sh's.

setup() {
  repo="$BATS_TEST_TMPDIR/repo"
  cp -r "$GOTG_CI_TREE" "$repo"
  chmod -R u+w "$repo"
  cd "$repo"
  git init -q
  git add -A
  git -c user.name=t -c user.email=t@t commit -qm base
  base="$(git rev-parse HEAD)"
  # The stub answers per tree: base/ or head/ under $DRVS, else the same for both.
  export DRVS="$BATS_TEST_TMPDIR/drvs" CALLS="$BATS_TEST_TMPDIR/calls"
  mkdir -p "$DRVS"
  echo '{"image":"a.drv","runner":"r"}' >"$DRVS/base"
  cp "$DRVS/base" "$DRVS/head"
  { echo "#!$(command -v bash)"; cat <<'EOF'; } >"$BATS_TEST_TMPDIR/stub"
echo "$1" >>"$CALLS"
[[ ! -e "$DRVS/fail" ]] || exit 1
if [[ "$1" == . ]]; then cat "$DRVS/head"; else cat "$DRVS/base"; fi
EOF
  chmod +x "$BATS_TEST_TMPDIR/stub"
  export E2E_DRVS="$BATS_TEST_TMPDIR/stub"
  needed=.github/scripts/e2e-needed.sh
  prs="$BATS_TEST_DIRNAME/prs"
}

image_moves() { echo '{"image":"b.drv","runner":"r"}' >"$DRVS/head"; }

@test "a single-game port whose image is the base's does not run the e2e" {
  for pr in 456 448 436 434 431 429 426 459 413 418; do
    run "$needed" "$base" <"$prs/$pr.txt"
    [ "$status" -eq 1 ] || { echo "#$pr: $output"; false; }
    ! grep -q '^nix/packages.nix$' "$prs/$pr.txt" || [[ "$output" == *"the image and the runner are the base's"* ]]
  done
}

@test "a port's nix/packages.nix line is what used to run it, and still asks Nix" {
  run "$needed" "$base" <"$prs/434.txt"
  [[ "$output" == *"traced from tests/e2e: nix/packages.nix"* ]]
  [ -s "$CALLS" ]
}

@test "a picker change moves the image and runs the e2e" {
  image_moves
  for pr in 461 442 425 424; do
    run "$needed" "$base" <"$prs/$pr.txt"
    [ "$status" -eq 0 ] || { echo "#$pr: $output"; false; }
    [[ "$output" == *"needs the e2e: its image changed"* ]]
  done
}

@test "a change to the e2e itself runs it, whatever the image" {
  image_moves
  run "$needed" "$base" <"$prs/433.txt"
  [ "$status" -eq 0 ]
}

@test "the Job template and the workflow run it without asking Nix" {
  for path in k8s/controllers/job.yaml .github/workflows/e2e.yml .github/scripts/e2e-drvs.sh; do
    rm -f "$CALLS"
    run "$needed" "$base" <<<"$path"
    [ "$status" -eq 0 ]
    [[ "$output" == *"needs the e2e: $path (run from the checkout)"* ]]
    [ ! -e "$CALLS" ]
  done
}

@test "a PR touching nothing the e2e traces skips it without evaluating" {
  run "$needed" "$base" <"$prs/413.txt"
  [ "$status" -eq 1 ]
  run "$needed" "$base" <<<"docs/ci-flow.md"
  [ "$status" -eq 1 ]
  [ ! -e "$CALLS" ]
}

@test "a picker change counts even when a service change rides along" {
  image_moves
  run "$needed" "$base" <"$prs/464.txt"
  [ "$status" -eq 0 ]
}

@test "with no base, a traced path runs the e2e" {
  run "$needed" "" <"$prs/434.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no base to compare"* ]]
  run "$needed" 0000000000000000000000000000000000000000 <"$prs/434.txt"
  [ "$status" -eq 0 ]
}

@test "an image that does not evaluate runs the e2e" {
  touch "$DRVS/fail"
  run "$needed" "$base" <"$prs/434.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"does not evaluate"* ]]
}

@test "a base that cannot be fetched runs the e2e" {
  run "$needed" 1234567890123456789012345678901234567890 <"$prs/434.txt"
  [ "$status" -eq 0 ]
  [[ "$output" == *"not fetchable"* ]]
}
