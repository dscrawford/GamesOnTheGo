# Build speed: Nix, cargo and CI

Status: implemented in #173 (GOTG), danstick#18 and KubeServer#181. The cache is off until the owner steps at the end are done.

## Where the time went

- **Rust is rebuilt from the bottom.** `buildRustPackage` compiles every
  dependency inside the one derivation, so a one-line edit to a crate, or a
  danstick pin bump, recompiles the ~100 crates under it. It then compiles
  the workspace a second time for `checkPhase` (release profile, thin LTO,
  one codegen unit). CI's `client-tests` builds danstick a third time, as the
  `doCheck = false` variant.
- **Nothing shares outputs.** CI's cache is `magic-nix-cache` (GitHub's
  Actions cache), throttled within a minute of a busy hour. The desktop and
  the Deck substitute from cache.nixos.org only, so GOTG's own derivations
  (the three SDL3 builds, the overlay, danstick, Sunshine with CUDA) are
  compiled on every machine that needs them.
- **The 418s.** When GitHub throttles it, magic-nix-cache answers `418`. A
  `418` on a narinfo is a miss. A `418` on a NAR it had just advertised is a
  failed build, because Nix runs without `fallback` (job 155606427265:
  `unable to download …nar.zst: HTTP error 418`). The other "418" reruns
  this week were bats timing tests (`a closed game ends the session…`,
  `once the game the kill switch watches has gone…`) that failed in runs
  that were also throttled. `nix-verdict.sh` already says so.
- **The desktop is capped**, rightly (`--max-jobs 2 --cores 4`), and has no
  remote builders, so a heavy build there is slow, and the cluster's three
  nodes are idle for Nix.

## Design

1. **crane for every crate** (GOTG `rust/default.nix`, danstick
   `flake.nix`). `buildDepsOnly` makes the workspace's dependencies one
   derivation whose inputs are `Cargo.toml`/`Cargo.lock` and the toolchain,
   so it is built once per lock change and is a cache hit everywhere after.
   The binaries use those artifacts and skip their tests. `checks.rust` runs
   fmt, clippy and every test over dev-profile deps, also cached. Because the
   packages have `doCheck = false`, `client-tests`' `noCheck` override is now
   the same derivation as the shipped one, so danstick and the overlay are
   built once and not twice. GOTG's `danstick` input gets
   `inputs.crane.follows = "crane"` with the pin bump that brings it.
2. **Attic on the cluster** (`nix-cache.dcraw.net`, KubeServer
   `config/nix-cache`). It is private, so pulls and pushes need a token. It
   runs on a Longhorn PVC with a six-month retention GC. CI pushes what each job
   builds and pulls everything it can. A check job pushes in a step of its own
   with 12 minutes to do it (`.github/scripts/attic-push.sh`): the closures of
   what the check is built from first, then the rest. attic-action pushing
   everything in its post step held `pengvin` past its timeout on 780
   crate and toolchain paths. The desktop, the Deck and the
   nodes substitute from it. Paths signed by cache.nixos.org are never
   stored twice.
3. **CI** (`.github/actions/nix`): `fallback = true`, so no cache problem
   can fail a job. Attic when `vars.ATTIC_ENDPOINT` is set: pushes to master and development
   pull and push with `ATTIC_TOKEN`, which only the `attic-push` environment
   holds, and PRs pull with `ATTIC_PULL_TOKEN`. Without it, magic-nix-cache,
   which cannot hold this repository: GitHub's cache is 10 GB, it held 11.3 GB
   in 13,401 entries on 2026-12-21, and every PR's writes evict master's, so
   the environments' gigabytes are never there. A `packages (cache)` job on each master push builds what a
   library's `update self` builds (`gotg`, `gotg-ui`, the overlay, gotg-pads,
   danstick), so a desk or a Deck substitutes it.
4. **Remote builders**: node1-3 as `ssh-ng` builders for the desktop, two
   jobs each, with the daemon at idle CPU priority so k8s workloads win. The
   desktop keeps its caps for local builds and hands big ones off.
   `builders-use-substitutes` lets the nodes pull from Attic themselves.
   Instructions in "Owner steps".
5. **Dev loop**: `cargo test` in `rust/` keeps its `target/` between runs
   (incremental). sccache adds little over that for one checkout, so it is
   not adopted.

Not done, and why: sharding `client-tests` (bats is now the critical path
at ~5.5 min, the rest is cache) is a separate card. The flaky bats timing
tests are a separate card too.

## Results

