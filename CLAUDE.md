# GamesOnTheGo (GOTG)

A game library for a living room: a credential-holding service and indexer
(`src/gotg`, Python, stdlib-only), a bash client that builds per-emulator Nix
environments and launches games (`src/client`), and a pygame picker driven by
danstick-published controllers (`src/ui`). Everything is built and checked
through the Nix flake.

## Setup

```bash
direnv allow          # `use flake .`; also rebuilds ~/.local/state/gotg/app on src/client changes
```

The dev shell puts `gotg`, `gotg-ui`, `danstick`, and
`gotg-test-controllers` on PATH, all running the **working tree**, not the
store, and exports `GOTG_BIN` pointing at the client — so a game launched from
the picker here runs *this* checkout's client, whatever PATH it inherited. A flake sees only git-tracked files: a new module that is not
`git add`ed is silently absent from every `nix build`, while `gotg-ui` from
the shell still runs it; `.envrc` lists anything untracked under `src/client`,
`src/ui` or `config` on entry.

`.envrc` also compares the library's `gotg` pin with HEAD, since that is what
a launch from Steam or a bare terminal runs. Keep it current:

```bash
git push && nix run gotg#update   # the library follows origin, then the copies Steam launches
```

Nothing of GOTG is in a profile. Games are played from a **library**
(`docs/nix-games.md`): a flake made from `templates/library` that pins this
repository and the server's catalog, one output per game, and the apps a
person runs -- `#ui`, `#steam`, `#update`, `#login` -- each knowing the library.
`gotg library <dir>` also names it `gotg` in the user's flake registry, which
is why everything is `nix run gotg#…` and `nix search gotg …`.
`gotg` is the launcher inside every game output and behind the picker, never
on PATH outside the dev shell; the picker's `gotg play`/`install` build a
game's output and keep it as a root under `~/.local/state/gotg/games/`.

The pin alone is not what Steam runs. Its picker entry starts
`~/.local/state/gotg/picker` first and the launcher's `app` root beside it --
both made by `#update`, both left where they were by `nix flake update`.
A game's root under `games/` holds no client: it launches with `GOTG_BIN`,
the client that ran `gotg play`, or else that `app` root, so `update self`
moves the client every rooted game runs (`lib/library.nix`, `gotgRoot`). A
Deck upgraded that way kept running the day-old picker, and a fix that had
shipped looked like one that did not work. On a machine where a full update
is too long for now, the two roots alone are `nix build gotg#gotg-ui -o
~/.local/state/gotg/picker` and `#gotg -o ~/.local/state/gotg/app`. The
picker now says so itself -- "Update available" at the top right when the
library is behind origin or those roots are not what it would build, and
Select runs `gotg update self` and restarts into the new picker
(`src/client/lib/updates.sh`, `gotg_ui/updates.py`, `restart.py`).

## Build / Run

```bash
nix build .#gotg --max-jobs 2 --cores 4        # the client
nix build .#gotg-ui --max-jobs 2 --cores 4     # the packaged picker
gotg-ui                                        # the picker, from the checkout
gotg play <id>                                 # a game; see README for the rest
gotg steam picker                              # the copy Steam launches -- rebuilt only by this
```

### Builds share this desktop

This is a workstation, not a build farm. `nix-daemon` runs with `cores = 0`,
and danstick (a flake input) is a Rust crate that recompiles whenever its pin
moves; two builds at once took all 24 cores and stopped the person typing.

- **One Nix build or check at a time.** Wait for it.
- **Always `--max-jobs 2 --cores 4`** (up to `--max-jobs 3`). `nice` or a
  `systemd-run` scope on the shell does not reach the daemon; these flags do.
- **`nice -n 19`** anything heavy outside Nix (pytest, ffmpeg).
- Under those caps no permission is needed, danstick rebuilds included.
- Work that does not need this machine's hardware belongs on the cluster
  (`node1-3`) or a remote builder when one exists.

### The server: importing, and shipping an importer or service change

```bash
gotg admin import --follow                       # run the importer now, not on Sunday
gotg admin import --follow --match "<regex>"     # only sources whose name matches; seconds, no sweep
gotg admin scan                                  # what the catalog gained
```

