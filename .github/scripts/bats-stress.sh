#!/usr/bin/env bash
# Run the bats tests a PR changed many times under load before it merges: 4
# copies at once, 20 rounds, beside 4 busy loops (the way #182 found a 38/50
# flake that passed CI). A test changed only in part runs alone; a change
# outside any @test (setup, a helper in the file) runs the whole file, or with
# STRESS_SCOPE=tests (the fast tier) only the tests changed themselves.
#
#   bats-stress.sh <base-rev> <dir>=<gotg-bats>...   e.g. tests/client=<client-tests.runner>/bin/gotg-bats
set -euo pipefail

base="$1"
shift
declare -A runner
for pair in "$@"; do runner["${pair%%=*}"]="${pair#*=}"; done
copies="${STRESS_COPIES:-4}"
rounds="${STRESS_ROUNDS:-20}"
busy="${STRESS_BUSY:-4}"
# Seconds: no round starts that the last one's length says would end past it.
budget="${STRESS_BUDGET:-0}"
scope="${STRESS_SCOPE:-files}"

# "<file>\t<regex or empty for the whole file>" for each changed bats file.
plan() {
  local file
  git diff --name-only --diff-filter=AM "$base" HEAD -- 'tests/*.bats' | while read -r file; do
    # tests/ci has no timing to flake on; ci-scripts runs it.
    [[ "$file" != tests/ci/* ]] || continue
    [[ -n "${runner[$(dirname "$file")]:-}" ]] || { echo "no runner for $file" >&2; exit 1; }
    git diff -U0 "$base" HEAD -- "$file" |
      sed -nE 's/^@@ -[0-9,]+ \+([0-9]+)(,([0-9]+))? @@.*/\1 \3/p' |
      awk -v file="$file" -v scope="$scope" '
        FNR == NR {
          if (match($0, /^@test "(.*)" \{/)) { name[FNR] = substr($0, 8, RLENGTH - 10); open = FNR }
          if (open && $0 ~ /^\}/) { stop[open] = FNR; open = 0 }
          next
        }
        {
          first = $1; n = ($2 == "") ? 1 : $2
          for (line = first; line < first + n || (n == 0 && line == first); line++) {
            hit = ""
            for (s in stop) if (line >= s + 0 && line <= stop[s] + 0) hit = name[s]
            if (hit == "") whole = 1; else names[hit] = 1
          }
        }
        END {
          if (whole && scope == "files") { print file "\t"; exit }
          if (whole) print file ": a change outside any @test; the whole file is stressed in full CI" >"/dev/stderr"
          sep = ""; re = ""
          for (t in names) {
            gsub(/[][\\.^$*+?(){}|]/, "\\\\&", t)
            re = re sep "^" t "$"; sep = "|"
          }
          if (re != "") print file "\t" re
        }' "$file" -
  done
}

plan >"${TMPDIR:-/tmp}/stress-plan.$$"
mapfile -t work <"${TMPDIR:-/tmp}/stress-plan.$$"
if ((${#work[@]} == 0)); then
  echo "No bats test changed."
  exit 0
fi
if [[ -n "${STRESS_PLAN_ONLY:-}" ]]; then
  printf '%s\n' "${work[@]}"
  exit 0
fi
printf 'Stressing (%s copies x %s rounds, %s busy loops):\n' "$copies" "$rounds" "$busy"
printf '  %s\n' "${work[@]}"

# Each copy gets its own loopback and process table, as the check's sandbox
# does: stand-ins listen on fixed ports, and tests that scan /proc for a running
# kill switch found another copy's. Back to our own uid inside, so no test runs
# with root's powers over its files.
own_ns() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  unshare --user --map-root-user --net --pid --fork --mount --mount-proc bash -c '
    ip link set lo up && exec unshare --user --map-user="$1" --map-group="$2" "${@:3}"
  ' own_ns "$(id -u)" "$(id -g)" "$@"
}
own_ns true || { echo "cannot make namespaces (unprivileged user namespaces off?)" >&2; exit 1; }

out="$(mktemp -d)"
loops=()
cleanup() {
  ((${#loops[@]} == 0)) || kill "${loops[@]}" 2>/dev/null || true
  rm -rf "$out"
}
trap cleanup EXIT
for ((i = 0; i < busy; i++)); do
  (while :; do :; done) &
  loops+=($!)
done

failed=0
done_rounds=0 last=0
for ((round = 1; round <= rounds; round++)); do
  if ((budget > 0 && round > 1 && SECONDS + last > budget)); then
    echo "::warning title=bats stress cut short::$done_rounds of $rounds rounds fit in ${budget}s"
    break
  fi
  started=$SECONDS
  pids=()
  for ((copy = 1; copy <= copies; copy++)); do
    (
      for entry in "${work[@]}"; do
        file="${entry%%$'\t'*}" filter="${entry#*$'\t'}"
        args=(--print-output-on-failure)
        [[ -z "$filter" ]] || args+=(--filter "$filter")
        BATS_TEST_TIMEOUT=180 own_ns "${runner[$(dirname "$file")]}" "${args[@]}" "$file" || exit 1
      done
    ) >"$out/r$round-c$copy.log" 2>&1 &
    pids+=($!)
  done
  for ((copy = 1; copy <= copies; copy++)); do
    if ! wait "${pids[copy - 1]}"; then
      failed=$((failed + 1))
      echo "::group::round $round, copy $copy failed"
      cat "$out/r$round-c$copy.log"
      echo "::endgroup::"
    fi
  done
  done_rounds=$round last=$((SECONDS - started))
  echo "round $round (${last}s): $failed failure(s) so far"
done

runs=$((copies * done_rounds))
if ((failed > 0)); then
  echo "::error title=flaky bats test::$failed of $runs runs failed under load; see the groups above"
  exit 1
fi
echo "$runs of $runs runs passed under load."
