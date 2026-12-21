# Video settings from the overlay (design)

A Video section in the overlay menu (L+R+Select), and the same rows on a game's
page in the picker: aspect ratio, scaling filter, internal resolution, V-Sync and
an fps cap. A change applies to the running game at once where the emulator
can take it live. Where it can't, the game restarts into a save state taken a
moment before. Every change is remembered. The Stream section
(`docs/stream-settings.md`, `stream.rs`) is the pattern.

## What each backend can do live (checked against the pinned sources)

**gamescope** (`steamcompmgr.cpp`): root-window properties on gamescope's own X
server are applied on the next frame:
- `GAMESCOPE_NEW_SCALING_FILTER`: 0 linear, 1 nearest, 2 FSR, 3 NIS, 4 pixel, 5 SGSR.
- `GAMESCOPE_NEW_SCALING_SCALER`: 0 auto, 1 integer, 2 fit, 3 fill, 4 stretch.
- `GAMESCOPE_FSR_SHARPNESS` (0-20) and `GAMESCOPE_FPS_LIMIT` (0 is off).

These only act between the game's surface and the panel. An emulator in
windowed-fullscreen draws at the panel's size, so gamescope's scaler cannot
change *its* aspect. gamescope does decide the filter and integer scaling of a
game that renders smaller than the panel (a port at 720p on a 1080p TV), and
it does the fps cap for every game. In SteamOS Game Mode these properties are
Steam's: its Quick Access Menu writes them, on `:0` (#160), when the focused
app changes. GOTG writes them while the game is focused and writes them again
when `GAMESCOPE_FOCUSED_APP` comes back to the game, which the overlay already
watches. The desktop (sway, KDE) has no gamescope, so these rows are hidden
there. The stream host's gamescope is out of scope for v1 (see Later).