- **Run the importer with `gotg admin import`**, never a hand-written
  `kubectl create job`: it clones the CronJob, follows the log and prints
  what the run flagged and its summary (`src/client/lib/cmd-admin.sh`).
- **It runs the image the CronJob pins**, so a change under `src/gotg` is not
  on the server until its image is. Nothing here automates that part:

  ```bash
  nix build .#importer-image --max-jobs 2 --cores 4 -o result-image   # or proxy-image, web-image
  skopeo copy --dest-cert-dir /tmp/empty --dest-tls-verify=false \
    docker-archive:result-image docker://192.168.0.2:30500/gotg-importer:<version>-<rev>
  skopeo inspect --cert-dir /tmp/empty --tls-verify=false \
    docker://192.168.0.2:30500/gotg-importer:<version>-<rev> | jq -r .Digest
  ```

  then that digest goes on the `image:` line in `~/Documents/Kubernetes`
  (`config/GOTG/importer.yaml`; `api.yaml` for `gotg-proxy` and `gotg-web`),
  as a PR -- ArgoCD rolls out what merges.
- **A new catalog handler moves all three images**, built from one commit:
  the catalog refuses a handler it does not know (`contract.HANDLERS`). A
  change to how an existing handler is classified is the importer alone.
- Merging an `api.yaml` pin restarts `gotg-library` and `gotg-api`
  (`Recreate`), which cuts off downloads in flight.

## Test

```bash
PYTHONPATH=src/ui:src python -m pytest tests/service tests/indexer tests/ui -q   # unit, ~40s
PYTHONPATH=src/ui:src python -m pytest tests/ui/test_keys.py::test_name -q      # one test
nix build .#checks.x86_64-linux.python-tests --max-jobs 2 --cores 4              # same, in the sandbox
nix build .#checks.x86_64-linux.client-tests --max-jobs 2 --cores 4              # bats, whole suite
nix run .#test-controllers --max-jobs 2 --cores 4 -- -q                          # controller e2e, real devices
nix run .#test-controllers --max-jobs 2 --cores 4 -- -q -k "full_room"           # one e2e test
nix run .#controllers-cluster                                                    # the same suite on the cluster, a pod per node
nix run .#controllers-cluster -- -k "full_room"                                  # one e2e test there
```

- **`gotg qa <id>`** grades a game headless: boots, audio, video, controller,
  graphics, overlay. Where `/dev/uinput` does not exist (a container, a
  Scooter sandbox) it runs with no virtual pad, so controller and overlay are
  skipped. With no sound server it starts its own pulseaudio, and with no
  host GL it draws with nixpkgs' mesa (cage on pixman, llvmpipe). With no
  library configured, in a checkout that is logged in, it builds from a
  scratch library pinned to this tree, uncommitted changes included.
  In a Scooter sandbox the broker adds GOTG's read-only library token to every request
  for gotg.dcraw.net and gotg-files.dcraw.net (KubeServer
  `src/scooter/scooter.nix`), so the token typed at login is a placeholder:

  ```bash
  export GOTG_FILES_URL=https://gotg-files.dcraw.net   # not the VPN port the catalog names
  echo placeholder | nix run .#gotg -- login --server https://gotg.dcraw.net
  nix run .#gotg -- qa <id>
  ```
- The dev venv has **no pygame** on purpose: `tests/ui` tests models only,
  drawing is untested. The e2e brings its own python with pygame.
- `bats tests/client/*.bats` bare does not work (needs a built `share/gotg`);
  use the Nix check.
- `GOTG_E2E_REQUIRE=1` makes the e2e **fail** rather than skip on a machine
  that cannot run it. Set it anywhere the requirement is meant to be enforced.
