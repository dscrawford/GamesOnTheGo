# Windows: games built by Nix, played without it

Status: the ares platforms' ares alternatives, Dolphin (GameCube, Wii), the
Harkinian ports (Ship of Harkinian, 2 Ship 2 Harkinian, BattleShip) and
Grand Theft Auto VI on vodka, as one exe per game.

Nix stays where it is. A Linux machine with Nix builds a game's **Windows
build** and pushes it to the server like a `.run`. A Windows user downloads
one file from the game's page and runs it. Nothing on the Linux path
changes: `nix run gotg#...`, the bash client, danstick and the overlay are
untouched, and **every Linux derivation keeps its drvPath**. The Windows side
rides in `passthru`, which is not part of a derivation, so this holds by
construction, and `checks.windowsFacet` tests it (a facet leaves drvPath alone).

```
nix build <library>#n64.usa.donkey_kong_64.ares.gotgWindows
  -> result/
       gotg-n64.usa.donkey_kong_64.ares.exe   gotg.exe + the game's spec (a trailer)
       tools/ares-148-1a2b3c4d.zip            each tool the spec names, by id
```

`gotg port push --windows <id> [variant]` pushes each tool the server lacks
(`HEAD`, then `PUT /ports/tools/<id>`), then the exe (`PUT /ports/<output>/win`).
A tool goes up once per version, not once per game, so a game's exe stays a
few MiB.

## On the Windows machine

```
%LOCALAPPDATA%\gotg\
  bin\gotg.exe                         the one gotg every game hands over to
  specs\<output>.json, <output>.build  each installed game's spec, and the sha256 of its exe
  tools\<name>-<version>-<hash>\       emulators, runtimes, helpers; shared, content-addressed
  games\<platform>\...                 the game, downloaded once (and games\<platform>\.gotg\<id>.json)
  env\<env name>\                      {state}: the emulator's settings and saves, per environment
  saves\                               gotg-saves' journal and archives
%APPDATA%\gotg\api.json                the token (the same format as Linux)
```

