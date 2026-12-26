# Portable builds: native ports from the web app

A game's library output -- a native port such as Ship of Harkinian or
Rekongpiled, a variant such as `.rando` or `.2p`, or any game on its
emulator -- can be built as **one file that runs on Linux without Nix**,
pushed to the server, and downloaded from the game's page in the web app.

```bash
gotg port push usa.donkey_kong_64            # on a machine with Nix and a library
gotg port push usa.super_mario_64 pc         # a variant
gotg port list                               # what this account has pushed
gotg port pull usa.donkey_kong_64            # or: the web app's Download
gotg port rm usa.donkey_kong_64
```

On the machine without Nix:

```bash
chmod +x gotg-n64.usa.donkey_kong_64.run
./gotg-n64.usa.donkey_kong_64.run login      # once per machine: the server's token
./gotg-n64.usa.donkey_kong_64.run            # the game
```

## The file

`nix build <library>#<output>.gotgPortable` (nix/portable.nix): a shell
header, an uncompressed tar of two static tools (`nix-user-chroot`, `zstd`)
and the output's closure as a tar.zst. The first run unpacks it under
`~/.cache/gotg/portable/<output>-<hash>/` (`GOTG_PORTABLE_DIR` moves it) and
removes an older unpacked build of the same output; every run starts the game
with that directory mounted at `/nix` in a user namespace, so the store paths
are the ones it was built with and nothing is relinked. The host needs
unprivileged user namespaces (SteamOS, Arch, Fedora and Ubuntu have them).

What the game launches is the same `gotg launch --spec` a `nix run` launches:
it downloads the ROM from the server, keeps saves in step, starts the overlay.
So the file holds no game data; it needs `login` for the ROM. The mesa a
machine without `/run/opengl-driver` loads (src/client/env/foreign-gl.nix) is
in the closure, since there is no Nix there to fetch it. That costs most of a
gigabyte, and is why a portable build is far bigger than the port itself.

sm64coopdx (`n64.usa.super_mario_64.pc*`) still compiles against the ROM on
its first launch, on the machine that runs it: its toolchain is in the file.

## The store

`src/gotg/ports.py`, enabled by `GOTG_PORTS_DIR`. Per user, like the saves:
an uploaded file is a program, and one person's upload is never another's
download. The newest build of each output is kept and nothing else.
`GOTG_PORTS_MAX_BYTES` caps one (default 8 GiB). A build is the only body the
service streams to disk rather than reading into memory; a body cut short, or
one that does not match its `X-Gotg-Sha256`, leaves nothing behind.

| Route | |
|---|---|
| `GET /ports` | `{ports: [record]}`, this user's builds |
| `GET /ports/<platform>/<id>` | `{available: [{output, variant, description, build: record\|null}], plain_runs, default_variant}`: the last two from `games/<platform>/<id>.json`, for a game whose plain build does not run (GTA VI) |
| `GET /ports/<output>` | one record: `{output, sha256, size, device, written_at}` |
| `GET /ports/<output>/file` | the bytes; Range and ETag, like `/games` |
| `PUT /ports/<output>` | push one; `Content-Length` required, `X-Gotg-Sha256`, `X-Gotg-Device` |
| `DELETE /ports/<output>` | drop it |

What a game *can* be built as comes from the environment files
(`src/client/env/games`, `GOTG_ENV_GAMES_DIR`; the package sets it): the
game's own file is the default output and adds `emulate`, and each
`<id>.<variant>.nix` is a variant. The description is the file's header
comment, to its first sentence.

## Upstream pins (checked 2026-12-20)

Every decomp, recomp and native port the environments run, against its
upstream's latest release. Saves live in the GOTG saves store, so a release
that moves or changes a save is a migration, not a bump.