- After changing what the e2e exercises (the picker, `danstick.sh`,
  `killswitch.sh`, `cmd-play.sh`, gotg-killswitch, gotg-pads, the danstick
  pin; `.github/scripts/e2e-paths.sh` traces the full list from tests/e2e):
  run the e2e. CI runs it on such a PR or push too when the image or its runner
  moved (`e2e-needed.sh`: a port's line in `nix/packages.nix` does not; status `e2e ok`), on the cluster's
  `gotg-cluster` runner once the repository variable `E2E_RUNNER` is
  `gotg-cluster` (until then `e2e ok` only warns: run it yourself); `E2E alarm`
  fails when development has had no green controller run in 24 h.
- **Never while the user is playing.** The fake pads are real devices, and
  a real daemon in seating mode seats them: one landed as player two in the
  user's game. The suite fails fast if the real socket
  (`$XDG_RUNTIME_DIR/danstick/danstick.sock`) exists; do not override that.
- **Prefer the cluster.** `nix run .#controllers-cluster` builds the image,
  pushes it if the registry lacks it, and runs the suite as an Indexed Job,
  one privileged pod per node, each taking a share balanced on
  `tests/e2e/durations.json` (`--durations` refreshes it). Strict xfails name
  the danstick request that fixes them.

## Lint & Typecheck

```bash
ruff check src/ui tests/ui tests/e2e                              # the picker (dev)
nix build .#checks.x86_64-linux.ruff --max-jobs 2 --cores 4        # src/gotg + tests: check AND format
nix build .#checks.x86_64-linux.shellcheck --max-jobs 2 --cores 4  # the client
nix build .#checks.x86_64-linux.rust --max-jobs 2 --cores 4        # rust/: test, clippy -D warnings, fmt
```

All must pass before a change is done. In a checkout, `cargo test` in `rust/`
needs SDL3 and libwayland on `PKG_CONFIG_PATH` and `GOTG_FONT` set to a TTF
(`nix shell nixpkgs#cargo nixpkgs#rustc nixpkgs#pkg-config nixpkgs#sdl3.dev
nixpkgs#wayland.dev`, then `PKG_CONFIG_PATH=$(nix eval --raw
nixpkgs#wayland.dev)/lib/pkgconfig:$(nix eval --raw nixpkgs#sdl3.dev)/lib/pkgconfig
GOTG_FONT=$(nix eval --raw nixpkgs#freefont_ttf)/share/fonts/truetype/FreeSansBold.ttf`). `ruff format` is enforced only on
`src/gotg`; the picker is `ruff check` (E, F, I, W, B, UP, line length 120).

## Code Style & Conventions

- **Comments: short, and only the why.** One to three lines above the thing
  that needs it, saying the non-obvious reason or the bug it guards against.
  Never what the code does, never the history of an edit, never a paragraph
  where a sentence will do. A file header is one or two lines. A story that
  needs more goes in the commit message or `docs/`, with a one-line pointer
  at most.
- **Models are pure and tested; drawing and sockets are not.** In the picker
  a screen's state is a frozen dataclass rebuilt from each event (`menu.Menu`,
  `filters.Filters`); in the overlay the decisions are plain Rust modules with
  no SDL (`rebind`, `seating`, `pairing`, `scene`) and `main.rs` is the loop.
  Put logic there, keep `app.py` and `main.rs` loops.
- **Immutable by default**: `dataclasses.replace`, never mutate a view.
- **Rust, Python and Nix** are this repo's languages (plus the bash client
  that predates the rule). No new C: native programs are crates in `rust/`,
  built through the flake with crane (`rust/default.nix`). `gotg-pads` and
  `gotg-killswitch` were C until 2026-09.
- `src/gotg` is **stdlib-only** — it faces the internet and holds every
  credential; that is its supply-chain posture. PyYAML is the indexer's
  optional extra, nothing else.
- The client is bash: `set -euo pipefail`, every tool overridable by env
  (`GOTG_DANSTICK`, `GOTG_KILLSWITCH_BIN`…) so tests can substitute a recorder.
- Commit subjects are sentences: `fix(overlay): a rebind that finishes early
  keeps what was bound`. Bodies explain the bug that was actually seen.
- Requests to danstick: a GitHub issue on dscrawford/danstick (danstick was
  padmap until 2026-09), saying what GOTG wants, what happens today and what
  would be enough. Reference it as `danstick#N` from code and config. The
  danstick PR that does the work closes it; bump the pin to use it. The files
  still in `docs/requests/` are older asks, kept until they are answered.