1. **The game's exe** (`gotg-<output>.exe`) runs from wherever it was saved,
   Downloads included. It files its spec under `specs\` (unless a newer build
   of that game is already there), installs `bin\gotg.exe` when missing or
   older, and hands over to it: `bin\gotg.exe play <output>`. When `bin\` cannot
   be written, it plays from where it is.
2. **Not signed in:** at a terminal it signs in first (`gotg login`, the
   device flow). Otherwise it says to run `gotg login`.
3. **Update check** (each launch; `--no-update` or `GOTG_NO_UPDATE=1` skips it;
   `gotg update` does it without playing). `GET /ports/<output>/win` names
   the sha256 of the current exe. If that differs from `specs\<output>.build`,
   the new exe is staged in `specs\.updates\`, verified, and its spec checked
   (same output, a `windows.version` this gotg reads). Its tools are fetched
   first; only then is its spec filed. A build that fails at any step leaves
   the installed one in place and playing. The dump, the tools already here,
   saves and `{state}` are never touched: a new build is a new spec, and its
   `config_files` seed only what is absent. Unreachable, or a refused token:
   a warning, and the installed build plays.
4. **Self-update.** When the new build's gotg differs from `bin\gotg.exe`,
   the new one is written as `gotg.exe.new` and asked `--version`. Then
   `gotg.exe` is renamed `gotg.exe.old` (Windows renames a running exe but
   will not overwrite one), `.new` takes its name and is asked again. Any
   failure puts the old one back. The running gotg then starts the new one
   with the same arguments (`GOTG_UPDATED=1`, so it does not check again),
   and the next start deletes `.old`. After an update, a quiet `gc` removes
   tools no installed spec names.
5. **Tools** (`tools::ensure`): each one the spec names, unless its
   directory is already complete (it has `.gotg-tool.json`). Made under
   `tools\.partial\<id>\` with a lock, then renamed into place, so a
   directory that exists is whole and an interrupted fetch is never half
   used.
6. **The game** (`download::ensure`), below.
7. Keys and firmware, saves sync, `config_files`, `actions`, first run, then
   the exe. While it runs, Ctrl+C and closing the console belong to the game.
   Afterwards the saves are pushed.

`gotg gc` removes every tool directory (one with a marker) that no installed
game's spec names. `gotg verify [<game>]` reads the game back against its
hashes and fetches what differs.

### The game, downloaded once

A dump can be ~200 GB (GTA VI: 127 files, 224 GB, no sha256 in the catalog,
size and mtime only), so the download is kept apart from every build:

- It lives in `games\<platform>\`, keyed by game id. `games\<platform>\.gotg\<id>.json`
  records each catalog member's key (its sha256, else `size-mtime`, the
  service's own ETag), each file's size and the sha256 hashed while it
  streamed in.
- **Installed** means the record names the same members as the spec's
  catalog row and every file is there at its size. Then there is no network
  and no hashing: a launch reads sizes only. A new build of the game names
  the same catalog row, so it fetches nothing.
- A member whose key changed, or a file that is gone or cut short, is fetched
  again, that file only. Bytes already staged in `games\.gotg-partial\` are
  resumed with `Range` and `If-Range` (the key), never restarted. A resumed
  file is hashed once it is complete; a mismatch is deleted and fetched again.
- `gotg verify` hashes every file against the catalog's sha256, else the
  recorded one.
- A game installed before records existed is adopted when every file is
  there at its size.
- Handlers: `single_file` and `no_intro_set` are a file; `wiiu_decrypted`,
  `xbox_series_dump` and `ps4_tree` are a tree under `games\<platform>\<id>\`.
  `scene_archive` is rar volumes: they are staged, their `.sfv` CRCs checked,
  and they are unpacked once with the spec's `unrar` tool (`x -idq -o+ -p- -ol-`).
  If the set holds one folder, gotg descends into it (as `unrarTree` does on
  Linux). A tree with a link in it is refused. The tree is renamed into place,
  and only then are the volumes removed, so an interrupted unpack starts again
  from staged volumes, not from a download.

## The contract

### In an environment: the `windows` facet

`machinery/lib.nix` takes one more argument, `windows`, describing the same
environment for Windows. Null (the default) means "no Windows build", and the
bundle builder refuses the game with `reason` (or a generic sentence).

```nix
windows = {
  # The emulator's Windows build: a derivation whose $out is the directory
  # it runs from (nix/windows/emulators/*.nix), and the exe in it. It ships
  # as the zip tool <toolName>-<version>-<sha256[:8]>.
  emulator = windowsEmulators.ares;
  exe = "ares.exe";                    # or "{tool:<name>}/x.exe" for another tool
  # More tools, after the emulator (vodka's runtimes; a game's unrar).
  tools = [
    { name = "unrar"; version = "7.1"; kind = "zip"; dir = unrarWindows; }
    { name = "runtimes"; version = "1"; kind = "script";
      exe = "powershell.exe"; args = [ "-File" "{tool:vodka}/get-runtimes.ps1" "-Destination" "{out}" ]; }
    { name = "play"; version = "1"; kind = "view"; from = [ "vodka" "runtimes" ]; }
  ];
  # Optional; each defaults to the Linux environment's own value, which is
  # right when the emulator takes the same command line on both.
  args = [ "{fullscreen}" "--setting" "Paths/Saves={state}/saves/" "{target}" ];
  fullscreenFlag = "--fullscreen";
  # Optional, empty by default. Same shapes and placeholders as on Linux.
  env = { };
  # Seeded under {state} when absent; their text is carried in the spec.
  configFiles = { "Ares/settings.bml" = ./ares-settings.bml; };
  # Every-launch edits, the data form of what a preLaunch does on Linux.
  actions = [ { ini = { file = "{state}/User/Config/Dolphin.ini"; section = "Core"; key = "SIMDisplay"; value = "False"; }; } ];
  # Optional: the directory the exe starts in (default "{state}"), for a
  # port whose data directory is its working directory.
  cwd = "{state}/data/soh";
  # Optional: arguments for a first run only (below).
  firstRun = {
    unlessExists = [ "{state}/data/soh/oot.o2r" "{state}/data/soh/oot-mq.o2r" ];
    stamp = { file = "{state}/data/soh/.gotg-archive-version"; value = "9.3.0"; };
    args = [ "{target}" ];
  };
};
# or, to say why there is none:
windows = { reason = "needs danstick's split-screen session, which is Linux only"; };
```

Tool kinds:

- `zip`: a directory built by Nix, shipped as a reproducible zip.
  bundle.nix fills in its `sha256` and `size`. It is fetched from
  `/ports/tools/<id>/file`, checked, and unpacked.
- `script`: made once by running `exe args` with `{out}` (its directory) and
  `{tool:<name>}` (an earlier tool) rendered. For an installer that fetches
  and verifies what may not be redistributed.
- `view`: earlier tools side by side in one directory. Files are hard-linked
  and directories junctioned (`mklink /J`, which needs no administrator). For
  a program that looks beside itself for what another tool holds.

A zip's id is `<name>-<version>-<sha256[:8]>`. A script's or view's id hashes
its recipe and the ids it uses, so changing either gives a new directory,
and the same inputs always give the same one.

Not carried: `preLaunch` (bash), `path`, `ownsSession`, the `pad*` fields
(Windows uses each emulator's own XInput/SDL support until gotg-pads builds
there), `recipes` (the importer's, server side).

**Inheritance fails safe.** A game file merges over its platform shallowly
(`env/default.nix`). It inherits the platform's facet only when the patch
changes nothing about *how the game starts*. A patch without a `windows` of
its own that sets any of `emulator`, `bin`, `args`, `preLaunch`, `env`,
`configFiles`, `path`, `isolate`, `ownsSession`, `nativePort` or
`fullscreenFlag` to a value other than the base's sets `windows = null`, with
a reason naming the field. A `base // { ... }` copy carries the base's facet,
and only what it changed counts.

