# Games and saves kept in the browser

Every game played in the browser stays on the device: in a plain tab or in the
installed app, with nothing to download or install per game. It stays until it
is cleared on the "This device" tab, or the site's data is cleared in the
browser. With no network the library opens on those games, starts them from
device storage with touch controls or a Bluetooth pad, and keeps saves on the
device until the network returns.

## What plays offline

Only systems that run in the browser player (`src/gotg/service/play_systems.json`,
the same list `nix/emulatorjs.nix` packages). This list is the real limit of the
feature:

| System | Core | Offline on a phone |
|---|---|---|
| NES (`nes`) | nestopia | yes |
| SNES (`snes`) | snes9x | yes |
| Game Boy / Color (`gb`, `gbc`) | gambatte | yes |
| Game Boy Advance (`gba`) | mgba | yes |
| Genesis / Mega Drive (`genesis`) | genesis_plus_gx | yes |
| Nintendo DS (`nds`) | melonds | experimental: both screens stacked, slow phones stutter |
| PlayStation (`psx`) | pcsx_rearmed | experimental: single-file images (`.chd`, `.pbp`, `.iso`) only. A `.cue` and its `.bin` tracks are several files, and the player takes one. Some games want a BIOS the page cannot supply. |
| Nintendo 64 (`n64`) | mupen64plus_next | experimental: wants a desktop-class CPU/GPU; most phones are too slow |

GameCube, Wii U, 3DS, Switch, PS2, PS4 and Xbox Series never run in a browser
(`unsupported` in the same file), so they are never kept for offline play.
Variants that are UPS patches play offline, and the patch is kept too. Other
variants (source builds, mods) stay with the Nix launcher.

## Install

- **Manifest** `/ui/manifest.webmanifest` (`application/manifest+json`), linked
  from `/ui/` and `/play/`. Its URLs are relative to itself, so a reverse proxy's
  path prefix keeps working: `start_url` is `/ui/`, and `scope` and `id` are the
  service root, so the player opens inside the app. `display: standalone`.
- **Icons**: the picker-art generator (`src/client/art/render.py`) draws them from
  the logo: 192 and 512 px, a maskable 512 with the mark inside the safe circle,
  and a 180 px `apple-touch-icon`. Nix builds them into `gotg-web` under `icons/`,
  so no PNG is committed.
- **Install button**: "Install app" in the header after `beforeinstallprompt`
  (Chrome, Edge, Android). Dismissing it hides it for 30 days. iOS has no prompt:
  Share → Add to Home Screen.

## The service worker (`/sw.js`)