| Port | Game id | Pinned | Latest upstream | Verdict |
|---|---|---|---|---|
| sm64coopdx | `usa.super_mario_64` (`native`, `native-2p/3p/4p`; files `pc*`) | v1.5.1 | v1.5.1 (2026-06-01) | Current |
| Donkey Kong 64: Recompiled | `usa.donkey_kong_64` | 1.0.3 | v1.0.3 (2026-09-30) | Current |
| ↳ Tag Anywhere mod | `usa.donkey_kong_64` | v1.0.3 | v1.0.3 | Current |
| ↳ Fixed Beaver Bother mod | `usa.donkey_kong_64` | 1.0.1 | 1.0.1 | Current |
| Snowboard Kids 2: Recompiled | `usa.snowboard_kids_2` | 2.0.2 | v2.0.2 (2026-10-17) | Current |
| Mario Party Trinity: Recompiled | `usa.mario_party_trinity` (composite of MP1/2/3) | 0.2.0 | v0.2.0 (2026-12-25) | Current |
| 2 Ship 2 Harkinian (nixpkgs `_2ship2harkinian`) | `usa.legend_of_zelda_majoras_mask` (+`rando`) | 5.0.1 | 5.0.1 (2026-08-25) | Current; nixpkgs is on it |
| Ship of Harkinian | `usa.legend_of_zelda_ocarina_of_time_rev2` (+`rando`, `2p/3p/4p`), `…_master_quest` | 9.3.0 | 9.3.3 (2026-12-19) | Bumped, #169 |
| Anchor server (no releases) | OoT `2p/3p/4p` | bf7b43c (2026-08-19) | 5597190 (2026-11-15) | Bumped with SoH, #169 |
| PaperBoat | `usa.paper_mario` (`paperboat`) | 1.0.3 | 1.0.3 (2026-10-11) | Current |
| BattleShip | `usa.super_smash_bros` | v1.6 | v1.6 (2026-08-12) | Current |
| Smash Remix | `usa.super_smash_bros` (`remix`) | 2.0.1 | 2.0.1 (2026-03-08) | Current |
| melee-pc | `usa.super_smash_bros_melee_rev2` | 0.2.2-beta | v0.4.2 (2026-10-21) | Bumped, #166 |
| Open Nectar | `usa.pikmin_rev1` | 0.9.2 | 1.4 (2026-11-30) | Bumped, #165 |
| ACGC-PC-Port, now Nookery | `usa.animal_crossing` | 0.9.3-playtest | v1.0.0 (2026-11-02) | **Not bumped**: a rewrite, see below |
| pokeemerald-rogue | `world.pokemon_emerald_version` (`rogue`) | EX-v2.1 | EX-v2.1 (2026-05-17) | Current |
| SafeHouse (Sly 1 on ProjectCane) | `usa.sly_cooper_and_the_thievius_raccoonus`, `usa.sly_2_band_of_thieves`, `usa.sly_3_honor_among_thieves` (`pc`) | 0.5.469 | v0.5.469 (2026-12-24) | Current; new |
| Orpheus (Persona 3 FES) | `usa.shin_megami_tensei_persona_3_fes` (`pc`) | 0.3.11 | v0.3.11 (2026-12-26) | Current; new; early upstream (story not played end to end) |
| Mario Party 3 Combination | — | — | v0.4.8 | In flight on #159, not touched here |
| vodka, larp (GTA VI) | `world.grand_theft_auto_vi` | 0.8.1, 1.3.1 | — | Open Source Support board's |

What changed upstream for the ones that moved:

- **Ship of Harkinian 9.3.0 → 9.3.3.** Patch releases: crash fixes (fairy spawn, custom ocarina buttons, Bombchu starting items, King Zora 1.0), rando logic fixes, MQ ROMs padded to 64 MB now extract, and Anchor fixes (Giant's Knife was sent as Biggoron's Sword). 9.3.2 fixes a 9.3.0 regression that made older saves unreadable, which is the reason not to stay on 9.3.0. No save or archive (`oot.o2r`) format change. The package now takes libultraship's imgui and StormLib patches from its own source rather than from nixpkgs' older shipwright (the two are byte-identical).
- **Anchor**: one commit, which removes `stats.json` and the stats bookkeeping. The protocol is unchanged.
- **melee-pc 0.2.2-beta → 0.4.2**: Pikachu Thunder segfault, Pokémon Stadium transformations, the Adventure Mushroom Kingdom crash, garbled menu text. SDL3 is now upstream's patched shared library in `lib/`, which the package installs. `.gci` cards and `launcher.cfg` are unchanged.
- **Open Nectar 0.9.2 → 1.4**: Pikmin 1 fixes (GameCube stick dead zone and throws, cutscene skips, No Day Limit, stuck-save repair, and no longer erasing a Pikmin 2 save on the same card) and a lighter renderer. Saves, settings and extracted assets carry over. 1.x also ships Pikmin 2 (`pikmin2_pc`, `pikmin2_pc-usa`). That could be a game of its own, but this bump doesn't install it.

### Animal Crossing: why 1.0 (Nookery) is a card of its own

1.0.0 moved the port to the Aurora backend, the same stack melee-pc uses, and renamed it Nookery. For us it is a different program:

- **Native Linux x86-64 AppImage** instead of a 32-bit Windows build. The Wine prefix and the i686 mesa/glvnd stack in `usa.animal_crossing.nix` go away.
- **Vulkan, not OpenGL**: desktop GL support was removed.
- **Reads RVZ directly**, so the first-run `dolphin-tool` conversion to a 1.4 GB ISO goes away.
- **Saves move.** Upstream says to install 1.0 in a new folder and move the saves over. Its data directory is now chosen in its UI, and `keybindings.ini` gives way to a rebind menu. Our `saves = [ "acgc/save/**" "acgc/keybindings.ini" ]` needs a migration that copies `acgc/save` into the new data directory on first run, and new save globs. Port-to-port saves are compatible; 1.0 also fixes endianness bugs in saves imported from Dolphin.
- Model viewer and MSAA are gone. The 0.9.3 backend lives on in upstream's `legacy-v0.9.3` branch.

Needs: a `pkgs/nookery` (AppImage, patched like melee-pc), a new environment, the save migration, and QA on a Deck.