**RetroArch 1.22.2** (N64 since #187; `command.h` at v1.22.2): the network
commands are `SET_SHADER`, the hotkey commands (`MENU_TOGGLE`, `FAST_FORWARD`,
`VRR_RUNLOOP_TOGGLE`, `SHADER_NEXT`...) and memory and state commands. There is
**no command or hotkey** for `aspect_ratio_index`, `video_scale_integer`,
`video_smooth`, `video_vsync` or core options. Master has `SET_CORE_OPTION`
but still has nothing for the video settings. Live, then:
- Filter: `SET_SHADER` with a GOTG preset: `stock.slang` with
  `filter_linear0` true (smooth) or false (sharp), or with no preset at all.
  Needs `network_cmd_enable = true` on `127.0.0.1:55355`. The send is one
  non-blocking UDP datagram from a worker thread.
- Aspect, integer scale, internal resolution (`mupen64plus-parallel-rdp-upscaling`),
  V-Sync: restart into a state. RetroArch takes `--entryslot N`, so the state
  loads before the first frame.

**ares** (gb, gbc, gba, nes, snes, genesis, psx): its hotkeys
(`desktop-ui/input/hotkeys.cpp`) are fullscreen, fast forward, rewind,
states, pause, reset, reload, mute, volume and "Toggle Shader Display". Video
settings are only in `settings.bml` (`Video/Output`
center|scale|stretch, `Video/AspectCorrectionMode`, `Video/Shader`,
`Video/Blocking`). Everything restarts into a state: the overlay presses
ares' save-state key, the wrapper relaunches, and the overlay presses
load-state once the new pid's window is up.

**Dolphin** (gamecube, wii; `HotkeyManager.cpp`): live hotkeys for "Toggle
Aspect Ratio" (it cycles Auto, Force 16:9, Force 4:3, Stretch), "Increase IR"
and "Decrease IR", and "Toggle Frame Limit". The launch binds them to keys
from `states.rs`' table in `Hotkeys.ini`, and the overlay presses them on
`keyboard.rs` the number of times the step needs. That count works from the
value written at launch, which `video.json` (below) records. Nothing in Dolphin
can be read back, so a value set from Dolphin's own UI throws the count off.
GOTG games start Dolphin with no UI, which keeps that rare.

**Ryujinx / Ryubing 1.3** (switch): hotkeys `ResScaleUp`, `ResScaleDown` and
`ToggleVSyncMode`, set in `Config.json` `hotkeys` and pressed the same way.
Aspect (`aspect_ratio`) is config only. Ryujinx has no save states, so a
restart would lose progress. The row says "next launch" and saves; it does not
restart.

**melonDS 1.x** (nds): the screen layout, sizing, integer scaling and filter
are in the Qt menus and `melonDS.toml`, and no hotkey reaches them. It
restarts into a state (it has the hotkeys, `melonds.nix` `states`).

**Native ports, PCSX2, Cemu, Azahar, shadPS4**: gamescope rows only (filter,
fps cap) for v1. Their own configs are left alone.

## The settings

Only rows the running backend can apply are shown, and each shows the value
in effect. One that needs a restart says so ("restarts, about 3 s").

| setting | values | gamescope | RetroArch | ares | Dolphin | Ryujinx | melonDS |
|---|---|---|---|---|---|---|---|
| Aspect | Original, 16:9*, Stretch | - | restart (`aspect_ratio_index` 22/1/23) | restart (`AspectCorrectionMode`, `Output`) | live hotkey | next launch | restart (screen sizing) |
| Integer scale | on, off | live, when smaller than the panel | restart (`video_scale_integer`) | restart (`Output=center`) | - | - | restart |
| Filter | Sharp, Smooth, FSR** | live | live (`SET_SHADER`) | restart (`Video/Shader` None/Blur) | - | - | restart |
| Internal res | 1x-4x | - | restart (ParaLLEl upscaling) | - | live (IR hotkeys) | live (ResScale hotkeys) | - |
| V-Sync | on, off | - | restart (`video_vsync`) | restart (`Video/Blocking`) | - | live hotkey | - |
| Fps cap | off, 30, 40, 60 | live (`GAMESCOPE_FPS_LIMIT`) | - | - | - | - | - |

\* 16:9 only where the core can render it: Dolphin's Force 16:9, and a
per-game `widescreen` flag in `env/games/<platform>/<id>.json` for later ports
and hacks. Mupen64Plus-Next's widescreen is GLideN64-only, not ParaLLEl, so
N64 offers no 16:9.
\** FSR only under gamescope, and only shown when the game renders below the
panel (`GAMESCOPE_FSR_FEEDBACK` is set).

Where both RetroArch and gamescope can do the filter, RetroArch's wins and
gamescope stays linear, so the picture is never filtered twice.

## Pieces

1. **Store** `~/.config/gotg/video/settings.json`, written by the client
   alone (`.part`, then rename):
   `{"<machine>-<display>": {"<platform>": {...}, "games": {"<attr>": {...}}}}`.
   `<machine>-<display>` is `deck-handheld`, `deck-docked` or
   `desktop-docked`, from `GOTG_MACHINE` and `GOTG_EXTERNAL_DISPLAY`
   (machine.sh). Layers, each over the last: the emulator's GOTG defaults
   (`retroarch.nix` and the rest), the machine's (`machineSettings`), the
   console's choice, then the game's override. A change from the overlay is
   saved for **this game**; a row's Y says "for every <console> game", which
   writes the console layer and clears the game's. That is the RetroArch
   per-game table's rule (#188).
2. **Client** (`src/client/lib/video.sh`, bats): `gotg video get <attr>
   [--json]` gives the resolved settings plus where each came from, and
   `gotg video set <attr> key=value… [--console]` changes them. Each
   environment's launch reads the resolved settings into its emulator's config
   (RetroArch `--appendconfig`, ares `settings.bml`, Dolphin `GFX.ini`,
   melonDS toml, Ryujinx `Config.json`). The killswitch gets `--video SPEC`,
   like `--states`: the backend, its rows, and the hotkey keys to press. The
   session's `video.json` holds the values in effect. The overlay rewrites it
   after a live apply, the launch rewrites it on every start.
3. **Overlay**, a new module `video.rs` (pure, tested): parses the spec and
   `video.json`, offers the rows and their choices, and decides per change
   how it applies: a gamescope property, a RetroArch datagram, N hotkey
   presses, or a restart. The planning is pure. Doing it is in
   `video_apply.rs`, on a worker thread (X property writes, the UDP send,
   `keyboard.rs` presses), so the chord loop never waits on a display or a
   socket. `menu.rs` gets a `Stop::Video` row above Stream, like
   `stream_tick`: up and down choose a row, left and right change its value,
   A held 0.5 s applies, Y held applies to the whole console, B steps back.
   The menu reads the owner's pad by SDL control names (danstick's `focus`
   events), so it works whatever the game's bindings are, as the fixed-controls
   rule needs. `scene.rs` lays it out and the painter draws it. This touches
   `menu.rs`, `main.rs` and `scene.rs` only in a few lines each, away from
   seating, rebind and the Steam gate that cards fc56bf92 and 4559c013 are
   changing.
