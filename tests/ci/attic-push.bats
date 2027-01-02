#!/usr/bin/env bats
# .github/scripts/attic-push.sh: what a job built reaches Attic, the check's
# inputs first, within a deadline that never holds the job past its timeout.

setup() {
  bats_require_minimum_version 1.5.0
  SCRIPT="${GOTG_CI_SCRIPTS:-$BATS_TEST_DIRNAME/../../.github/scripts}/attic-push.sh"
  S="$BATS_TEST_TMPDIR"
  export STUB="$S/stub" GOTG_NIX="$S/nix" GOTG_NIX_STORE="$S/nix-store" GOTG_ATTIC="$S/attic"
  mkdir -p "$STUB/refs" "$STUB/closure"
  # The store: `path-info --all` lists it, a file per path.
  store() { printf '%s\n' "$@" >>"$STUB/store"; }
  store /nix/store/a-bash /nix/store/b-old
  cat >"$GOTG_NIX" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "path-info --all") cat "$STUB/store" ;;
  "path-info --derivation") echo /nix/store/c-check.drv ;;
  *) exit 2 ;;
esac
EOF
  cat >"$GOTG_NIX_STORE" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "-q --outputs") shift 2; for d; do b="${d%.drv}"; echo "$b-out"; done ;;
  "-q --references") cat "$STUB/refs/${3##*/}" ;;
  "--check-validity --print-invalid") shift 2; for p; do grep -qx "$p" "$STUB/store" || echo "$p"; done ;;
  "-qR "*) shift; for p; do echo "$p"; cat "$STUB/closure/${p##*/}" 2>/dev/null; done ;;
  *) exit 2 ;;
esac
EOF
  cat >"$GOTG_ATTIC" <<'EOF'
#!/usr/bin/env bash
n=$(( $(cat "$STUB/pushes" 2>/dev/null | grep -c '^push' ) + 1 ))
echo "push $*" >>"$STUB/pushes"
cat >"$STUB/pushed.$n"
[[ ! -e "$STUB/slow" ]] || sleep 30
EOF
  # No /usr/bin/env in the check's sandbox.
  sed -i "1s|.*|#!$BASH|" "$GOTG_NIX" "$GOTG_NIX_STORE" "$GOTG_ATTIC"
  chmod +x "$GOTG_NIX" "$GOTG_NIX_STORE" "$GOTG_ATTIC"
  # The check is built from pengvin (whose closure holds a lib) and a tool
  # already there; the job also built a crate nothing at run time needs.
  printf '%s\n' /nix/store/d-pengvin.drv /nix/store/e-src /nix/store/f-jq.drv >"$STUB/refs/c-check.drv"
  echo /nix/store/g-lib >"$STUB/closure/d-pengvin-out"
  "$SCRIPT" snapshot "$S/before"
  store /nix/store/c-check-out /nix/store/d-pengvin-out /nix/store/g-lib /nix/store/h-crate /nix/store/i-crate.drv
}

@test "the check's inputs and their closures go first, then the rest it built" {
  echo /nix/store/f-jq-out >>"$STUB/store"
  run "$SCRIPT" push "$S/before" 60 .#checks.x86_64-linux.pengvin
  [ "$status" -eq 0 ]
  [ "$(cat "$STUB/pushes")" = $'push push --stdin gotg\npush push --stdin gotg' ]
  [ "$(cat "$STUB/pushed.1")" = "$(printf '%s\n' /nix/store/c-check-out /nix/store/d-pengvin-out /nix/store/f-jq-out /nix/store/g-lib)" ]
  # No .drv, nothing from before the build, nothing pushed twice.
  [ "$(cat "$STUB/pushed.2")" = /nix/store/h-crate ]
}

@test "an input that was never fetched (the check came from a cache) is left out" {
  run "$SCRIPT" push "$S/before" 60 .#checks.x86_64-linux.pengvin
  [ "$status" -eq 0 ]
  ! grep -q f-jq "$STUB/pushed.1"
}

@test "a push past the deadline is cut short with a warning, and the job still passes" {
  touch "$STUB/slow"
  SECONDS=0
  run "$SCRIPT" push "$S/before" 2 .#checks.x86_64-linux.pengvin
  [ "$status" -eq 0 ]
  ((SECONDS < 10))
  [[ "$output" == *"::warning title=Attic push cut short::"* ]]
  # What did not fit is not started.
  [ "$(grep -c '^push' "$STUB/pushes")" -eq 1 ]
}

@test "no attic client (the cache is off) pushes nothing and passes" {
  export GOTG_ATTIC="$S/none"
  run "$SCRIPT" push "$S/before" 60 .#checks.x86_64-linux.pengvin
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing pushed"* ]]
}