### SafeHouse (Sly 1-3): what it is trusted with

A prebuilt, unlicensed binary from one GitHub account (FridiNaTor1/SafeHouse),
run natively. `isolate = true` is not a sandbox: it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME` into the game's state. The game runs as you,
with network, your whole home, the GPU, audio and input devices.

Checked in v0.5.469, statically: no game binary or `cane-extractor` imports
`socket`/`connect`/`getaddrinfo`, and none `dlopen`s a network library. They
`execv` only themselves (a renderer fallback). Only the launcher updates itself
from GitHub, and it is never run here. A bump should re-check this.

### Orpheus (Persona 3 FES): what it is trusted with

**Upstream calls it early.** Large parts of the game have been played, but
not the story from start to finish; expect crashes where nobody has been yet,
and save often. Nothing here has run it with the disc either.

A prebuilt binary from one GitHub account (Raikaru/Orpheus), built by upstream
(clang 19 on Debian 13, from the commit `VERSION.txt` names; SDL3 and an
LGPL-only FFmpeg ship beside it). The zip's sha256 matches upstream's
`SHA256SUMS.txt`. Licence: MIT for Orpheus's own code and what it took from
Izanagi; the code reconstructed from the retail game is licensed by nobody
(`LicenseRef-reconstructed`), so the package is `unfree`. Run natively:
`isolate = true` is not a sandbox, it moves only `XDG_CONFIG_HOME`/
`XDG_DATA_HOME`. The game runs as you, with network, your whole home, the
GPU, audio and input devices.

Checked in v0.3.11, statically: `p3pc` needs SDL3, FFmpeg, libm and libc and
imports no `socket`/`connect`/`getaddrinfo`/`dlopen`; it `execv`s only itself
(a restart). Its one network path is
an update *notice* (no download): it `posix_spawnp`s the system's `curl` for
`api.github.com/repos/Raikaru/Orpheus/releases/latest`, opt-in and off by
default; the environment also sets `P4PC_UPDATE_CHECK=0` and `RECOMPLAUNCHER=1`,
under which upstream starts no request at all, not even from the Config
screen. The mod tool (`orpheus-mods`) and the Reloaded-II/Aemulus paths are
not used; `orpheus-mods` is not installed. A bump should re-check this.

It reads a plain ISO on every run, not a CHD. So the first launch reads the
CHD's own mode (`chdman info`) and extracts it into `{state}/assets/disc.iso`:
a DVD with `extractdvd`, a CD with `extractcd` (its raw sectors cut to
2048-byte ones). It then checks that `SLUS_216.21` is in the image's root, and
keeps the ISO for every later launch.

First run (not timed or measured here: no QA run yet): one extraction of
4.6 GB. Expect a few minutes (an estimate) before the game window appears.

Disk use:
- **The ISO stays beside the CHD for good: 4.6 GB** (upstream's figure,
  4,594,302,976 bytes; not measured here).
- The CHD the install keeps comes on top of that. The download is a 2.64 GB 7z.

Only the USA disc (SLUS-21621) works; upstream supports no other. Its data
folder is `{state}/user` (`RECOMPLAUNCHER_DATA`): `orpheus.ini`, the memory
card in `save/`, logs, the 9 MB ELF it copies off the disc and its shader
cache, all outside the derived tree.

The launch sets `P4PC_PRESENT=blit` and `P4PC_PRESENT_FIT=4:3`, so the
picture scales to whatever size the window is given (cage in `gotg qa`,
gamescope on the Deck), 4:3 with bars. Without them, a run with no
`orpheus.ini` (a `gotg qa` run never writes one) draws a 640x448 window as is,
and it ends up in a corner of the resized window. The in-game "Fit to window"
row is fixed to 4:3 as a result.

To keep this off a small root drive:
- The disc goes under `GOTG_GAMES_DIR` (default `~/Games`).
- The 4.6 GB ISO and everything else the launch writes go in the environment's
  state directory. That is
  `$GOTG_ENV_STATE_DIR/env-ps2-usa_shin_megami_tensei_persona_3_fes-pc`, which
  defaults to `$GOTG_STATE_DIR/env/…`, and `GOTG_STATE_DIR` defaults to
  `~/.local/state/gotg`.
- `gotg qa` puts each run's state under `$GOTG_STATE_DIR/qa/runs`, so for QA it
  is `GOTG_STATE_DIR` that moves it.
- Statically, `p3pc` writes nowhere else. A GPU driver's own shader cache
  (`~/.cache`) is not moved.


### Not ports, not checked here

Mods, patches and tools pinned beside the ports: Better Sunshine Engine (v4.0.0, latest), BSMSO, MP4DX (2.0.3), fl4sh, nx-optimizer, the TTYD and Luigi's Mansion 2 patches, the Mother 3 translation, poryscript (3.0.2, the version Rogue's `init_deps.sh` pins), paperboat-torch (pinned to PaperBoat 1.0.3's Torch submodule), SplitScreenWrapper (ours), wiimms-szs-tools, pyisotools and ryubing.