## Architecture

```
src/gotg/service     the proxy: credentials, saves store          (stdlib, pytest)
src/gotg/indexer     catalog builder; rules.yaml                  (pyyaml extra)
src/client/bin,lib   `gotg`: install/play/steam/controllers       (bash, bats)
src/client/env       one Nix environment per platform/game; mods/ per-game overrides
src/client/qa        the QA harness and its synthetic pad         (runs locally or in a sandbox)
rust/crates          gotg-pads (what SDL sees) and gotg-killswitch (the menu chord,
                     the overlay: joining, pairing, rebinding; pure models +
                     overlay/painter)                                  (cargo)
src/ui/gotg_ui       the picker: app.py loop; models in menu/filters/browser/nav;
                     the controller rule in clones/pads/keys/hush
src/ui/assets        controller and pad SVGs, embedded by gotg-killswitch
config/              controllers/*.yaml, theme, icon rules -- meant to be edited by people
nix/checks           every CI gate, one file each; nix/checks/default.nix lists them
tests/e2e            the controller requirement, against a real daemon (see Test)
docs/requests        older danstick asks; new ones are danstick issues
docs/controllers-usability.md   the controller plan and its decisions
```

The picker depends on the client the way a person does — through `gotg` —
never by importing it. The overlay runs beside both: the client starts it
beside every game, the picker beside itself (`beside.py`, `--overlay-only`).

## The controller requirement

