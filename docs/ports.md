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
| Dusklight | `usa.legend_of_zelda_twilight_princess` (`pc`) | 2.0.4 | v2.0.4 (2026-12-18) | Current; new |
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

The first launch of each game unpacks its disc into
`~/.local/state/gotg/env/<env>/assets`: a few minutes, and 4.7 GB for Sly 2
beside its 2.3 GB CHD. Each launch's output, the unpack's included, is in
`safehouse.log` there, the launch before it in `safehouse.log.1`.

### Dusklight (Twilight Princess): what it is trusted with

A prebuilt binary from TwilitRealm/dusklight (CC0 by the repo; decompiled
game code, so packaged as unfree), run natively with the same `isolate`
caveat: it runs as you, with network, your home, the GPU, audio and input.

Read from the v2.0.4 binary (strings) and its source at that tag:

- Update check: `https://api.github.com/repos/` (GitHub releases). Off:
  `backend.checkForUpdates`. If on, it offers a download from its menu (not
  run with it on).
- Mod list and mod updates: `https://twilitrealm.dev/api/v1/games/dusklight`
  and `/images/v1/`. Off: `backend.checkForModUpdates`.
- Discord presence: a local `discord-ipc-` socket. Off:
  `game.enableDiscordPresence`.
- curl (libcurl 8.22.0) is linked statically, so it cannot be swapped.
- Sentry: not compiled into v2.0.4 (no Sentry string or host in the binary).
  The env still exports upstream's `BOREALIS_SENTRY_ENABLED=0` for a later
  release that compiles it in; this one never reads it.
- Steam: its SDL3 may `dlopen` `libsteam_api.so` for Steam Cloud user
  storage. Only `SDL_OpenUserStorage` reaches that, and nothing in Dusklight,
  aurora or borealis calls it at this tag. It also needs a Steam API the game
  never initialises (no `SteamAPI_Init` in the binary). The card is written
  with plain file calls under `--user-dir`. No storage hint is pinned (it
  would change a launcher already passed on a desktop). Unproven: a launch
  from Steam itself.
- Bundled mods: the randomizer starts off here, because its second game mode
  sends every launch to Dusklight's launcher. The player may turn it on in
  Mods. Cosmetics (recolours, picked from its menu) and the Luau runtime (for
  other mods' scripts) stay on as upstream ships them. Neither `mod.so`
  carries a URL or a network call. That cosmetics changes nothing until a
  colour is picked was not checked frame by frame.

Observed: with those settings, strace of one 60 s QA run showed no AF_INET or
AF_INET6 socket from Dusklight and no `libsteam_api.so` open. The switches
are set, not exercised with them on.

Saves sit under `--user-dir`: the card (a GCI folder, `USA/Card A`, by
default, where a desktop run put it; a raw `MemoryCardA.USA.raw` if
switched) and `achievements.json`; `config.json` syncs as settings. Under
`data/TwilitRealm/Dusklight` are logs and the Dawn and pipeline caches,
which are per machine and not saved; `data/TwilitRealm/Dusk` is the old
name, probed for a migration and left empty.
It reads the catalog's RVZ (GZ2E01, revision 0) directly, logging it "not
verified" and playing it anyway: no unpack, nothing derived. Installed:
106 MB; saves and caches after a first run: 14 MB.

### Not ports, not checked here

Mods, patches and tools pinned beside the ports: Better Sunshine Engine (v4.0.0, latest), BSMSO, MP4DX (2.0.3), fl4sh, nx-optimizer, the TTYD and Luigi's Mansion 2 patches, the Mother 3 translation, poryscript (3.0.2, the version Rogue's `init_deps.sh` pins), paperboat-torch (pinned to PaperBoat 1.0.3's Torch submodule), SplitScreenWrapper (ours), wiimms-szs-tools, pyisotools and ryubing.
