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

## Windows

The same output can be built as a zip that plays on Windows:
`<library>#<output>.gotgWindows` (nix/windows/bundle.nix), named
`gotg-<output>-win64.zip`, whose one directory `gotg-<output>/` holds
`gotg.exe`, `spec.json` and `emulator/` (the emulator's own Windows build).
How it is made, and which games have one, is [docs/windows.md](windows.md).

```bash
gotg port push --windows usa.donkey_kong_64   # on a machine with Nix and a library
gotg port pull --windows usa.donkey_kong_64   # or: the web app's Download for Windows
gotg port rm --windows usa.donkey_kong_64
gotg port list                                # both kinds; the last column says which
```

On Windows: unzip it anywhere, open a terminal in the folder and run
`gotg.exe login` once (it stores the server's token), then double-click
`gotg.exe`, or run it from the terminal. Like a `.run`, the zip holds no game
data: gotg.exe downloads the game, keeps saves in sync with every other
machine, and starts the emulator.

A game whose environment has no Windows build fails to build, with the reason.
The game's page shows its pushed zips beside the `.run`s, and with none, the
`push --windows` to make one.

## The store

`src/gotg/ports.py`, enabled by `GOTG_PORTS_DIR`. Per user, like the saves:
an uploaded file is a program, and one person's upload is never another's
download. The newest build of each output is kept and nothing else.
`GOTG_PORTS_MAX_BYTES` caps one (default 8 GiB), `GOTG_PORTS_MAX_WIN_BYTES` a
Windows zip (default 1 GiB; they run to 65 MB for ares and 100-odd for
Dolphin). A build is the only body the
service streams to disk rather than reading into memory; a body cut short, or
one that does not match its `X-Gotg-Sha256`, leaves nothing behind.

A Windows zip is a second kind beside the `.run`, with its own pointer and
file, kept and dropped on its own:

    <root>/<user>/<output>/current.json   build-<12 hex>.run    the .run
    <root>/<user>/<output>/win.json       win-<12 hex>.zip      the Windows zip

Before its pointer moves, an upload must be a zip (its magic, a central
directory that reads) whose every entry is under `gotg-<output>/`, with
`gotg-<output>/gotg.exe` and `spec.json` among them; nothing is extracted.
Anything else is a 400 and leaves nothing.

| Route | |
|---|---|
| `GET /ports` | `{ports: [record]}`, this user's builds, both kinds |
| `GET /ports/<platform>/<id>` | `{available: [{output, variant, description, build: record\|null}], windows: [{output, variant, build: record}], plain_runs, default_variant}`: the last two from `games/<platform>/<id>.json`, for a game whose plain build does not run (GTA VI) |
| `GET /ports/<output>` | one record: `{kind, output, sha256, size, device, written_at}` |
| `GET /ports/<output>/file` | the bytes; Range and ETag, like `/games` |
| `PUT /ports/<output>` | push one; `Content-Length` required, `X-Gotg-Sha256`, `X-Gotg-Device` |
| `DELETE /ports/<output>` | drop it |
| `GET\|PUT\|DELETE /ports/<output>/win`, `GET /ports/<output>/win/file` | the same for its Windows zip (`kind: "win"`) |

`kind` is `"run"` or `"win"`; a record written before there were two has none
on disk and is served as `"run"`. `windows` is read from the store, not the
environment files: most games are only their emulator, and that plain output
is the one with a zip.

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
| Banjo: Recompiled | `usa.banjo_kazooie` (USA 1.0 only; `usa.banjo_kazooie_rev1` stays on ares) | v1.0.2 | v1.0.2 (2026-07-31) | Current |
| BM64Recompiled | `usa.bomberman_64` | 1.0.0 | v1.0.0 (2026-03-22) | Current; new |
| BMHeroRecompiled | `usa.bomberman_hero` (USA only) | 0.7.1 | v0.7.1 (2026-05-03, prerelease) | Current; new, beta. Upstream's master is at 0.7.3 with no release |
| BM64U2Recompiled (pommy-recomp) | `usa.bomberman_64_the_second_attack` (US 2.0 only) | 1.0.0 | v1.0.0 (2026-10-26) | Current; new |
| SotE-Recomp (Star Wars: Shadows of the Empire) | `usa.star_wars_shadows_of_the_empire_rev2` (USA Rev 2 only) | 0.9.11 | 0.9.11 (2026-12-28) | Current; new; open beta, Linux build experimental upstream |
| Snowboard Kids: Recompiled | `usa.snowboard_kids` | 1.0.10 | v1.0.10 (2026-12-04) | Current; new |
| Blast Corps: Recompiled | `usa.blast_corps_rev1` (USA v1.1 only) | 1.1.1 | 1.1.1 (2026-10-29) | Current; new |
| Goemon 64: Recompiled | `usa.mystical_ninja_starring_goemon` (USA only) | 0.2.0-dev | v0.2.0-dev (2026-01-31) | Current; new, dev-tagged |
| Mega Man 64: Recompiled | `usa.mega_man_64` (USA 1.0 only) | 0.9.1 | v0.9.1 (2026-04-30) | Current; new |
| Hybrid Heaven: Recompiled | `usa.hybrid_heaven` (USA only) | 1.0.1 | v1.0.1 (2026-10-04) | Current; new |
| Banjo-Tooie: Recompiled | `usa.banjo_tooie` (USA only) | 1.0.2 | v1.0.2 (2026-12-11) | Current; new |
| Conker's Bad Fur Day: Reloaded | `usa.conkers_bad_fur_day` (USA only) | 1.4.12 | v1.4.12 (2026-12-27) | Current; new, releases almost daily |
| HALBERD (Kirby 64: The Crystal Shards) | `usa.kirby_64_the_crystal_shards` (USA only) | 0.3.7 | v0.3.7 (2026-12-28) | Current; new; beta upstream; online only from its menu, see below |
| F-Zero X: Recompiled (n64hub, AI-written) | `usa.f_zero_x` (USA only) | 0.1.17 | v0.1.17 (2026-12-24) | Current; new. G-Diffuser (decomp) was passed over: every release needs the 64DD Expansion Kit disk and IPL |
| Mario Golf: Recompiled (n64hub, AI-written) | `usa.mario_golf` (USA only) | 0.1.81 | v0.1.81 (2026-12-07) | Current; new |
| Excitebike 64: Recompiled (n64hub, AI-written) | `usa.excitebike_64_rev1` (USA Rev 1 only) | 0.1.35 | v0.1.35 (2026-12-11) | Current; new |
| Rayman 2: Recompiled (n64hub, AI-written) | `usa.rayman_2_the_great_escape` (USA only) | 0.1.23 | v0.1.23 (2026-12-11) | Current; new |
| DinoTale | `usa.yoshis_story` (USA (En,Ja) only) | 0.1.11 | 0.1.11 (2026-12-27) | Current; new, beta |
| Jet Force Gemini: Recompiled (AI-assisted) | `usa.jet_force_gemini` (USA only) | 1.3.2 | v1.3.2 (2026-10-30) | Current; new. Its GitHub update check is turned off at every launch, see below |
| LodRecomp | `usa.castlevania_legacy_of_darkness` (USA only) | 0.2.29 | v0.2.29 (2026-10-23) | Current; new, early work in progress upstream. Opens on its launcher; one press of A starts the game, see below |
| Mario Party Trinity: Recompiled | `usa.mario_party_trinity` (composite of MP1/2/3) | 0.2.0 | v0.2.0 (2026-12-25) | Current |
| Snap64 Recomp | `usa.pokemon_snap` | 1.1.9 | v1.1.9 (2026-11-30) | Current; new |
| Harvest Moon 64: Recompiled | `usa.harvest_moon_64` | 1.2.3 | v1.2.3 (2026-12-24) | Current; new |
| Wave Race 64: Recompiled | `usa.wave_race_64_kawasaki_jet_ski_rev1` | 1.0.2 | v1.0.2 (2026-09-14) | Current; new |
| 2 Ship 2 Harkinian (nixpkgs `_2ship2harkinian`) | `usa.legend_of_zelda_majoras_mask` (+`rando`) | 5.0.1 | 5.0.1 (2026-08-25) | Current; nixpkgs is on it |
| Ship of Harkinian | `usa.legend_of_zelda_ocarina_of_time_rev2` (+`rando`, `2p/3p/4p`), `…_master_quest` | 9.3.0 | 9.3.3 (2026-12-19) | Bumped, #169 |
| Anchor server (no releases) | OoT `2p/3p/4p` | bf7b43c (2026-08-19) | 5597190 (2026-11-15) | Bumped with SoH, #169 |
| PaperBoat | `usa.paper_mario` (`paperboat`) | 1.0.3 | 1.0.3 (2026-10-11) | Current |
| Starship (nixpkgs `starship-sf64`) | `usa.star_fox_64_rev1` | 2.0.0 | v2.0.0 (2025-05-25) | Current; nixpkgs is on it |
| BattleShip | `usa.super_smash_bros` | v1.6 | v1.6 (2026-08-12) | Current |
| SpaghettiKart | `usa.mario_kart_64` | 1.0.0 | 1.0.0 (2026-02-25) | Current; added, upstream's Linux AppImage plus Torch at its submodule pin |
| Smash Remix | `usa.super_smash_bros` (`remix`) | 2.0.1 | 2.0.1 (2026-03-08) | Current |
| melee-pc | `usa.super_smash_bros_melee_rev2` | 0.2.2-beta | v0.4.2 (2026-10-21) | Bumped, #166 |
| Open Nectar | `usa.pikmin_rev1` | 0.9.2 | 1.4 (2026-11-30) | Bumped, #165 |
| Open Nectar (Pikmin 2 0.13, in the same tarball) | `usa.pikmin_2` (`pc`) | 1.4 | 1.4 (2026-11-30) | Current; new |
| ACGC-PC-Port, now Nookery | `usa.animal_crossing` | 0.9.3-playtest | v1.0.0 (2026-11-02) | **Not bumped**: a rewrite, see below |
| pokeemerald-rogue | `world.pokemon_emerald_version` (`rogue`) | EX-v2.1 | EX-v2.1 (2026-05-17) | Current |
| SafeHouse (Sly 1 on ProjectCane) | `usa.sly_cooper_and_the_thievius_raccoonus`, `usa.sly_2_band_of_thieves`, `usa.sly_3_honor_among_thieves` (`pc`) | 0.5.469 | v0.5.469 (2026-12-24) | Current; new |
| RampageRE (Rampage: Total Destruction) | `usa.rampage_total_destruction` (`pc`) | 1.2.10 | v1.2.10 (2026-12-24) | Current; new; Linux untested on hardware upstream |
| Paper Cut | `usa.paper_mario_the_thousand_year_door` (`pc`) | 0.7.1 | v0.7.1 (2026-12-25) | Current; new |
| ico-pc | `usa.ico` (`pc`) | 0.12.8 | v0.12.8 (2026-12-26) | Current; new |
| burnout3-native | `usa.burnout_3_takedown` (`pc`) | 1.5.2 | v1.5.2 (2026-12-10) | Current; new |
| Dusklight | `usa.legend_of_zelda_twilight_princess` (`pc`) | 2.0.4 | v2.0.4 (2026-12-18) | Current; new |
| DKR-R | `usa.diddy_kong_racing_rev1` (+`online`) | Version1.0.25 | Version1.0.25 (2026-12-26) | Current; new; offline by default, see below |
| Rocket-R (Rocket: Robot on Wheels) | `usa.rocket_robot_on_wheels` | v.1.0.1 | v.1.0.1 (2026-09-27) | Current; new; no network code, see below |
| Project Midas (GoldenEye 007) | `usa.goldeneye_007` | v1.1.0 | v1.1.0 (2026-12-24) | Current; new; no network code, see below |
| TekkenTagDecomp (Tekken Tag Tournament) | `usa.tekken_tag_tournament_v2_00` (`pc`) | 0.2.1 | v0.2.1 (2026-12-13) | Current; new |
| CrashWOC: NuWorld (Crash Bandicoot: The Wrath of Cortex) | `usa.crash_bandicoot_the_wrath_of_cortex_v1_01` (`pc`) | 0.12.0 | v0.12.0 (2026-12-25) | Current; new; beta upstream |
| Strikers | `usa.super_mario_strikers` (`pc`) | 2.0.0 | v2.0.0 (2026-11-09) | Current; new |
| Perfect Dark port (nixpkgs `perfect_dark`; no releases) | `usa.perfect_dark_rev1` | 32a1cb9 (2026-08-13) | a4b58e6 (2026-10-27, CI only) | Current: last code commit; new |
| fzero-gx-pc (F-Zero GX) | `usa.f_zero_gx` (`pc`) | 0.1.3 | v0.1.3 (2026-12-27) | Current; new; prerelease upstream |
| sfa-recomp (Star Fox: Assault static recompilation) | `usa.star_fox_assault` (`pc`) | 0.2.33 | v0.2.33 (2026-12-23) | Current; new; releases almost daily |
| fepor-recomp (static recomp) | `usa.fire_emblem_path_of_radiance` (`pc`) | 0.3.5 | v0.3.5 (2026-12-14) | Current; new; built from source |
| SA2B Recompiled (Sonic Adventure 2: Battle) | `usa.sonic_adventure_2_battle` (`pc`) | 1.1.0 | v1.1.0 (2026-10-23) | Current; new |
| Red Three (Rebel Strike) | `usa.star_wars_rogue_squadron_iii_rebel_strike` (`pc`) | 0.3.2 | v0.3.2 (2026-12-11) | Current; new; needs AVX2 |
| MKDD-NX | `usa.mario_kart_double_dash` (`pc`) | 2.1.4 | v2.1.4 (2026-12-22) | Current; new; upstream calls Linux new, not heavily tested |
| TSSM Dehydrated (The SpongeBob SquarePants Movie) | `usa.nickelodeon_spongebob_squarepants_the_movie_rev1` (`pc`) | 0.9.10 | v0.9.10 (2026-12-12) | Current; new |
| Pokémon Colosseum port (Orre Launcher v0.7.1) | `usa.pokemon_colosseum` (`pc`) | 2026.12.11.1 (efbf022) | v0.7.1 (2026-12-11) | Current; new, built from source |
| Luigi's Mansion Recompiled | `usa.luigis_mansion` (`pc`) | 1.1.8 | v1.1.8 (2026-12-17) | Current; new |
| BlueWake | `usa.legend_of_zelda_the_wind_waker` (`pc`) | 0.14.0 | v0.14.0 (2026-12-13) | Current; new; needs AVX2 |
| ZeldaWWHDRecomp (The Wind Waker HD) | `world.legend_of_zelda_the_wind_waker_hd` (`pc`, `pc-2p/3p/4p`, `decomp`) | devel 5e8c738 (2026-12-29) | v0.6.2 (2026-12-10), without co-op | Ahead of release: co-op (#1150) is on devel only; move to the first tag that has it. Needs `wiiu/keys.txt` on the server, see below |
| sms-pc-port (SMS Launcher's game, no launcher) | `usa.super_mario_sunshine` (`pc`) | 2026.12.21.1 (8068404) | launcher v1.3.0 (2026-12-21) pins 2026.12.21.1 | Current; new |
| Foxhollow (Star Fox Adventures, from source) | `usa.star_fox_adventures_rev1` (`pc`) | 1.0.30 | v1.0.30 (2026-10-25; v1.0.31-beta.1 is a prerelease) | Current; new |
| OpenRAC | `usa.ratchet_and_clank`, `usa.ratchet_and_clank_going_commando_v2_00` (`pc`) | 1.2.0 | launcher-v1.2.0 (2026-12-06) | Current; new |
| OpenGOAL | `usa.jak_and_daxter_the_precursor_legacy_rev1`, `usa.jak_ii_v2_01`, `usa.jak_3` (`pc`) | 0.4.2 | v0.4.2 (2026-12-26) | Current; new |
| Tenkaichi3Decomp (Budokai Tenkaichi 3) | `usa.dragon_ball_z_budokai_tenkaichi_3` (`pc`) | 0.1.39.6 | v0.1.39.6 (2026-11-03) | Current; new |
| MikuPan (Himuro decomp) | `usa.fatal_frame` (`pc`) | 1.1.0 | v1.1.0 (2026-12-24) | Current; new |
| Orpheus (Persona 3 FES) | `usa.shin_megami_tensei_persona_3_fes` (`pc`) | 0.3.11 | v0.3.11 (2026-12-26) | Current; new; early upstream (story not played end to end) |
| Mario Party 3 Combination | — | — | v0.4.8 | In flight on #159, not touched here |
| vodka, larp (GTA VI) | `world.grand_theft_auto_vi` | 0.8.1, 1.3.1 | — | Open Source Support board's |

What changed upstream for the ones that moved:

- **Ship of Harkinian 9.3.0 → 9.3.3.** Patch releases: crash fixes (fairy spawn, custom ocarina buttons, Bombchu starting items, King Zora 1.0), rando logic fixes, MQ ROMs padded to 64 MB now extract, and Anchor fixes (Giant's Knife was sent as Biggoron's Sword). 9.3.2 fixes a 9.3.0 regression that made older saves unreadable, which is the reason not to stay on 9.3.0. No save or archive (`oot.o2r`) format change. The package now takes libultraship's imgui and StormLib patches from its own source rather than from nixpkgs' older shipwright (the two are byte-identical).
- **Anchor**: one commit, which removes `stats.json` and the stats bookkeeping. The protocol is unchanged.
- **melee-pc 0.2.2-beta → 0.4.2**: Pikachu Thunder segfault, Pokémon Stadium transformations, the Adventure Mushroom Kingdom crash, garbled menu text. SDL3 is now upstream's patched shared library in `lib/`, which the package installs. `.gci` cards and `launcher.cfg` are unchanged.
- **Open Nectar 0.9.2 → 1.4**: Pikmin 1 fixes (GameCube stick dead zone and throws, cutscene skips, No Day Limit, stuck-save repair, and no longer erasing a Pikmin 2 save on the same card) and a lighter renderer. Saves, settings and extracted assets carry over. 1.x also ships Pikmin 2 (`pikmin2_pc`, `pikmin2_pc-usa`). That could be a game of its own, but this bump doesn't install it; `usa.pikmin_2.pc` now does.

### Animal Crossing: why 1.0 (Nookery) is a card of its own

1.0.0 moved the port to the Aurora backend, the same stack melee-pc uses, and renamed it Nookery. For us it is a different program:

- **Native Linux x86-64 AppImage** instead of a 32-bit Windows build. The Wine prefix and the i686 mesa/glvnd stack in `usa.animal_crossing.nix` go away.
- **Vulkan, not OpenGL**: desktop GL support was removed.
- **Reads RVZ directly**, so the first-run `dolphin-tool` conversion to a 1.4 GB ISO goes away.
- **Saves move.** Upstream says to install 1.0 in a new folder and move the saves over. Its data directory is now chosen in its UI, and `keybindings.ini` gives way to a rebind menu. Our `saves = [ "acgc/save/**" "acgc/keybindings.ini" ]` needs a migration that copies `acgc/save` into the new data directory on first run, and new save globs. Port-to-port saves are compatible; 1.0 also fixes endianness bugs in saves imported from Dolphin.
- Model viewer and MSAA are gone. The 0.9.3 backend lives on in upstream's `legacy-v0.9.3` branch.

Needs: a `pkgs/nookery` (AppImage, patched like melee-pc), a new environment, the save migration, and QA on a Deck.

### Banjo: Recompiled (Banjo-Kazooie): what it is trusted with

A prebuilt binary from upstream's own release (BanjoRecomp/BanjoRecomp, GPL-3.0), run natively as you, with network, home, GPU, audio and input. It contacts nothing by itself: checked in v1.0.2, the binary imports no `socket`/`connect`/`getaddrinfo` (`nix/checks/banjo-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are in font licences), and an strace of a launch shows no inet socket. Mods are files in its `mods` folder; there is no updater.

### SpaghettiKart (Mario Kart 64): what it is trusted with

A prebuilt binary from Harbour Masters' own release (HarbourMasters/SpaghettiKart 1.0.0), run natively as you, with network, home, GPU, audio and input. It can open connections: the binary imports `socket`/`connect`/`getaddrinfo` and carries OpenSSL. It was not seen to: an strace of a 75 s launch of the real ROM into the game (`socket`/`connect`/`bind`/`sendto`/`listen`) shows no inet socket, only the display, sound and D-Bus. Which feature the client code serves was not traced to source; a bump should repeat the trace.

### BM64Recompiled (Bomberman 64): what it is trusted with

A prebuilt binary from upstream's own release (RevoSucks/BM64Recomp, GPL-3.0), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state. It contacts nothing by itself: checked in v1.0.0, the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/bm64-recomp.nix` fails if a bump adds one), it holds no update or mod-browser URL (the only URLs are in font licences and image metadata), and an strace of a launch through its launcher to the title screen (about 100 s) showed no inet socket, only local ones (X server, D-Bus, nscd). Play past the title was not traced. Mods are files in its `mods` folder; there is no updater.

### BMHeroRecompiled (Bomberman Hero): what it is trusted with

A prebuilt binary from upstream's own release (RevoSucks/BMHeroRecomp, GPL-3.0, a beta prerelease), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state; an strace of a launch showed every write there, none in the store or the working directory. It contacts nothing by itself: checked in v0.7.1, the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/bmhero-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are in font licences and image metadata), and `system` runs `xdg-open` only for the Mods menu's "open folder". An strace of a launch with a virtual pad through its launcher into the first level and about five minutes of play (lavapipe) showed no inet socket, only local ones (X server, D-Bus, nscd) and netlink. Saving and the Mods menu were not traced. It opens on its launcher; one A on Start Game starts the game, as upstream ignores its command line and has no autostart. Mods are files in its `mods` folder; there is no updater.

### BM64U2Recompiled (Bomberman 64: The Second Attack!): what it is trusted with

A prebuilt binary from upstream's own release (bdragoncore/pommy-recomp, GPL-3.0, its first release), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state; an strace of a launch showed every write there (or in /tmp), none in the store or the working directory, though upstream's README says the tarball keeps saves beside the binary. It contacts nothing by itself: checked in v1.0.0, the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/bm64u2-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are in font licences), and `system` runs `xdg-open` only for the Mods menu's "open folder". Two straces, one of a bare launch through the intro (about 120 s) and one full-screen with a virtual pad through the title, file select and opening into the first room (about 8 minutes on lavapipe), showed no inet socket, only local ones (X server, D-Bus, nscd) and netlink. The Mods menu was not traced. GOTG passes librecomp's `--game bm64u2`, so it starts the game from the stored ROM without showing its launcher; settings open in game on Esc. Mods are files in its `mods` folder; there is no updater.

### SotE-Recomp (Star Wars: Shadows of the Empire): what it is trusted with

A prebuilt binary from upstream's own release (GTTeancum/SotE-Recomp, MIT; only its SAN movie decoder `libsandec.so` is kept from the bundled libraries), run natively as you, with network, home, GPU, audio and input. It keeps everything beside its executable (found through `/proc/self/exe`), so the launch copies the 12 MiB binary into the game's state and runs that copy, with the texture packs linked from the store and its small `Sdata/` copied writable. Its settings, saves, logs and its own copy of the ROM land there; an strace of a launch showed no write anywhere else but /tmp. It contacts nothing by itself: checked in 0.9.11, the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/sote-recomp.nix` fails if a bump adds one), holds no URL at all and calls no `system`/`popen`, and two straces of launches through the built launcher, one bare through the intro (about 3 minutes) and one full screen with a virtual pad through the title into the profile menu (about 4.5 minutes on lavapipe), showed no inet socket, only local ones (X server, D-Bus, nscd) and netlink. Play past the menus was not traced. It has no launcher and no updater; full screen is its `borderless` setting in `sote_options.json`, which the launch sets.

### Hybrid Heaven: Recompiled (Hybrid Heaven): what it is trusted with

A prebuilt binary from upstream's own release (ogdanimal/HybridHeaven-Recomp, GPL-3.0), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state; an strace of a launch showed every write there, none in the store or the working directory. It contacts nothing by itself: checked in v1.0.1, the binary imports no `socket`/`connect`/`getaddrinfo` (`nix/checks/hybridheaven-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are in font licences), and an strace of two launches through the built launcher, from start through the intro to the title screen and its attract loop (about 200 s and 140 s), showed no inet socket, only local ones (X server, D-Bus, nscd) and netlink. Play past the title was not traced. GOTG sets upstream's `HH_AUTOSTART` so it skips its launcher; settings open in game on Esc or Back. Mods are files in its `mods` folder; there is no updater.

### Banjo-Tooie: Recompiled (Banjo-Tooie): what it is trusted with

A prebuilt binary from upstream's own release (Vidanox/BanjoTooieRecompiled, GPL-3.0), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state; an strace of a launch showed every write there, none in the store or the working directory. It contacts nothing by itself: checked in v1.0.2, the binary imports no `socket`/`connect`/`getaddrinfo` (`nix/checks/banjotooie-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are in font licences), and an strace of a 40 s launch to its launcher showed no inet socket, only local ones and netlink. Play past the launcher was not traced. It opens on its launcher; one A or Enter on Start Game starts the game. Mods are files in its `mods` folder; there is no updater.

### Conker's Bad Fur Day: Reloaded (Conker's Bad Fur Day): what it is trusted with

A prebuilt binary from upstream's own release (DahSidiAbdallah/ConkerBFDReloaded, MIT), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state. An strace of a launch through the built launcher showed every write there and none in the store or the working directory. It contacts nothing by itself. Checked in v1.4.12: the binary imports no `socket`/`connect`/`getaddrinfo` (`nix/checks/conker-recomp.nix` fails if a bump adds one), and it holds no update or mod-browser URL (the only URLs are in font licences). Its `popen`/`system` start zenity or kdialog for the "Load ROM" picker, which GOTG never needs, and `xdg-open` for RecompFrontend's link buttons. An strace of a launch through the built launcher, from start through the launcher and Start Game into the intro (about 170 s on lavapipe), showed no inet socket, only local ones (X server, D-Bus, PulseAudio, nscd) and netlink. Play past the intro was not traced. GOTG starts it with `--seconds 31536000`, upstream's only switch past its silent launcher menu: it goes straight into the game and quits only after a year of play. Texture packs are `.rtz` files in its `mods` folder; there is no updater.

### HALBERD (Kirby 64: The Crystal Shards): what it is trusted with

A prebuilt binary from upstream's own release (JR3DFUL/HALBERD, GPL-3.0; beta, written with Claude's help), run natively as you, with network, home, GPU, audio and input. It recompiles the game code from the ROM at each start (about 2 s) and keeps its data folder (`--data-dir`) under the game's state: settings, saves, a ROM copy, the recompiled code cache, copies of its mods and filters. An strace of a launch showed every write there, none in the store or the working directory. It has network code: co-op over the internet (UDP), with UPnP to open a router port and STUN (Cloudflare's and Google's public servers) to learn its address. In the v0.3.7 source that code runs only when the player hosts or joins a room in its Online menu, or when it restarts into a session the player started; its RecompLauncher achievements library does nothing without that launcher. It has no update check (only its Windows installer updates). An strace of a 4-minute launch through the intro and attract demo showed no inet socket, only local ones and netlink; the Online menu was not traced. `nix/checks/halberd.nix` fails if a bump adds a release URL. Upstream puts player 1 on the keyboard alone, which leaves a lone pad on port 2, where the title screen and menus do not listen; the first launch writes `player_1 = "both"` to `settings.toml`, and from then on that file is the player's.

### F-Zero X: Recompiled (F-Zero X): what it is trusted with

A prebuilt binary from upstream's own release (n64hub/f-zero-x-recomp, GPL-3.0; upstream says almost all of its code was written by AI agents), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state. An strace of a launch through the built launcher showed every write there (plus `/dev/null` and D-Bus's socket in `/tmp`) and none in the store or the working directory. It contacts nothing by itself. Checked in v0.1.17: the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/fzerox-recomp.nix` fails if a bump adds one), and it holds no update or mod-browser URL (the only URLs are in font licences). Its `system` runs `xdg-open` for RecompFrontend's link buttons. An strace of a 150 s launch through the built launcher, from start through the title screen to the attract demo (on lavapipe, where the demo stalls inside the Vulkan driver), showed no inet socket, only local ones and netlink. Play was not traced. GOTG starts it with upstream's `--boot`, which presses Start Game on the launcher's first frame, so it opens on the game. Mods are files in its `mods` folder; there is no updater.

### Mario Golf: Recompiled (Mario Golf): what it is trusted with

A prebuilt binary from upstream's own release (n64hub/mario-golf-recomp, GPL-3.0; upstream says almost all of its code was written by AI agents), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state. An strace of a launch through the built launcher showed every write there (plus `/dev/null` and D-Bus's socket in `/tmp`) and none in the store or the working directory. It contacts nothing by itself. Checked in v0.1.81: the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/mariogolf-recomp.nix` fails if a bump adds one), and it holds no update or mod-browser URL (the only URLs are in font licences). Its `system` runs `xdg-open` for RecompFrontend's link buttons. An strace of a 24-minute launch through the built launcher, with a virtual pad from the title through character select and the menus to the first tee of Toad Highlands (on lavapipe, from a cold shader cache), showed no inet socket, only local ones and netlink. GOTG starts it with upstream's `--boot`, which presses Start Game on the launcher's first frame, so it opens on the game. A lone pad plays player 1 (seen with a virtual pad: it chose 1P at character select). Mods are files in its `mods` folder; there is no updater.

