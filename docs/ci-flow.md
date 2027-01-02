# CI flow: development, then master

Every PR lands on `development`, which the fast tier keeps green. `master`
moves only when development is promoted, and the full tier is the gate for
that. The Deck and the desktop follow development (`gotg library --branch`).
Server images and the public install keep building from master.

```
feature ──PR (fast)──▶ development ──push (fast)──▶ nightly promote.yml
                                                    │ opens "Promote development to master"
                                                    ▼ dispatches ci.yml tier=full
                                          master ◀──PR (full, `ci ok (full)`)
```

## Tiers

`ci.yml`'s plan picks the tier: full for a PR into master, a push to master
and a dispatch (promote.yml dispatches with `tier=full`); fast for everything
else. Fast leaves out the environments and every check with
`meta.ciTier = "full"` (`nix/checks/default.nix`). The tier's status is
`ci ok` or `ci ok (full)`. A PR into master whose head is not `development`
fails `promotion only`.

Minutes are medians of successful jobs on cold GitHub runners with no binary
cache, from the last 40 CI runs (2026-12-21). Jobs run in parallel, so a tier
takes as long as its slowest job plus `plan`.

| check | fast | full | minutes |
|---|---|---|---|
| plan (flake evaluates) | ✓ | ✓ | 0.9 |
| client-tests-1/2/3 (shards) | ✓ | ✓ | 8.8 / 12.4 / 12.3 (one run; ~7 of each is compiling danstick, SDL3 and the overlay) |
| client | ✓ | ✓ | 8.3 |
| rust | ✓ | ✓ | 3.7 |
| pengvin (its Rust crates, toolchain and Mesa, when the pin moves; Attic after) | ✓ | ✓ | 23 cold (run 53210598945) |
| recipes, stream-host | ✓ | ✓ | 3.8, 3.5 |
| python-tests, n64LiveSaves | ✓ | ✓ | 2.1 |
| retroarchConfig, marioPartyCombo, sm64Coop, aresSystem, aresMachine, n64AresTwin, importer, shellcheck | ✓ | ✓ | 1.2–1.7 |
| every other check (catalog, library, resolver, platforms, n64Srm, …) | ✓ | ✓ | ≤ 1 |
| ruff (picker + e2e), k8s manifests, install.sh, pr body | ✓ | ✓ | ≤ 0.2 |
| controller e2e (cluster), for the paths `e2e-paths.sh` traces from tests/e2e | ✓ | ✓ | separate workflow, `e2e ok` |
| bats stress, PRs that change a bats test: 4 copies beside 4 busy loops | the changed `@test`s, 20 rounds or 4 min | whole files, 20 rounds as 10 runners of 2 | fast: ~6 runner build + ≤ 4; full: ~40 |
| inheritsPlatform (`ciTier = "full"`) | – | ✓ | 1.7 since #233 (35.6 before) |
| install distros: the real installer on debian:stable, ubuntu:24.04, archlinux, fedora (systemd containers) and Fedora CoreOS (KVM, ostree + SELinux) | a PR that changes install.sh, uninstall.sh, templates/library or `.github/scripts/install-*` | ✓ | ~30–50 each, cold: the picker builds from source |
| environments (per platform, ≤ 8 launchers a runner, 6 at a time) | – | ✓ | up to ~45 for an N64 port change, cold |
| packages (cache): Attic push | – | master and development pushes | – |

The fast tier is about 13 min cold, and nearly all of that is
client-tests compiling Rust that Attic would serve. With the cache on
(`docs/build-speed.md` owner steps) it comes in under 10.

## What a PR runs

- **Checks:** those whose drvPath differs from the base's (`ci-plan.sh`). When
  the client-tests shards moved only because of a game's own files
  (`PORT_PATHS`: its env, its overrides line, its goldens), a PR builds
  `client-tests-ports`, the seven bats files that read them, instead of the
  five shards. Pushes to development and master always build the shards.
- **The controller e2e:** only if the image or `controllers-cluster` moved,
  or its workflow, scripts or Job template changed (`e2e-needed.sh`,
  `tests/ci`).
