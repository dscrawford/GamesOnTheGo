# Streaming one game ("Stream", then a machine)

> **Setting a device up to stream?** Start at [streaming-onboarding.md](streaming-onboarding.md).

The owner's pattern, Steam Remote Play's, in his words: "I go to a game,
click Stream, then choose that machine, and it streams from that PC." On the
device in your hands you pick a game in **your own** picker (or on the
website, card 11: the same steps), choose **Stream**, choose a machine from
the list of yours that can run it, and get a stream of that game from that
machine and nothing else. The host's monitors, windows and
picker are never in the picture. When the game ends the stream ends; when the
stream is closed the game ends.

This replaces "a desktop with a picker on it" (`docs/streaming-plan.md`) as
the way GOTG streams. It is a design: nothing below is built. Where a backend
may not do what is needed, the doc says so and names the experiment that
settles it (the E-list at the end). Status: 2026-12-18.

## The flow, end to end

```
Deck (client)                         GOTG service                      desktop (host)
─────────────                         ────────────                      ──────────────
picker: Zelda ▸ Stream
  GET /stream/hosts?game=n64/zelda ─▶ registry: your hosts for n64,
                                       each with its state
chooser: ▸ desktop  ready
           laptop   busy: streaming n64/mario   (greyed)
picker: desktop chosen
gotg stream play desktop n64/zelda
  saves push n64 ───────────────────▶ saves store
  POST /stream/requests ────────────▶ request r1 (user, host, game,
                                       variant, version), 60 s
  moonlight stream desktop "GOTG game" ─── GameStream ─────────────────▶ Sunshine starts app "GOTG game"
                                                                        gotg stream game
                                      ◀── POST /stream/requests/claim ─   (host token, host name)
                                      r1 → claimed
                                                                          headless output, sized to the client
                                                                          gamescope -f -- gotg play n64/zelda
                                                                            (danstick, overlay, saves pull)
  ◀════════════════ video of HEADLESS-1 only, audio of the game only ════
  pad (Steam Input) ═══════════════════════════════════════════════════▶ Sunshine's virtual pad → the game's danstick
game quits ───────────────────────────────────────────────────────────── gamescope exits, saves pushed,
  Moonlight's stream ends, it exits                                      output disabled, app ends
  saves pull n64
picker comes back
```