### Excitebike 64: Recompiled (Excitebike 64): what it is trusted with

A prebuilt binary from upstream's own release (n64hub/excitebike-64-recomp, GPL-3.0; upstream says almost all of its code was written by AI agents), run natively as you, with network, home, GPU, audio and input. It reads the ROM copy and its settings and saves under the game's state. An strace of a launch through the built launcher showed every write there (plus `/dev/null` and D-Bus's socket in `/tmp`) and none in the store or the working directory. It contacts nothing by itself. Checked in v0.1.35: the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/excitebike64-recomp.nix` fails if a bump adds one), and it holds no update or mod-browser URL (the only URLs are in font licences). Its `system` runs `xdg-open` for RecompFrontend's link buttons. An strace of a 14-minute launch through the built launcher, with a virtual pad from the title through the menus into a Season race (on lavapipe, from a cold shader cache), showed no inet socket, only local ones and netlink. GOTG starts it with upstream's `--boot`, which presses Start Game on the launcher's first frame, so it opens on the game. A lone pad plays player 1 (the port logs it on port 1, and it rode the race). Mods are files in its `mods` folder; there is no updater.

### DinoTale (Yoshi's Story): what it is trusted with

A prebuilt binary from upstream's own release (wootbeer/dinotale, GPL-3.0, beta), run natively as you, with network, home, GPU, audio and input. It reads the ROM and keeps a copy of it, its settings and its saves in `.config/dinotale` under the game's state (`APP_FOLDER_PATH`, so its "portable mode" never looks at the store), and runs from the state directory, where it would write a `crash_log.txt`. An strace of a launch through the built launcher showed every write there and none in the store. It contacts nothing by itself. Checked in 0.1.11: the binary imports no `socket`/`connect`/`getaddrinfo` (`nix/checks/dinotale.nix` fails if a bump adds one), and its only URLs are the About tab's credits and font licences. `system` runs `xdg-open` only for the Mods tab's "open folder" and the About links; `posix_spawn` is its Restart button starting itself again. Two straced launches showed no inet socket, only local ones (X server, D-Bus, nscd) and netlink. They were about 200 s each on lavapipe: one through the intro and title, and one with a virtual pad from the title through the menus into the first level. Longer play, saving and the Mods tab were not traced. GOTG starts it with upstream's `--rom <rom> --play` and `--windowed` or `--fullscreen`, so it skips its launcher and goes straight into the game. It runs in single-player mode, where every controller drives player 1. Texture packs and mods are files in its `mods` folder; there is no updater.

### Jet Force Gemini: Recompiled (Jet Force Gemini): what it is trusted with

A prebuilt binary from upstream's own portable release (VibinToast/JetForceGemini-Recompiled, GPL-3.0, AI-assisted by its own README's account), run natively as you, with network, home, GPU, audio and input. It always runs from the folder its executable is in and writes everything there: settings, the language and profile it was given, logs, mods, texture packs, its saves and its copy of the ROM. So the package runs it from a copy of the binary (35 MB) in `.config/JetForceGeminiRecompiled` under the game's state, with `assets/` linked from the store; a new version replaces the copy at its first launch. An strace of a launch through the built launcher showed every write of the port in that folder (and Mesa's shader cache under the state), none in the store; `nix/checks/jetforcegemini-recomp.nix` checks the same. Its only network code is `curl` run through `popen`: the update check and recent-changes list (GitHub's API, on by default at every start), the HD texture pack's release lookup, and the launcher's Get Mods page. GOTG writes `check_for_updates=0` and `show_official_pack=0` to its `jfg_launcher.txt` at every launch, so it asks GitHub for nothing by itself; Get Mods and a pack download still work when the player asks for them. Checked in 1.3.2: the binary imports no `socket`/`connect`/`getaddrinfo` (the check fails if a bump adds one), and its URLs are those GitHub endpoints and font licences. `system` runs `xdg-open` for its "open folder" buttons. Two straced launches through the built launcher, on lavapipe, showed no `curl` started and no inet socket, only AF_UNIX (X server, D-Bus) and netlink: 90 s of start-up, and about 525 s with a virtual pad from the title through the menus into the first level and its auto save. Longer play, Get Mods and the texture-pack download were not traced. GOTG starts it with upstream's `--rom <rom> --skip-launcher`, so it goes straight into the game; the window mode is graphics.json's `wm_option`, which the launch sets. It would ask for a language on the first start, so the launch saves English when none is saved yet. Every controller drives player 1.

### LodRecomp (Castlevania: Legacy of Darkness): what it is trusted with

A prebuilt binary from upstream's own release (fliperama86/cvlod_recomp, GPL-3.0, an early work in progress), run natively as you, with network, home, GPU, audio and input. It keeps its settings, log, saves, mod settings and a copy of the ROM (16 MiB) in one folder: `~/.lodrecomp`, or the working directory when a `portable.txt` is there. So the launch writes `portable.txt` into `.config/LodRecomp` under the game's state and runs from there; it loads `assets/` from beside its executable in the store. An strace of a launch through the built launcher showed every write there (and Mesa's shader cache and an empty `.config/.rt64` under the state), none in the store; `nix/checks/lodrecomp.nix` checks the folder and the store. It contacts nothing by itself. Checked in 0.2.29: the binary imports no `socket`/`connect`/`getaddrinfo`, and no `popen` or `system` (the check fails if a bump adds one), and its only URLs are font licences. A straced launch of about 480 s on lavapipe, with a virtual pad from the boot through the menus into the first stage, showed no inet socket, only AF_UNIX (X server, D-Bus, nscd) and netlink. Longer play and mods were not traced. GOTG starts it with the ROM as its one argument. It checks the ROM before its window opens, so it opens on its launcher with "Start game" picked, and one press of A (or Start) starts the game. Upstream's switch for skipping the launcher, `LOD_ZELDA_WAIT_FOR_START=0`, is not used: it starts the game half a second in, and when the launcher has been drawn by then (a warm shader cache) the launcher stays up with the game held silent behind it, sometimes offering "Select ROM" (a file picker) instead. The window mode is graphics.json's `window_mode`, which the launch sets. The first controller drives player 1, alongside the keyboard. Mods are files in its `mods` folder; there is no updater.

### Snowboard Kids: Recompiled (Snowboard Kids): what it is trusted with

A prebuilt binary from upstream's own release (cdlewis/snowboardkids-recomp, GPL-3.0), run natively as you, with network, home, GPU, audio and input. It contacts nothing by itself: checked in v1.0.10, the binary imports no `socket`/`connect`/`getaddrinfo` and does not link curl (`nix/checks/snowboardkids-recomp.nix` fails if a bump adds one), holds no update or mod-browser URL (the only URLs are font licences and Dear ImGui's docs), and an strace of a launch through the built launcher, from start through the intro, title screen and attract race (about 260 s), shows no inet socket. Mods are files in its `mods` folder; there is no updater. Its crash reporter (crashpad) is built for Windows only.

### Rayman 2: Recompiled (Rayman 2: The Great Escape): what it is trusted with

A prebuilt binary from upstream's own release (n64hub/rayman-2-recomp, GPL-3.0; upstream says almost all of its code was written by AI agents), run natively as you, with network, home, GPU, audio and input. It keeps its ROM copy, settings, Controller Pak saves and mods in `.config/Rayman2Recompiled` under the game's state. An strace of a 15-minute launch through the built launcher showed every write there and none in the store or the working directory. It contacts nothing by itself. Checked in v0.1.23: the binary imports no `socket`/`connect`/`getaddrinfo` and links no curl (`nix/checks/rayman2-recomp.nix` fails if a bump adds one), and it holds no update or mod-browser URL (the only URLs are in font licences). Its `system` runs `xdg-open` for RecompFrontend's link buttons. The same strace, from start through the intro and menus into play, showed no inet socket, only local ones and netlink. GOTG starts it with upstream's `--boot`, which presses Start Game on the launcher's first frame, so it opens on the game. Mods are files in its `mods` folder; there is no updater.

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

### RampageRE (Rampage: Total Destruction): what it is trusted with

A prebuilt binary from one GitHub account (jjmhalew/RampageRE), built by its
own CI on Ubuntu 22.04 from the tagged source; GPL-3.0. It is the
project's reimplementation of the game in C (its PS2Recomp half needs the disc
and is not in the release); it reads the game's data from the player's
`RAMPAGE.VOL` and a table from its ELF. Run natively:
`isolate = true` is not a sandbox, it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`. The game runs as you, with network, your
whole home, the GPU, audio and input devices.

Checked in v1.2.10, statically: the binary needs only SDL2, libGL, libm and
libc; it imports no `socket`/`connect`/`getaddrinfo`/`dlopen`, links no curl,
and holds no URL. There is no launcher and no updater. A bump should re-check
this.

Upstream says the Linux build is not yet tried on real hardware (only
Windows has been played); this environment has run only in a sandbox QA run
(software GL, no pad).

It reads an ISO or a `RAMPAGE.VOL`, not a CHD, so the first launch turns the
catalog's CHD back into an ISO in `{state}/assets/iso`, takes `RAMPAGE.VOL`,
`SLUS_213.23` and `SYSTEM.CNF` out with `7zz` and deletes the ISO. It asks
`chdman info` what the CHD is: a DVD (the USA disc is one) goes through
`extractdvd`, a CD through `extractcd` and, for raw sectors, `bchunk`.
`extractdvd` on a CD "succeeds" and writes a file no ISO reader takes.

First run, measured in a sandbox QA run on the USA disc: about 80 s on 8
shared cores; 1.3 GB kept in `assets/`, about 4.6 GB more (the ISO) while it
runs. On the owner's desktop, measured: the CHD is 1,185,483,314 bytes, a
DVD, and its ISO 4,627,202,048; fetching and converting took 2 min 21 s. Only the USA 1.01 disc (SLUS-21323) is taken;
upstream also supports the European SLES-53800, whose ELF this does not ask
for. `rampage.cfg` and the profile (`rampage_profile.bin`) are in
`{state}/user`, outside the derived tree.

Off a small root drive: the disc goes where `GOTG_GAMES_DIR` says (default
`~/Games`), the unpacked copy and the ISO under the environment's state,
`$GOTG_ENV_STATE_DIR/<env>` (default `$GOTG_STATE_DIR/env`, and
`GOTG_STATE_DIR` defaults to `~/.local/state/gotg`). `gotg qa` puts a run's
state under `$GOTG_STATE_DIR/qa/runs` whatever `GOTG_ENV_STATE_DIR` says, so
for QA it is `GOTG_STATE_DIR` that moves it. The port writes nothing else;
the GL driver's shader cache (`~/.cache`) is the driver's.

Full screen is RampageRE's own `--fullscreen`: the launch is
`rampage {state}/assets/RAMPAGE.VOL --shell --fullscreen`, or without the
flag in a window. `--shell` is needed because any option after the path would
otherwise start the level viewer.

### ico-pc (ICO): what it is trusted with

A prebuilt binary from one GitHub account (nathanialf/ico-pc), built from the
ico decompilation (its debug paths point to the maintainer's own build tree)
and run natively. Upstream calls all of its source MIT, the decompiled game
code included; the package says `unfree`, like the other decomp ports. The x86_64 tarball has no published `.sha256`, so its
hash was pinned on first download. `isolate = true` is not a sandbox: it moves
only `XDG_CONFIG_HOME`/`XDG_DATA_HOME` into the game's state. The game runs as
you, with network, your whole home, the GPU, audio and input devices.

Checked in v0.12.8, statically: `ico_pc` needs only libc, libm and its bundled
SDL3. It `dlopen`s libcurl for RetroAchievements, which talks to the network
only after a sign-in. The package does not provide libcurl, so the game says
RetroAchievements is unavailable. Its other `socket`/`connect` calls are local
display and graphics plumbing (`connect_unix`, the ChromeOS GPU bridge). It
`execve`s itself (a restart after a driver crash) and its own helper children.
It has no updater, and it carries no URL except RetroAchievements'. A bump
should re-check this.

The first launch has the game copy its verified `ico-ntsc.o2r` out of the CHD
headless (upstream's own extractor) into `{state}/assets`, which is marked
`.gotg-derived`, and links it into the pref dir. It runs with `--ticks 0`, so
the game exits 0 once the archive is verified, read back and loaded, before
any window; any other status fails the launch. The game reads CD and DVD CHDs
itself, so nothing is converted. The catalog's is a CD (measured on the
owner's desktop: MODE2_RAW, 451,467,560 bytes, SCUS_971.13 version 1.00).
The copy's time and size are not measured (no QA run yet): an estimated
minute or two, once; upstream asks for about 1 GB free, and the archive holds
the disc's files, at most the image's 556 MB. To keep both off a small root
drive, `GOTG_GAMES_DIR` moves the disc and `GOTG_ENV_STATE_DIR` (or
`GOTG_STATE_DIR`, which `gotg qa` also puts its runs under) moves
`{state}`. The game writes nothing outside `{state}`, but the GPU driver's
shader cache goes to `~/.cache` as for any game.

### Paper Cut (TTYD): what it is trusted with

A prebuilt binary from one GitHub account (LLCOOLT/paper-cut, MIT; the
decompiled game code in it cannot be licensed), run natively with the same
`isolate` caveat as SafeHouse: as you, with network, home, GPU, audio and input.
It loads native code mods (`.so`) and Lua from `user/mods`.

Its network, from the v0.7.1 source (`port/settings/features`, `port/src`)
and an strace of a 240 s run (`connect`/`sendto`/`bind`: no inet socket, no
Discord IPC, no listening socket):

- Contacted with no player action, and so turned off for the run (`TTYD_SET_*`,
  never written to settings.txt; the in-game switch cannot turn them back on
  under GOTG): the GitHub update check at start (`update_check`, and
  `update_auto`; the store could not take an update anyway), paper notes
  fetched from the author's Cloudflare relay at every map load (`paper_notes`;
  seen in strace before it was off) and Discord rich presence over its local
  socket (`discord_status`; seen in strace).
- Only when the player starts it from a menu, so left alone: online co-op,
  versus and rooms on the relay (`online_core`; `online_direct` and `online_lan`
  are that player's own options for a room, both 0 by default), the
  leaderboards, daily seed, raid and bingo boards (fetched when their Modes
  pages open), letters, relay playthrough (`relay_play`, 0 by default), the
  GameBanana mod browser (Mods > Browse), the stream chat sources (Twitch,
  Kick, Rumble, Pomf.tv, YouTube: only with Crowd Control, `crowd_control` 0 by
  default). Paper echoes and the weekend goal are off by default.
  These were read in the source, not exercised here.
- Crash reports are local files (`user/crash_report.txt`, `boot_fail.txt`).
  On a crash before the first frame it starts itself again as
  `--boot-fail crash <pid>` to show a message box offering Safe graphics; no
  QA run here logged a boot-fail.
- Steam: SDL3 inside dlopens `libsteam_api.so` only for its Steam storage
  backend, and neither Paper Cut nor its aurora call SDL's storage API; saves
  are plain files under `TTYD_USER_DIR`. Steam's variables are only logged and
  `SteamDeck=1` picks the Deck's first-start settings. Not run under Steam here.

The package is 458 MB in the store (three builds, one per disc region); it
reads the RVZ as it is and keeps about 30 MB of pipeline cache and art under `assets/`.
A bump should re-check this.

### burnout3-native (Burnout 3): what it is trusted with

A prebuilt binary from one GitHub account (u0rhs/burnout3-native), run
natively. The port's own code is MIT; the game code it was generated from
(`gen/`, `src/libs/`) is licensed by nobody, hence `unfree`. Its tarball
calls itself a test build and asks testers not to pass it on, though it is a
public release: the package fetches it from upstream and never mirrors it,
but a `gotg port push` of this game would. `isolate = true` is not a
sandbox: the game runs as you, with network, your whole home, the GPU, audio
and input devices.

Checked in v1.5.2, statically: `native_play` needs only libc and imports no
`socket`/`connect`/`getaddrinfo`; it `dlopen`s its renderer and D-Bus, and `execv`s
only itself (a restart); the bundled SDL 3.4.2 can `posix_spawnp` (its
URL and dialog helpers). It carries no URL but GCC's.
`b3launcher` is the part that talks to GitHub -- curl, a release check
against the API, a self-update in place, the mod list and HD-pack downloads
-- and it is not installed; neither is `b3modtool`. A bump should re-check this.

It needs the US disc, SLUS-21050, and reads the CHD the ps2 recipe makes in
place (libchdr), so nothing is unpacked: no `.gotg-derived` tree, and no disk
beyond the CHD. Its user folder is `{state}/user` (`B3PORT_USER_DIR`):
saves, `pc_settings.ini` and `controls.ini` sync; logs, screenshots and the
HD-pack cache (up to 2 GB, upstream's figure) stay local. The first run has
nothing of its own to do: no unpack, so no extra time or disk beyond GOTG
making the CHD from the catalog's 7z (about 1.7 GB; the CHD not measured).
To keep it off a small root drive, `GOTG_GAMES_DIR` moves the CHD and
`GOTG_ENV_STATE_DIR` (or `GOTG_STATE_DIR`, which `gotg qa` also puts its runs
under) moves `{state}`, the cache included. The GPU driver's shader cache
goes to `~/.cache` as for any game.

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

### TekkenTagDecomp (Tekken Tag Tournament): what it is trusted with

A prebuilt binary from one GitHub account (adanft/TekkenTagDecomp). Its
`.comment` names Ubuntu 24.04's GCC and clang, which fits the repository's
release workflow, but the build was not reproduced. The port's own code is
AGPL-3.0-only; the decompiled game code linked into the same binary is not
licensed by the project, so the package is also marked unfree. Run natively:
`isolate = true` is not a sandbox, it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`. The game runs as you, with network, your
whole home, the GPU, audio and input devices.

