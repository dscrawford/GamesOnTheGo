# A game's builds: the star, Steam's chooser, uninstalling one

A game can have more than one build: the plain game, and each
`src/client/env/games/<platform>/<id>.<variant>.nix` (a mod, a port, a split
screen), plus `emulate` for a native port. GTA VI has darner,
pengvin and vodka-continued, Diddy Kong Racing has native and online, Sunshine
has bse and bsmso.

`<id>.json`'s `hidden_variants` lists builds kept only because another
build plays their save set: GTA VI's `larp`, whose environment owns
`env-xboxseries-world_grand_theft_auto_vi-larp` (the `savesOf` of Darner,
PengVIn and Vodka Continued). A hidden build is not in the picker, `gotg
builds`, Steam or `/ports`, is never a default or a star, and `gotg
star`/`steam add` refuse it. `gotg play <id> <variant>` still runs it, for
debugging.

## What a launch that names no build runs

`gotg play <id>` with no build (a terminal, the website's host) runs **the
star** if the game has one, else `<id>.json`'s `default_variant` when
`plain_runs` is false, else the plain game. It never asks.

`default_variant_by_gpu` picks by this machine's graphics card before
`default_variant` does: GTA VI's `{"amd": "pengvin"}` plays PengVIn on an AMD
card and Darner elsewhere. The card is `env/gpu.sh`'s (`nvidia`, `amd`, `intel`,
`unknown`; `GOTG_GPU_VENDOR` overrides). The picker and the chooser start on the
same build; `/ports` knows no card and keeps `default_variant`.

GTA VI's `vodka-continued` (Vodka Continued 1.1.5, `pkgs/vodka-continued`) is
never a default, only picked: upstream's `linux/run.sh` under the pinned
GE-Proton, `--console series-x`, the Legacy renderer (`run`; Native is
its `--native` command, with saves of its own). Settings are its F10 menu.
Controllers only, as Darner: `LARP_MNK=1` brings the keyboard and mouse back.
`vodka-continued-series-s` is the same build as a Series S (`--console series-s`),
for a card the Series X fills: 3977 MB of streamed textures and geometry, not
6236. Its settings, prefix and pipeline cache are its own, so its first launch
compiles again; the saves are the same larp ones.

A star is "don't ask again" for that game. It is per user and lives on the
service (`GET /stars`, `PUT/DELETE /stars/<platform>/<id>` with
`{"variant": "<name>"}`, `""` for the plain game). The client keeps a copy in
`~/.local/state/gotg/stars.json`, so a launch without the network still runs
the star, and changes made offline are sent later.

## The chooser: Steam's entry for the game

Only the game's own Steam entry asks. Its launcher runs `gotg play <id>
--ask`. With no star, two or more builds and a screen, `gotg-ui --choose
<platform>/<id>` replaces the client. It is the picker's game menu, opened
alone, with its controller rule: Mods:, "Don't ask again", Play and Cancel.
Mods: says which builds are installed (a root under
`~/.local/state/gotg/games/`) and which need building first, with the
download's size when the game's files are not here yet. Play runs `gotg play
<id> <build>` as the same pid, so danstick's session and every seat carry into
the game. With "Don't ask again" on, the build becomes the star, and the entry
boots it straight away from then on. With no screen, emulator arguments,
`--version` or a picker already open, `--ask` falls back to the star or the
default.

The picker never opens the chooser. It names a mod by its variant and the
plain game by no build, adding `--plain` only when a mod is starred. `--plain` names the plain build and skips the star. `plain` is only a label
(the chooser, the star, `gotg uninstall`): `gotg install`/`play` take no build
for the plain game, and the client has no variant called `plain`.

The star shows as ★ in the picker's Mods: row. **Y** on a build toggles it,
and taking the star off is the way back to being asked. The website also
shows ★ in Mods: and has "Don't ask again". From a terminal it is
`gotg star <id> <build|--plain>` / `gotg unstar <id>`.

## Steam

`gotg steam sync` keeps, for each installed game:

- **the game's own entry**, `play-<id>.sh`, named by its title, when it has two
  or more builds. It runs the star or asks (`--ask`). This is the entry that was always
  there, so its appid, artwork and playtime stay.
- **one entry per build here**, one per root: `play-<id>-<variant>.sh` named
  "Title (variant)", and the plain build as `play-<id>-plain.sh` named
  "Title (native)" or "Title (emulate)".

A game with one build has only that build's entry. An entry whose root is gone
is removed. Two entries never share a name (the appid follows the name): a
clash gets the build added in brackets.

## Uninstalling one build

`gotg uninstall <id> <variant|plain>` removes that build's root, with its
`.by` and `.spec`, its launcher and its Steam entry (queued while Steam runs),
and the star if it was the star. The game's files, its other builds and every
save stay. The picker offers "Uninstall <build> only" for a build that is here.

## For the overlay: switching builds in-game

- A launch exports `GOTG_GAME=<platform>/<id>` and `GOTG_BUILD=<variant>`
  (`""` for the plain game) into the game's environment.
- `gotg builds <platform>/<id> --json` lists the builds:

  ```json
  {"game": "xboxseries/world.grand_theft_auto_vi", "current": "darner", "star": null,
   "default": "darner",
   "builds": [{"variant": "darner", "label": "darner", "installed": true,
               "needs_download_bytes": null, "starred": false, "default": true}]}
  ```

  `current` is `GOTG_BUILD` when `GOTG_GAME` names this game, else null. A
  mod that no installed version can run is left out.
- Relaunching on another build is `gotg play <platform>/<id> <variant>`, or
  `plain`. To keep the seats, the relaunch has to happen as the same pid, the
  way the overlay's save loading restarts the game through the wrapper
  (`loading.rs`). That half belongs to the overlay card (9a56e7d9).