Closing Moonlight instead: Moonlight quits the app (`--quit-after`); a client
that vanishes is caught by the host's existing watcher after `--end-after`
(30 s). Either way the game is ended by its kill switch (the overlay's Exit),
so saves are pushed as after any game.

## Decisions

`§n` below is decision n; "card n" is the follow-up list at the end.

### 1. Where the game runs on the host: a display of its own, with gamescope in it

Every session is **gamescope with the game inside it**, on a display that
exists only for the session. gamescope is the one window the host has to
place, size and capture; whatever the emulator opens (Dolphin's second
window, a Qt dialog, Azahar's xcb window) stays inside it and cannot land on
a person's monitor. It gives X11 games an Xwayland, renders on the GPU, and
is the shape the killswitch already draws over on a Deck in Game Mode.
GOTG's split-screen mods already run a gamescope per copy nested in sway, so
the package and the nesting are known here.

| Host | The session's display | How the encoder captures only it |
|---|---|---|
| **Personal, sway** (the owner's desktop) | a sway headless output, made by `gotg stream run` when the unit starts, configured disabled and far off *before* `create_output` so it is born that way, its name read back (`HEADLESS-1` on the desktop's sway, but later outputs get new numbers), and kept disabled between sessions; enabled and set to the client's mode (`SUNSHINE_CLIENT_WIDTH/HEIGHT/FPS`) when a session starts. Positioned away from every real output so the pointer cannot reach it. gamescope opens fullscreen on it (`swaymsg '[pid=…] move to output HEADLESS-1, fullscreen enable'`, `no_focus` so the person at the desk keeps focus). | Sunshine `capture = wlr`, `output_name` = that name. The real monitors are never named. **E1 passed:** Sunshine takes the output at each session, follows the client's mode between connects and mid-stream, and uses one NVENC session. If the output is missing or still disabled when the session starts, Sunshine quietly takes monitor 0, so `prep-cmd` enables it first. |
| **Personal, KDE Plasma** | `Virtual-gotg`, a KWin virtual output that `gotg-kwin-output` (a Rust client of `zkde_screencast_unstable_v1`, as krfb is) makes at the client's size in `prep` and holds until `undo` kills it. gamescope is sent there by a KWin script matching its pid, which gives the desk back its focus (card 12). | Sunshine `capture = kwin`, `output_name = Virtual-gotg` (**E4** passed). A KWin that will not grant the protocol leaves the host on `portal` with no platforms (§3); an output KWin will not make refuses the session, since kwingrab would stream the panel. |
| **Personal, gamescope session** (Deck in Game Mode as a host) | gamescope-session has one output, the Deck's own screen. There is no second display to put a game on. | Not a host. A Deck is the device in your hands. |
| **Cluster, Wolf pod** | Wolf's own compositor, one per session, already headless and per client. The Wolf app is gamescope, nested in it (`docs/stream-gpu.md`, "The three shapes"). | Wolf encodes its compositor's dmabufs; that compositor holds only this session. |

Not chosen:

- **The game straight on a headless output, no gamescope.** Fewer layers, but
  every window an emulator opens has to be found and moved, X11-only games
  need Xwayland placed by hand, and the cluster cannot do it at all (Wolf's
  compositor offers `xdg_shell` alone and steals focus, #55).
- **cage** (today's cluster nesting). It works only in software on node3, and
  its Xwayland had no GL (`docs/stream-gpu.md`). Retired once the pod's picker
  runs in gamescope (card 10).
- **Wolf on the personal host too.** Wolf brings a per-session compositor and
  per-session audio, which is exactly what is wanted, but GOTG has it only as
  upstream's OCI image (`nix/wolf.nix`), and a desktop has no Docker. Worth
  revisiting if Wolf is ever built natively by Nix; not now.

**Sound.** The game plays into a sink of its own, not the desktop's default:
`gotg stream game` loads a null sink (`gotg-stream`), starts the game with
`PULSE_SINK=gotg-stream`, and Sunshine's `audio_sink = gotg-stream` names
that sink (not its `.monitor`: Sunshine finds the monitor itself). The
desktop's own sounds stay out of the stream. **E3 passed with the fix:**
Sunshine records only `gotg-stream.monitor`, but at the stream's start it
makes its own `sink-sunshine-stereo` the default anyway, which silences the
desk. So `gotg stream game` puts the default back after the stream starts;
Sunshine restores it again when the stream ends.

**Keyboard and mouse off.** Sunshine's virtual keyboard and mouse are devices
of the desktop: typed keys reach whatever has focus on the person's screen.
GOTG's Sunshine is GOTG's alone (`docs/stream-personal-host.md`), so its conf
sets `keyboard = disabled` and `mouse = disabled`; only pads pass. A game
that needs a keyboard is a later card.

**A locked desktop.** sway's session lock covers every output, a headless one
too, so the stream would show the lock. The host reports `locked` in its
heartbeat (sway: `swaymsg -t get_outputs`/the lock client's pid), and the
picker shows "desktop is locked" instead of a stream of swaylock. Hosting
from a locked desktop would need Sunshine to capture gamescope's own PipeWire
node, which it cannot today.

### 2. How a client asks for a game: one app, plus a request through the service

A host offers one GameStream app, **"GOTG game"**. Which game is a
**request** the client posts to the GOTG service before it starts Moonlight,
and the host claims when Moonlight starts the app.

```
POST /stream/requests            {host, game: "<platform>/<id>", variant?, version?, client}
                                 → {id, app: "GOTG game", expires_at}         (client's token)
POST /stream/requests/claim      {host}  → the oldest live request for this host, now claimed, or 404
                                 (the host's own token; its user must be the request's)
GET  /stream/requests/<id>       → {state: pending|claimed|playing|ended|refused, reason?}
POST /stream/requests/<id>       {state, reason?}                              (the host, as it goes)
```

- A request lives 60 s unclaimed. It belongs to the user of the token that
  posted it, names a host that user owns (the registry's own rule: someone
  else's host is the same 404 as none), and needs the `stream` grant like
  every `/stream` route.
- The host claims at the moment Moonlight launches the app, so nothing has
  to reach the host first: no listening port, no push. That is the reason for
  the service as go-between: both sides already hold a token for the same
  user, and the grant is checked in one place.
- `state` is how the picker can say what went wrong ("desktop is busy",
  "desktop has no N64 GPU support") instead of Moonlight's black screen.
- Moonlight starts an app by name and carries no arguments, and the backends
  tell an app nothing about which client started it, so the claim matches
  "this host's oldest live request". With one session per personal host (§6),
  that is exact. Two requests to one cluster pod inside a few seconds could
  cross; per-game sessions start at capacity 1 per user there too.

As built (card 2, `src/gotg/stream_requests.py`):

- A request record is `{id, user, host, game, variant, version, client,
  install, state, reason, created_at, updated_at, expires_at}`; the POST's
  answer adds `app`. `id` is 16 hex digits. `expires_at` is when an unclaimed
  one lapses; it then reads `refused`, reason "no host claimed it within 60 s".
  A record stays readable a day after its last change.
- The service refuses up front with a 409 and a sentence: a host that speaks
  no `protocol` ("desk takes no per-game requests"), one whose `platforms`
  lack the game's ("desk does not run switch"), and, for a stream but not an
  install, one whose `busy` is set ("desk is busy: streaming …"). At most 8
  pending requests per user (429).
- States move forward only: `pending` → `ended`/`refused` (the client cancels
  with `ended`); `claimed` → `claimed`/`playing`/`ended`/`refused`; `playing`
  → `playing`/`ended`. Repeating `claimed` or `playing` changes the `reason`
  (an install's progress). Anything else is a 409. Any token of the request's
  user may post it.
- The cluster's `stream` token claims, reads and moves the requests on its
  shared hosts, whoever asked; it cannot post a request or a PIN.

No request to claim (someone started "GOTG game" from Moonlight's own list):
the app shows one line, "Pick a game on your device", for 10 s and exits.

Not chosen:

- **One app per installed game** (Sunshine `apps.json`, Wolf's config, kept
  in step with installs). Moonlight's list would be hundreds of tiles, every
  install would rewrite and reload the backend's config, a game not installed
  could not be offered, and an app name cannot carry a variant or version.
- **The backend's API.** Sunshine's can add and close apps but not start one
  for a client; Wolf's is on the pod's unix socket. Neither carries GOTG's
  user or grant.

**A game the host has not installed.** Listed in the chooser as **desktop: installs
first**, not hidden: the host can build anything in the catalog.
Choosing it does not stream a download bar. It asks the host to install
(`POST /stream/requests` with `"install": true`, claimed by the host's
heartbeat loop, §3), the picker's chip shows the host's progress from the
request's `state`, and the entry becomes plain **desktop: ready** when it is
done.

As built (card 9, `src/client/lib/stream-install.sh`, `gotg_ui/stream_install.py`):

- The host's inbox runs `GOTG_PROGRESS_LINES=1 gotg install <game> [variant]`
  in the background as the desk's own login, one install at a time
  (`$GOTG_STATE_DIR/stream-installs/`), and restates the latest progress or
  stage line as the request's `claimed` reason (`downloading 45% · …`,
  `building the emulator · 3 of 12`), at most every 5 s. A second request for
  a game already installing joins it. When it is done the host beats (its
  games go up) before the request says `ended: installed on desktop`; a
  failure is `refused` with the installer's last line, and a port that still
  needs its first run is `refused` saying so. A version on the request is
  ignored: `gotg install` takes none.
- `gotg stream request <host> <game> --install` posts one; `gotg stream
  request --state <id>` prints a request's record, which the picker polls
  every 2 s.
- The picker stays where it was: the chip says `desktop: installing Zelda ·
  <reason>`, then `Zelda is ready on desktop` or `desktop did not install
  Zelda: <reason>`, or `desktop stopped answering about Zelda` after 10 min
  with no change (a host restarted mid-install leaves its request claimed).
  While it runs the chooser greys that machine as **installing · <reason>**;
  when it ends an open chooser asks again. A host older than card 9 refuses
  with "does not install on request yet", which the chip shows as it is.

A host whose first play builds the game by itself, with nobody there (the
cluster pod: `gotg play` builds it) says so with `builds_on_play` (§3). The
build fetches the game's closure, and for a port its prebuilt release; the image
seeds GOTG's own SDL, which no cache serves. On node3, a first DK64 compiled
that SDL before it was seeded; seeded, it played 60 s after the request. For such
a host, **installs first** is choosable now and says "builds it first, about a
minute". While it builds, the request names the
derivation in progress. Choosing it posts a plain stream request (`install` false: the
host's claim takes it, and the cluster refuses inbox installs); the client
covers the picture with the request's state until the host says `playing`.

### 3. What a host advertises: platforms, installed games, protocol

The registry's wire format goes to **v2**. A v1 reader keeps working: v2 only
adds fields, and only when asked. A bare `GET` answers `"version": 1` with
v1's fields exactly, because the picker that shipped refuses any other
version; `GET ?version=2`, or any `?game=`, answers `"version": 2`. A beat
with no v2 fields is a v1 host: `protocol` 0, no `platforms`.

| Field (POST and record) | |
|---|---|
| `platforms` | the platforms this host runs, from what it can build and its GPU (`["n64", "gamecube", "switch", …]`). `[]` means "streams no games" (a KDE host whose KWin refuses the virtual output, a host without gamescope). |
| `games_hash` | a hash of the installed builds' keys (below). |
| `protocol` | the per-game request protocol it speaks, `1`. A client offers only hosts whose `protocol` it speaks. |
| `busy` | `""`, or what it is doing: `"streaming n64/zelda"`, `"playing locally"`, `"locked"`. |
| `builds_on_play` | `true` when a stream request for a game it lacks builds the game itself on first play (the cluster pod); default `false`. A host that says so should keep the request `claimed`, with a reason, until the game is on screen. |

`PUT /stream/hosts/<name>/games {games: [...]}` sends the installed list, only
when `games_hash` changed (an answer to a beat says `"games": "stale"`), so a
60 s beat stays small. **The list is of builds, not games**: one key per root
under `games/`, `<platform>/<id>` for the plain game and
`<platform>/<id>.<variant>` for a mod or port (`xboxseries/world.grand_theft_auto_vi.vodka`).
A mod is its own environment, so a host with only GTA VI's `larp` and `vodka`
built does not have the plain game, and must not say so: until 2026-12 the
host folded every variant into the plain key, the website offered the desktop
as ready, and the desktop refused the request "not installed".

`GET /stream/hosts?game=<platform>/<id>[&variant=<v>]` adds, per host,
`game: {installed, runnable, variant, installed_variants}`: `installed` is
whether that one build is there (no `variant`: the plain game),
`installed_variants` every build of the game the host has, `""` for the plain
one, sorted (`["", "vodka"]`). So the picker asks one question per opened
menu and never holds anyone's game list, and a reader that knows only
`installed` and `runnable` (a v2 picker from before) still reads the plain
game's answer. A `variant` without a `game`, or one that is not a variant's
name, is a 400, as is a request's.

**GOTG revisions are not a field here.** Host and client do **not** have to
run the same revision: a request names a catalog key, the host builds the
game with its own library, and the saves store already copes with two
machines on two emulator builds. What must match is `protocol`. Which
revision each machine runs, and asking one to update, belong to the sibling
card "Update: one machine's update offers it to my other machines", whose
per-user record of machines and revisions this design reads rather than
duplicates: when the host is behind the client, the chooser shows **desktop: older
GOTG** and offers that card's "Update desktop
too?". A host too old to know the game's catalog key answers the request with
`refused: unknown game`, and the picker offers the same update.

`games_hash` is the sha256, in lowercase hex, of the unique build keys sorted
bytewise, each ending in a newline (`printf '%s\n' "${keys[@]}" | LC_ALL=C
sort -u | sha256sum`). A v2 beat (one that sends `protocol`) is answered with
the v2 record, plus `"games": "current"|"stale"` when it sent a `games_hash`.
`PUT …/games` answers `{name, games: <count>, games_hash}` and is a 404 until
the host's first beat; a host's games go when it expires. Up to 20000 keys.

The heartbeat loop also polls a host inbox (`GET /stream/hosts/<name>/inbox`,
long-poll 25 s) for the two things that must reach a host outside a stream:
a pairing PIN (§4) and an install (§2). `GET …/inbox?wait=<0-25 s>` answers
`{pair: [{pin, client, user, expires_at}], install: [<request>]}` as soon as
anything is there, else empty when the wait runs out; each item is delivered
once (an install is `claimed` by it). `POST …/pair {pin: "<4 digits>",
client}` answers `{host, expires_at}`; at most 4 waiting PINs per user.

### 4. The client side: GOTG ships Moonlight, the picker drives it

- **Moonlight comes from the library**, as Sunshine does: a `stream-client`
  flake output (nixpkgs' `moonlight-qt`) built to
  `~/.local/state/gotg/stream-client` by `gotg stream client` (or on the first
  stream), moved by `gotg update`. It runs with `XDG_CONFIG_HOME` under
  `$GOTG_CONFIG_DIR/stream/moonlight`, so its pairing keys are GOTG's and a
  person's own Moonlight (the Flatpak on a Deck) is never touched. On a Deck
  it runs through the same foreign-GL path as the emulators
  (`lib/foreign-gl.sh`), and decodes HEVC with VAAPI (**E5** passed). Its
  launch also exports `LIBVA_DRIVERS_PATH`, strips Steam's
  `gameoverlayrenderer` from `LD_PRELOAD` (it needs a `libGL.so.1` nix's
  loader cannot find, and Moonlight does not start), and sets
  `SDL_AUDIO_DRIVER=pulseaudio` (SDL's pipewire output never wakes the
  Deck's suspended speaker sink: a silent stream).
- **`gotg stream play <host> <platform>/<id> [variant] [--version v]`**:
  check the host is live and runnable for the game, `gotg saves push` the
  game's environment (refuse on a failed push: the host would play an older
  save), post the request, then run
  `moonlight stream <address:port> "GOTG game" --display-mode fullscreen
  --resolution <this screen> --fps <this screen> --quit-after`, and wait. After
  it, `gotg saves pull` the environment and print the request's last `state`.
  Exit status tells the picker which line to show.
- **Pairing from the picker, the service as go-between.** On choosing a
  host this Moonlight has not paired, the client makes a 4-digit PIN, posts
  it to the host's inbox (`POST /stream/hosts/<name>/pair {pin, client}`,
  60 s, same user and grant), and runs `moonlight pair <address> --pin <pin>`.
  The host's heartbeat loop reads the PIN and completes the pairing itself:
  `gotg stream pair <pin>` on Sunshine (built), Wolf's
  `/api/v1/pair/client` on the pod (built as `gotg-stream-host pair`). That
  is also the plan's "pairing through GOTG" for the cluster; PINs never pass
  through a log line. nixpkgs' `moonlight-qt` takes `pair --pin` without
  typing (E5's generic run), but it does not exit when pairing is done: it
  shows "Pairing completed successfully" until OK is pressed. So the client
  waits for the host to report the pairing done, then closes that Moonlight
  itself, and never starts a second pair within a minute of an unfinished
  one (Sunshine answers 409). Moonlight names itself `roth` in every pairing
  request, so the host takes the client's name from the inbox's `client`,
  not from Sunshine's pending list.
- **As built (card 4, `src/client/lib/stream-client.sh`, `nix/stream-client.nix`).**
  The root's `bin/gotg-moonlight` carries E5's launch (foreign GL plus
  `LIBVA_DRIVERS_PATH`, the `LD_PRELOAD` strip, `SDL_AUDIO_DRIVER`). The
  pairing is seen done when Moonlight's own `Moonlight.conf` holds the host's
  `srvcert` for its address; a stream that answers "has not been paired" (the
  host lost its state) drops that certificate and pairs again, once. `play`
  sizes the stream to a connected external display, else the panel
  (`--resolution`, `GOTG_STREAM_RESOLUTION`), and moves saves only for a game
  whose environment is built here. Its last line on stdout is the sentence,
  and its status: 0 played, 3 service unreachable, 4 no such host of yours on,
  5 the host cannot run it (protocol, platform, not installed), 6 busy or
  locked, 7 saves not pushed (nothing started), 8 not paired, 9 refused (the
  host's reason), 10 the host never took the request, 11 Moonlight missing or
  failed, 12 played but saves not pulled, 13 none of the host's `addresses`
  answered (each is probed in order on `/serverinfo`, the first that answers
  is streamed from; a certificate held under any of them counts as paired). A
  SIGTERM closes Moonlight, which quits the host's app, and the saves are still pulled.
- **The picker: one Stream, then the machine.** The game menu (`menu.py`)
  gains one row under **Play Game**, **Stream**, not one row per host. It
  opens a chooser: one call to `GET /stream/hosts?game=<platform>/<id>` (§3),
  and a list of the user's machines that can run the game (their
  `platforms` include its platform), this machine left out. Each shows its
  state:

  | State | From | Choosable |
  |---|---|---|
  | **ready** | live, `protocol` spoken, `busy` empty, `game.installed` | yes |
  | **older GOTG** | card 0's record says it is behind this machine, same `protocol` | yes; the chooser also offers card 0's "Update desktop too?" |
  | **installs first** | `game.installed` false (card 9) | yes: asks the host to install it, progress on the chip |
  | **busy** | `busy` is `streaming …` or `playing locally` | greyed: "busy: streaming n64/mario" |
  | **locked** | `busy` is `locked` | greyed: "locked" |
  | another `protocol` | older or newer than this client speaks | greyed: "older GOTG: update desktop" (with the offer) or "newer GOTG: update this machine" |

  A machine that cannot be chosen stays in the list, greyed with its reason,
  so a missing machine is never a mystery. With exactly one machine able,
  **Stream still opens the chooser** with that one machine: the owner
  chooses the machine, the step is not skipped. (Not awkward in practice:
  it is one press of A on an entry that is already selected, and it is where
  the machine's name and state are seen before a stream starts.) With no
  machine of the user's running the platform, **Stream** is greyed with
  "none of your machines runs n64". B in the chooser goes back to the game
  menu. Choosing a machine starts the stream of that game from it, and does
  **not** `exec`: unlike a local game nothing on this machine has to become
  the game, and the picker has to come back. It suspends, runs `gotg stream
  play` as a child, and resumes on its exit with the result on the chip.
- **A mod is its own build, in both choosers.** The picker's chooser asks
  about the build its **Mods:** row names (`gotg stream hosts --game …
  --variant <v>`), and installs first or streams that build. The website's
  game menu has the same **Mods:** row: the plain game (*vanilla*), then each
  variant `GET /ports/<platform>/<id>` lists. A game whose plain build
  does not run (`plain_runs: false` in its `env/games/<platform>/<id>.json`, GTA VI)
  has no vanilla, and the row starts on its `default_variant`. Both **Stream** and the
  **Install on <host>** rows use it: a host with only the plain game is
  offered "Install vodka on desk". In Stream, each machine is **ready** or
  **installs first** for that build, from `installed_variants`, and the play
  page sends the variant in `POST /stream/requests`. A machine with only GTA
  VI's `vodka` built is ready for vodka and installs first for the plain game.
- **The Deck's controller while streaming.** Superseded by
  `docs/stream-controllers.md`: the client keeps danstick, Moonlight sends its
  360 clones, and the host relays. What follows is the earlier design. Before Moonlight starts, the
  picker lets go of every pad: it stops its danstick (so no clones exist for
  Moonlight to see twice) and releases its hush grabs. Moonlight then reads
  the pad as any app on the Deck does (through Steam Input in Game Mode) and
  sends it to the host, where it is Sunshine's virtual pad and the *host's*
  danstick seats it. On resume the picker starts danstick `--fresh` again.
  (`danstick.stop_own_daemon`, matched by the `pid` and `following` its
  `state` gives.) `gotg stream play` guards it too: under Steam Input or with
  a danstick socket it hides `0x045e/0x028e` (the clones' ids) from Moonlight
  (`STREAM_GAMECONTROLLER_IGNORE_DEVICES`), a Deck with no external display
  streams `--no-multi-controller` (one player, whatever SDL lists;
  `GOTG_STREAM_PADS=one|many` overrides), and `--no-swap-gamepad-buttons`
  always. Before this, GTA VI from a Deck reached the host as three players:
  a clone, Steam's wrapper of it, and the Deck.
  The "Stream to…" row in the filters panel goes (card 6).

### 5. Controllers and the overlay on the host

One game, its own danstick and overlay: `gotg play` inside gamescope does
exactly what a local launch does, nothing stream-specific.

- The overlay draws through the killswitch's **gamescope** path
  (`GAMESCOPE_EXTERNAL_OVERLAY`), as on a Deck in Game Mode. Whether that path
  works for a gamescope *nested* in sway or in Wolf's compositor is **E2**.
  On sway it does (E2): the external-overlay slot composites nested, and the
  join bar showed in the stream. But outside a Steam session the killswitch
  looks for a `steam` process's `DISPLAY`, finds none and opens on `:0`, the
  desk's Xwayland. It must take the nested gamescope's own `DISPLAY`, which
  is in its environment (a killswitch change, card 3). A pad joining, the
  menu and Exit are checked in card 5's owner test. Wolf's nesting is card 8's.
- #63's rule stays: a killswitch that cannot draw starts no rebind walk.
- Cluster: `/dev/input` keeps its one writer (`gotg-stream-host nodes`) and
  Xbox pads only. Personal host: Sunshine's pads are system-wide uinput
  devices, so the session's danstick could also seat a pad lying by the
  desktop, but only if someone holds a button on it, which is the living
  room's rule. Not closed further now.

### 6. Lifetime

- **One session per personal host.** A second request while one streams, or
  while GOTG plays a game locally on that desktop, is `refused: busy` and the
  host's `busy` says what. The cluster pod keeps one per-game session per user
  to start with (§2's matching).
- **Game exits** → gamescope exits → `gotg stream game` exits; the app has
  `auto-detach: false`, so Sunshine ends the stream, and Moonlight exits.
  Saves were pushed by `gotg play` as always; the request goes to `ended`; on
  the cluster the session token is revoked by the existing watcher.
- **Stream closed** → Moonlight's `--quit-after` quits the app; Sunshine
  SIGTERMs `gotg stream game`, which ends the game with its kill switch
  (`SIGUSR1`, the overlay's Exit) and waits for its saves push.
  A client that vanishes is caught by the `--end-after` watcher (built, #62),
  which does the same. Wolf SIGKILLs the session's group, so on the cluster
  the `setsid` watcher outside the group runs `gotg saves push` after the pid
  is gone, besides revoking the token: the emulator's files are already on
  the PVC.
- **Afterwards**: the headless output is disabled, the null sink unloaded, the
  sway focus untouched (it never moved).

### 7. Saves

The host plays, so the host's push is the truth for that session.

| When | Client | Host |
|---|---|---|
| before | `gotg saves push <env>` (refuse the stream if it fails) | `gotg play` pulls at start, as always |
| during | nothing; the game is not running here | the saves watcher pushes as always |
| after | `gotg saves pull <env>` | `gotg play`'s push on exit, or the watcher's after a kill |

A client that pulls before the host's last push landed gets the previous
generation; the next `saves sync` (picker cadence) brings the newer one.
Conflicts are the service's, as for any two machines.

### 8. The desktop-with-a-picker stream

**Decided (owner, 2026-12-18): kept, as the second mode.** Per-game is the
default from a GOTG picker. "GOTG" (the picker on the host) is what a device
without GOTG gets: a TV, a phone, any Moonlight-only device and the browser
client on the website, which the owner wants streaming to work from as well.
Every host therefore offers two apps, "GOTG game" and "GOTG", and neither
change below may take "GOTG" away, even for a while.

It moves onto the per-game session's display machinery. On a personal host
the picker runs in gamescope on `HEADLESS-1` and execs the game there as it
does at home, so it is never on the desktop's monitors either, and
`--output`/focus juggling retires (card 7). Built: Sunshine's "GOTG" runs
`gotg stream picker`, gamescope placed by pid with the desk's
`WAYLAND_DISPLAY` removed from what it runs, so the picker and its games are
X clients of the nested gamescope; a host without the headless output runs
the bare session as before. On the cluster the pod keeps
today's "GOTG" (picker in cage) while card 8 adds "GOTG game" beside it; card
10 then moves the picker into gamescope, on the GPU, and only then does cage
retire.

### 9. Cluster

The per-game Wolf app ("GOTG game") is `gotg-stream-host game`: claim the
request, mint the session token (built), `gamescope -- gotg play <game>`. It
has no picker, no cage, no
`GOTG_OVERLAY_DISPLAY`, no `wlr-randr`, no software mesa. The GPU for the game
is `docs/stream-gpu.md`'s list, run on node3: `/run/opengl-driver` from the
CDI-mounted userspace, `vulkaninfo`/`eglinfo` on the 1080 Ti, gamescope nested
in Wolf's compositor, Azahar under it, the overlay over it. The per-user pod
stays as it is: input isolation, port slots, the shared store and library,
the home on the PVC, and so does "GOTG", the picker app, beside it (§8).

## What happens to today's code

| Kept | Changed | Retired |
|---|---|---|
| registry, stream grant, session tokens, `/stream/sessions` | registry v1 → v2 (§3), new `/stream/requests` and host inbox | the picker's "Stream to…" panel row (`filters.py`, `streaming.py`'s row) |
| `gotg stream host/pair/status/end/stop`, the units, NVENC detection, `/dev/uhid` | Sunshine's conf: `HEADLESS-1`, `audio_sink`, keyboard/mouse off; `apps.json`: "GOTG game" + "GOTG" (§8) | sway focus `prep`/`undo` and `--output` (card 7) |
| the `--end-after` watcher and `gotg stream end` (#62) | `gotg stream run` makes the headless output | in the pod, once "GOTG" runs in gamescope (card 10): cage, `wlr-randr`, `xprop -spy`, `GOTG_OVERLAY_DISPLAY`, software mesa (#57-#60) |
| `gotg-stream-host nodes`, Xbox override, #63's no-walk rule and `GOTG_REV` pin, nvrtc for NVENC | the Wolf app (§9) | (kept: `gotg_ui/glx.py`'s software-renderer fallback, for a gamescope Xwayland without glamor) |
| the browser bridge and gate | the browser page asks for a game (card 11) | |

## Experiments (owner's desktop, Deck and node3)

Each answers one "not sure"; a follow-up card waits on the ones it names.

The runs are in `docs/stream-experiments.md`: scripts, pass/fail and each
verdict table. E1-E3 ran on the desktop on 2026-12-18, E4 and E5 on the
Deck on 2026-12-19 (after a sandbox "generic run" of each the same day).

- **E1. Sunshine captures a sway headless output with NVENC.** **PASS.**
  The output was `HEADLESS-1` (not `HEADLESS-2` as read from sway's source),
  born disabled, enabled by `prep-cmd`; Sunshine captured it alone, followed
  1920x1080 on the next connect and 1024x768 mid-stream, with one NVENC
  session, and the desk did not move. Planned run: On the desktop:
  `swaymsg create_output`, `swaymsg output HEADLESS-1 mode 1280x800@60Hz pos
  20000 0`; set GOTG's `output_name = HEADLESS-1`; `gotg stream run`; run
  `vkcube` on it; connect from the Deck. Pass: `vkcube` in Moonlight, DP-3
  untouched, `nvidia-smi` shows one NVENC session. Then change the mode
  between two connects: does Sunshine follow it, and does it start with the
  output disabled until the app's `prep-cmd` enables it?
- **E2. Nested gamescope and the overlay.** In that output: `gamescope -f -W
  1280 -H 800 -- glxgears`, then a GOTG game under `gotg play`; the
  killswitch logs `overlay up (gamescope, …)`, a join bar shows, L+R+Select
  opens the menu. If not, the same with layer-shell on `HEADLESS-1`.
  **PASS; interactive half deferred to card 5.** Nested gamescope on the GPU, MangoHud's
  overlay composited nested, and the killswitch's join bar in the stream once
  a stand-in `steam` carried the nested `DISPLAY`; without it the bar opened
  on the desk's `:0`. A pad joining, the menu and Exit are checked in card 5's
  owner test, through the picker, not as a hand-made Moonlight app.
- **E3. Sound only from the game.** **PASS with the fix.** The stream
  records only `gotg-stream.monitor`; Sunshine moved the default sink to
  `sink-sunshine-stereo` (the desk went silent) until it was put back by
  hand mid-stream, with the stream unaffected. Planned run: null sink
  `gotg-stream`, Sunshine `audio_sink = gotg-stream` (`.monitor` finds
  nothing); play music on the desktop during a
  stream. Pass: the Deck hears the game only, the desktop's speakers keep
  playing, the default sink never changes.
- **E4. KDE virtual output.** On the Deck's desktop mode (Plasma): can
  Sunshine's portal capture be given a KWin virtual output rather than a
  monitor? If not, KDE stays a non-host. **PASS** (Plasma 6.4.3, Wayland):
  after a VNC login to krfb, KWin made `Virtual-gotg`; Sunshine's `capture =
  kwin` found it by name and streamed it with VAAPI HEVC, the Deck's panel
  out of it, and a window moved there showed in the stream. The portal
  dialog was not tried.
- **E5. nixpkgs' moonlight-qt on the Deck.** Built through the library, in
  Game Mode: `moonlight pair <host> --pin 1234` without a prompt, `moonlight
  stream … --quit-after` fullscreen, HEVC decoded by VAAPI at 60 fps (its
  stats overlay says the decoder), the pad through Steam Input. **PASS with
  two fixes**: from a Steam shortcut Moonlight did not start until
  `gameoverlayrenderer` was stripped from `LD_PRELOAD`, and the stream was
  silent until `SDL_AUDIO_DRIVER=pulseaudio`. Then: pairing without typing
  (Moonlight stays on its success dialog; closing it went back to Game
  Mode), the picker fullscreen at HEVC 1280x800 60 fps on VAAPI, the pad
  through Steam Input, and a quit that ended the host's app. Every such
  Moonlight pairs under the name `roth`, whatever the machine.
- **E6. node3's GPU for a game:** `docs/stream-gpu.md`, "What it needs", 1-5.

## Follow-up cards, in the order they can land

Each is shippable alone: it changes nothing a person sees until the next one
uses it, or it ships behind the step before.

0. **(Exists) Update: one machine's update offers it to my other machines.**
   Its per-user record of which GOTG revision each machine runs, and the ask
   to update, are what card 5 shows ("older GOTG") and offers. This design
   adds no revision field of its own.
1. **Stream: experiments E1-E5** (owner-run; the card writes the commands,
   collects the verdicts into this doc). E6 stays with card 8. Done: E1-E5
   (E2's pad, menu and Exit deferred to card 5).
2. **Service: per-game requests and the host inbox.** `/stream/requests`
   (+ claim, state), `/stream/hosts/<name>/inbox` and `/pair`, registry v2
   (`platforms`, `games_hash`, `PUT …/games`, `protocol`, `busy`,
   `?game=`). Owns `src/gotg/hosts.py`, `routes_stream*.py`, new
   `stream_requests.py`. Tests: `tests/service`, `python-tests`, `ruff`. Ships
   unused.
3. **Personal host: the per-game session.** Needs 1 (E1-E3) and 2.
   `gotg stream game` (claim, headless output, null sink, gamescope, `gotg
   play`, end on exit/SIGTERM), "GOTG game" in `apps.json`, Sunshine conf
   changes, v2 heartbeat with `platforms`/games/`busy`/`locked`, the inbox
   loop doing pairing. Plus `gotg stream request <host> <game>` so it is
   testable from a terminal and Moonlight's own list before any picker work.
   From E1-E3: read the output's name back after `create_output`; set
   `audio_sink = gotg-stream` and put the default sink back after the stream
   starts; start the game from a clean environment (the desktop's Vulkan
   layers, lsfg-vk, reached the test app); have the killswitch take the
   nested gamescope's `DISPLAY` outside a Steam session; find why Majora's
   Mask asked to generate its O2R files in the session although it is
   installed.
   Owns `cmd-stream.sh` (after the personal-host card merges). Tests:
   `stream.bats`, `client-tests`, `shellcheck`; owner: stream Zelda from the
   Deck's own Moonlight, `gotg qa <id>` in the session.
4. **Client: Moonlight from the library and `gotg stream play`.** Needs 1
   (E5) and 2. `stream-client` output, `gotg stream client`, `play` (saves
   push/pull around it), pairing through the inbox (closing Moonlight once
   the host has paired it, since it waits on an OK), exit statuses. Tests:
   bats with a stub moonlight; owner: on the Deck.
5. **Picker: "Stream", then a machine.** Needs 3 and 4. `menu.py`'s one
   **Stream** row and its machine chooser (§4): every one of the user's
   machines that runs the game's platform, each with its state (ready, busy,
   locked, older GOTG, installs first), greyed with the reason when it cannot
   be chosen; the chooser shown even with one machine; `streaming.py` reads v2
   with `?game=`, suspend/resume around the child, danstick and hush let go
   and come back. Tests: `tests/ui`, ruff, and `nix run .#controllers-cluster
   -- -k stream` (it touches `danstick.py`/`hush.py`); owner: the whole flow
   from the Deck (Zelda ▸ Stream ▸ desktop, with the desktop the only
   machine listed, then again with the desktop busy to see it greyed), then `gotg qa` on the game in the host's session. The
   owner test also closes E2c's interactive half: in the streamed game a pad
   held to join brings the join bar down, L1 + R1 + Select opens the menu
   with the game's pad drawn, B closes it, and the menu's Exit ends the game
   and the stream.
6. **Picker: retire "Stream to…".** After 5. `filters.py`, the panel row,
   its tests.
7. **Personal host: the picker app on the headless output** (§8): "GOTG"
   runs in gamescope on the headless output; `--output` and the focus
   `prep`/`undo` retire. Needs 3. E1's pass covers its capture. Owner: Moonlight from a TV or the browser
   client picks and plays a game, and the desktop's monitors show nothing.
8. **Cluster: the per-game Wolf app.** Needs 2 and E6 (run on node3 in this
   card). `gotg-stream-host game` as a second Wolf app beside today's "GOTG",
   gamescope with `/run/opengl-driver`, the watcher's saves push after Wolf's
   SIGKILL. The picker app and its cage stay untouched. Owns `src/stream-host`
   and `nix/` stream parts (after the stream-host card). Tests:
   `checks.stream-host`; owner: stream an N64 and a 3DS game, `gotg qa`, and
   "GOTG" still opens the picker.
9. **Install, then stream.** After 3 and 5: the inbox's install request, its
   progress on the picker's chip, "installs first" entries in the chooser.
10. **Cluster: the picker app on gamescope** (§8). Needs 8. "GOTG" becomes
    gamescope + picker on the GPU; cage, `wlr-randr`, `xprop -spy`,
    `GOTG_OVERLAY_DISPLAY` and the software mesa retire. Owner: the browser
    client and Moonlight's "GOTG" on node3 pick and play a game.
11. **Web: per-game from the website, as well.** The same steps as the
    picker: the game page has one **Stream** button; it opens the same list
    of the user's machines that can run the game, with the same states and
    greyed reasons (from the same `GET /stream/hosts?game=`), shown even with
    one machine; choosing one posts the request and starts "GOTG game" from
    that machine through the bridge. An
    addition: the browser client keeps "GOTG" (the host picker) as it has it
    today.
12. **KDE as a host** (E4 passed). `gotg-kwin-output`, `stream-kwin.sh`, the
    backend's foreign GL for SteamOS. Owner: on the Deck in Desktop Mode,
    `gotg stream host`, then stream a game from the desktop's Moonlight.

## What becomes of the cards in flight

- **"Stream host: the first real session dies in two seconds…"** (src/stream-host,
  #63 open): land #63 as it is; its no-walk rule and `GOTG_REV` pin are kept.
  Its open items move: the game rendered in software, Azahar's abort and the
  overlay menu not opening are not fixed in cage; they are card 8's, through
  gamescope and E6. Firewall, port slots, pairing and the rollout steps stay
  that card's until it closes. The picker-in-cage app stays as it is for
  Moonlight-only devices and the browser until card 10; no new cage work.
- **"Stream: a personal host that stays up without the picker running"**
  (cmd-stream.sh, in Review): merge as it is; all of it is kept. Its open
  items: the sound sink taken while connected is card 3 (E3); which monitor,
  the picker on the owner's screen and focus juggling are card 3's headless
  output and card 7; the lock screen is card 3's `locked`; a disconnected
  client leaving a game running is done (#62).
- **"Stream: browser play answers 502…"** (in progress): carry on unchanged.
  The browser client streams "GOTG", the host picker, which §8 keeps on every
  host; nothing in this design removes what it relies on. Per-game from the
  website is an addition later (card 11).

## Build, test and QA (for every card above)

From `CLAUDE.md` and the board's `gotg-init`: a branch and a PR each; new
files `git add`ed before any Nix build; builds one at a time with
`--max-jobs 2 --cores 4`; `pytest tests/service tests/indexer tests/ui`,
`checks.{python-tests,client-tests,ruff,shellcheck,rust}` and the stream
checks each card touches green before Review. A sandbox has no GPU, uinput or
token, so the controllers e2e runs as `controllers-cluster -k stream`, and
everything with Sunshine, Moonlight, a GPU or a Deck is the owner's: the card
lists the commands and the game ids, the owner runs them and `gotg qa`, and
the verdict goes on the PR.