- **The deps cache:** every Nix job restores one file cache of our outputs
  that cache.nixos.org lacks (danstick, the overlay, the SDL3s, crane's deps),
  saved by the `deps cache` job of each push and once per PR for that PR.
  Without it each runner compiled them: ~12 of client-tests' 15 minutes.

When a full run fails, its `ci ok (full)` job lists the commits since master
in the run summary: the PRs to bisect.

A source upstream took down for good goes in `.github/gone-sources.txt` by its
output hash. An environment that needs one, when no cache the job reads has
it and its download fails, is left out of the build with a `SKIPPED <env>`
warning and a line in the run summary (`.github/scripts/gone-sources.sh`); a
cache that has it (Attic, once on) builds it as before. Anything unlisted that
fails to download still fails the job.

## Owner steps

In this order. Each has the click path and the `gh` equivalent.

1. **Merge the workflow PR in the browser.** The session tokens have no
   `workflow` scope.
2. **Create `development`** from master. The owner session can do this:
   `gh api repos/dscrawford/GamesOnTheGo/git/refs -f ref=refs/heads/development -f sha="$(gh api repos/dscrawford/GamesOnTheGo/branches/master -q .commit.sha)"`
3. **Make it the default branch**, so PRs target it: Settings → General →
   Default branch → ⇄ → `development` → Update. Or
   `gh repo edit dscrawford/GamesOnTheGo --default-branch development`.
   Scheduled workflows (E2E, E2E alarm, Promote) run from the default branch.
4. **Let Actions open the promotion PR:** Settings → Actions → General →
   Workflow permissions → tick "Allow GitHub Actions to create and approve
   pull requests" → Save.
5. **Auto-merge** (optional): Settings → General → Pull Requests → tick
   "Allow auto-merge", and keep "Allow merge commits" on. A promotion then
   merges itself when `ci ok (full)` is green. With it off, promote.yml says
   so and you click Merge. A promotion that changes `.github/workflows`
   needs your click either way, since GitHub's token cannot merge workflow
   changes.
6. **Rulesets:** Settings → Rules → Rulesets → New branch ruleset.
   - `master`: target `master`. Restrict deletions, block force pushes,
     require a pull request (0 approvals; allowed merge method: Merge),
     require status checks `ci ok (full)` (source: GitHub Actions).
   - `development`: target `development`. Restrict deletions, block force
     pushes, require a pull request (0 approvals), require status checks
     `ci ok`, `e2e ok` and `pr body`.

   Or the same with `gh`, once for each branch:
   ```sh
   rule() { gh api -X POST repos/dscrawford/GamesOnTheGo/rulesets --input - <<J
   {"name":"$1","target":"branch","enforcement":"active",
    "conditions":{"ref_name":{"include":["refs/heads/$1"],"exclude":[]}},
    "rules":[{"type":"deletion"},{"type":"non_fast_forward"},
      {"type":"pull_request","parameters":{"required_approving_review_count":0,
        "dismiss_stale_reviews_on_push":false,"require_code_owner_review":false,
        "require_last_push_approval":false,"required_review_thread_resolution":false,
        "allowed_merge_methods":$2}},
      {"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,
        "required_status_checks":$3}}]}
   J
   }
   rule master '["merge"]' '[{"context":"ci ok (full)","integration_id":15368}]'
   rule development '["merge","squash","rebase"]' \
     '[{"context":"ci ok","integration_id":15368},{"context":"e2e ok","integration_id":15368},{"context":"pr body","integration_id":15368}]'
   ```
7. **Attic** (`docs/build-speed.md`, owner steps 1–2): give the `attic-push`
   environment the deployment branches `master` and `development`.

Check that it works: open a PR against development and confirm its run says
`Tier: fast`, with no `environments` or `inheritsPlatform` jobs. Then run
Actions → Promote → Run workflow, and confirm it opens "Promote development to
master" and that a CI run with `Tier: full` starts on development.