`/sw.js` is served from the service root, so its scope covers `/ui/` and `/play/`.
The service fills in the shell (`web_install.shell_paths`: the library's files
and the player's) and a version, which is a digest of those bytes and the
revision, so every deploy is a new worker. It is sent with `no-store` and
registered with `updateViaCache: "none"`.

- **Shell** (`gotg-shell-<version>`): precached on install. Served network-first,
  with the device's copy when the network fails or takes more than 4 s. With
  `navigator.onLine` false it goes straight to the device's copy.
- **EmulatorJS** (`gotg-ejs`, `/play/ejs/…`): device first. These are the same
  bytes for everyone, and only a deploy changes them, so a new worker re-fetches
  every kept file in its install step, before it takes over. A file it cannot
  fetch keeps its old copy, so an update never breaks a kept game.
- **Never touched**: `/catalog`, `/games`, `/saves`, `/auth`, `/play/plan`, `/art`,
  `/stream`, `/admin`. The worker caches nothing authenticated and never adds or
  reads a credential (`tests/service/test_web_install.py` holds it to that).

### A new version while the app is open

Opening the app online always gets the newest files (above). An app that is
already open, which on a phone can be for days, notices a deploy by itself
(`static/play/update.js`, loaded by `/ui/` and `/play/`):

- The service stamps `play/update.js` with the revision it served it from. The
  page sends `HEAD` for that same file and reads `X-Gotg-Revision`. It asks the
  file's own server, not `/version`, because an ingress may send `/version` to
  another pod. It does this 3 s after opening, when the page comes back to the
  front or gets focus (at most every 30 s), when the network returns, and every
  10 minutes. A check the network could not answer (`online` can fire before
  it carries anything) is tried once more 10 s later. Offline the copy on the
  device is the app.
- A different revision: it asks the worker to update (so the new shell is kept
  for offline use), then reloads, **unless a reload would lose something**:
  - a game is loading or running in `/play/`;
  - a field has focus, a dialog is open, or the player typed in or changed a
    field that is still on the page (an `input` event; a value set by the page
    itself holds nothing);
  - saves are syncing, or an install asked of a machine is still going.
  In those cases it shows an **Update** chip in the header, and the next check
  after the page is idle reloads. In `/play/` the chip asks first ("the game
  restarts"). It then has the core write its battery file, keeps it on the
  device and pushes it (waiting up to 5 s; anything left is pushed on the next
  start), and reloads.
- A reload that did not bring the new version (in a rolling deploy it can
  reach a pod still on the old one) is tried again after 5 minutes, not at
  once, so it cannot become a loop (`sessionStorage`, per tab).
- The stream player (`/stream/play/…`) does not load it, so a stream is never
  reloaded.

## Kept when played

There is no download button. When the player (`static/play/app.js`) starts a game
with the network up, it first keeps it on the device (`Offline.keep` in
`static/play/offline.js`, shared by the library and the player), then plays the
device's copy. The game page then says "✓ On this device: plays offline · N MB"
with "Remove from this device". The library tile gets a "✓ On device" badge. Keeping fetches:

1. The emulator: `loader.js`, `emulator.min.{js,css}`, the zip/7z extractors,
   the core's report, and both its WebGL 2 and legacy builds (which one runs is
   decided on the phone at start). It also fetches the phone's EmulatorJS
   language file if there is one. All of it goes into `gotg-ejs`, about 2–3 MB
   per core.
2. The ROM, into OPFS (`gotg-files/<sha256>`), written as it streams. It is named
   by the catalog's sha256, so a changed file is fetched again and an unchanged
   one never is. The bytes are hashed as they arrive (an incremental SHA-256:
   SubtleCrypto cannot hash a stream), and the file counts as kept only when its
   size and hash match the catalog. A cut-off fetch resumes the next time:
   `Range` + `If-Range: "<sha256>"`, the `/games` ETag. Byte hosts are used as
   the player uses them (https only from an https page, a bearer for a
   cross-origin host). Where OPFS cannot be written as a stream (older Safari),
   the file goes into IndexedDB as one Blob and does not resume.
3. A UPS patch for a patch variant, also checked by its hash.
4. The cover and the catalog row and plan, into IndexedDB (`gotg-offline`), so
   the library draws offline.

When a game cannot be kept (no sha256 in the catalog, no room left), it still
plays, streamed into memory as before, and is not kept.

It then asks for `navigator.storage.persist()`.

## This device (`#/device`)

The tab lists the account's kept games (size, Remove) and its saves on the device
(synced, not synced yet, or in conflict; Remove), the emulator's size, usage
against the browser's quota, and whether storage is persisted (with a button to
ask). **Clear games** removes every kept game, and with them every file and core
nothing else uses; they download again the next time they are played. **Clear
saves** removes the device's copies; one not on the server yet is removed only
after a confirm that says it will be lost. The server's saves are never touched.

## Offline

- **Library**: with no network (`/auth/whoami` fails, or answers 502–504), the
  app opens as the last account that reached the service. It shows the games
  that account played on this device, with the "Offline" chip and a banner.
  Back online (an `online` event and `/healthz` answering), it reloads into the
  normal library and pushes the saves.
- **Player**: `/play/plan` fails, so the plan, the ROM, the patch and the save come
  from the device. EmulatorJS is told `EJS_disableDatabases`, so it does not keep
  a second copy of the core. The test measures this at the service: from going
  offline to the game drawing a frame, the service receives no request at all.
- **Greyed out**: Stream and Install-on-a-machine show disabled with "needs the
  network". The Saves and Stream tabs say "This needs the network".

## Saves

Every save is written to the device first (IndexedDB, durable once its
transaction completes), then pushed. A device save is `dirty` until the server
has it, and carries the server generation it descends from (`parent`), so the
push follows the store's rules:

