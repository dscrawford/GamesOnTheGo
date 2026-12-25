# gotg-importer

Searches a folder for games and organizes what it finds into the canonical
`/Games/<platform>/<entry>` tree using renamed hardlinks, so the originals stay
where they are at zero extra space.

The folder is yours to fill, with games you have the right to copy: dumps of
cartridges and discs you own, or titles bought digitally. The indexer
recognises files by name and does not — cannot — check where they came from.

The pipeline is split so that everything except two thin I/O layers is pure and
testable off-cluster:

```
scan (I/O)  ->  classify  ->  plan  ->  execute (I/O)
```

`slugify.py` and `plan.py` are the validated reference implementation, ported
verbatim from `Kubernetes/games/` so the two copies stay diffable. `slugify.py` is
byte-identical; `plan.py` differs only in its import block and one added handler.

## Runtime interface

The Kubernetes CronJob depends on these exact knobs — treat them as a public API.

| Env var | Meaning |
|---|---|
| `GAMES_ROOT` | absolute path of the organized tree, e.g. `/data/Games` |
| `SOURCE_ROOT` | the folder to search, e.g. `/data/Torrents` |
| `PATH_PREFIX` | prefix written into manifest paths, e.g. `/Games` |
| `STATE_DIR` | writable dir for the idempotency state file |

| Flag | Meaning |
|---|---|
| `--scan DIR` | walk one directory and import everything that classifies as a game (what the CronJob runs) |
| `--dry-run` | print the plan, write nothing |
| `--bootstrap DIR [DIR...]` | process explicit paths instead of sweeping a tree |
| `--match REGEX` | with `--scan`: only the sources whose name the pattern is found in (case-insensitive), and no sweep — seconds for one release rather than minutes for the library |

Exit `0` on success including "nothing to do"; non-zero only on hard failure (bad
config, unwritable volume).

> `--bootstrap` accepts several paths **or** one comma-separated list. A path that
> exists as given is never split, because No-Intro directory names contain commas
> (`Legend of Zelda, The - Twilight Princess HD (USA) (En,Fr,Es)`).

## Classification

Priority order, first match wins. Anything unidentified becomes `manual` with a
reason — the importer never guesses a platform, because a wrong guess files a game
under an id the client then hands to the wrong emulator.

| Handler | Detected by | Action |
|---|---|---|
| `ps4_tree` / `single_file` (ps4) | a PS4 `.pkg` (`\x7fCNT`) or a folder with `eboot.bin` + `sce_sys/param.sfo`, itself or one level down; id from `param.sfo` | publish the tree, file by file / hardlink the `.pkg`; updates and DLC `manual` (`ps4.py`) |
| `wiiu_decrypted` | `code/` `content/` `meta/` with a `code/*.rpx` | zip to `<id>.zip` |
| `wiiu_nus` | TMD + `*.h3` + 8-hex content, no decrypted output | `manual` (decrypt deferred) |
| `xbox_series_dump` | a `*_scarlett_*.exe` at the top of the tree | publish the tree, file by file |
| `composite` | not detected: declared in `composites.yaml` | published with no files once this run found every game it `requires` (`composites.py`) |
| `scene_archive` | `*.rar` plus `*.r00`/`*.sfv`, or numbered volumes (`name.partN.rar`, `1.rar` `2.rar`) | extract the inner ROM; on a platform whose game is a directory, the tree |
| `no_intro_set` | DAT-style dir name, or many ROMs of one platform | 1G1R curate, hardlink |
| `single_file` | one ROM by extension | hardlink (no curation) |
| `excluded` | listed in `rules.yaml` | skip |

`rules.yaml` (a ConfigMap in-cluster) carries the DAT-directory and extension maps,
so adding a platform is a config edit rather than a release.

## What a run costs

Most runs change nothing: the library is ~9,500 entries of hardlinks nobody has
touched since the day they were made, and a weekly import exists to catch the
handful that are new. Two things used to make that cost the same as a first
import, and both are about not repeating work:

**Every payload is probed once.** A scan is a directory walk and, for a scene
release, an `unrar l` per payload. Discovery scans to decide a payload is a
game; planning used to scan again to decide what to do with it. The probe is
now passed along, so the phase does half the I/O and half the subprocesses it
did.

**An entry identical to the catalog is not written again.** The publisher holds
the whole stored view (one `GET /catalog?full=1`), so "has this changed?" is a
comparison in memory rather than a PUT over the network. Unchanged entries are
still *seen* — `seen_at` is what the sweep reads to decide a game has vanished —
but that is one `POST /catalog/seen` naming all of them instead of thousands of
writes. Measured against a synthetic 9,488-entry catalog over loopback: 7.9s of
PUTs became 0.15s, and on a real network the gap is wider.

## Operational notes

Learned from the first real bootstrap over the live library:

- **Memory.** `unrar` allocates the archive's whole RAR5 dictionary, which is
  hundreds of megabytes on a large scene release. 512Mi is not enough; the
  CronJob asks for 2Gi.
- **Source and destination must share a filesystem.** Imports are hardlinks, so
  `GAMES_ROOT` and `SOURCE_ROOT` have to be two paths on one mount — which is why
  the CronJob mounts `jellyfin-data` once at `/data` rather than binding each
  subdirectory separately. Getting this wrong fails loudly with EXDEV.
- **Interrupted runs are safe.** The catalog is published after each source and
  staging directories are swept at the start of the next run, so an OOM kill or
  an evicted pod costs only the work in flight.
- **Checksumming dominates the runtime.** Hashing is what makes a first import
  take minutes; `--no-checksum` skips it at the cost of client-side verification.

## Development

```bash
nix build .#gotg-importer     # runs the test suite as part of the build
nix flake check               # tests + ruff

# See what a real payload would become, without writing anything:
GAMES_ROOT=/tmp/games SOURCE_ROOT=~/Games STATE_DIR=/tmp/state \
  ./result/bin/gotg-importer --dry-run --bootstrap ~/Games/n64
```