Measured in an 8-vCPU Scooter sandbox at the desktop's caps
(`--max-jobs 2 --cores 4`), one build at a time, on a node that was also
busy (load ~16). Treat them as ratios: the desktop's cores are faster. Each
"after" starts with the dependencies already built, either locally or in
Attic, which is the normal state once one build or CI run has happened.
Raw timings: [`pr-visuals`, `pr-172/results.tsv`](https://github.com/dscrawford/GamesOnTheGo/blob/1801ec336564d5e6f543ea800e5088a90881667d/pr-172/results.tsv).

| Scenario | Before | After |
|---|---|---|
| (1) one-line change to gotg-killswitch: `nix build .#gotg-killswitch` | 232 s | **68 s** |
| (1) the same: `checks.rust` (fmt, clippy, tests) | 181 s | **42 s** |
| (2) danstick pin bump (one line in danstick-core): `danstick-rs` | 666 s | **123 s** |
| (2) the same, CI having built it into Attic | 666 s | **0.6 s** (substituted) |
| (3) CI on a docs-only PR, wall clock | 2 m 15 s | 2 m 41 s (same work; runner queueing) |

- (1): "after" compiles gotg-killswitch alone. The rest of the 68 s is
  thin LTO with one codegen unit (`[profile.release]`), left as the
  workspace sets it.
- (2): before, the package compiled the workspace twice (build, then a
  release `cargo test`), and CI's `client-tests` compiled it a third time as
  the `doCheck = false` variant. After, the package is one compile of
  danstick's four crates, and `client-tests` reuses it.
- (3): before is run 50689729798, after is run 50695313006. Both run `plan` (~66 s) and then `library` (~50 s); the gap is queueing. A docs-only PR already builds nothing: `plan` evaluates, finds every
  drvPath unchanged, and only `library` runs, because it needs
  import-from-derivation and so is always built. The CI time that hurt this
  week was on PRs that touch `src/client`: `client-tests` took 12-14 min, of
  which ~6.5 min was building SDL3 three times, danstick, the overlay and
  gotg-pads from source on every runner. Attic removes that part. The bats
  suite itself (~5.5 min) is the floor.
  One regression was caught on the way: a cache step in `plan` (its post
  step uploads) held the job open 78 s, so `plan` now has none.
- A fresh first build: `gotg-killswitch` from nothing was 503 s, mostly the
  overlay's SDL3. With CI's `packages (cache)` job pushing each master
  commit, a desk or Deck running `update self` substitutes all of it.

## Owner steps

### 1. Cluster: the cache and the tokens

KubeServer#181 is merged and running (`nix-cache` namespace, cert ready), and
`https://nix-cache.dcraw.net/gotg/nix-cache-info` answers 401 without a token.
What is left is KubeServer `docs/nix-cache.md`, "First setup", steps 3 and 4:

```sh
# step 3 as written there: the admin token, `cache create gotg`, and the public
# key `cache info gotg` prints (<KEY> below). Then step 4, with one more token:
mint --sub gotg-ci    --validity 1y --pull gotg --push gotg   # -> ATTIC_TOKEN (environment secret)
mint --sub gotg-ci-pr --validity 1y --pull gotg               # -> ATTIC_PULL_TOKEN (repository secret)
```

### 2. GitHub: GamesOnTheGo settings, in this order

1. **Environments, New environment `attic-push`.** Under deployment branches
   and tags, pick "Selected branches and tags" and add `master` and `development`. Do this before
   step 2: a workflow that names an environment that does not exist creates it
   with no branch rule.
2. **In that environment, the secret `ATTIC_TOKEN`** = the `gotg-ci` token.
   Do not make it a repository secret: a PR's workflow can read any repository
   secret, and only an environment's branch rule keeps it from a PR.
3. **Secrets and variables, Actions, repository secret `ATTIC_PULL_TOKEN`** =
   the `gotg-ci-pr` token. It can only pull.
4. **Repository variables** `ATTIC_ENDPOINT` = `https://nix-cache.dcraw.net`
   and `ATTIC_CACHE` = `gotg`. These switch the cache on; set them last.
5. **Fill it once.** Actions, CI, Run workflow on `master`. With no base, that
   run builds every check and environment and pushes them. Later master pushes
   push only what changed.

Check that it works:

- The dispatched run's jobs show "Use the Attic cache", and their post step
  pushes paths.
- `curl -sI -H "Authorization: Bearer <gotg-ci-pr token>" https://nix-cache.dcraw.net/gotg/nix-cache-info`
  returns 200, and `attic cache info gotg` shows the cache growing.
- On the next PR, a check's log says `copying path … from 'https://nix-cache.dcraw.net/gotg'`
  for danstick-rs and the SDL3s, and `client-tests` no longer compiles them.
- A PR job's "Use the Attic cache" step has `skip-push: true`, and no PR job
  shows a deployment to `attic-push`.

### 3. Desktop: dotfiles, a new module imported by the desktop host

```nix
# hosts/desktop/nix-cache.nix
{ pkgs, ... }:
let
  nodes = [ "node1" "node2" "node3" ];
in
{
  nix.settings = {
    extra-substituters = [ "https://nix-cache.dcraw.net/gotg" ];
    extra-trusted-public-keys = [ "<KEY>" ];
    # machine nix-cache.dcraw.net password <desktop token>   (root, 0600)
    netrc-file = "/etc/nix/netrc";
    # A path CI pushed minutes after this desk last asked is seen without
    # waiting out the default hour of negative caching.
    narinfo-cache-negative-ttl = 300;
    fallback = true;
    connect-timeout = 5;
    builders-use-substitutes = true;
  };

  # Big builds go to the nodes. --max-jobs/--cores still cap what runs here.
  nix.distributedBuilds = true;
  nix.buildMachines = map (host: {
    hostName = host;
    sshUser = "nixbuild";
    sshKey = "/root/.ssh/nixbuild";   # ssh-keygen -t ed25519 -N "" -f /root/.ssh/nixbuild
    protocol = "ssh-ng";
    systems = [ "x86_64-linux" ];
    maxJobs = 2;
    speedFactor = 2;
    supportedFeatures = [ "big-parallel" "kvm" "nixos-test" ];
  }) nodes;

  # What this desk builds goes to Attic too (Sunshine with CUDA, a game's
  # environment), so the Deck and CI get it. Paths cache.nixos.org has are skipped.
  environment.etc."attic/config.toml".text = ''
    default-server = "dcraw"
    [servers.dcraw]
    endpoint = "https://nix-cache.dcraw.net/"
    token-file = "/etc/nix/attic-token"
  '';
  systemd.services.attic-watch-store = {
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    environment.XDG_CONFIG_HOME = "/etc";
    serviceConfig = {
      ExecStart = "${pkgs.attic-client}/bin/attic watch-store dcraw:gotg";
      Restart = "always";
      RestartSec = 30;
      Nice = 19;
    };
  };
}
```

Files that stay out of git: `/etc/nix/netrc` (`machine nix-cache.dcraw.net
password <desktop token>`) and `/etc/nix/attic-token` (the same token), both
root 0600. Then `ssh -i /root/.ssh/nixbuild nixbuild@node1 true` once as
root, for each node, to accept its host key, or pin the keys with
`programs.ssh.knownHosts`.

### 4. node1-3: dotfiles, a module shared by the three hosts

```nix
# hosts/common/nix-builder.nix
{
  users.users.nixbuild = {
    isSystemUser = true;
    group = "nixbuild";
    useDefaultShell = true;
    openssh.authorizedKeys.keys = [ "<contents of the desktop's /root/.ssh/nixbuild.pub>" ];
  };
  users.groups.nixbuild = { };

  nix.settings = {
    trusted-users = [ "nixbuild" ];
    extra-substituters = [ "https://nix-cache.dcraw.net/gotg" ];
    extra-trusted-public-keys = [ "<KEY>" ];
    netrc-file = "/etc/nix/netrc";   # machine nix-cache.dcraw.net password <nodes token>
    narinfo-cache-negative-ttl = 300;
    fallback = true;
  };

  # Kubernetes workloads come first: a remote build only gets idle CPU and I/O,
  # and cannot take a node's memory.
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";
  systemd.services.nix-daemon.serviceConfig = {
    CPUQuota = "400%";
    MemoryMax = "8G";
  };
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };
}
```

Adjust `CPUQuota` and `MemoryMax` to each node's size. The self-hosted
`gotg-cluster` runner (e2e.yml) picks up the cache from this module too.

### 5. The Deck: SteamOS, the daemon install

```sh
sudo tee -a /etc/nix/nix.conf <<'EOF'
extra-substituters = https://nix-cache.dcraw.net/gotg
extra-trusted-public-keys = <KEY>
netrc-file = /etc/nix/netrc
narinfo-cache-negative-ttl = 300
fallback = true
connect-timeout = 5
EOF
echo 'machine nix-cache.dcraw.net password <deck token>' | sudo tee /etc/nix/netrc >/dev/null
sudo chmod 600 /etc/nix/netrc
sudo systemctl restart nix-daemon
```

Check it on any of these machines with
`nix path-info --store https://nix-cache.dcraw.net/gotg <a path CI built>`.
After a SteamOS update, check that `/etc/nix/nix.conf` still has the lines.

### 6. After danstick#18 merges

Bump the pin in GOTG (`nix flake lock --update-input danstick`, plus the rev
in `flake.nix`) and add `inputs.crane.follows = "crane";` to the `danstick`
input, so the two flakes share one crane. Run `nix run .#controllers-cluster`,
as for any pin bump. Then add one line to CLAUDE.md "Builds share this
desktop": remote builders and the Attic cache now exist, and a heavy build
leaves the desk on its own.