- **Fast-forward**: the server has not moved since the device's copy was made,
  so the push lands (online after a few seconds, offline when the network
  returns: the library pushes every dirty save as it opens, and the player as
  `online` fires).
- **Conflict**: the server has a newer save from another device. The 409 marks
  the device's copy `conflict`. Nothing is overwritten. The player then asks
  before the game starts: "Use the server's save" or "Keep this device's save
  (overwrites the server's)" (a `force` push). The This device tab and a header chip
  show the conflict until then.
- **The page closed mid-push**: if a 409's head is byte-for-byte the device's
  save, that is "synced", not a conflict.
- **Status**: "saved on this device, not synced yet" in the player and the
  This device tab, then "saved and synced HH:MM".

The bundle is the player's own (`{"version":1,"files":{…}}` under `env-web-…`), so
online and offline saves are one history.

## Accounts

- Each kept game belongs to the account that played it. The library shows only
  the current account's. A ROM two accounts both played is stored once, by hash,
  and removed when neither keeps it.
- No expiry: kept games play offline until they are cleared. A signed-out device
  (a 401) forgets the offline account, so it opens offline on nothing.
- Signing in as someone else switches the offline account. The next account
  never sees the previous one's games or saves.

## Phones: what works where

| | Chrome on Android | Safari on iPhone / iPad |
|---|---|---|
| Install | "Install app" button, or the menu's "Install app" | Share → Add to Home Screen; no prompt, no button |
| Offline shell (service worker) | yes | yes (iOS 11.3+), in the home-screen app |
| Storage | OPFS, streamed; the quota is a share of free disk (often tens of GB) | OPFS, streamed where Safari has `createWritable` (recent iOS). Where it does not, IndexedDB Blobs: the whole file is in memory while it downloads, and nothing resumes. Since Safari 17 an origin may use up to about 60 % of the disk |
| Eviction | best-effort until `persist()` is granted. Chrome grants it to an installed app or an engaged site, silently | In a Safari tab, storage written by script is deleted after 7 days without a visit. A home-screen app is exempt, so **on iOS, install it and play from the home-screen icon**. `persist()` exists since Safari 17 and is granted on WebKit's own heuristics (being a home-screen app counts) |
| Separate storage | one origin, tab and app share | the home-screen app has its **own** storage: games played in a Safari tab are not in the app, so play from inside the app |
| Touch controls | EmulatorJS on-screen pad | same |
| Bluetooth pad | Gamepad API; the on-screen pad hides when a pad is in hand | Gamepad API (iOS 16+), Xbox / PlayStation / MFi pads |
| Fullscreen | element fullscreen on rotation | no element fullscreen on iPhone; landscape fills the screen with CSS |
| Background sync | not used: saves push when the app is open and online | same |

## Tests

- `tests/service/test_web_install.py`: `/sw.js` (served before auth, `no-store`,
  a new version when any shell file changes, a shell with nothing authenticated,
  every shell path answering without a credential), the manifest, both pages'
  CSP and links, and the offline store's checks.
- `tests/web/e2e_offline.py`, in the `web-e2e` check: the real service, the real
  `emulatorjs` build and the built `gotg-web`, in Chromium. The ROM is a 32 KiB
  Game Boy cartridge the test assembles. It draws a pattern and writes a byte to
  its battery RAM. Steps: play it once online → `set_offline(True)` (and the service drops
  every browser request) → the library renders with the cover → Stream is greyed
  out → the game boots to a drawn frame (more than two colours on the canvas) →
  a save is written, "saved on this device, not synced yet" → the service saw
  nothing → the app closes and reopens offline with the save still there → online:
  it syncs and the server has the cartridge's byte → offline again, a new save,
  while another device pushes → online: the conflict is asked, nothing was
  overwritten, "keep mine" wins. Then a Pixel 7 profile, offline: touch, the
  on-screen pad, a tap on A, a Bluetooth pad hiding it. Then a second account in
  the same browser, which sees none of the first one's games, then Clear games
  and Clear saves, after which no game file is left in OPFS and the game no
  longer plays offline. Last, a deploy while the app is open (the service's
  revision changes under it): the library reloads into the new version by
  itself. A running game does not reload. It shows the Update chip, and
  pressing it pushes the battery save, then reloads into the new version.
