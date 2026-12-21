#!/usr/bin/env bash
# Decide what CI builds: every flake check, and each env-* package, whose
# drvPath differs from <base>'s. The same drvPath is the same build, so its
# result is already known from the base's run. Evaluating every check,
# package and devShell here is also the "flake evaluates" gate.
#
#   TIER=fast|full ci-plan.sh <base-rev|"">      prints {"checks":[…],"envs":[…],"env_groups":[{name,envs}…]}
#
# The checks come from the flake, not from a list here: a hand-kept list ran
# 10 of 32. `environments` is left out; it is built per changed env-* package.
#
# TIER=fast (docs/ci-flow.md) leaves out the environments and every check
# whose meta.ciTier is "full"; master's runs build them.
#
# No usable base (empty, all zeros, not fetchable, does not evaluate, planned
# by other rules) means build everything. Import-from-derivation is off so
# planning takes seconds, not minutes: a check that needs it is built (its job
# evaluates it), anything else that needs it is evaluated here with it on.
set -euo pipefail

# Skipping a check on an equal drvPath is sound only if the base's CI built
# that check. Bump this whenever runs start building more, so the next runs
# build everything once instead of trusting a base that never built it.
PLAN_RULES=2
ELSEWHERE='["environments", "client-tests"]'

base="${1:-}"
tier="${TIER:-full}"
all_checks=false
system="${SYSTEM:-x86_64-linux}"
nej="${NIX_EVAL_JOBS:-nix-eval-jobs}"
read -ra nej_flags <<<"${NIX_EVAL_JOBS_FLAGS:-}"

log() { echo "$*" >&2; }

work="$(mktemp -d)"
tree=""
cleanup() {
  [[ -z "$tree" ]] || git worktree remove --force "$tree" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT

# Writes $work/<name>.jsonl: {"key":"checks.ruff","value":drvPath|null,"error":…}
# per derivation. shallow=1 since CI checks out a single commit.
evaluate() {
  local dir="$1" name="$2" rev
  rev="$(git -C "$dir" rev-parse HEAD)"
  "$nej" "${nej_flags[@]}" --workers 1 --meta \
    --option allow-import-from-derivation false \
    --expr "let
      f = builtins.getFlake \"git+file://$dir?shallow=1&rev=$rev\";
      r = a: a // { recurseForDerivations = true; };
    in {
      checks = r f.checks.$system;
      packages = r f.packages.$system;
      devShells = r f.devShells.$system;
    }" 2>"$work/$name.err" |
    jq -c '{key: (.attrPath | join(".")), value: (.drvPath // null), error, full: (.meta.ciTier == "full")}' >"$work/$name.jsonl" || true
  [[ -s "$work/$name.jsonl" ]] || { grep -v 'evaluation warning' "$work/$name.err" | tail -20 >&2; return 1; }
}

: >"$work/base.jsonl"
base_pid=""
if [[ -n "$base" && ! "$base" =~ ^0+$ ]] &&
  { git cat-file -e "$base^{commit}" 2>/dev/null ||
    git fetch --quiet --no-tags --depth=1 origin "$base" 2>/dev/null; }; then
  git show "$base:.github/scripts/ci-plan.sh" 2>/dev/null | grep -qx "PLAN_RULES=$PLAN_RULES" || {
    log "base $base was planned by other rules; building every check"
    all_checks=true
  }
  tree="$work/base-tree"
  git worktree add --quiet --detach "$tree" "$base"
  evaluate "$tree" base &
  base_pid=$!
else
  log "no base to compare with; building everything"
fi

evaluate "$PWD" head || { log "the flake does not evaluate at HEAD"; exit 1; }

if [[ -n "$base_pid" ]] && ! wait "$base_pid"; then
  log "base $base does not evaluate; building everything"
  : >"$work/base.jsonl"
fi

# What failed without IFD and is not a check gets one more try with it; a
# real evaluation error fails the plan, as `flake evaluates` used to.
jq -r 'select(.error) | .key | select(startswith("checks.") | not)' "$work/head.jsonl" >"$work/retry"
while read -r attr; do
  log "evaluating $attr with import-from-derivation"
  nix eval --raw ".#${attr%%.*}.$system.${attr#*.}.drvPath" >/dev/null
done <"$work/retry"

jq -sc --argjson elsewhere "$ELSEWHERE" --argjson all "$all_checks" --arg tier "$tier" \
  --slurpfile base "$work/base.jsonl" '
  ([.[] | select(.full) | .key]) as $fullOnly
  | from_entries as $head | ($base | from_entries) as $base
  | def changed(k): $head[k] == null or $head[k] != $base[k];
  {
    checks: [$head | keys[] | select(startswith("checks.")) | ltrimstr("checks.")
             | select(. as $c | $elsewhere | index($c) | not) | select($all or changed("checks." + .))
             | select(. as $c | $tier == "full" or ($fullOnly | index("checks." + $c) | not))],
    envs: [$head | keys[] | select($tier == "full") | select(startswith("packages.env-")) | select(changed(.))
           | ltrimstr("packages.")]
  }
  # A runner per platform, whose launchers share an emulator, and per 8 of
  # them: N64 has 34, three of them ports that each compile for 20-40 minutes.
  | .env_groups = [.envs | group_by(ltrimstr("env-") | split("-")[0])[]
                   | (.[0] | ltrimstr("env-") | split("-")[0]) as $p
                   | [range(0; length; 8) as $i | .[$i:$i + 8]] | length as $n
                   | to_entries[]
                   | {name: (if $n > 1 then "\($p) \(.key + 1)/\($n)" else $p end), envs: .value}]
  ' "$work/head.jsonl"