One thing drives the picker: a controller danstick has published -- and the
keyboard is one of them. It used to be the fallback that always worked, which
was the hole the rule exists to close: a controller is a keyboard in hardware,
so "anything that types" meant pads nobody had assigned. The keyboard now
takes a seat like everything else (`keys.py`, danstick's `seat_keyboard`), and
until it has, **the only key heard anywhere is the space bar that asks for the
seat**. Nothing else drives
anything, not when danstick is missing, down, or too old. The mouse is still the
mouse: danstick has no seat for one, and it is the way out of a window whose
keyboard has not paired. `GOTG_ANY_PAD=1` is the only override, and it is
never set by anything.
A controller that is also a keyboard or mouse (a Steam Controller's lizard
mode, a Bluetooth Xbox pad's extra HID collections) is held with `EVIOCGRAB`
while the picker runs -- `hush.py` -- because SDL delivers a key, not the
device it came from. A controller is published by being held, from
wherever the picker or game is — never from a screen somebody had to find.

**Pairing is the overlay's, over whatever is on screen.** Nothing asks about
controllers before a game any more: `gotg-killswitch` is on danstick's socket
in every session -- beside the picker, over a game started from the picker,
from Steam or from a terminal -- and it keeps danstick's `seating` open
(`seating.rs`: on each connection, and again when a `state` says danstick
stopped listening with a seat free and no session open). A hold on any pad
takes a seat and the bar draws it filling, beside every seat already taken in
player order, so the newcomer can read off which player they are; a seat danstick has no buttons for
is walked over the game (`rebind.rs` `due`); L+R+Select held half a second -- the only chord, its Exit the only way
to stop a game from a pad -- brings the menu down for that player alone; on a
pad danstick has not seated, for that pad, drawn as itself in the first free
seat, where A seats it (`seat_pad`) (`menu.rs`). At the top, the seats as one
line of controller icons, whose order is the player number: on a seat, a
rebind (A), a move one seat over (L/R -- danstick's `move`), a controller taken
out of its seat (X -- `unseat`), its game port off or on (Y -- `port`, leased),
its Configure screen (Start -- `configure.rs`: every control of the game's
beside what that seat's pad has bound to it, from danstick's `bindings`; A, Y
and X walk, add to and reset one, a shoulder files them for this game alone,
`--attr`). Under them, tiles three to a row (`menu::tiles`), with a box saying
what the lit one does: Change bindings puts a cursor on the game's controller
drawn below (`hover.rs`) -- on the whole of it A walks every button of the
owner's pad again and X resets the walk; on one button A walks it alone
(danstick's `bind`), Y adds a second input (`bind` with `add`), X resets it
(`forget`, `forgetting.rs`). Try buttons gives the owner's presses to the
drawing until any one control is held a second. Then, as the game has them, a
save to load (`loading.rs`: the wrapper starts the game again on it as the
same process, so the danstick session and every seat survive), save-state
slots (`states.rs`: A saves, Y loads -- the emulator's own hotkey, pressed on a
uinput keyboard of the overlay's, `keyboard.rs`), a settings section each;
over a game the picker started, Back to GOTG; and Exit, which pushes the saves
on the way out -- and leaves GOTG too where Back is offered (`leaving.rs`,
`gotg_ui/leaving.py`). Back and Exit ask once more: A again does it. The
game's controller shows every seated player's presses, each the presser's own
icon in their colour beside the button's name and each stick a dot per player
in its ring (an N64's C buttons stay buttons). Walks are filed per console, or
per game for a port played as the generic pad (`--game`, `scope_for`). Nothing
in the menu is held: B closes it, or steps back out of what a tile opened.
While it is open danstick is asked to hold that pad back from
the game (`focus`). A pad that goes away (switched off, a flat battery) gives
up its seat: danstick keeps it for the pad's return, so the overlay asks for
it back on the `controller` `removed` event (`departures.rs`), and a menu
that pad opened closes. A game with nobody seated says "No controllers connected".
Every session — picker or game — starts with nobody seated; danstick's daemon
is started `--fresh --follow <pid>` and ends with the session. Seats survive a
launch because the daemon follows the picker's pid, and the picker waits on the
game as its child (`DANSTICK_FOLLOW`, kept only when it names an ancestor):
what somebody paired in the picker is what they play with, and still have when
they come back to it, and a daemon from another evening is still forgotten. Enforced
by `tests/e2e`; the picker's half of the rule is `clones.py` (match the GUID's
name-CRC, because SDL renames clones) and `keys.py`.

**UI controls are fixed; only the game's can be changed.** The picker and the
overlay are driven by each pad's own controls (its standard layout: d-pad or
left stick, A to confirm, B for back, the shoulders, L+R+Select for the menu),
and no walk, second input, reset or per-console
scope can move or remove one. A walk changes what the *game* hears, per console
or per game, and nothing else; there is no way to rebind or unbind a UI
control. danstick enforces it: with nothing being played the clone is the pad's
own controls, and `focus` (the menu) and `native` (the chords) never read a
walk. The one exception is a pad with no gamepad buttons of its own (an N64
adapter), which steers by its generic walk, and only one that binds A, B
and four directions. A walk thinner than that is never saved (a finish
hold before then keeps nothing) and a stored one is passed over as unwalked and
reported as `thin`, so the overlay walks that seat again over the game. This
came from the Deck on 2026-12-20: a three-button walk became the pad's whole
profile and the picker went dead but for the stick
(`docs/controllers-usability.md`, decision 6).

## Boundaries / Do Not Touch

- `flake.lock` — only via `nix flake lock --update-input <name>`; danstick's rev
  is also written in `flake.nix` and must match.
- `result*`, `.direnv/`, `__pycache__` — generated.
- `src/gotg/indexer/slugify.py`, `plan.py` — ported verbatim, kept diffable
  against upstream; excluded from `ruff format`.
- `node_modules/`, `.swarm/`, `ruvector.db`, `.claude-flow/` — tool litter,
  gitignored, never source.
- Secrets live in `~/.config/gotg/config.json` (0600); nothing in the tree.
- Never stop or reconfigure a danstick daemon you did not start; match it by
  pid from its `state` event, never by argv (that has killed a user's real
  daemon from a test before).

## Commits & PRs

- Conventional prefix, sentence subject: `feat(controllers): …`,
  `fix(dev): …`, `test(ui): …`, `chore(danstick): follow main at <rev>`.
- Work lands on `development`, the default branch: open PRs against it, or
  commit there. Its CI is the fast tier. `master` moves only by the
  development -> master promotion, whose full tier builds every environment
  (`docs/ci-flow.md`). Never open a PR into master. Commit only when asked.
- Promote early and often: once development's fast tier is green, open or
  merge "Promote development to master" (a merge commit) without waiting for
  the full tier, which is too slow to gate on until the binary cache is on.
  The full tier still runs on master's push; a failure there is fixed forward
  on development and promoted again.
- The Deck, the desktop, server images and the public install all follow
  master. `gotg library --branch development` is for trying something before
  it is promoted, not the normal setting.
- Every commit should leave the unit suites and ruff green; run the client
  check and the e2e when the change touches what they cover.

## Gotchas

- `checks.environments` builds every environment the flake has -- the
  Sunshine mods alone are gigabytes -- so build checks individually, and that
  one when an environment's shape changed. (`env-foreign-gl`, a helper read as
  a platform, no longer breaks evaluation.)
- SDL renames a danstick clone that mirrors a pad it knows (`Xbox 360
  Controller`), so device *names* cannot identify danstick's pads. The GUID's
  bytes 2–3 carry a CRC-16 of the real name; that is what `clones.py` reads.
- **Dolphin does not use that rename.** Under `danstick-rs exec` it lists a
  clone as `SDL/0/danstick Player N` (its CI log says so: `Added device:`),
  while gotg-pads reports the same clone as `Xbox 360 Controller` -- which is
  also the name of the raw pad danstick has grabbed. Binding Dolphin by
  gotg-pads' name bound player one to a dead device and nothing moved in
  Four Swords Adventures. danstick's own `emit` names Dolphin ports right, and
  the FSA mod names each GBA's pad the same way (`sdl:danstick Player N`), so
  SplitScreenWrapper needs to know nothing about danstick. To see what Dolphin sees, set `[Logs] CI = True` and
  `WriteToFile = True` in the environment's `Logger.ini`; the list lands in
  `data/dolphin-emu/Logs/dolphin.log`.
- Controllers are keyboards too, **on every screen that reads input**. The
  Steam Controller Puck is four keyboards and four mice in hardware until
  something sends lizard-off over hidraw; a Bluetooth Xbox pad has
  `Keyboard`/`Mouse`/`Consumer Control` nodes on the same `Uniq` as its
  joystick. A launch screen that did not hold them once took lizard mode's
  Enter (A pressed) as "start now". Anything with a keyboard shortcut runs
  `hush.Hush()` for its own lifetime, and danstick holds a seated pad's
  siblings itself. Over Bluetooth every device's `Phys` is the
  *adapter's* address (the phone's media keys share it with the pad), so
  siblings are matched by `Uniq`, never by `Phys`.
  The keyboard seat names the node(s) whose space bar took it (danstick's
  `keyboards`); one taken only by a seated pad's own nodes drives nothing
  (`keys.heard`, `hush.pads_own`). A Puck join once seated its lizard
  keyboard as player 2 and every press moved the picker twice (danstick#60).
- The picker spawns the client and waits (`launch.play_and_wait`), so a game
  can come back to it: the daemon follows the picker's pid, the client's
  `--follow` is that pid too (`danstick_follow_pid`), and the client leads a
  process group of its own so the overlay's group kill never reaches the
  picker. The overlay's Back/Exit/chord says which way out in `GOTG_LEAVE`.
  `gotg-ui --play` and `gotg play` from Steam or a terminal still exec.
- **Latency is a thing the tests measure.** `tests/e2e` times a press from
  the source's `write()` to the clone's `read()`: under a frame (16.7 ms),
  against 0.03 ms seen in practice. Seating open used to cost ~108 ms of it;
  danstick throttled that scan, which is what lets seating stay open over a
  game -- a pad switched on mid-level can take a seat.
- **How long pairing takes is ours to ask for.** `theme.timeouts.pair_hold`
  (1.5 s) is exported as `DANSTICK_HOLD_SECONDS` for the daemon, so danstick's
  own wizard takes the same length, and the overlay's `seating` sends it as
  `hold` (a `seating` with a different hold drops every hold in flight).
  danstick's default is 0.25 s, which claimed a seat for anybody picking a
  controller up. An older daemon ignores the field and keeps its quarter
  second, so the e2e measures the length through the daemon rather than
  trusting that it was sent.
- A clone's identity is `mirror` unless an environment's `padIdentity` says
  otherwise (`src/client/env/machinery/lib.nix` -> `pads.json` -> `danstick_identity`).
  Only the decompiled ports ask for `xbox360`, and `danstick.sh` refuses it for
  Ryujinx: every clone is one GUID under it and Ryujinx blanks the name CRC
  to make its device id. Applying it clears `DANSTICK_SKIP_DAEMON_CHECK`,
  because the picker's daemon was started mirrored and danstick only replaces
  a differently-identified daemon when it is asked.
- Emulator port bindings must be written *after* danstick has published
  (`danstick_launch_ready`), from its clones (`pads_seating` takes them by
  GUID). Written before, they name raw pads that `danstick-rs exec` then
  hides -- a seated controller, dead in the game. `gotg-pads` (SDL3) reports a clone's GUID
  exactly as danstick's `env.sh` does, even when SDL renames the clone.
- **SDL ignores a pad while its window lacks keyboard focus**, and a game
  started from the picker in Game Mode may never get it. Open Nectar 0.9.2
  opened every clone and heard no press, while `gotg qa` passed: cage always
  focuses its only window. `danstick_clear_steam_env` exports
  `SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1` on every route.
- With Steam running, a pad that appeared in the last ~second is grabbed by
  Steam and a hold on it reaches nobody; tests hold again, people do too.
- The picker Steam launches is a built copy — `gotg steam picker` refreshes
  it. `.envrc` auto-rebuilds only on `src/client` changes, never `src/ui`.
- **A stale profile is invisible from in here.** A three-day-old copy of a
  launch-time program once behaved as if a fix had never shipped, while every
  test in this repo passed — they all run the working tree. Guarded by the
  shell's `GOTG_BIN` and `.envrc`'s rev check.
- **danstick names controls the way SDL does** (`leftshoulder`,
  `leftstick_left`); a console's drawing may use its own letters (`L`,
  `C-Up`, `X-Axis/Lo`). `config/controllers/<name>.yaml` `anchors:` maps one to
  the other, and a control with no circle is still walked, just unlabelled.
- **"It feels laggy" was pacing, not Python.** `GOTG_UI_FPS=1 gotg-ui` prints,
  once a second, what a frame cost: `draw` (this program), `present` (SDL
  putting it on the panel), `idle` (the rest before the next frame), and the
  worst frame -- plus a line naming the renderer, driver and refresh rate. A
  real evening's trace: draw 1.4 ms, present 1.1 ms, 62 fps on a 165 Hz panel.
  A present that short is not waiting for the panel: pygame's plain window
  accepts `vsync=1` and ignores it, so `clock.tick(60)` timed the frames and
  they landed two and three refreshes apart. `display.py` presents through an
  SDL renderer (real vsync, linear scaling -- nearest at a 2.7x factor makes
  motion step unevenly on its own) and `pace.py` makes every frame the same
  whole number of refreshes (165 Hz -> every second one), drops to ten frames
  a second when nothing moves, and wakes on the first event. Images load with
  `display.image`, never `convert_alpha()`, which needs a display surface the
  renderer's window does not have. Cover art decodes on a worker
  (`decode.py`): ten covers in one frame was 13.5 ms.
- **The overlay over a game is the kill switch's painter.** `gotg-killswitch`
  (launched beside every game) watches the menu chord and danstick's socket;
  a bar comes down for a pad joining, and a panel for the menu (L + R +
  Select held 0.5 s) and for a rebind from it -- the game's controller drawn,
  the asked-for button ringed -- which has danstick walk that pad's
  buttons again (`map`, no session: only that pad is grabbed, its clone held
  back from the game). Drawing is a
  separate process -- `gotg-killswitch --paint`, fed ~100-byte frames over a
  non-blocking pipe -- because a display call that stalls (a round trip, a
  vsynced present, a connect) in the chord's own loop was a menu, and a
  way out, that did nothing. Three ways over a game: gamescope's `GAMESCOPE_EXTERNAL_OVERLAY`
  (one slot, shared with mangoapp), layer-shell's overlay layer (sway draws
  it above fullscreen) -- on sway over the game's window alone, the one
  in its `gotg-game-<pid>.scope` that is fullscreen, focused or largest
  (`placement.rs`, `sway.rs`; `nix/checks/overlay-placement.sh`), and an override-redirect X11 window (cage, which QA
  uses, has no layer-shell). `gotg qa <id> --overlay-at N` has a pad
  join (a stand-in danstick socket) and the virtual pad hold the menu chord, N
  seconds in, and grades the recording for the menu; headless sway and cage
  with `grim` check it locally without a window on anybody's screen.
- When the picker does something on a real machine the tests do not show:
  `GOTG_UI_TRACE=/tmp/gotg-trace.log gotg-ui`, ask the person to press the
  buttons in a numbered order, then read the file (one JSON object per
  line: pads opened and whether they are clones, every press and its
  verdict, danstick events and commands, keyboard nodes held). Two real bugs
  were found that way in one evening; neither reproduced with fake pads.
- The Deck answers `ssh -i ~/.ssh/deck_debug deck@192.168.0.80` from here
  (no password; the default key is refused; tailnet 100.80.53.67). It runs
  Nix as a daemon install -- `nix` is `/nix/var/nix/profiles/default/bin/nix`,
  not on a non-interactive PATH -- and a library under `~/.config/gotg`.
  Anything long goes in a
  `systemd-run --user` unit: a job backgrounded in an ssh session dies with it.
  `tests/ui/fixtures/input-devices-steam-deck.txt` and the `hidraw-steam-deck/`
  tree were captured against its real `/proc` and `/sys`.
- **A launch knows which machine it is on.** `src/client/env/machine.sh`,
  embedded in every environment's launcher, sets `GOTG_MACHINE` (`deck` when
  DMI says Jupiter/Galileo) and `GOTG_EXTERNAL_DISPLAY` (a DRM connector
  other than the panel is `connected`; a Deck's dock is a DP connector). A
  preLaunch with a machine default reads them -- Ryujinx on a Deck is
  handheld 720p unless a television is on, with the console's 4 GiB
  (`switch.nix`, `ryujinxDram`, the UltraCam profiles). Both are settable by
  hand, which is how a test or a person overrides the guess.
- **A Deck calls itself a Steam Controller.** Its built-in controls report
  `Vendor=28de Product=1205` under the name `Valve Software Steam
  Controller`, character for character what a Puck reports, so no name rule
  can draw it as a handheld. `config/icons.yaml` has an `ids:` table, tried
  before the names, and `gotg_ui/devices.py` resolves a seat's `node` to
  `vendor:product` -- through `/proc/bus/input/devices` for an evdev node and
  `/sys/class/hidraw/*/device/uevent` for the hidraw-only pads (a Deck and a
  Steam Controller have no joystick evdev node at all). With Steam Input
  running, the Deck's controls arrive instead as an anonymous
  `Microsoft X-Box 360 pad 0` (28de:11ff) with no phys or uniq -- there is
  nothing there to tell it from a real Xbox pad, and it draws as one.
- **What a game can open is in its launch log.** About 30 s in, `gotg play`
  reads `/proc/<game>/root/dev`, through umu's pressure-vessel too, and logs
  the clones it can open. It warns about Steam Input's pad (28de:11ff) and any
  hidraw that isn't exec's `/dev/null` cover (`danstick_view_of`). Listing
  `/dev/hidraw*` inside the game shows every name either way: check
  `stat -L -c %t:%T`, where `1:3` means covered. Under Steam a game used to
  get `SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD`, which lets 28de:11ff
  past any EXCEPT list. With clones published, `danstick_game_env` drops it,
  ignores 0x28de/0x11ff and sets `PROTON_DISABLE_HIDRAW=1`. `gotg steam
  add`/`sync` also turn Steam Input off per shortcut
  (`UseSteamControllerConfig "0"` in `localconfig.vdf`), except on a Deck.
  That stops Steam driving its pad, but the pad is still there.
