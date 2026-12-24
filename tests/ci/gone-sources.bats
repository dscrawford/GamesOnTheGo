#!/usr/bin/env bats
# .github/scripts/gone-sources.sh: which environments CI leaves out because a
# source upstream took down is neither substitutable nor fetchable.

GONE="sha256-xv1Me8NEw8DrWiqz9vH//8cHf+ywLa+ztxhZAOEr56Q="
P=".#packages.x86_64-linux."

setup() {
  bats_require_minimum_version 1.5.0
  export STUB="$BATS_TEST_TMPDIR/stub" NIX="$BATS_TEST_DIRNAME/stub-nix"
  export GITHUB_STEP_SUMMARY="$BATS_TEST_TMPDIR/summary"
  SCRIPT="${GOTG_CI_SCRIPTS:-$BATS_TEST_DIRNAME/../../.github/scripts}/gone-sources.sh"
  mkdir -p "$STUB/plan" "$STUB/hash" "$STUB/dead"
  : >"$STUB/plan/env-x-vodka"
  : >"$STUB/plan/env-x-larp"
  printf '# gone\n%s  vodka 0.8.1, 451 upstream\n' "$GONE" >"$BATS_TEST_TMPDIR/list"
  VODKA_SRC=/nix/store/crbjlayb0dh979929inr1jwcbr7k8fqb-source.drv
  LARP_SRC=/nix/store/lqad690hzj8fx5a32064f32giys7n8dj-source.drv
  echo "$GONE" >"$STUB/hash/${VODKA_SRC##*/}"
  echo "sha256-w95Jcz/mT6acO1nfXKG82Z/sYuwGg26QK05KeOSBjM4=" >"$STUB/hash/${LARP_SRC##*/}"
}

# Each env needs its own source, its package and its launcher.
needs() {
  local env="$1" src="$2"
  printf '%s\n' "$src" "/nix/store/$(printf '%032d' "${#env}")-$env.drv" >>"$STUB/plan/$env"
}

run_plan() {
  run --separate-stderr "$SCRIPT" "$BATS_TEST_TMPDIR/list" "${P}env-x-vodka" "${P}env-x-larp"
}

@test "an unfetchable listed source that no cache has skips its environment, with a warning naming it" {
  needs env-x-vodka "$VODKA_SRC"
  needs env-x-larp "$LARP_SRC"
  touch "$STUB/dead/${VODKA_SRC##*/}"
  run_plan
  [ "$status" -eq 0 ]
  [ "$output" = "${P}env-x-larp" ]
  [[ "$stderr" == *"::warning title=SKIPPED env-x-vodka::env-x-vodka not built: it needs $GONE (vodka 0.8.1, 451 upstream)"* ]]
  [[ "$stderr" != *"SKIPPED env-x-larp"* ]]
  grep -q '^\*\*SKIPPED env-x-vodka\*\*' "$GITHUB_STEP_SUMMARY"
  # Only the listed source is fetched to find out; larp's is left to the build.
  [ "$(cat "$STUB/fetched")" = "$VODKA_SRC" ]
}

@test "a listed source a substituter has (Attic) builds its environment" {
  needs env-x-larp "$LARP_SRC"
  echo "/nix/store/$(printf '%032d' 1)-env-x-vodka.drv" >"$STUB/plan/env-x-vodka"
  touch "$STUB/dead/${VODKA_SRC##*/}"
  run_plan
  [ "$status" -eq 0 ]
  [ "$output" = "${P}env-x-vodka"$'\n'"${P}env-x-larp" ]
  [[ "$stderr" != *"::warning"* ]]
  [ ! -e "$STUB/fetched" ]
}

@test "a listed source that downloads again builds its environment" {
  needs env-x-vodka "$VODKA_SRC"
  needs env-x-larp "$LARP_SRC"
  run_plan
  [ "$status" -eq 0 ]
  [ "$output" = "${P}env-x-vodka"$'\n'"${P}env-x-larp" ]
  [[ "$stderr" != *"::warning"* ]]
}

@test "an unlisted source that does not download is left to fail the build" {
  needs env-x-vodka "$VODKA_SRC"
  needs env-x-larp "$LARP_SRC"
  : >"$BATS_TEST_TMPDIR/list"
  touch "$STUB/dead/${VODKA_SRC##*/}" "$STUB/dead/${LARP_SRC##*/}"
  run_plan
  [ "$status" -eq 0 ]
  [ "$output" = "${P}env-x-vodka"$'\n'"${P}env-x-larp" ]
  [ ! -e "$STUB/fetched" ]
}

@test "an environment that does not evaluate fails the step" {
  touch "$STUB/eval-error"
  run_plan
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"attribute 'nope' missing"* ]]
}

@test "a group whose every environment is skipped builds nothing" {
  needs env-x-vodka "$VODKA_SRC"
  touch "$STUB/dead/${VODKA_SRC##*/}"
  run --separate-stderr "$SCRIPT" "$BATS_TEST_TMPDIR/list" "${P}env-x-vodka"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"SKIPPED env-x-vodka"* ]]
}