4. **Restart into a state**: the overlay saves a state into a reserved slot
   (the emulator's last; the States row lists one fewer), writes `restart`
   with `video:<slot>`, and stops the game. The wrapper (`lib.nix`) skips the
   saves push and restore for a `video:` pick and re-execs. The relaunch reads
   the new settings and loads the slot: RetroArch with `--entryslot`, ares and
   melonDS by the overlay pressing load-state when `game.pid` changes and the
   game has drawn. Seats survive, as they do in `loading.rs`.
5. **Picker**: the game page gets a Video row that opens the same choices,
   through `gotg video get/set` only, with a model in `gotg_ui/video.py` and
   tests in `tests/ui`. Nothing applies live from there. It is the next
   launch's setting.
6. **QA**: `gotg qa <id> --video-at N key=value` writes the change as the
   overlay would, N seconds in. The verdict compares frames before and
   after: the picture's bounding box changing for aspect, the same game
   moment surviving a restart. It needs no uinput, so it runs in a sandbox.

## PRs

1. This document.
2. Client: store, `gotg video`, launch wiring for RetroArch and ares (N64 and
   SNES first), `--video` spec, the `video:` restart, `qa --video-at`. Bats
   and shellcheck.
3. Overlay: `video.rs`, `video_apply.rs`, the menu row, scene and painter.
   `cargo test`, the rust check, and a capture of the menu over cage with
   `grim`, fed a fake session, handheld and docked.
4. gamescope live rows (filter, fps cap, focus re-assert), plus Dolphin and
   Ryujinx hotkeys, then melonDS.
5. Picker Video row.

## Test / QA plan

- Rust: `video.rs` (spec parsing, row offers per backend, the plan for each
  change, hotkey press counts, the console/game layer) and `menu.rs` row
  tests in the style of the Stream ones. `nix build .#checks.x86_64-linux.rust`.
- Bats: `tests/client/video.bats` covers the layering, per-display keys, each
  emulator's written config, the `video:` restart skipping the saves round
  trip, and the spec. Fast loop from gotg-snags, then `client-tests` and
  `shellcheck` the way CI runs it.
- Sandbox capture: `gotg qa n64/<id> --video-at 30 aspect=stretch` and an
  ares SNES game with `aspect=original` to `stretch` (llvmpipe, cage). Frames
  before and after go on `pr-visuals`. Then `--overlay-at` for the menu
  itself, which needs uinput, goes to the owner with the ids.
- Owner on the Deck: a gamescope filter change in Game Mode surviving a QAM
  open and close, Dolphin's aspect hotkey, docked versus handheld keeping
  separate choices, and the controllers e2e (the menu's new row).

## Later

- Streamed games: the client's Video section would send the change to the
  host, whose killswitch (`--relay`) applies it to the host's gamescope and
  emulator. That needs the service request path from #155.
- Patching RetroArch with a `SET_CONFIG_PARAM` for the four video settings
  would make them live, not a restart. Left out for now: it is C carried
  against every RetroArch bump.
- gamescope's `GAMESCOPE_XWAYLAND_MODE_CONTROL` can shrink the game's X
  screen live (to 640x480, say). With the scaler, that would give every
  emulator a live aspect and integer scale. It is worth one experiment on
  the Deck.