Checked in v0.2.1, statically: `ttt` needs only libc and `dlopen`s SDL3 (and
libspeechd for its screen reader, which is not supplied here). It does import
`socket`/`connect`/`getaddrinfo`/`sendto`/`recvfrom`/`bind`, for rollback
netplay over UDP and a matchmaking server. No server is built in, so nothing is
contacted until one is set (`net.server`). The "update check" asks that server
for an Ed25519-signed manifest and only reports it: nothing is downloaded and
nothing updates itself. It holds no http(s) URL. It `posix_spawn`s itself (a
crash guard) and `spd-say` (the screen reader). `ttt-server` and `ttt-sign` are
not installed. A bump should re-check this.

It reads the disc on every start (`TEKKEN.BIN` by sector) from a folder, an
`.iso` or a `.bin`/`.cue`, not from a CHD. The catalog's CHD is a CD
(`Tag='CHT2'`, MODE2_RAW, 309,585 frames; measured on the owner's desktop).
The first launch asks `chdman info` and runs `chdman extractcd` into
`{state}/assets/disc.cue` + `disc.bin`, which the port reads as they are, or
`extractdvd` to `disc.iso` for a DVD CHD; `extractdvd` on a CD "succeeds" and
writes a file nothing reads. Then it runs `ttt --setup` on the image, which
checks it against the USA v2.00 release (SLUS-20001) and writes its 2 MB
`ttt.dat` beside it. Memory cards (`user/saves`) and `user/settings.ini` are
outside the derived tree.

Sizes, measured: the CHD is 370,931,453 bytes and its bin 728,143,920 (owner's
desktop); `assets/` is 697 MB after the first run (sandbox QA run), kept, with
no larger peak since nothing is copied twice. The first-run time was not
measured on its own; in the QA run it and the boot fitted in the 180 s boot
wait (video and audio graded after it passed).

Off a small root drive: the disc goes where `GOTG_GAMES_DIR` says (default
`~/Games`), the unpacked image under the environment's state,
`$GOTG_ENV_STATE_DIR/<env>` (default `$GOTG_STATE_DIR/env`, and
`GOTG_STATE_DIR` defaults to `~/.local/state/gotg`). `gotg qa` puts a run's
state under `$GOTG_STATE_DIR/qa/runs` whatever `GOTG_ENV_STATE_DIR` says, so
for QA it is `GOTG_STATE_DIR` that moves it. The port writes nothing else;
the GL driver's shader cache (`~/.cache`) is the driver's.

### Pikmin 2 (Open Nectar): what it is trusted with

The `pikmin2_pc-usa` binary from Open Nectar 1.4's Linux tarball (Pikmin 2
component 0.13), prebuilt by one GitHub account (SSunnKing) and patched onto
nixpkgs; the repository has no licence. `isolate = true` is not a sandbox: it
runs as you, with network, your whole home, the GPU, audio and input devices.
It does not update itself (only the launcher does, and its Pikmin 2 install is
window-only, so dolphin-tool extracts the disc instead: ~990 MB under the
game's state, marked `.gotg-derived`). It links `socket`/`getaddrinfo`; under
strace to the title screen it opened only Unix sockets (pulse, X, nscd), and
its Discord presence is off (`OPEN_NECTAR_NO_DISCORD`). A crash writes
`pikmin2_crash.log` and hands it to `NECTAR_LAUNCHER`, which is never set.

### CrashWOC: NuWorld (The Wrath of Cortex): what it is trusted with

A prebuilt binary from one GitHub account (denzi-gh/crashwoc-nuworld), built
by its release workflow on Ubuntu 22.04 from the tagged source, with a GitHub
build-provenance attestation and a signed `SHA256SUMS` (the tarball matches
the sums; neither signature was verified here); GPL-3.0. It is the game's own
code rebuilt from the decompilation, with SDL3 linked in. Run natively:
`isolate = true` is not a sandbox, it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`. The game runs as you, with network, your
whole home, the GPU, audio and input devices.

Checked in v0.12.0, statically and in its source: it imports `socket` and
`connect` for Discord Rich Presence, a local socket (`discord-ipc-N` under
`$XDG_RUNTIME_DIR`), upstream's default on; this environment seeds `[discord] enabled = false`. Its only network
code is libcurl, dlopened by soname, for a GitHub release check, a download of
menu preview images from its own repository (pinned by sha256) and the
updater. The package puts no libcurl on its RUNPATH, the environment sets
`RECOMPLAUNCHER=1` (upstream's switch that turns the update check off) and
`NuWorldUpdater`, which replaces the install in place, is not shipped. It
`fork`/`exec`s only to open a URL or folder the player clicks. A bump should
re-check this.

The preview download has no off switch. On every launch, once the game is
running, it checks `{state}/user/previews/` for each of the 50 pictures its
built-in table names (name, size, sha256) and fetches any that are missing from
`raw.githubusercontent.com` (this build's commit, then `v0.12.0`, then
`main`). Without libcurl that fails at once, but a libcurl the launch can
reach some other way (a Steam launch's `LD_LIBRARY_PATH`, as on a Deck) would
let it fetch on every launch. So the package ships the 50 pictures from the
repository at the release tag (GPL-3.0, pinned by hash, 57.5 MB). The build
reads the table from the binary and fails unless each picture matches its size
and sha256. Before each launch, the environment links each picture into
`user/previews/`. The game only `stat`s an existing file, and a download would
replace the link rather than write into the store, so nothing is missing and
it never fetches. A picture the player put there is left alone.

It imports an ISO or bin/cue, not a CHD, so the first launch turns the
catalog's CHD back into the image it was, in `{state}/assets/iso`. It asks
`chdman info` what the CHD is: a CD (this disc is one, MODE2/2352) goes through
`chdman extractcd` to a cue and raw bin that NuWorld reads as they are, a DVD
through `extractdvd` to an ISO. `extractdvd` on a CD "succeeds" and writes a
file NuWorld refuses as "not an ISO9660 image"; the first real run failed on
exactly that. Then `NuWorld --import` checks every file against its manifest
and copies them into `{state}/assets/disc`, and the image goes.

Sizes: the catalog's CHD is 350,573,676 bytes and its bin 538,161,120 bytes
(measured on the owner's desktop). On a real-disc run there, 441 MB was kept
and about 540 MB more (the bin) used during the import; the whole run came to
657 MB. The package carries 57.5 MB of preview pictures. The first-run time is not measured; reading 538 MB and hashing
and copying 441 MB should take about a minute (an estimate).

Off a small root drive: the disc goes where `GOTG_GAMES_DIR` says (default
`~/Games`), the imported copy and the bin under the environment's state,
`$GOTG_ENV_STATE_DIR/<env>` (default `$GOTG_STATE_DIR/env`, and
`GOTG_STATE_DIR` defaults to `~/.local/state/gotg`). `gotg qa` puts a run's
state under `$GOTG_STATE_DIR/qa/runs` whatever `GOTG_ENV_STATE_DIR` says, so
for QA it is `GOTG_STATE_DIR` that moves it. The preview links take no
space; the pictures are in the package. The port writes nothing else;
the GL driver's shader cache (`~/.cache`) is the driver's.

It takes PAL v1.03/v2.01 (SLES-50386) and USA v1.00/v1.01 (SLUS-20238),
Greatest Hits included. Settings, saves and movement profiles are in
`{state}/user`, outside the derived tree; the game finds the disc through a
`user/disc` link. Each launch writes `[video] window` in `settings.toml`
(`borderless` when GOTG wants full screen, else `windowed`), since the port
has no flag for it, so the in-game window choice lasts one session. Discord
presence starts off: a `settings.toml` with no `[discord] enabled` gets
`enabled = false`; once the player turns it on, the game saves `true` and it
stays on.

### Strikers (Super Mario Strikers): what it is trusted with

A prebuilt binary from one GitHub account (new-coke/strikers; CC0 for the port
code, though the reconstructed game code in it cannot be licensed). It runs
natively with the same `isolate` caveat as SafeHouse: as you, with network,
home, GPU, audio and input. It has no self-update, update check or crash
reporter. Crash and desync reports are local files. It can't read RVZ, so the
first launch converts the disc to a 440 MB GCZ under `assets/`, which
`gotg uninstall` removes.

Its network, from the v2.0.0 source (`src/platform/online`, `discord.cpp`,
`Game/main.cpp`) and the binary:

- Two things start with no player action. Both are on by default upstream and
  off in the `strikers.ini` the launch seeds into the save set, where the
  player can turn them back on. One is a UPnP port mapping asked of the router
  at every launch, before the window opens (`online_public`; it also makes a
  hosted room ask Cloudflare's or Google's STUN server for its address). The
  other is Discord rich presence over Discord's local socket (`discord`).
  Observed: a run without the file sent an SSDP M-SEARCH to
  239.255.255.250:1900 at start. With the file, an strace of a 200 s run shows
  no inet socket at all, only X11, PulseAudio and netlink, and no Discord socket.
- Three things start only from the online panel (main menu, F5 or L+R+Z), so
  they are left alone. Read in the source, not exercised: hosting a room
  (UDP 41210), joining by address or from Discord, and the Nearby list, which
  sends a LAN broadcast every 5 s while that page is open.
- Steam: its static SDL3 lists `libsteam_api.so` for SDL's Steam storage
  backend, which loads only through `SDL_OpenUserStorage`. Neither the port nor
  aurora calls that, and saves are plain files under `STRIKERS_USER_DIR`. Not
  run under Steam here.
- Its SDL plays through ALSA alone, so the launch points ALSA at the pulse
  plugin when a PulseAudio or PipeWire-pulse server answers, under a device
  name of its own (`gotg_pulse`): a desktop's `/etc/alsa/conf.d` can point
  `default` elsewhere.

The package is 29 MB (104 MB with what it loads). A bump should re-check this.

### fzero-gx-pc (F-Zero GX): what it is trusted with

A prebuilt binary from one GitHub account (karamzov123/fzero-gx-pc, built on
its matching decomp karamzov123/fzero-gx-decomp; CC0 for the port code,
though the reconstructed game code in it cannot be licensed). It runs natively
with the same `isolate` caveat as SafeHouse: as you, with network, home, GPU,
audio and input. It has no self-update, update check, crash reporter or
telemetry. Upstream calls it a prerelease.

- Network, from the v0.1.3 source (`src/platform/online.cpp`): a UDP socket
  only for online VS Battle, which starts from `--online`, `--host`, `--join`
  or the F1 menu's "Play online" page. Nothing at start; no Discord, no UPnP.
  Observed: an strace of a 50 s headless run through the title and menus shows
  no inet socket, only two failed nscd lookups. Online play was not exercised.
- Steam: its static SDL3 lists `libsteam_api.so` for SDL's storage backend,
  which only `SDL_OpenUserStorage` loads; the port's saves are plain files.
- Disc: given the RVZ, its first start unpacks it (nod) and runs the bundled
  `tools/import_disc.py`, which rewrites the files for a 64-bit host into
  `assets/disc` (1.6 GB, about 100 s here), then deletes the unpacked image.
  The catalog's NKit disc works. `gotg uninstall` removes `assets/`; a new
  release prepares it again.
- Its card is a GCI folder per slot under `saves/`, not Dolphin's: Dolphin's
  saves are not shared.
- Sound: its SDL tries PipeWire first; the launch names PulseAudio when a
  pulse server answers, and the package leaves PipeWire out.

The package is 32 MB (206 MB with what it loads, Python included). A bump
should re-check this.

### sfa-recomp (Star Fox: Assault): what it is trusted with

A prebuilt binary from one GitHub account (Elroy1995/starfox-assault-recomp),
built by the maintainer, not by CI (the repo's workflows are only examples).
It is a static recompilation: the disc's PowerPC code translated to C. The
repo says CC0, but the code is recompiled game code, so the package says
`unfree`. The same `isolate` caveat applies: it runs as you, with network,
your home, the GPU, audio and input. Only the USA program is installed;
`sfa-eu` and the room server in the tarball are not.

From the v0.2.33 source (`recomp/runtime`) and the binary (imports, strings):

- At start, nothing goes on the network. The GitHub update check
  (`api.github.com`, then a download with `curl` or `wget` that replaces the
  program's own files) runs only from the start screen. A disc on the
  command line skips that screen, and the launch always passes one.
  `SFA_NO_UPDATE_CHECK=1` and `check_updates=0` in `launcher.cfg` are also
  set, for a start screen the player opens. An update could not write into
  the store anyway.
- Online VS (beta) connects over TCP to the project's room server (an
  address compiled in; `room_server=` in `user/online.cfg` names another)
  only after the player picks VS Mode > Online. A joining player gets a copy
  of the host's memory card. That is left as upstream ships it and was not
  exercised here. Netplay by address (`SFA_NETPLAY_HOST`/`_JOIN`) is for
  testing only and is never set.
- Its other child processes: `zenity`/`kdialog` for file dialogs and the
  fatal-error box, `xdg-open` for the mods folder, and `mkdir`/`rm`/`ls` for
  the netplay card copy. No crash report leaves the machine: a crash is
  appended to `user/crash.log`.
- It links only libc, libm and SDL2, which here is nixpkgs' sdl2-compat over
  SDL 3.4. It calls no `dlopen` of its own. SDL3 can dlopen `libsteam_api.so`
  for its Steam storage backend, but the SDL2 API it uses has no storage
  calls, so that is never reached. The card is plain GCI files.

Observed: an strace of a 270 s full-screen launch through the built launcher
(`trace=network,execve`) showed no AF_INET or AF_INET6 socket (unix sockets only: X11,
Wayland, D-Bus, PipeWire, Pulse, nscd) and no `curl`, `wget` or
dialog child. A 90 s windowed one (`openat`) showed no `libsteam_api.so`
open.

Audio: SDL3 has PipeWire, PulseAudio, ALSA and JACK backends (it tried
PipeWire, then Pulse, then ALSA). The QA run played through its pulseaudio,
so the bundled-ALSA workaround of other ports is not needed.

It reads only an ISO or GCM. The first launch converts the catalog's RVZ to
`{state}/assets/disc.iso` with `dolphin-tool` (which is marked
`.gotg-derived`). The disc is NKit (`GF7E01`, revision 0), and the ISO stays NKit.
The game checks the disc's `main.dol` against its build and plays it. Measured in a sandbox QA run: 1,326,088,192
bytes, 14 s and 26 s in two runs, beside the 1,110,731,524-byte RVZ. An ISO install is
linked, not copied. It writes only to `user/` under its working directory,
which the launch sets to `{state}`:
`user/GF7E01/card_a/*.gci` (the card) is saved, and `launcher.cfg`,
`story_pilot.cfg`, `mods.cfg` and `online.cfg` sync as settings. Mods do not
move the card. Not saved: `sfa.log`, `crash.log`, `shaders.bin`, `mods/`,
`GF7E01/textures` and `dump/`, `netplay/card_a` (a host's card) and `update/`.
Installed: 35 MB. A first run's `user/` was 50 KB. With the disc given on the
command line its graphics settings (resolution, 60 fps, 16:9, MSAA) come from
`user/launcher.cfg`, which the player edits. A bump should re-check all of
this.

### fepor-recomp (Path of Radiance): what it is trusted with

Built here from the tagged source (haegemonia76/fepor-recomp, a read-only
GitHub mirror of the author's Gitea; GPL-2.0-or-later), not a prebuilt
binary. It is a static recompilation: the disc's `main.dol` is lifted and
compiled to native code in process with Cranelift, on a Rust runtime, with
wgpu for GX and SDL3 for pads and sound. No Dolphin code. `isolate = true`
is not a sandbox: it runs as you, with network, your home, the GPU, audio
and input devices.

Read in the v0.3.5 source (`crates/`):

- Network: none. No HTTP client crate, no URL but documentation ones, no
  update check and no updater. The one socket of its own is Discord rich
  presence, a local `discord-ipc-N` Unix socket, off by default and inert
  without a `presence.client_id` (upstream ships none); the env pins
  `presence.enabled = false` at every launch.
- Crash reports and bug reports are local files (`logs/`, `bug-reports/`
  zips made only from its menu); nothing is sent.
- It spawns `ffmpeg` only to record a video from its menu; the package has
  none, so that fails. The `fepor-recomp` launcher GUI (which can run
  `xdg-open`) is not built.
- Steam: our SDL3 (GOTG's game cut, 3.4.16, sound through PulseAudio and
  ALSA, both linked) can `dlopen` `libsteam_api.so` for its Steam user
  storage, reached only through `SDL_OpenUserStorage`, which fepor never
  calls: cards and settings are plain files under `--data`. With a
  PulseAudio backend in it (the QA log says "driver pulseaudio") it needs
  no ALSA device of its own; there is no pipewire or JACK backend.

Observed: strace of one 300 s sandbox QA run (execve, socket, connect,
bind, sendto, sendmsg, openat; menus only, see below) showed no AF_INET or AF_INET6 socket from the
game, no `discord-ipc` and no `libsteam_api.so` open; its connects were
the PulseAudio, Wayland, X11 and D-Bus sockets of the session.

Files, all under `{state}`: `data/` is its `--data` folder. It wrote
`settings.toml` and `input.toml` (synced as settings),
`memcards/MemoryCardA.USA.raw` (a 16 Mbit raw card, Dolphin's format),
`playtime.toml` and `logs/session.toml`;
it also keeps `memcards/backups/`, `states/` (its F5-F8 save states),
`cheats/`, `mods/` and `screenshots/`. Saves are `memcards/**`, `states/**`,
`playtime.toml`, `cheats*` and `mods/**`. Mods change disc files and memory
only, never where saves go, and the card is per region, so there is no
profile folder to add. `logs/` and `bug-reports/` are links into
`{state}/assets`, marked `.gotg-derived`, so `gotg uninstall` removes them and
saves never carry them.

fepor-game creates a missing card unformatted. The game then calls it
corrupted and asks to format it with the cursor on No; declined, it offers
only "Start without saving" and loops back to the title. So when the
card does not exist yet, the launch puts an empty formatted one there
(`blank-card.py`, the SDK's `CARDFormat` layout; fepor derives the console
flash ID from the card, so any serial is accepted, and its own `card-info`
checks it at build time). An existing card is never touched. Seen here: the
game asked to create its file on that card, wrote `GFEE01 FIREEMBLEM8J`
(19 blocks) and saved the new game.

It reads the catalog's RVZ as it is (GFEE01, revision 0, NKit-scrubbed;
it logs "version: verified" for its `main.dol`), so nothing is unpacked or
converted: upstream's `prepare` step only copies the disc out and is not
run. Each launch analyses the program (about 5 s) and compiles it in the
background (about 30 s on two threads here), which is not cached. It needs
no AVX2 (it logs the CPU's features and ran here without). Installed: 37 MB
(369 MiB closure with SDL3 and Vulkan/GL loaders).

Not yet seen working in a window. In the sandbox (cage, software GL or
lavapipe Vulkan) it boots, verifies the disc and draws the logos and the
health-and-safety screen, then draws nothing more after about 20 s while
its guest keeps running; QA grades audio and video FAIL. Run offscreen
(`FEPOR_HEADLESS=1`) on the same disc with presses scripted by its own
`FEPOR_PAD`, it plays at 60 frames a second into the memory-card prompts.

### SA2B Recompiled (Sonic Adventure 2: Battle): what it is trusted with

A prebuilt Linux tarball from one GitHub account
(sonsegajp/Sonic-Adventure-2-Battle-Recompiled), run natively: a static
recompilation of the USA GameCube disc (GSNE8P), not Dolphin and not the
2012 PC release. The project's code is PolyForm Noncommercial 1.0.0, hence
`unfree`. Its source at the tag builds only for Windows, so the Linux
binaries are taken as published. `isolate = true` is not a sandbox: the game
runs as you, with network, your whole home, the GPU, audio and input devices.

The release holds no game code. The first launch has upstream's launcher
(`SA2BLauncher --build-only`, hidden window) recompile the disc's `main.dol`
and 95 modules to about 270 MB of C++ and build `sa2b_game.so` with the
bundled LLVM 19.1.5 clang and ld.lld; the runtime `sa2b` loads it from
beside itself. So both programs are copied into `{state}/assets/bin` (renewed,
and the module rebuilt, when the package's store path moves) and `bin/sa2b`
starts the copy `SA2B_DIR` names. The launcher checks the disc itself: the
catalog's NKit image is not the Redump dump, but its program SHA-1 is the one
upstream accepts (`e23d2e3b…`), and it builds. It reads ISO/GCM only, so the
first launch also turns the RVZ back into `{state}/assets/disc.iso` with
`dolphin-tool`, which the game reads from as it plays.

What can reach a server, read from the v1.1.0 binaries (imports, strings)
and the source at the tag:

- The launcher, at every start, asks the GitHub API for the latest release by
  running `curl` from `PATH`, and offers UPDATE, which downloads and installs
  over its own folder. Here it only ever runs for the build, with
  `PATH=/var/empty`: no curl, so no check and no update. Observed: strace of
  the whole first-run build shows no curl exec and no AF_INET/AF_INET6 socket.
- Online co-op: UDP to the author's relay (the source's default address;
  `relay=` in `coop.ini` overrides it), only when the player hosts or joins from the
  co-op menu (F1 in the game); the runtime then starts itself again with
  `--coop-host`/`--coop-join` (its `execv`). Read, not exercised.
- Discord rich presence over the local `discord-ipc-N` socket, at boot when
  `discord=1`. The first launch writes `coop.ini` with `discord=0`; after
  that the file is the player's. Observed: no `discord-ipc` connect from the
  game in a QA run.
- Its imgui can open a link in the browser (`SDL_OpenURL`) only on a click.
- No crash reporting: a crash is a stack written to `sa2b.log`.
- Steam: the bundled SDL 3.4.10 can dlopen `libsteam_api.so` for its Steam
  storage backend, reached only through `SDL_OpenUserStorage`, which `sa2b`
  does not import; the card is a plain file. Observed: `libsteam_api.so` not
  mapped in the running game. Not run under Steam here.

Observed in a 120 s QA run under strace (socket/connect/sendto/bind/execve):
after the game started, no AF_INET or AF_INET6 socket from anything; its
sockets were X11, Wayland, PulseAudio and udev's netlink. In the first-run
build's strace the one thing that probed Discord's socket was `dolphin-tool`,
during the RVZ conversion, as it does for every GameCube environment.

Its bundled SDL has the PipeWire, PulseAudio, ALSA and JACK audio backends
(JACK not provided here); QA heard it through PulseAudio.

What it writes, all under `{state}`:

- `user/` (its working directory): `saves/MemoryCardA.raw` (the card; a new
  one starts formatted, `SA2_CARD_FORMATTED`, since the game's format prompt
  defaults to playing without saving), `saves/coop/MemoryCardA.raw` (co-op's
  own card), `saves/pc/SAVEDATA/` (the saves of PC code mods, only with
  `--mods`, which the env does not pass), `coop.ini`, `settings.ini` (the F1
  menu's), `launcher.ini` if the F1 menu writes one, `sa2b.log`. Saved:
  `user/saves/**`; settings: `user/settings.ini`, `user/coop.ini`.
  `launcher.ini` and `sa2b.log` stay local.
- `assets/` (`.gotg-derived`): `disc.iso` and its stamp, `bin/` (the two
  programs, `sa2b_game.so`, `sa2b_game.txt`, stamps), `launcher.ini` and
  `setup.log` for the build, and `cache/` while it builds.
- `data/SA2B Recompiled/`: aurora's Dawn and pipeline caches and `imgui.ini`,
  per machine, not saved.

Seen after a 300 s QA run: `user/coop.ini`, `user/sa2b.log`,
`user/saves/MemoryCardA.raw` and the `data/` caches; the co-op card,
`saves/pc`, `settings.ini` and `launcher.ini` are read from the source and
the binary (relative paths, so in `user/`), not exercised.

Sizes: the download is 1,025,294,314 bytes (7z), installed as a
1,173,387,836-byte RVZ; the package is 393 MB in the store; the first launch
keeps 1.6 GB in `assets/` (the 1,381,541,888-byte ISO and a 286 MB module)
and, upstream's figure, about 1 GB more while it compiles. Upstream gives the
build as about 10 minutes on 8 threads; in a loaded sandbox on 4 shared cores
it took 60 minutes. It runs before the game, so a `gotg qa` run cannot include
it: play once (`gotg play gamecube/usa.sonic_adventure_2_battle pc`), quit,
and QA reuses `assets/`. To keep it off a small root drive, `GOTG_GAMES_DIR`
moves the disc and `GOTG_ENV_STATE_DIR` (or `GOTG_STATE_DIR`) moves
`{state}`. The GPU driver's shader cache goes to `~/.cache` as for any game.
A bump should re-check all of this.

### Red Three (Rogue Squadron III: Rebel Strike): what it is trusted with

A prebuilt AppImage from one GitHub account (TypingTurtle/red_three, a fork of
gminustwo/red_two), checked against the release's `SHA256SUMS.txt`. It is a
static recompilation: the release holds the game's code translated to C++
and compiled, and none of its data. MIT for the recompiler and runtime; the
package says `unfree` because of the recompiled game code. It cannot be built
from source here, because a build translates the player's own disc. `isolate = true`
is not a sandbox: it runs as you, with network, your whole home, the GPU, audio
and input devices.

It is built for x86-64-v3. A CPU without AVX2 stops at the first instruction
with SIGILL (upstream issue #33, open). A Deck and any desktop CPU from
Haswell or Zen on have AVX2. The sandbox that QA'd this has no AVX2.

What can reach the network, read from the v0.3.2 source and binary (imports, strings):

- The binary imports no `socket`/`connect`/`getaddrinfo`. All of its HTTP goes
  through libcurl, which it `dlopen`s (`libcurl.so.4`, `libcurl-gnutls.so.4`) and
  the package does not provide, so on its own it cannot fetch anything.
  Not tested: an inherited `LD_LIBRARY_PATH` that carries a libcurl.
- At boot: the GitHub update check (`api.github.com/repos/…/releases/latest`
  on a worker thread) when `check_updates` is on, which is upstream's default.
  The env passes `R2_SET=check_updates=0;…` on every launch, so a player's
  `settings.ini` cannot turn it back on. Installing an update is a menu action
  that replaces `$APPIMAGE`, which is never set here.
- At boot, only if the player turned it on: RetroAchievements login and the
  disc hash (`achievements`, off by default). Sign-in happens from the
  Achievements page, and the token it gets back is stored in `settings.ini`.
  Left as upstream ships it.
- From a menu or `--import-dolphin` only: Dolphin import. This reads saves,
  textures and codes from `$XDG_DATA_HOME/dolphin-emu` (here `{state}`),
  `~/.var/app/…dolphin-emu` and `~/.dolphin-emu`. It is local, not network.
- No Discord, no crash upload: a crash or a stall writes into `logs/`. It
  `execv`s only itself (a restart). On SteamOS it `posix_spawn`s
  `steamosctl set-cpu-scaling-governor` (`full_cpu_speed`).
- Steam: its SDL3 has the `storage-steam` backend, which `dlopen`s
  `libsteam_api.so`, but neither Red Three nor its aurora calls
  `SDL_OpenUserStorage`. The card is a plain file.

Observed: under strace (network, openat, execve), a boot run under
`qemu-x86_64 -cpu max` without graphics showed no socket, no `connect` and no
`libsteam_api`/libcurl open. It got as far as the DSP crash noted below, about
8 s in. The graphics and audio path was not traced.

Its SDL3 has PipeWire, PulseAudio and ALSA backends. In QA it played
through PulseAudio, so it needs no ALSA device of its own.

Everything it writes goes under `{state}/redthree` (`RECOMPLAUNCHER_DATA`):
`saves/GLRE64_A.raw` (the card, pinned by `R2_CARD_A`, because otherwise a
`saves/` folder in the working directory wins; the first launch puts a
formatted, empty 59-block card there, made by upstream's own formatter,
because Red Three creates a new card unformatted and the game then stops to
ask for a format), `settings.ini` (written when a setting
changes; it also keeps the cheats tab's passcodes and any RetroAchievements
token), `input.json`, `codes.ini` (cheats, if made), `imgui.ini`, `states/`
(F5 save states), `logs/` (session logs, `freeze_*.txt`), `cache/` (Dawn and
pipeline caches) and `textures/` (Dolphin-format packs from its Mods page). It has no
mod or alternate profile with saves of its own: a texture pack changes no
save path. The saves glob is `redthree/saves/**`. Riding along as settings:
`settings.ini`, `input.json`, `codes.ini`. States, logs, caches, packs
and `imgui.ini` stay on the machine. The `config/dolphin-emu` and
`config/pulse` files beside it come from GOTG's platform and QA, not from the game.

It needs the USA disc, GLRE64 revision 0. It reads the catalog's RVZ (NKit, as
`dolphin-tool header` and the client's warning say) directly. Its header
check passes, nothing is converted and nothing is derived. Installed: 101 MB
in the store (24 MB AppImage). After a run, `{state}` held 34 MB, nearly all
of it cache. The first start compiles about 3,800 shaders behind a progress
screen (upstream: about 45 s on a fast PC).

Tested only in a sandbox without AVX2, by running the same binary under
qemu-user `-cpu max` (not shipped). It read the disc, brought aurora up on
GLES (llvmpipe), opened PulseAudio and started the game's SDK. At the DSP ucode
boot it died with SIGSEGV in `musyxDspMail`, at the same point in each of
three runs. Whether that is qemu or the game is unknown, so nothing here has
seen it play. A bump should re-check all of this.

### MKDD-NX (Mario Kart: Double Dash!!): what it is trusted with

A prebuilt binary from one GitHub account (digdat0/mkdd-nx, MIT for its own
code; upstream calls it AI-assisted). It is a static recompilation: the
recompiled game is generated from the disc and is not in the source, so it
cannot be built here, and the package says `unfree`. The Linux AppImage's one
binary is patched onto nixpkgs' SDL2 (sdl2-compat on SDL3) and libusb. `isolate = true` is not a
sandbox: the game runs as you, with network, your whole home, the GPU, audio
and input devices.

Its network, from the v2.1.4 binary (not stripped; read with objdump) and an
strace of a 120 s run to the title and the attract races (`trace=network`: no
`AF_INET`/`AF_INET6` socket at all, only X11, D-Bus and netlink):

- At boot, nothing in the strace. There is no DNS (`getaddrinfo` is not imported), no TLS
  library, no URL but the release page's text. On Linux `update_init` and
  `update_start` are empty and `update_status` returns a fixed "new AppImage
  on GitHub" message; `auto_update=0` is still written to `windows.ini`.
- Only when the player starts it from a menu (read, not exercised): LAN play
  (`-` > Multiplayer > LAN play, then Restart now and Wi-Fi mode; the
  GameCube's BBA LAN game tunnelled over UDP) and Online party (a lobby one
  machine on the same network hosts). Both are UDP sockets with
  `SO_BROADCAST`, found by broadcast on the local network or sent to a
  `lan_peer` address the player sets; `onl_local_ip` `connect`s a UDP socket to
  192.0.2.1 to learn the local address, which sends nothing.
  `onl_open` is also reachable from `env_init` (not traced back to what
  gates it); it opened no socket in the boot strace.
- Crash reports are local (`logs/crash.log`). It `execv`s only `$APPIMAGE`
  (the LAN "Restart now"), and `dlopen`s only libusb, for Nintendo's GameCube
  adapter.
- Steam: no `libsteam_api` use of its own. SDL3 under sdl2-compat carries its
  Steam storage backend, but that is SDL3's storage API, which SDL2 has no
  call for; no `steam` path was opened in the strace. Not run under Steam here.

It takes only the USA disc, GM4E01 (it checks `main.dol`'s SHA-1), and reads
the catalog's NKit RVZ as it is: `dolphin-tool header` on the 7z's
`.nkit.iso` says GM4E01, revision 0, and the RVZ GOTG makes from it booted in
QA. The game keeps its folders beside `$APPIMAGE` and `chdir`s there, so the
launch points `$APPIMAGE` at a link to the game in `{state}/user`. What it
writes there: `logs/` (`mkdd.log`, `stderr.log`, `boot.txt`,
`mkdd_trace.log`, their `.prev` copies, `crash.log`), `config/glprog.bin` and
`shaders.bin` (shader caches, about 1.3 MB), `config/windows.ini` (rewritten
whole), `config/settings.ini` and `color.ini` once something is changed in
its menu, and `save/card_a/*.gci` with `save/backup/` once the game saves.
Saves are `user/save/**`; `settings.ini`, `color.ini` and `windows.ini` ride
along as settings; logs and shader caches stay local. `mods/` is a link to
`{state}/assets/mods`, marked `.gotg-derived`: the game writes its trick
tracks and coin layouts there on every start (26 MB, from itself and the disc),
and any mods the player adds there go with `gotg uninstall` too. It does not
share Dolphin's card. The GPU driver's shader cache goes to `~/.cache` as for
any game, and on a machine with no session bus SDL's D-Bus autolaunch writes
`~/.dbus`.

The package is 62 MB in the store; the download is the 330 MB 7z, kept as a
401 MB RVZ. Full screen is `fullscreen=` in `config/windows.ini`, written each
launch. Under software GL (QA here) the first start spends tens of seconds in
llvmpipe compiling shaders, during which the picture is black or still. A bump
should re-check all of this.

### TSSM Dehydrated (The SpongeBob SquarePants Movie): what it is trusted with

A prebuilt binary from one GitHub account (aidp2/tssm-ports), the v0.9.10
Linux tarball; upstream says CC0 for all of it, the decompiled game code
included, which is not theirs to give, so the package says unfree. Run
natively: `isolate = true` is not a sandbox, it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME`. The game runs as you, with network, your
whole home, the GPU, audio and input devices.

What can reach a network, read in the v0.9.10 source and the binary's imports
(`socket`, `connect`, `sendto`, `posix_spawnp`, `dlopen`):

- **Updates**: GitHub's releases API and downloads, through a `curl` it
  spawns, only on Settings, Updates, "Check for updates", or at every start
  with `[update] check_at_start` on (off by default). Every launch writes
  `[update] enabled = off`, and the package leaves out `tssm-update` and its
  marker, without which it never installs one (nor could it, into the store).
- **Co-op**: UDP only. Opening the settings window's Co-op tab broadcasts a
  search for games on the local network (port 2172); hosting listens on 2171
  and answers that search; joining sends to the address typed. No relay, STUN
  or UPnP server is named. Every launch writes `[coop] mode = off`, so nothing
  hosts or joins at start.
- `xdg-open` for links and folders in its menus, `zenity` for a folder
  picker; neither is used unless clicked.
- No crash reporter or telemetry: `crash.log` stays in `{state}/data/tssm`.
- SDL3 is built in, and its `.note.dlopen` lists `libsteam_api.so` (SDL's
  Steam storage). The game never opens SDL storage, so it is never loaded.

Observed, `strace -f -e trace=%network,execve,openat` over one sandbox QA run
(60 s, to the title screen, full screen): the game made no `AF_INET` or
`AF_INET6` socket, only Unix sockets (X11, PulseAudio, D-Bus); it never
opened `libsteam_api.so` and executed nothing (no curl). The Co-op tab, an
update check and hosting were not tried. A bump should check this again.

The first launch extracts the disc with `dolphin-tool extract` into
`{state}/assets/disc` (`files/`, `sys/`): 834 MB from the catalog's 698 MB
RVZ (the NKit-processed USA Rev 1 disc, GGVE78; the port names no revision
and took it), about 6 s here. It does that again when the install or the
port version changes. A failed one keeps nothing, and the tree carries
`.gotg-derived`.

What the game writes under `{state}`, and what is in the save set:

| Path | Saved |
|---|---|
| `data/tssm/saves/**` (both card folders, `second/`, ghosts, challenge records) | yes |
| `data/tssm/mods/<name>/saves/**` (where saves go while a mod is on) | yes |
| `config/tssm/config.ini` (bindings, video; the launch rewrites `video.mode`, `update.*`, `gui.launcher`, `coop.mode`) | yes |
| `config/tssm/codes.ini` (its cheat codes file, beside config.ini; not seen written in QA) | yes |
| `coop_files.cache` in either saves folder | no, excluded |
| `data/tssm/last_run.log`, `last_run.prev.log`, `crash.log`, `mods/mods.log`, the mods themselves | no |
| `assets/` (extracted disc) | no |

It also takes lock files in `/tmp` (`tssm-log-*.lock`, `tssm-saves-*.lock`).
The GL driver's shader cache (`~/.cache`) is the driver's. It does not read
Dolphin's memory card (its Saves tab imports and exports GCI by hand), so it
has its own save set. Full screen is `[video] mode = borderless`, windowed is
`windowed`; the binary has no option for it.

### Pokémon Colosseum (Orre Launcher's port): what it is trusted with

Built here from source (`pkgs/colo-port`) at the pins Orre Launcher v0.7.1
builds on a player's PC: chasem-dev's port (its own GitLab; no licence file)
and the pkmn-colosseum decomp (MIT), with mGBA (MPL-2.0) inside. No game data
is in the build; the disc is read at run time. The Electron launcher is left
out: it updates itself and the game, and reports to its online-count server
every 10 minutes. `isolate` is not a sandbox: the game runs as you, with
network and your home.

The game itself (v2026.12.11.1 source) opens a socket only when told to by an
environment variable only the launcher sets: `COLO_LINK` (TCP to the launcher
on loopback), `COLO_ONLINE` (online battles, loopback to the launcher, which
relays to its server), `COLO_MULTIPLAYER` (co-op over UDP to a host it is
given). The launch sets none. No updater, no telemetry; crash reports are
written under `{state}/logs` and sent nowhere. It dlopens only the Vulkan
loader and libusb (GameCube adapter); the SDL3 under nixpkgs' sdl2-compat
can dlopen `libsteam_api.so`, but only for SDL3's storage API, which an
SDL2 program cannot reach. An strace of a 300 s QA run (title screen and
attract demo) saw the game open only AF_UNIX and AF_NETLINK sockets.

The port reads only ISO/GCM, so the first launch converts the RVZ with
dolphin-tool into `{state}/assets/GC6E01.iso` (631 MB from the NKit dump),
again when the install changes. The in-game Settings screen
is not kept between launches: the launcher keeps it, and it is not here.

### Luigi's Mansion Recompiled: what it is trusted with

A prebuilt binary from one GitHub account (rob646464/luigis-mansion-recompiled),
run natively: a static recompilation on aurora, not a Dolphin core. The port
itself carries no licence; its lm-decomp and dusklight parts are CC0, aurora
MIT, the bundled LLVM Apache-2.0 WITH LLVM-exception. `isolate` is not a
sandbox: the game runs as you, with network, home, GPU, audio and input.

It also runs a compiler. The first start recompiles the disc's `main.dol` to
source and builds it with the clang and ld.lld in the package into
`assets/game/GLME01/module.so`, which it then `dlopen`s: 311 s on 8 shared
sandbox cores, about a minute on a desktop by upstream's account. It rebuilds
by itself when the program's version moves. Only the USA disc (GLME01 rev 0,
`main.dol` SHA-1 checked) is passed; its own check found all 847 files of
the catalog's NKit RVZ matching the retail disc.

Its network, from the v1.1.8 source (`src/port/update.cpp`, `src/recomp/dsu.cpp`)
and its imports (`socket`, `connect`, `getaddrinfo`, `bind`, `dlopen`):

- At boot, with no player action: the update check, one GET to GitHub's
  releases API through a `dlopen`ed libcurl. Turned off for the run
  (`LM_UPDATE_CHECK=0`, never written to settings.ini). The package also
  ships no libcurl, so the F1 > Game > Updates button reports it missing; the
  store could not take an update anyway. Steam's `LD_LIBRARY_PATH` could
  provide one, which is why the variable is set.
- Only from a menu: that Updates button, and the DSU (cemuhook) pad client,
  UDP to 127.0.0.1:26760 or hosts the player types, off by default
  (F1 > Controls). Mod and texture-pack pages open in the browser.
- Observed: an strace (`network`, `execve`, `openat`) of a 200 s launch through
  the built environment saw no inet socket (unix sockets only: Wayland,
  nscd, D-Bus) and no libcurl or `libsteam_api.so` opened; the game was still
  preparing shaders then. Without the variable the same binary looked for
  `libcurl.so.4` at start and found none. The menu paths were read, not run.
- Crash reports are local (the log and `last_run_state.ini`). It `execv`s only
  itself (a data-folder move), and spawns clang, ld.lld and `tar` (updates).
- Steam: SDL3 inside can `dlopen` `libsteam_api.so` for its Steam storage
  backend, but neither the port nor its aurora calls SDL's storage API.

What it writes under `{state}`:

- `assets/` (`.gotg-derived`, never saved): `game/` (the module, 31 MB),
  `hidden_mansion/` (empty with one disc), `mods_cache/` and `cache/` (Dawn's
  and aurora's pipeline caches, 25 MB). The first three are links from the
  data folder.
- `data/Luigi's Mansion Recompiled/`: `last_run.log` and `previous_run.log`
  (the launcher), `disc_check_GLME01.txt`, and screenshots and mods if made.
- `config/Luigi's Mansion Recompiled/`: `install.ini` (the disc's path),
  `last_run_state.ini`, and `settings.ini` once F1 changes anything.
- `user/` (`LM_CARD_DIR`): `USA/Card A/` (the memory card), `imgui.ini`,
  and aurora's `controller_ports.dat` / `keyboard_bindings.dat` once pads are bound.

The save set is `user/USA/**`; `config/*/settings.ini` and `user/*.dat`
ride along with it. Dolphin's card is not shared: the port keeps its own.

The package is 474 MB in the store (clang and ld.lld are most of it), from a
153 MB download. A bump should re-check this.

### DKR-R (Diddy Kong Racing): what it is trusted with

**Who builds it.** One GitHub account, ThatGuyMcd, publishes and uploads the
release (ThatGuyMcd/DKR-R). It ships a self-contained AppImage built off-CI
on Ubuntu 24.04 (`.comment`: GCC 13.3.0-6ubuntu2~24.04.2) by the repo's
`scripts/Package-Linux-AppImage.sh`. The repo's CI only runs tests: no
workflow builds or uploads a release, and no build is reproducible. So the
binary is the maintainer's word that it was built from the tag.

**Source and licence.** The tag `Version1.0.25` (5209b02) is public. Its
commit time, 2026-12-26 22:22Z, matches the binary's file time of 22:24.
`main` is ahead of the tag only by `.github/tidy-skip.txt`. The project's
own code is MIT. The executable links N64ModernRuntime, so the README puts
the combined binary under GPL-3.0 and points to the tag plus its prepare
scripts as the corresponding source. The recompiled game code is generated
from the ROM and is not in the repo, so the package says `unfree`.

**What it is trusted with.** It is pinned by sha256 (`429a867c…c0bc408`,
which matches upstream's `SHA256SUMS.txt` and GitHub's asset digest). It is
unpacked with `appimageTools.extract` and patched onto nixpkgs SDL2
(sdl2-compat), SDL3, curl and GTK. The bundled Ubuntu libraries, its own
SDL3 and the 160 MiB "classic" runtime are dropped; that runtime only serves
online Compatibility Mode with v1.0.20–21 players. `isolate = true` is not a
sandbox: the game runs as you, with your home, the GPU, audio and input. It
reads the ROM and writes `{state}/dkr-r` (`--config`), plus a copy of the ROM
there. Nothing is written to its store directory or the working directory:
strace and a listing after the runs show writes only under `{state}`.

**Network: what it contacts by itself, and when.** The binary imports
`socket`/`connect`/`getaddrinfo` and links libcurl. An strace of a real
`--rom` launch **with** network showed two connections within 1.3 s, with no
launcher on screen and no input:

- The Mod Store fetched its catalogue from
  `dkr-mod-library-api.ross-macgregorbars.workers.dev`, three requests.
- Friend presence opened a PeerJS WebSocket (`0.peerjs.com`) and kept it
  alive with a heartbeat every 5 s.

Both are started unconditionally in `runtime_ui.cpp` (`store::service().configure`,
`friend_service().configure`), and no setting or variable stops them;
`appear_offline` only hides you. So the default launch runs DKR-R through
`dkr-r-offline` (pkgs/dkr-r/offline.sh). That wrapper uses a user namespace
that owns a network namespace with only loopback up. Loopback is kept for
the input helper, which talks to the game on 127.0.0.1. The player is mapped
back to their own uid.

- Checked over 4 min 19 s of a real launch: the title, then the attract
  races. The trace had 256 outward `connect`s, every one `ENETUNREACH`, and
  no other traffic.
- If a machine refuses user namespaces, the wrapper refuses to start the
  game and names the `online` variant; it never falls back to network.
- `nix/checks/dkr-r.nix` holds both paths to that.

**Network the player asks for.** `gotg play n64/usa.diddy_kong_racing_rev1
online` runs the same binary with network and opens its launcher, for
lobbies, on the same saves. Starting it is the player choosing the network.
From then on it can contact:

- the two hosts above, at start;
- `dkr-mod-library-api…workers.dev` and its `wss://…/v1/online/connect`, for
  the lobby directory, the Mod Library, leaderboards and profile pictures;
- `dkrr-portable.ross-macgregorbars.workers.dev`, for rooms and friends;
- `positron-portal.com`: the invite-link page, opened in a browser, and the Origin the Mod Store names;
- other racers directly (WebRTC/UDP; the code also has LAN discovery and
  port mapping), in a lobby;
- cloud saves, after a Discord sign-in, through the Mod Library API.

**Updates.**

- The signed self-updater (Ed25519 over `DKR-R-update.json`/`.sig`) checks
  `api.github.com/repos/ThatGuyMcd/DKR-R/releases` and downloads from
  `github.com/…/releases/download/`.
- Its only automatic check runs when the launcher's first frame is drawn
  (`update_service.cpp`, `Service::startup`). It is skipped when
  `{config}/updates/preferences.json` says `"automatic": false`, which the
  preLaunch writes at every launch.
- The default launch never draws the launcher (`--rom`), and it has no
  network anyway. In `online`, the check runs only when the player presses
  "Check for updates".
- An install could not replace a read-only store path in any case.
- A pinned old version keeps starting: the checked launch had no network at
  all and went into the game, and upstream says a failed check "does not
  stop offline play" (docs/UPDATES.md).
  Upstream releases often (28 in four months), so a bump means re-reading the
  list of hosts above.

**Crash reports** go to `dkr-crash-reports.ross-macgregorbars.workers.dev`
only after a "yes" to the port's question. `DKR_CRASH_REPORTS=decline`
answers "no" at every launch.

Full screen is `window_mode` in `dkr-port-settings.ini` (0 windowed,
1 full screen), written from `$gotg_fullscreen`. There is no command-line
flag; the binary takes only `--rom`, `--config`, `--timeout` and test-only
options (`Usage:` in its own output).

### Rocket-R (Rocket: Robot on Wheels): what it is trusted with

**Who builds it.** ThatGuyMcd, who also makes DKR-R, publishes and uploads
the release (ThatGuyMcd/Rocket-R). The AppImage was built off-CI on Ubuntu
22.04 (`.comment`: GCC 11.4.0-1ubuntu1~22.04.3). The repo has no workflows,
so no build is reproducible, and the binary is the maintainer's word that it
was built from the tag. The tag is spelt `v.1.0.1` (d64e42a, 2026-09-27 22:40Z);
the binary's file time is 20:39Z the same day. The portable Linux tar only
wraps the same AppImage, byte for byte.

**Source and licence.** GPL-3.0, and the tag is public. The recompiled game
code is generated from the ROM and is not in the repo, so the package says
`unfree`. It accepts only the US ROM (`NSUE`, 12 MiB, SHA-1 622d71a4…); the
catalog's file is that ROM.

**What it is trusted with.** It is pinned by sha256 (`82048c0d…18ee`, which
matches GitHub's asset digest). It is unpacked with `appimageTools.extract`
and patched onto nixpkgs SDL2 (sdl2-compat), GTK and GLib. The 70 bundled
Ubuntu libraries are dropped. `isolate = true` is not a sandbox: the game runs
as you, with your home, the GPU, audio and input. It reads the ROM and writes
`{state}/rocket-r` (`--config`): settings, logs, mod bookkeeping, saves and a
12 MiB copy of the ROM. Mesa's shader cache goes to `{state}/.cache`. An
strace of a real launch showed writes only under `{state}`: nothing in the
store and nothing relative to the working directory.

**Network: none.** Unlike DKR-R, Rocket-R has no network code:

- `nm -D` lists no `socket`, `connect`, `getaddrinfo` or curl imports. It
  links only SDL2, GTK/GDK, GLib and libstdc++, and dlopens only `libvulkan`.
- It holds no `http`/`wss` URLs.
- The v.1.0.1 source has no socket, curl or HTTP code. The Mods tab's
  Browse list is bundled, and the README says the catalogue is offline.
- An strace of two real launches (130 s, and about 110 s that went on through
  the 3D title to the file select) showed no `AF_INET`/`AF_INET6` socket at
  all. The only sockets were local: X11, PulseAudio, nscd and a netlink
  uevent socket.

So it runs plainly, with no offline wrapper and no `online` variant. It has
no self-updater and no update check to turn off. `nix/checks/rocket-r.nix`
fails if a bump starts importing network calls, so this paragraph gets
re-read then.

Full screen is `window_mode` in `rocket-r-settings.ini` (0 windowed,
1 full screen), written from `$gotg_fullscreen`. Checked under openbox: 1 gave
a 1920x1080+0+0 window, 0 a 1440x900 decorated one. The binary takes only
`--rom`, `--config`, `--launch`, `--install-mod` and `--without-mods` (its
`--help`). `--launch` starts the game past its launcher.

Saves are N64ModernRuntime's EEPROM under `rocket-r/saves/` (Original
Game) and `rocket-r/mod-saves/<profile>/` (each mod profile).

The package is 26 MiB, and its closure is 358 MiB (mostly GTK), from a 21 MiB
download.

### Project Midas (GoldenEye 007): what it is trusted with

**Who builds it.** murkantor publishes and uploads the release
(murkantor/Project-Midas). The repo has a build workflow, but its runs for the
v1.1.0 tag failed, so the Linux zip was built off-CI on Ubuntu 24.04
(`.comment`: GCC 13.3.0-6ubuntu2~24.04.2). Its README says "built from
9930e8cc9", which is the tag's commit; that is the maintainer's word. The
package uses the `linux` zip (sha256 `334d18aa…f87f`, which matches GitHub's
asset digest). The `steamdeck` zip is the same build for the Deck; it is not
used.

**Source and licence.** The repo's `LICENSE` is MIT, but only for the Project
Midas code: the port layer (`port/`), its scripts and tools, and its own changes
to the game source. It says the decompiled game code (`src/`, `include/`,
`assets/`) comes from the GoldenEye decompilation, which has no licence, and it
grants no rights to it. That split is why GitHub shows NOASSERTION. The binary
holds that game code, so the package says `unfree`. It needs the stock USA cart
(12 MiB, SHA-1 abe01e4a…), which is the catalog's file.

**What it is trusted with.** The binary is patched onto nixpkgs' SDL3, and the
bundled `libSDL3.so.0` is dropped. `isolate = true` is not a sandbox: the game
runs as you, with your home, the GPU, audio and input. It reads the ROM
(`--rom-file`) and writes only `{state}/midas`, which `GE_ROOT` makes its root
in place of the binary's folder (the store): `midas.ini`, and in `Data/` the
save (`Saves/midas.sav`), profiles, weapon sets, match settings, per-device
settings, logs and `shaders.txt`. The read-only files it looks for in its root
(the controller databases, `ProjectMidas.syms`, `Data/shaders_base.txt`) are
linked there from the store. Mesa's shader cache goes to `{state}/.cache`. An
strace of a real launch showed writes only under `{state}` (and PulseAudio's
runtime directory): nothing in the store and nothing relative to the working
directory.

**Network: none.** The release notes list netplay as in development; v1.1.0 has
no network code:

- `nm -D` lists no `socket`, `connect`, `getaddrinfo`, curl or `dlopen`
  imports. It links only SDL3, libstdc++, libm, libgcc_s and libc.
- Its only `https://` string is the log sanitiser's (it masks URLs in logs).
- The v1.1.0 port source has no socket, curl or HTTP code, and no update check.
- An strace of a real 150 s launch through `gotg-play` (from a fresh state,
  through the intro and the attract mode) showed no `AF_INET`/`AF_INET6`
  socket. The only sockets were local: X11, PulseAudio, D-Bus, nscd and
  netlink.

So it runs plainly, with no offline wrapper and no `online` variant. It has no
self-updater and no update check to turn off. `nix/checks/project-midas.nix`
fails if a bump starts importing network calls.

Full screen is `fullscreen` in `midas.ini`'s `[display]` (`windowed`,
`fullscreen` for a borderless window over the display, `exclusive`), written
from `$gotg_fullscreen`. Full screen is the game's default, so a fresh full-screen
start leaves `midas.ini` for the game to write with its defaults. Checked
under openbox on 1920x1080: windowed gave a 640x480 decorated window, full
screen a 1920x1080+0+0 one. The only command-line option it takes is
`--rom-file` (`romdata.c`); the rest are `GE_*` variables.

The package is 33 MiB, and its closure is 364 MiB, from a 14 MiB download.

### BlueWake (The Wind Waker): what it is trusted with

A prebuilt AppImage from chrissotraidis/bluewake: a static recompilation (DolRecomp)
on RecompCore, a Dolphin-derived runtime, drawn by aurora. The host is GPL-3.0.
`gGZLE01_recomp.so` is code translated from the game, so the package is unfree,
and it cannot be built here without a disc. It runs natively with the same
`isolate` caveat: as you, with network, your home, the GPU, audio and input.
It needs AVX2: even `--help` dies with SIGILL without it, and the preLaunch says so.

Read from the v0.14.0 binary (imports, strings, `objdump`) and its source zip:

- Network: neither the host nor the module imports `socket`, `connect` or
  `getaddrinfo`, and no curl or TLS library is linked or dlopened. There is no
  update check, telemetry or crash uploader: crash reports are local
  (`logs/crash-<pid>.log`). `SDL_OpenURL` only opens a local folder, from the
  settings menu. Observed: strace of one run (under qemu-user, as far as window
  creation) showed two AF_UNIX sockets and no inet socket. No full play session was traced.
- Steam: `BLUEWAKE_STEAM=0` only turns off its Game Mode detection, which offers
  "Add to Steam" (writing `shortcuts.vdf`) in the setup window and behind
  `--add-to-steam`. Neither runs with `--disc`. It has nothing to do with
  `libsteam_api.so`: SDL3 dlopens that only through `SDL_OpenUserStorage`,
  which nothing in the binary calls. In the strace above, `libsteam_api.so` was never opened.
- Audio: its SDL3 has PulseAudio, ALSA, disk and dummy drivers, and no native
  PipeWire or JACK driver. A PipeWire desktop needs pipewire-pulse or the ALSA
  plugin. In the sandbox QA (under qemu-user, about a tenth of full speed)
  it opened a PulseAudio stream, and the title sequence reached the recording
  with sound (peaks of -13 dB).
- A launch killed in its first 600 frames leaves `launch.pending`. The next
  launch then starts in safe mode (Fast sound, 4:3, a window, no mods) for that session.

The catalog's RVZ is GZLE01 revision 0, NTSC-U (`dolphin-tool header`), and
NKit-processed. BlueWake refuses compressed Dolphin images. So the first launch
converts the RVZ to ISO with dolphin-tool into `assets/disc.iso` (1.09 GB, still NKit),
stamped with the RVZ's size and mtime only after the conversion succeeds.
BlueWake checks the id and main.dol's SHA-1, accepts that ISO, and unpacks main.dol and
its 415 RELs (11 MB) into `assets/data/disc-import-*`. `assets/data` is its
data folder (also logs and the launch marker). The card (`user/GZLE01.card`,
a raw 4 Mbit image of its own, not Dolphin's) and `user/sram.bin` are named
into `user/` and saved. `settings.ini` and aurora's bindings sync as settings,
and save states stay on the machine. `gotg uninstall` removes `assets/`.
Sizes: 755 MB download, 881 MB RVZ, 743 MiB package (891 MiB closure), and
about 1.1 GB under `assets/` after the first run.

### sms-pc-port (Super Mario Sunshine): what it is trusted with

MIT, built from source: chasem-dev/sms-pc-port with its decomp (sms-english,
CC0) and mod SDK at the commits SMS Launcher v1.3.0 pins. Upstream ships no
binary, so the first launch compiles it with the Nix toolchain (about 15
minutes on four cores) into `~/.local/state/gotg/env/<env>/assets/port`
(183 MB) and converts the RVZ to the ISO it reads, `assets/disc.iso` (1.1 GB
from the NKit dump). `gotg uninstall` removes both; a nixpkgs or port bump
compiles again. `isolate` is not a sandbox: the game runs as you, with
network, your home, the GPU, audio and input devices.

The launcher (Electron), which self-updates and sends a check-in every five
minutes, is not used. The game has no updater or telemetry; its online play
opens a socket only with `SMS_MULTIPLAYER=host|join` and Discord presence only
prints to stdout with `SMS_PRESENCE=1`, both set off here. Vulkan is not built
(its dependencies download at configure time); it draws with OpenGL.

### Foxhollow (Star Fox Adventures): what it is trusted with

Built here from JackPriceBurns/foxhollow's tagged source (the port's code is
CC0; the decompiled game code is marked unfree). Upstream's Linux binary reaches
players only through its launcher's CDN, which this never runs. Linked in are
upstream's prebuilt static Dawn (encounter/dawn) and nod (encounter/nod), the
packages aurora downloads by default. As with SafeHouse, `isolate` is not a
sandbox: the game runs as you, with network, home, GPU, audio and input.

Checked in v1.0.30: borealis' updater, Sentry and Discord are compiled out,
and its crash handler only prints. The one network path is mod multiplayer, a
WebSocket to a relay named in a file that `FOXHOLLOW_MULTIPLAYER` points at.
Only the launcher writes that file, and the launch unsets the variable. A QA
run under strace opened only Unix and netlink sockets. It reads the RVZ
directly, so nothing is extracted: the disc is the 432 MB download, installed
as a 525 MiB RVZ. The port's closure is 382 MiB. A bump should re-check this.

### OpenRAC (Ratchet & Clank, Going Commando): what it is trusted with

Prebuilt by OpenRAC's own CI (GitHub Actions) and taken out of the launcher's
`.deb` (launcher-v1.2.0): the game programs `openrac-rac1-ntsc` and
`openrac-rac2-ntsc2`, their `libopenrac-shaders.so`, and the stdlib-only
Python extractor, run by nixpkgs' Python rather than the bundled one. The
Tauri launcher is never run or installed. Licences: port and launcher
GPL-3.0+, the decomps GPL-3.0 (rac1 PAL) or MIT (Lombyte, rac2-decomp), the
extractor MIT; none covers the games, which come from the disc. `isolate =
true` is not a sandbox: it moves only `XDG_CONFIG_HOME`/`XDG_DATA_HOME` into
the game's state. The game runs as you, with network, your whole home, the
GPU, audio and input devices.

Checked in 1.2.0, statically: neither game program nor the shaders library
imports `socket`/`connect`/`getaddrinfo`, and none `dlopen`s a network
library (they `dlopen` SDL3's display, audio and input libraries, and
`libsteam_api.so`, which is not shipped). They do import `fork`/`execvp`/
`system`, which SDL uses for zenity message boxes. The extractor imports no
`socket`, `urllib.request` or `http`, and says "nothing is downloaded". Only
the launcher updates itself (Tauri updater, GitHub releases) and fetches mods,
and it is never run here. A bump should re-check this.

The first launch unpacks the CHD to a temporary ISO, has the extractor write
the disc's files (about the disc's size: 4.2 GB for Ratchet & Clank, 3.8 GB
for Going Commando v2.00, upstream's figures) and the levels, then drops the
ISO. Peak use is about twice the disc plus
the levels. Upstream's optional enhanced-lighting bake is not run. Its
extractor refuses a disc whose boot executable is not the one it knows:
`SCUS_971.99` v1.00 for Ratchet & Clank and `SCUS_972.68` v2.00 for Going
Commando. The CHD is read back by its own track type: `extractdvd` for a DVD,
`extractcd` and a 2048-byte-sector ISO from its first track for a CD (both
games are DVDs; `extractdvd` on a CD's CHD makes an image the extractor
cannot read).

First run, from the real discs: 4.8 GB kept for Ratchet & Clank and 4.9 GB
for Going Commando, measured; the peak while the ISO exists, near 10 GB, is
an estimate. Going Commando's unpack was done within 142 s on a desktop, and
nothing is on screen while it runs. To keep that off a small root drive: the
disc goes under `GOTG_GAMES_DIR` (default `~/Games`); the unpacked copy, cards
and settings under `GOTG_ENV_STATE_DIR` (default `$GOTG_STATE_DIR/env`), or move
everything with `GOTG_STATE_DIR` (default `~/.local/state/gotg`). `gotg qa`
puts a run's state under `$GOTG_STATE_DIR/qa/runs`, so for QA it is
`GOTG_STATE_DIR` that moves it. The game's crash reports go into the
unpacked copy (`assets/data/crashes`); its logs into `{state}/data`. Caches
outside the state (GPU driver shader caches under `~/.cache`) were not
checked.

Full screen is the game's own setting (its settings file, borderless full
screen or windowed); `--window` is upstream's own Play argument, and whether
it overrides that setting was not measured (the check has no display). GOTG's
full-screen flag is neither passed nor read, so `GOTG_FULLSCREEN` changes
nothing here; the check runs the built launcher both ways and the game
rejects any argument it does not know.

### OpenGOAL (Jak 1-3): what it is trusted with

Upstream's prebuilt Linux release (`opengoal-linux-v0.4.2.tar.gz`, built by
open-goal/jak-project's GitHub Actions; ISC licence), run natively. The
launcher (open-goal/launcher) updates itself and the game and is not used;
nixpkgs packages neither. `isolate = true` is not a sandbox: it moves only
`XDG_CONFIG_HOME`/`XDG_DATA_HOME` into the game's state. The game runs as
you, with network, your whole home, the GPU, audio and input devices.

The first launch turns the CHD back into an ISO by the CHD's own track type
(`chdman extractdvd` for a DVD; `extractcd` and a 2048-byte-sector ISO from
its first track for a CD, since `extractdvd` on a CD's CHD makes an image no
ISO reader takes; all three Jak discs are DVDs) and
runs `extractor --extract --validate --decompile --compile`: it refuses a
disc whose serial, ELF and file hashes are not in its list, decompiles the
disc's art and levels, and compiles upstream's GOAL source into
`{state}/assets/data/out`. Upstream gives no time for it; its launcher asks
for 4 GB free for Jak 1 and 11 GB for Jak II and 3. The ISO, `iso_data/` and
`decompiler_out/` are deleted afterwards, as gk reads only `out/`.

First run, not measured (no QA run yet): upstream gives no time; guides say
"several minutes". Kept: a 183 MB copy of `data/` plus `out/` (not measured);
the peak adds the ISO, `iso_data/` and `decompiler_out/` (upstream's 4 GB /
11 GB free covers it). To keep it off a small root drive: the disc goes under
`GOTG_GAMES_DIR` (default `~/Games`); the built copy, saves and settings
under `GOTG_ENV_STATE_DIR` (default `$GOTG_STATE_DIR/env`), or move all of
GOTG's state with `GOTG_STATE_DIR` (default `~/.local/state/gotg`). `gotg qa`
puts a run's state under `$GOTG_STATE_DIR/qa/runs`, so for QA it is
`GOTG_STATE_DIR` that moves it. A failed build leaves
`{state}/extractor-failed.log`. At start gk runs `xdg-mime default` for
Discord's URL handler; xdg-utils writes that to `$XDG_CONFIG_HOME`, which
isolation puts in `{state}/config` (seen run, not seen written: the check has
no xdg-mime).

Full screen is gk's own setting (its settings in `{state}/config/OpenGOAL`).
GOTG's full-screen flag is neither passed nor read, so `GOTG_FULLSCREEN`
changes nothing here. gk ignores options it does not know, so the check
traces its exact argv, both ways.

Discs, from `extractor_iso_database()` (v0.4.2) against the catalog's Redump
dumps -- by name only, as no disc was hashed here:

- `usa.jak_and_daxter_the_precursor_legacy_rev1` (Rev 1): SCUS-97124, which
  upstream lists twice -- NTSC-U v1 ("black label") and v2 (the reprint). Rev 1
  is taken to be v2; either is accepted.
- `usa.jak_ii_v2_01`: SCUS-97265, one ELF with the v1 and v2 ISO hashes both
  listed. Accepted.
- `usa.jak_3`: SCUS-97330 (and the Greatest Hits SCUS-97516, same hash). Accepted.

Upstream also accepts PAL, NTSC-J and NTSC-K discs, so the other regions'
ids could have the same variant. gk needs a CPU with AVX and OpenGL 4.3.

Checked in v0.4.2, statically and in its source:

- `gk` always opens a TCP debug port (8112 for Jak 1, 8113 for Jak II, and so
  on) on **every interface** (`XSocketServer.cpp`, `INADDR_ANY`). With `-boot`,
  which the environment passes, the kernel never reads what arrives there
  (`MasterDebug = 0`, `ksocket.cpp`). Without it, the port runs any code it is
  sent.
- `gk` links libcurl (OpenSSL) for the Jak II/3 speedrun menu's leaderboards
  (speedrun.com and a jakspeedruns worker), fetched only when that menu asks.
  Discord Rich Presence uses Discord's local socket. No update check, no
  telemetry, no GitHub URL.
- `extractor` carries the compiler's REPL client (`socket`/`connect`) but the
  extract, decompile and compile steps never use it; its `system()` is the
  `--play` step, which is not passed.

A bump should re-check this.

### Tenkaichi3Decomp (Budokai Tenkaichi 3): what it is trusted with

A prebuilt binary from one GitHub account (z3xox/Tenkaichi3Decomp), built by
upstream's GitHub Actions (`release.yml`, Ubuntu 22.04 in Docker) and released
by `github-actions[bot]`. AGPL-3.0-only (code from before 2026-10-14 also MIT).
The release ships no game data: the data tables are fetched from the disc at
start, and the setup checks the disc's SHA-1s. It needs the unmodified USA disc
(SLUS-21678). `isolate = true` is not a sandbox: the game runs as you, with
network, your whole home, the GPU, audio and input devices.

**It goes on the network.** Checked statically in v0.1.39.6, from the binary
(`nm -D`: `socket`, `connect`, `bind`, `sendto`, `recvfrom`, `getaddrinfo`,
`gethostbyname`; `dlopen`s `libcurl`, or else runs `curl`) and from the source
at the tag:

- **Update check, on by default upstream, off here.** At every start the game
  asks `api.github.com` for the latest release, and it can download a signed
  update and install it over its own folder. The env sets
  `BT3_UPDATE_CHECK=0`, which skips the check whatever the settings say. An
  update could not be installed anyway, because the program is in the store.
- **Online play, experimental, used only when you open it.** Nothing is sent
  until you open the online menus (Tenkaichi Budokai Online, or F1 > Online).
  The window then asks upstream's matchmaking service (a Cloudflare Worker)
  whether this release is still allowed in. A lobby code or a Quick Match
  sends it your Profile name and the addresses you can be reached at, which it
  keeps for at most ten minutes. The game asks STUN servers (Cloudflare's,
  then Google's) for your public address. The match itself is UDP straight to
  the other player, or through Cloudflare's TURN relay when routers block
  that. Host and Join by Address use none of these services. The release
  carries a secret build key that signs its matchmaking requests, so a build
  from source could not use upstream's lobbies.
- Starting a session `execv`s the game itself (`/proc/self/exe`) to restart it.

First run (not timed or measured here: no QA run yet). The launch reads the
CHD's own mode (`chdman info`): a DVD comes out with `extractdvd`, a CD with
`extractcd`, its raw sectors cut to the 2048-byte ISO the setup reads. That ISO
goes to `{state}/assets/iso`. Upstream's setup then checks it, unpacks
`gamedata/` and plays its demo fight headless as a self-test, which happens
before the game window appears. Expect minutes (an estimate), and the demo
fight's length is unknown. Afterwards the ISO and the setup's copy are deleted.

Disk use:
- Kept: about 4 GB unpacked (upstream's figure, not measured), in
  `{state}/assets/gamedata`, marked `.gotg-derived`.
- Peak during the first run: roughly 8 GB, which is that plus the ISO (an
  estimate; the ISO's size is not known).
- The CHD the install keeps comes on top of both. The download is a 1.35 GB 7z.

To keep this off a small root drive:
- The disc goes under `GOTG_GAMES_DIR` (default `~/Games`).
- Everything the launch writes (the ISO while it exists, the unpacked data,
  saves and settings in `{state}/user`) goes in the environment's state
  directory. That is `$GOTG_ENV_STATE_DIR/env-ps2-usa_dragon_ball_z_budokai_tenkaichi_3-pc`,
  which defaults to `$GOTG_STATE_DIR/env/…`, and `GOTG_STATE_DIR` defaults to
  `~/.local/state/gotg`.
- `gotg qa` puts each run's state under `$GOTG_STATE_DIR/qa/runs`, so for QA it
  is `GOTG_STATE_DIR` that moves it.
- Statically, the game and its setup write nowhere else. A GPU driver's own
  shader cache (`~/.cache`) is not moved.

A bump should re-check all of this.


### MikuPan (Fatal Frame): what it is trusted with

A prebuilt binary from the Mikompilation organisation (Mikompilation/MikuPan,
AGPL-3.0), built by its own Release workflow in Valve's Steam Runtime 3 SDK
and uploaded by `github-actions[bot]`. It is run natively. `isolate = true` is not
a sandbox: it moves only `XDG_CONFIG_HOME`/`XDG_DATA_HOME` into the game's
state. The game runs as you, with network, your whole home, the GPU, audio and
input devices.

Checked in v1.1.0, statically. SDL3 and FFmpeg are linked in. `socket`, `connect`
and `getaddrinfo` are imported, but only FFmpeg's network helpers call them, and
its only registered protocol is `file`. Nothing loads a network library, and there
is no updater: its only URLs are ImGui's docs and its own repository, shown in the
about box. It can fork and exec, through ImGui's open-in-shell and SDL's
zenity file dialog, which is not reached once mikupan.ini names the disc.
The first run extracts the disc into one ISO in `{state}/assets`, the whole
disc: `chdman info` says whether the CHD is a DVD (`extractdvd`) or a CD
(`extractcd`, then bchunk keeps each raw sector's 2048 data bytes). Not
measured (no QA run yet): the 7z is 1.7 GB, so an estimated 2 to 4.7 GB kept,
and a CD would need its raw `.bin` (about 15% more) beside the ISO while it
runs; an estimated minute or two, once. MikuPan also bakes `IMG_TEX.BIN`, a
texture cache of unmeasured size, beside its saves. To keep it all off a small
root drive, `GOTG_GAMES_DIR` moves the CHD and `GOTG_ENV_STATE_DIR` (or
`GOTG_STATE_DIR`, which `gotg qa` also puts its runs under) moves `{state}`.
The GPU driver's shader cache goes to `~/.cache` as for any game. A bump
should re-check this.

The launch sets `SDL_VIDEO_DRIVER=wayland,x11` unless the player set one.
MikuPan's built-in SDL 3.4.12 otherwise picks X11 under a compositor without
the fifo protocol, and through Xwayland it lost an NVIDIA GPU at start on the
owner's desktop (kernel Xid 32, then a crash); on Wayland the same run played.
SDL takes the first driver that starts, so an X11 session still gets X11.
On Wayland a window is focused only through a keyboard, and SDL drops a pad's
presses while unfocused, so the launch also sets
`SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1`, as `gotg play` does. Under `gotg qa`'s
cage, which has no keyboard, the title never took Start without it.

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

## The Wind Waker HD (ZeldaWWHDRecomp)

A static recompilation of the Wii U disc, built from source like upstream's
Linux release (`pkgs/wwhd`: the runtime, setup and its pinned zig 0.16.0).
It ships no game code: the first launch runs upstream's `setup.py` on the
`.wux`, which extracts it, translates `cking.rpx` to C and compiles it with that
zig into `~/.local/state/gotg/wwhd/<build>-<recomp|decomp>`. That takes several
minutes and needs about 2 GB. Every variant shares the tree.

- **Keys.** The `.wux` is encrypted. Setup reads the disc key and the Wii U
  common key from one Cemu-style `keys.txt`, fetched from the server's `wiiu`
  directory like `prod.keys` is for Switch. Without it the launch says so and
  stops.
- **Co-op (`pc-2p/3p/4p`).** One copy per player in SplitScreenWrapper's grid
  (`mods/wwhd-coop-split.nix`). Player one hosts on a free UDP port, the others
  join `127.0.0.1` with a fresh join code, and each keeps its own Quest Log in
  `coop/pN`. Progress is shared (upstream's default), not "Stay together".
  Voice chat is off.
- **`decomp`.** Upstream's opt-in build that runs the verified decompilation
  as C++. Upstream supports it only on the USA disc, has not tested it on Linux
  hardware, and has no co-op for it yet.