### Placeholders, rendered by gotg.exe

| placeholder     | Windows value                                                       |
|-----------------|---------------------------------------------------------------------|
| `{target}`      | the downloaded game file (or directory, for a tree)                 |
| `{install}`     | the directory it was downloaded into                                |
| `{state}`       | `%LOCALAPPDATA%\gotg\env\<env name>` (`GOTG_ENV_STATE` overrides)   |
| `{saves}`       | `{state}` of `saves_of`'s environment, else `{state}`               |
| `{emulator}`    | the emulator's tool directory                                       |
| `{tool:<name>}` | that tool's directory                                               |
| `{fullscreen}`  | `fullscreenFlag` or no argument at all; whole-argument only         |

Paths are rendered with backslashes. Inside a longer argument a placeholder
is substituted as text (so `Paths/Saves={state}/saves/` stays one argument,
trailing separator kept). `{fullscreen}` is on unless `GOTG_FULLSCREEN=0` or
`--windowed`; there is no "terminal means desk" test on Windows.

### In the exe: the spec

A game's exe is gotg.exe, then the spec's bytes, their length (u64,
little-endian), and `GOTGSPEC`. Windows ignores bytes after a PE image. The
server takes a `win` upload only with that trailer, a spec for the output it
is pushed as, and `windows.version` 2. The spec is the library spec, unchanged
(`version`, `server`, `files_urls`, `attr`, `variant`, `game`), minus `env`
(a store path), plus `output` and:

```json
"windows": {
  "version": 2,
  "name": "env-n64",
  "title": "...",                      // optional
  "exe": "{emulator}/ares.exe",
  "emulator": "ares",
  "tools": [{"name": "ares", "version": "148", "kind": "zip", "sha256": "...", "size": 65000000}],
  "args": ["{fullscreen}", "--setting", "Paths/Saves={state}/saves/", "{target}"],
  "fullscreen_flag": "--fullscreen",
  "env": {},
  "config_files": { "Ares/settings.bml": "<the file's text>" },
  "actions": [],
  "cwd": "{state}",
  "first_run": null,
  "saves": ["saves/**"], "settings": [], "excludes": ["saves/*.bs[0-9]"], "states": { ... },
  "saves_of": null,
  "saves_dirs": ["saves"],
  "keys": null, "firmware": null,
  "native_port": false,
  "game_version_min": null, "game_version_max": null
}
```

`saves`, `settings`, `excludes`, `states` and `saves_of` are exactly the Linux
`saves.json` fields, so saves move between a Linux and a Windows machine
(their emulators must agree on the format; ares and Dolphin memory saves
do). A set where only `settings` match is not pushed, as on Linux.

### Working directory and first run

`cwd` is rendered and created if absent, and the exe starts there; absent
it is `{state}`. `first_run` is null or `{unless_exists, stamp, args}`:

1. If `stamp` is not null and `stamp.file` does not hold exactly
   `stamp.value`, delete every `unless_exists` path (an archive made by
   another version of the port; the Linux preLaunch's stamp).
2. If none of `unless_exists` exists, write `stamp.value` to `stamp.file`
   (when `stamp` is set) and start the exe with `first_run.args` instead of
   `args`. Otherwise start it with `args`.

For a port that must be handed its ROM once and never again: passing it
every launch makes Ship of Harkinian ask "Confirm Re-extract" and
2 Ship 2 Harkinian extract again.

### Unpack

`unpack` is null or `{"target": "<glob>"}`. When set and the game's
download is a `.zip`, gotg.exe unpacks the members whose file name matches
the glob (`*`, `?`, case-insensitive; paths inside the zip are dropped)
into a directory beside it named for the zip, and `{target}` is the first
match. Any other download is placed as it is. This is the Windows half of
the Linux client's `unzip` override (`data/overrides.json`).

### Actions

Each is an object with one key. gotg.exe applies them in order on every
launch, after seeding config files.

- `ini`: `{file, section, key, value}`; set a key, creating the section and
  file as needed (Dolphin's `gotg_ini_set`). `key = value` with spaces.
- `mkdir`: `{path}`.
- `copy`: `{from, to, once}`. `once`: only when `to` does not exist. A
  relative `from` is under `{state}`; `{target}` is an `{install}` path.

A relative `file`, `path` or `to` is under `{state}`. An unknown action is an
error, not a skip: a launch never half-applies.

### The website's zip: `download`

A facet may also say what a plain download of the game carries:

```nix
windows = {
  emulator = helpers.windowsEmulators.darner;
  exe = "darner.exe";
  env = { inherit (linuxEnv) DARNER_UPSCALER DARNER_UPSCALER_SCALE; };
  download = { name = "Darner"; script = "Start Darner.cmd"; };
};
```

`nix/windows/runtimes.nix` turns every such facet into
`<platform>/<id>/<variant>/{runtime.json,files/}`: the emulator's Windows
files, flat, and a `.cmd` that sets `env` and runs `exe` with `args`, with
`{target}` and `{install}` as the script's own folder. Any other placeholder
fails the build, as does a value `cmd.exe` would rewrite (`%`, `!`, `"`). The
tree ships in the service images (`GOTG_RUNTIMES_DIR`, set by
`nix/gotg-proxy.nix`), so the exe is pinned by its package's hash.
`GET /games/<platform>/<id>?variant=<v>` streams the game's zip with those
files in the game's folder, and `/ports/<platform>/<id>` lists them under `runtimes`.
The page's Download follows the Mods choice.

The two are separate ways to get the same thing. The zip is the game and the
mod, unpacked and started by hand: no sign-in, no saves sync, no updates.
gotg.exe (above) manages all of those, from the same facet.


### gotg.exe, as built (rust/windows/crates/gotg-launch)

- `gotg login [--server URL] [--token | --claim URL]`: the server defaults to
  the spec's (the game exe's own, run as `gotg-<output>.exe login`). At a
  terminal it is the device flow (`/auth/device`), falling back to a pasted
  token; `--token`, or a token on a pipe, is the typed-token login. Checked
  against the service before api.json is written.
- `gotg play <game> [--windowed] [--dry-run] [--no-update] [-- ARGS...]`, or a
  bare `gotg` with one game installed (or `--spec PATH`, which never updates):
  `--dry-run` prints `cwd:`, `env:` and `run:` and changes nothing.
- `gotg update [<game>]`, `gotg verify [<game>]`, `gotg gc`, `gotg --version`.
- `gotg saves list | check | push [--force] | pull | restore <id> | keep here|remote`.
  Before the game, `sync(Both)`. A conflict stops the launch and names
  `gotg saves keep here|remote`. Not signed in, an unreachable service or a
  refused token is a warning, and the game starts. After the game, a push;
  if it fails, that is a warning and the game's exit code stands.
- `GOTG_ENV_STATE` is `{state}` itself. `GOTG_GAMES`, `GOTG_TOOLS`,
  `GOTG_CONFIG_DIR`, `GOTG_API_FILE`, `GOTG_LOCAL_DIR` (the
  %LOCALAPPDATA%\gotg half), `GOTG_FILES_URL`, `GOTG_FIRMWARE_DIR`,
  `GOTG_NO_UPDATE=1`, `GOTG_PROGRESS_LINES=1` and `GOTG_NO_BROWSER` do what
  their names say. Off Windows (tests), the defaults are
  `$XDG_CONFIG_HOME/gotg` and `$XDG_DATA_HOME/gotg-launch`.

### Tests

- `cargo test` (unit tests): spec checks, tool ids, records, SFV, the
  trailer, rendering.
- `tests/service.rs`, against the real service (`checks.windowsLauncher`
  sets `GOTG_TEST_PROXY`):
  - a game's exe from a Downloads folder installs gotg and plays;
  - offline, the installed build plays;
  - an update keeps the dump, the tools, saves and settings (by inode and mtime);
  - a new build with the same dump downloads nothing;
  - self-update, and a broken gotg is never put in place;
  - an interrupted update leaves the old build working;
  - two games share a tool; a bump adds one directory; gc removes only the
    unreferenced one;
  - the xbox_series_dump tree, and rar volumes (SFV, unpacked once);
  - saves between two machines.
- `checks.windowsLauncher` and `checks.windowsBundle` run the same flow under
  Wine, the latter with the real ares on Xvfb.
- `.github/workflows/windows.yml` runs them on real Windows.

## Where the pieces live

| piece                         | path                                    |
|-------------------------------|-----------------------------------------|
| the facet, its JSON           | `src/client/env/machinery/lib.nix`      |
| inheritance rule              | `src/client/env/default.nix`            |
| Windows emulator packages     | `nix/windows/emulators/<emu>.nix`       |
| the build: exe and tool zips  | `nix/windows/bundle.nix`, `seal.py`     |
| launcher                      | `rust/windows/crates/gotg-launch`       |
| save sync                     | `rust/windows/crates/gotg-saves`        |
| cross build of the launcher   | `rust/windows/gotg-launch.nix`          |
| server/web: `win` and tools   | `src/gotg/ports.py`, `routes_ports.py`  |
| drvPath guard, inheritance    | `nix/checks/windows-facet.nix`          |
| platforms that must have one  | `nix/checks/windows-platforms.nix`      |

## ares

The official release (`nix/windows/emulators/ares.nix`, flake package
`windows-ares`), the same version as nixpkgs' `ares`. Left alone it reads
`settings.bml` beside `ares.exe`, else `%LOCALAPPDATA%\ares\`, else
`%PROGRAMDATA%\ares\`, and otherwise creates it beside `ares.exe`; the
facet passes `--settings-file {state}/settings.bml` so an installed ares'
settings are never picked up and each environment has its own, and
`Paths/Home={state}/Systems/` so its `<System>.sys` directories stay out of
its tool directory. No seed files. ares still writes `hiro\windows.bml`
(window geometry) beside the exe, so that one file in the shared tool
directory is shared by every ares game. It is harmless.

## Ship of Harkinian, 2 Ship 2 Harkinian, BattleShip

The ports' official Windows releases (`nix/windows/emulators/shipwright.nix`,
`2ship.nix`, `battleship.nix`; `windows-shipwright`, `windows-2ship`,
`windows-battleship`), the same versions the Linux environments run
(9.3.3, 5.0.1, 1.6). The facet is `harkinianWindows` in
`env/emulators/harkinian.nix`, set by `harkinianPort`'s `windowsPort`.

- **Where they keep things.** All three releases are portable builds
  (no `NON_PORTABLE` in their release workflows), so libultraship's
  `Context::GetAppDirectoryPath` returns `"."`, the working directory:
  `SHIP_HOME` is read only on Linux and macOS, and `SDL_GetPrefPath` only
  under `NON_PORTABLE`. Archives (`oot.o2r`, `mm.o2r`, `BattleShip.o2r`),
  settings, saves, logs and `mods/` all land in the working directory;
  `soh.o2r`, `assets/` and BattleShip's `torch.exe`/`config.yml` are read
  from beside the exe. So `cwd` is `{state}/data/<appName>`, where
  `XDG_DATA_HOME={state}/data` puts them on Linux, and a path under {state}
  means the same file on both. Seen under Wine: each wrote its settings
  file (and BattleShip `logs/`) into the working directory. BattleShip
  alone also opens an empty `%APPDATA%\BattleShip\ssb64.log` before its
  context exists.
- **Settings.** The seed `config_files` entry is the file a first Linux
  launch writes (`lusSettings`: pad menu navigation, windowed full screen,
  matched refresh rate, 4x MSAA, full screen on); it is only written when
  absent, so one pulled with the saves wins. No per-launch edit, so
  `--windowed` is not heard; F11 is the ports' own toggle.
- **The ROM.** Ship of Harkinian and 2 Ship 2 Harkinian extract their
  archive from a ROM given as an argument (`first_run`); with no archive
  and no argument they ask, and with both Ship of Harkinian asks
  "Confirm Re-extract". Ship of Harkinian then asks "All files have been
  processed. Run SoH?" once (the question pkgs/shipwright patches out on
  Linux; here it is the official build). BattleShip extracts by itself,
  silently, from `baserom.us.z64` in its data directory, so a `copy`
  action puts the ROM there once.
- Not a `run` action: Ship of Harkinian has no extract-only mode, so
  running it for the extraction would start the game, then start it again.
- The official builds refuse a few places: Ship of Harkinian and 2 Ship
  stop if their exe is under `%TEMP%` or a path containing `OneDrive`; the
  tool store in `%LOCALAPPDATA%` is neither.
- **Saves.** The globs are the Linux ones, so a save made on either system
  lands at the same path under {state}: Ship of Harkinian's `Save/**`
  (SaveManager.cpp writes `Save/file<n>.sav`), BattleShip's
  `ssb64_save.bin` (port_save.cpp), 2 Ship's `saves/**`, each with its
  settings file. Before this work every port used 2 Ship's `saves/**`, so
  Ship of Harkinian and BattleShip carried their settings and no save, on
  Linux too; `harkinianPort { saveGlobs }` fixed it for both systems.
- Split-screen variants (2p/3p/4p) have no facet.

## vodka (Grand Theft Auto VI)

`xboxseries.world.grand_theft_auto_vi.vodka.gotgWindows`. vodka runs
natively on Windows, with no Proton and no Wine. The facet is in the game's
own file (`env/games/xboxseries/world.grand_theft_auto_vi.vodka.nix`). The
Linux environment, and its drvPath, are unchanged.

- **Tools.** `vodka` is the release zip's `vodka.exe`, `vodka-launcher.exe`,
  `shader-replace\` and `scripts\` (`nix/windows/emulators/vodka.nix`, the
  same zip as `pkgs/vodka`). `vodka-runtimes` runs vodka's own
  `get-runtimes.ps1 -Destination {out} -Components D3D12,DLSS,Streamline,MFG,FSR,SDL3`
  once: the runtimes may not be redistributed, and the script pins their
  SHA-256s and checks Authenticode. `vodka-play` is a view of the two,
  because vodka.exe loads the Agility SDK from `.\D3D12\` beside itself.
  `unrar` is there for a dump that arrives as rar volumes. GTA VI's catalog
  row is `xbox_series_dump`, a tree of 127 files, so it is not used today.
- **Command line.** `vodka.exe run {target}\game\game_scarlett_master.exe --execute --console series-s`
  (the README's form). On Linux, run.sh forms it.
- **Kept from Linux:** the upscaler (DLSS), 3440x1440, 60 fps, 2x frame
  generation, reflex boost, texture detail "2 levels down".
- **Frame generation: DLSS FG**, through vodka's built-in MFG-Unlocker
  (`LARP_MFG_UNLOCKER`, `LARP_STREAMLINE_DIR`), as the README recommends on
  Windows. Linux uses FSR FG only because DLSS FG's NGX init fails under Wine.
  `LARP_FSR_PATH` points at the runtimes' `fsr\` rather than larp's.
- **GPU-hang mitigations kept:** `LARP_ASYNC_COMPUTE=0` (vodka #165,
  illegal barriers on compute lists: vodka's own bug, not Wine's), the four
  a nine-hour session ran clean with (`ONE_QUEUE=1`,
  `COALESCE_LIST_BARRIERS=0`, `TRANSITION_RUNS=0`, `PROMOTE_BINDINGS=0`),
  `CARD_WAIT_BOUND_S=120` and `D3D12_DRED=1`. Each one changes what vodka
  records into command lists, whatever the OS, so none of them is known to
  be Wine's. The play test can drop them one at a time.
- **Dropped:** `LARP_TITLE_WATCHDOG=lock-retry` (a Proton diagnostic),
  `VKD3D_CONFIG` (vkd3d-proton), `WINE_AUDIO_DRIVER`, `WINEALSA_SPATIAL`,
  `WINEPREFIX`, `LARP_HOME`, `LARP_LINUX_DATA`/`LARP_LINUX_CACHE` (their
  Windows names are `LARP_DATA_DIR`/`LARP_CACHE_DIR`), and the FSR borrowed
  from larp.
- **Saves.** `saves_of` is the larp environment, as on Linux, and
  `LARP_DATA_DIR={saves}/larp/data`. So `larp/data/*/saves/**`,
  `larp/data/settings.ini` and `larp/data/larp/bindings.ini` are the same
  files on both systems.

## Not yet

Switch and Wii U (Ryubing, Cemu), the recompiled ports, sm64coopdx, Melee
PC, split-screen variants, an installer, gotg-pads and the kill switch on
Windows.
