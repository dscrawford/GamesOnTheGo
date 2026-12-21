# The website as an installed app, and downloads that stay

Two things: the site installs as an app (Chrome, Edge, Android, iOS home
screen), and a game fetched for in-browser play stays on the device until its
user removes it.

## Installable

- **Manifest** `/ui/manifest.webmanifest` (`application/manifest+json`),
  linked from `/ui/`, `/play/` and `/stream/play/…`. URLs in it are relative
  to itself, so a reverse proxy's path prefix keeps working: `start_url` is
  `/ui/`, `scope` and `id` the service root, so the play and stream pages open
  inside the installed app. `display: standalone`; the play and stream pages
  still ask for real fullscreen themselves (a manifest has one display mode,
  and the library wants its header).
- **Icons** come from the picker-art generator (`src/client/art/render.py`,
  #249), which now also draws `web-192`, `web-512`, a maskable 512 (the mark
  inside the 80 % safe circle, on the background) and a 180 px
  apple-touch-icon. They are built into `gotg-web` under `icons/`; no PNG is
  committed. Theme and background colours are the website's own `--bg`.
- **Service worker** `/sw.js`, at the root so its default scope covers
  `/ui/`, `/play/` and `/stream/play/` (no `Service-Worker-Allowed` widening
  needed). The service fills in its version: `/version`'s revision, or a
  digest of the shell's bytes where the revision is `unknown`, so every deploy
  is a new worker. Served `Cache-Control: no-store`, registered with
  `updateViaCache: "none"`.
  - It precaches the shell (SPA files, the play page, the stream page's
    assets, manifest, icons) into `gotg-shell-<version>` and deletes every
    other `gotg-shell-*` on activate.
  - Shell requests are **network first**, the cache only when the network
    fails: online, nothing stale is ever shown; offline, the shell renders.
  - EmulatorJS (`/play/ejs/…`, pre-auth, the same bytes for everyone) goes in
    `gotg-ejs`, revalidated with `If-None-Match` against an ETag the service
    now sends (a 304 is a request, never a second download).
  - **Everything else is not touched** (no `respondWith`): `/catalog`,
    `/games`, `/saves`, `/auth`, `/play/plan`, byte hosts. Nothing
    authenticated is ever cached by the worker, and it never adds or reads a
    credential.
- **Install button**: a small "Install app" in the header, shown only after
  `beforeinstallprompt` (Chrome, Edge, Android). Dismissing it hides it for 30
  days; it is never shown inside the installed app.

What differs by platform:

| | Chrome/Edge desktop | Chrome Android | iOS/iPadOS Safari |
|---|---|---|---|
| Install offer | `beforeinstallprompt` → our button, or the omnibox icon | button, or the menu's "Install app" | none: Share → Add to Home Screen; no button |
| Icon | manifest 192/512 | maskable 512 | `apple-touch-icon` 180 |
| Standalone | own window | own task | own app, **its own storage**: downloads made in a Safari tab are not seen by the home-screen app |
| Gamepad API | yes | yes | yes (iOS 16+) |
| Fullscreen API | yes | yes | not on iPhone (CSS landscape fill stays) |
| `storage.persist()` | granted silently by engagement / install | same | granted to home-screen apps |

## Downloads that stay

Not cookies: a cookie holds 4 KB. Games go in the browser's persistent storage:

- **OPFS** (origin private file system) for ROMs and patches: real files,
  streamed to disk as they arrive (`createWritable`), no whole-file copy in
  memory, multi-GB fine. Cache Storage would need the whole response through
  the worker and is evicted as one unit; IndexedDB blobs are slower to write
  in chunks. The index (what each file is) is a small JSON file in OPFS.
- **Key = the catalog's sha256**: `games/<sha256>`. A changed file has a new
  hash and is fetched again; an unchanged one is never downloaded twice, by
  any page. A catalog row with no sha256 is played but not stored (it cannot
  be verified).
- **Interrupted downloads** stay in `partial/<sha256>`; the next try asks for
  the rest (`Range` + `If-Range: "<sha256>"`, the `/games` ETag). A 206 appends,
  a 200 starts over. The bytes are hashed while they stream (an incremental
  SHA-256 in `js/sha256.js`; SubtleCrypto cannot hash a stream) and the file
  only becomes `games/<sha256>` when size and hash match the catalog.
  Before each later use: its size and the catalog's hash are checked again.
- `navigator.storage.persist()` is asked once a game is stored; the view says
  whether the browser granted it.
- **Accounts**: one store per device, by content hash. A stored file is used
  only after the signed-in account's own `/catalog` lists that hash (the same
  entitlement check a download has). Signing out removes nothing; another
  account sees the files listed and can remove them, but plays one only if
  its catalog has it.
- **Offline play is out of scope.** The play page needs the service to check
  the account and to pull the save first; offline it says so plainly ("You are
  offline… your download is kept"). Saves keep their sync, and a push that
  fails because the network dropped mid-game is retried when it returns
  (`online`).
- **The view**: `#/downloads` lists each stored game (title, size on device),
  total used vs quota (`navigator.storage.estimate()`), persisted or not, a
  Remove per game and Remove all. The game page shows "Downloaded · N MB".

## Tests

- `tests/service/test_web_install.py`: the new routes and headers.
- `tests/web/e2e_install.py` (the web-e2e check, Chromium): manifest valid and
  installable (`Page.getInstallabilityErrors` empty), worker controls the
  page, offline reload renders the shell, a game lands in OPFS, the second
  play makes zero `/games` requests, Remove frees it, a changed hash
  refetches, a cut download resumes with a Range, quota shown. Screenshots:
  the app in standalone display mode, the downloads view.
