# Playing in the browser

`/play/?platform=<slug>&id=<id>` on the service plays a game in a tab with
[EmulatorJS](https://emulatorjs.org). It streams the ROM from
`/games/<platform>/<id>/<file>` and keeps the save in step with `/saves`.

Who you are comes from the session cookie when the browser is signed in
(`docs/web-auth.md`); the web UI's game page links here with "Play in browser".
Signed out, the page offers "Sign in with your account" (`/auth/login`, which
brings you back to the same game) or a pasted GOTG token. The token is kept in
`sessionStorage` and is gone with the tab; one pasted into the web UI in the
same tab is used too. A token, when present, is sent as a bearer and wins over
the cookie.

Only systems that run at a useful speed in WASM are mapped. The list is
`src/gotg/service/play_systems.json`, read both by the service (`/play/plan`)
and by Nix (`nix/emulatorjs.nix` packages exactly those cores). Add a system
there and both follow.

| GOTG slug | EmulatorJS system | libretro core |
|---|---|---|
| nes | nes | nestopia |
| snes | snes | snes9x |
| gb, gbc | gb | gambatte |
| gba | gba | mgba |
| genesis | segaMD | genesis_plus_gx |
| n64 (experimental) | n64 | mupen64plus_next |
| psx (experimental) | psx | pcsx_rearmed |
| nds (experimental) | nds | melonds |

A DS's two screens are drawn stacked, top over bottom. The pointer on the lower
one is meant to be the touchscreen (EmulatorJS marks melonds `supportsMouse`); a
phone's tap there is not yet confirmed on a real game. Upright on a phone, the
on-screen buttons sit in a strip below the screens, not over the touchscreen.

Every other platform shows the launcher instead (see "Not in the browser" below):
`nix run gotg#<platform>.<id>`. `GET /play/plan/<platform>/<id>` (authenticated)
returns that decision as JSON.

## Keyboard

Player 1's keys come from `src/gotg/service/play_keys.json`. The page hands them to
EmulatorJS as `EJS_defaultControls` and lists them under the game in a **Keys**
panel (`static/play/keys.js`), so the list and the bindings can't drift apart.
Touch screens get the on-screen buttons and no list. Gamepads keep EmulatorJS's
own mapping.

The scheme is the same everywhere: whatever moves you is on **WASD**, and the face
buttons sit on **IJKL** where they are on the pad (K bottom, L right, J left,
I top). Shoulders are **Q/E**, triggers **1/3** (L3/R3 **2/4**), **Enter** is
Start and **Backspace** is Select. Quick save and load are **F2/F4**. Each system
adds what it needs:

| System | Extras |
|---|---|
| NES | Q swaps the FDS disk |
| Genesis | A B C on J K L, X Y Z on U I O (the pad's two rows) |
| N64 | the stick on WASD, Z on Space, C-buttons on the arrows, D-pad on T F G H |
| PSX | Cross K, Circle L, Square J, Triangle I; left stick on the arrows, right on T F G H |
| NDS | microphone M; click or drag on the lower screen for touch |

Why this layout, from the defaults of other emulators:

| Emulator | D-pad / stick | Face buttons | Shoulders | Start / Select |
|---|---|---|---|---|
| [EmulatorJS 4.2.3](https://github.com/EmulatorJS/EmulatorJS/blob/v4.2.3/data/src/emulator.js#L3081-L3195) (the old default) | arrows; stick T F G H | A=Z B=X X=A Y=S | Q/E, L2 **Tab**, R2 R | Enter / V |
| [RetroArch](https://github.com/libretro/RetroArch/blob/8aed20a5cf462c6193b1286834089163bb03c395/config.def.keybinds.h#L1062-L1117) | arrows; sticks unbound | A=X B=Z X=S Y=A | Q/W, L2/R2 unbound | Enter / RShift |
| [mGBA](https://github.com/mgba-emu/mgba/blob/1bc75c169125bd3114a5487fd93e4fd871282c2b/src/platform/qt/InputController.cpp#L64-L73) | arrows | A=X B=Z | A/S | Enter / Backspace |
| [Snes9x](https://github.com/snes9xgit/snes9x/blob/e466fef5b122825090097eb78370638d554fd492/win32/wsnes9x.cpp#L171-L180) | arrows | A=V B=C X=D Y=X | A/S | Space / Enter |
| [DeSmuME](https://github.com/TASEmulators/desmume/blob/b549f71b83287f265b6d74b9e77ef5d98a617190/desmume/src/frontend/posix/gtk/main.cpp#L383-L399) | arrows | A=X B=Z X=S Y=A | Q/W | Enter / RShift |
| [melonDS](https://github.com/melonDS-emu/melonDS/blob/068ef39083b4983819ee4ee25c748ff4be59f049/src/frontend/qt_sdl/Config.cpp#L51) | unbound (you map it) | | | |
| [Mupen64Plus](https://github.com/mupen64plus/mupen64plus-input-sdl/blob/744d5c02840dbcaad2e8ebbd762409328fc536cd/data/InputAutoCfg.ini#L3-L23) | stick arrows, D-pad WASD | A=LShift B=LCtrl, C on IJKL | L=X R=C, Z=Z | Enter / – |
| [DuckStation](https://github.com/stenzek/duckstation/blob/7bb58f6f2d8611c245cbf02a1313f16e12c9903b/src/util/input_manager.cpp#L3220-L3243) | D-pad arrows, left stick WASD, right T F G H | △ I ○ L ✕ K □ J | Q/E, L2/R2 1/3, L3/R3 2/4 | Enter / Backspace |
| [PCSX2](https://github.com/PCSX2/pcsx2/blob/25320bdb151ce1a83c12b81bb7f0d2006b9cbf98/pcsx2/Input/InputManager.cpp#L1788-L1811) | same as DuckStation | same | same | same |

- The older emulators (RetroArch and the ones built like it) put the d-pad under the
  right hand and the buttons under the left. That's a mirror image of a pad. The newer
  ones (DuckStation, PCSX2) do what a pad and PC games do: move with the left hand on
  WASD, press with the right. Retro games need no mouse, so the right hand is free
  for the face buttons. GOTG follows DuckStation/PCSX2.
- EmulatorJS's own default had A and B the wrong way round (A on Z, left of B on X),
  Select on V and L2 on Tab, which moves focus out of the game.
- No default uses Tab, Escape (it leaves fullscreen and closes the Load State
  dialog), F1/F3/F5/F6/F7/F11/F12, Ctrl, Alt, the Windows keys or Shift (pressed
  five times, Windows asks about Sticky Keys). `tests/service/test_play_keys.py`
  enforces this, along with no key used twice and every control the core reads
  being bound.

Your own keys win. EmulatorJS saves the whole control table per game in
`localStorage` (`ejs-1-<system>-<game>-settings`). When a game starts, it uses that
table instead of the defaults, and the menu's Reset goes back to these defaults.
EmulatorJS saves that table on any settings change, even a volume change, so
games played before this change still have EmulatorJS's old keys saved. A table
whose every key is still the old default is moved to the new keys, with its
gamepad bindings kept. A table with any key you changed, or one you cleared, is
left alone.

## Variants

The game page's **Mods:** row lists the flake's variants of a game
(`GET /ports/<platform>/<id>`, which answers from the environment files even
on a service with no ports store). Play follows the choice:
`/play/?platform=&id=&variant=` asks `/play/plan/<platform>/<id>?variant=`.

A variant plays in a tab in one of three ways:

- **Built by Nix on the server.** A variant compiled from source with no base
  ROM (Emerald's `rogue`, from pokeemerald-rogue) has its derivation in
  `src/client/env/roms/<platform>/<id>.<variant>.nix`. The launcher's variant
  and the service share it. `nix/play-roms.nix` gathers them into
  `GOTG_PLAY_ROMS_DIR` in the service image, and the plan carries `rom`:
  `{name, url, sha256, size_bytes}`, with `url` being
  `/play/rom/<platform>/<id>/<variant>` (credentialed). The page fetches the
  ROM from this service, never from a byte host, and keeps it for offline play
  by that sha256, the same way it keeps a catalog file.
- **Made from catalog ROMs by its own recipe**, as Smash Remix (an xdelta)
  and the Mario Party combos (a BPS over three games) are. `nix/play-recipes.nix`
  takes the variant's launcher `preLaunch` into `GOTG_PLAY_RECIPES_DIR` for
  every variant on a browser platform that runs on the platform's emulator and
  hands it a ROM under `{state}`. The plan names `build`:
  `/play/build/<platform>/<id>/<variant>`. Only the pod with the catalog
  answers it (gotg-library; elsewhere it is a 503), so the page asks the byte
  hosts first. That pod copies the ROMs out of the library, runs the recipe,
  and caches the zipped result under `GOTG_PLAY_BUILDS_DIR` (by default
  `play-builds/` beside the catalog's database). The cache is keyed by the
  recipe and every source's sha256. `?info` gives `{name, sha256, size_bytes}`,
  building first if need be. The page then keeps the build by that sha256. A
  recipe that refuses (the wrong dump, a missing game) comes back as a 422 with
  its own message.
- **A UPS patch on the catalog's ROM**, as Mother 3's `english` is. Each patch
  lives in `src/client/env/patches/<platform>/<id>.<variant>.nix` and is pinned
  once for both the launcher's variant and the service. `nix/play-patches.nix`
  gathers them into `GOTG_PLAY_PATCHES_DIR`, and the plan names
  `/play/patch/<platform>/<id>/<variant>`. The page unzips the ROM, checks the
  patch's source CRC and applies it itself (`static/play/patch.js`), then hands
  EmulatorJS a plain cartridge.

Any other variant (a native port, say) gets the launcher line.
A variant's save is its own: `env-web-<platform>-<id>-<variant>`.

## Saves

Pull before start (`GET /saves/<attr>`) and write the battery file into the
core once it starts. Push:
- when EmulatorJS writes the battery file: its "System Save interval" (set to
  30 s by default here) emits `saveSaveFiles`, and an unchanged file is not
  re-pushed;
- on the player's Save State;
- on tab hide (the page asks the core to write the file first) and on close.
  On close, EmulatorJS's own `beforeunload` handler writes the file one last
  time and then unmounts it. The page catches that final `saveSaveFiles` and
  pushes it straight away with `fetch` keepalive (64 KiB cap; larger bundles go
  on the timer). By `pagehide` the file is already gone.
The push carries `X-Gotg-Parent`; a 409 stops pushing and asks which side wins,
it never overwrites silently.

A deploy never reloads a running game. The page shows an **Update** chip instead,
which saves first (docs/web-install.md, "A new version while the app is open").

The player's **Load State** button loads GOTG's own saved state, not
EmulatorJS's file picker. It pauses the game and asks first ("Load saved
state?"), naming where the state comes from. By default that is the cloud's
`state.bin`, pulled fresh: a newer bundle from another device becomes this
device's. It is the state kept on this device instead when the server is out
of reach, when this device has a save that has not synced yet, or when there
is a conflict. "Load from a file…" is still offered.

The attr is `env-web-<platform>-<id with . as _>`, per game. The bundle is a
small JSON `{"version":1,"files":{"save.srm":<base64>,"state.bin":<base64>}}`.
It is **not** the tar.zst native clients push; the separate `env-web-` prefix keeps
the two from ever being read as each other.

On nes, snes, gb, gbc, gba and genesis the browser and the native launcher
use the same libretro core, so the two `.srm` files are the same bytes, and the client keeps the two
saves in step (`src/client/lib/saves-web.sh`):
- **Before a launch**, the client pulls the browser's head into the save set's
  `web/<attr>.srm`. RetroArch's wrapper (`ares-srm.py web-in`) copies it into
  the game's ares file when it is new to this machine and is the newer of the two. The ares
  file it replaces goes to `retroarch/kept/`.
- **On every native push** (`saves_push_try`), the game's save goes up as a
  browser bundle holding only `save.srm`: a browser `state.bin` from before
  this save would load over it. The push carries the browser head this machine
  last saw as its parent, so a newer phone save gets a 409 and is never overwritten.
  The next launch takes whichever save is newer.

N64, PSX and NDS use different cores in the two places, so their saves stay apart.

## EmulatorJS: built by Nix

`nix build .#emulatorjs` fetches the pinned upstream release (4.2.3, fixed by
hash) and keeps only the mapped cores, in their plain and WebGL 1 ("legacy")
builds. That is about 18 MB instead of the release's ~300 MB. It is a prebuilt
release, not a from-source build of the cores. The build fails if a core in
`play_systems.json` is missing from the release. The web image
(`.#web-image`) carries it at `/share/emulatorjs` and sets `GOTG_EJS_DIR`.
Elsewhere, point the service at it:

```bash
GOTG_EJS_DIR=$(nix build --print-out-paths .#emulatorjs) nix run .#service
```

`/play/ejs/` serves it from the same origin. Without it, the page says
EmulatorJS is not installed.

## Not in the browser

GameCube, Wii U and Switch are unsupported here for good (`"unsupported"` in
`play_systems.json`). They need a native emulator, a real GPU and, for Switch,
keys and firmware. Their plan is `{"mode": "nix", "unsupported": true,
"reason": …}`. The game page and the player show the reason and the
`nix run gotg#<platform>.<id>` command. Any other unmapped platform gets the
same, with a generic reason.

Licensing: EmulatorJS is GPL-3.0. The cores keep their own licences (nestopia
GPL-2.0, snes9x non-commercial custom, gambatte GPL-2.0, mgba MPL-2.0,
genesis_plus_gx non-commercial custom, mupen64plus_next GPL-2.0, pcsx_rearmed
GPL-2.0, melonds GPL-3.0). They are not committed: Nix downloads them from upstream when the
package is built. The web image does contain them, so keep that image in your
own registry rather than publishing it. The snes9x and genesis_plus_gx terms forbid commercial use; check
them before serving anyone but your own household. ROMs and BIOS files are not part
of any of this.

## Limits and what is unverified

- The page tries the ROM from the catalog's byte hosts first (`files_urls`, in
  order), then from this service's own `/games`. On an https page it skips
  http hosts, which would be mixed content. In a split deployment, the API
  holds no files and answers `/games` with 503. The byte host therefore has to
  allow the site: set `GOTG_CORS_ORIGINS=<the site's public URL>` on the files
  service. It holds one entry per address the player is served from: on the
  homelab it lists only `https://dcraw.net`, so the player opened at
  `https://gotg.dcraw.net/play/` loads but cannot fetch the ROM. The page's CSP
  `connect-src` lists the same hosts that `/catalog`
  advertises. A byte host gets a bearer and never this site's cookie: a pasted
  token, or, for a signed-in browser, a 6-hour token from `POST /auth/bearer`
  (cookie session, same `Origin`; it is listed and revocable like any token).
- Checked in headless Chromium against EmulatorJS 4.2.3, with homebrew NES and
  SNES test ROMs that keep a boot counter in battery SRAM:
  - The page loads the exact core the plan names (`EJS_core` is `plan.core`;
    passing just the system would give fceumm for NES).
  - Both games run and their saves round-trip: the counter goes up on each
    reload.
  - A second tab gets the 409 dialog, and "overwrite" force-pushes.
  The other systems have not been run, except nds: Chrono Trigger on
  dcraw.net, in Chromium's Pixel 7 touch emulation, boots on melonDS, and a tap
  on the lower screen at "Touch to Start" reaches the game.
- The CSP allows `'unsafe-eval'` on `/play` only. Every core ships as a 7z, and
  EmulatorJS's extractor (`compression/extract7z.js`) calls `eval()` in a blob
  worker, which inherits the page's policy. Without it the player hangs at
  "Decompress Game Core".
- When the page is served from `localhost`/`127.0.0.1`, EmulatorJS also tries an
  update check against `cdn.emulatorjs.org`. The CSP blocks it, and the result
  is a harmless console error.
- Multi-disc PS1 sets and BIOS provisioning are not handled.
