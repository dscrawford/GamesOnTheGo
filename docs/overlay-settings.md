# Overlay settings: live configuration of every backend (design)

A Settings extension to the overlay menu (L+R+Select) and the picker's game
page. Each setting is applied to the running program through that program's
own control interface, live where the program allows it. Settings are
declared in a table. The overlay renders them generically as sections
(Video, Audio, Stream, Emulator), so a new setting is a new row.

This replaces `docs/video-settings.md` (#196). Video is now the first section
of this, not the whole thing. One correction to #196: RetroArch's "stretch"
is `aspect_ratio_index` **24** (`ASPECT_RATIO_FULL`); 23 is Custom
(`gfx/video_defines.h` at v1.22.2).

Every claim below was checked against the version GOTG builds: nixpkgs
`c59305ba` from `flake.lock`, plus `pkgs/`. Citations are `path:line` at that
tag. **Verified** means it was run here, headless, and its effect was
measured from outside. Everything else is read from source.

## 1. What each backend can do

| backend | version | live interface | live | restart into the same save | not reachable |
|---|---|---|---|---|---|
| gamescope | 3.16.29 | root-window X properties on its Xwayland; `gamescopectl` (gamescope_control) for ConVars and screenshots | filter, scaler (fit, integer, stretch, fill), FSR sharpness, fps limit, HDR, tearing | - | aspect of a game that draws at panel size |
| RetroArch | 1.22.2 | network commands, UDP 55355 (`command.h:444-549`) | shader/filter (`SET_SHADER`), pause, fast-forward, slow motion, mute, volume, state slots, `SHOW_MSG` | aspect, integer scale, smooth, V-Sync, core options (internal res) | none of the video settings is settable live in 1.22.2 |
| ares | v148 | hotkeys only (`desktop-ui/input/hotkeys.cpp:7-177`) | fast-forward, pause, mute, volume, shader on/off | `Video/Output`, `AspectCorrectionMode`, `Shader`, `Blocking`, via `--setting` | output and aspect live (GTK menu only) |
| Dolphin | 2609 | hotkeys, fired through the **Pipes FIFO** device (`InputCommon/ControllerInterface/Pipes/Pipes.cpp:54-160`) with `HotkeysRequireFocus=False` | aspect (cycles Auto, 16:9, 4:3, Stretch; `HotkeyScheduler.cpp:409-436`), internal res ±1 (`:386-398`), speed ±10%, crop, volume | every other `GFX.ini` key, via `-C GFX.Settings.X=Y` | Custom aspect modes; no read-back but screenshots |
| PCSX2 | 2.8.2 | hotkeys (`pcsx2/Hotkeys.cpp:151-353`, `GS/GS.cpp:1185-1381`); PINE (`PINE.cpp:146-162`) has state and status only | aspect (cycles 5), upscale ±1, frame limiter, speed, deinterlace, TV shader | `[EmuCore/GS] AspectRatio`, `upscale_multiplier`, `VsyncEnable` | settings over PINE |
| Ryujinx (Ryubing) | 1.3.3 | hotkeys in `Config.json` (`KeyboardHotkeys.cs:5-17`), single keys, window focus needed | res scale (cycles 1-4, `AppHost.cs:1343-1349`), V-Sync mode cycle, turbo, volume, mute | `aspect_ratio`, `res_scale`, `docked_mode`; no save states, so the next launch | aspect live (status-bar click only) |
| melonDS | 1.1 (906e9eb) | hotkeys `Instance0.Keyboard.HK_*` (`EmuInstanceInput.cpp:46-71`) | swap screens, screen emphasis, frame limit, fast-forward | layout, rotation, gap, integer scale, GL scale, filter | the same, live |
| Azahar | 2126.1.2 | Qt shortcuts (`citra_qt/configuration/config.cpp:59-102`); UDP RPC is memory only | screen layout cycle, swap, upright, speed limit ±5%, 3D factor | `resolution_factor`, `texture_filter`, `use_vsync` | internal res live |
| Cemu | 2.6 | fixed keys only (`gui/MainWindow.cpp:1426-1451`) | fullscreen, screenshot | `settings.xml` `<Graphic>`, graphic packs | everything else |
| shadPS4 | 0.18.0 | stdin IPC with `SHADPS4_ENABLE_IPC` (`core/ipc/ipc.cpp`): `SET_FSR`, `SET_RCAS`, `ADJUST_VOLUME`, `PAUSE`; the launcher must hold stdin and send `RUN`/`START` | FSR, RCAS, volume, pause | `present_mode`, sizes (`config.json`) | aspect, resolution |
| Ship of Harkinian | 9.3.3 | **Sail**: SoH connects to a TCP server we run (`127.0.0.1:43384`), JSON plus NUL, `{"type":"command","command":"set <cvar> <v>"}` (`Sail.cpp:16-72`) | cvars it polls each frame: `InterpolationFPS`, `MatchRefreshRate`, `VsyncEnabled`, most enhancements | volume, MSAA, internal res, fullscreen (callbacks `set` skips) | - |
| 2Ship, BattleShip, PaperBoat, DK64Recomp, SK2Recomp, sm64coopdx, melee-pc, Open Nectar, Nookery | see `pkgs/` | none: each reads its config once at start | - | every key of its config (`lusSettings`, jq edits GOTG already does) | live anything |
| PipeWire / PulseAudio | SteamOS pipewire-pulse; qa's own pulseaudio | `pactl` by the game's pid (`application.process.id`) | volume, mute, output device (`move-sink-input`) | - | - |
| Sunshine / Moonlight | GOTG #155 | `apply.json`, then the client reconnects Moonlight (`stream-client.sh:617-651`) | resolution, fps, bitrate (about 8 s, reconnect) | a step up in resolution: next stream | - |
| danstick | 6ab6c0d | unix socket (`docs/EVENTS.md`) | `port`, `tune` (deadzone, debounce), `move`, `scope`, `map`/`bind`/`forget` | - | `slots`, `identity` mid-game |

### Read-back: how the value in effect is known

The value in effect is what a row shows, and what a test asserts.

| backend | read-back |
|---|---|
| gamescope | `xprop -root GAMESCOPE_NEW_SCALING_FILTER` and the other atoms; `GAMESCOPE_FSR_FEEDBACK` |
| RetroArch | its log (`[Shaders] Applying shader: …`, `[State] Auto-loading save state … succeeded`); `GET_STATUS` (playing, paused); `READ_CORE_MEMORY`. There is no read of video settings (`GET_CONFIG_PARAM` knows nine paths only, `command.c` at 1.22.2). |
| PCSX2 | `emulog.txt` `OSD [CycleAspectRatio]: Aspect ratio set to '16:9'.` (`ImGuiManager.cpp:809-836`); PINE `MsgStatus` |
| Dolphin, Azahar, Ryujinx, Cemu | screenshot size (F9, Ctrl+P, F8, F12), whose path is logged by Ryujinx and Azahar |
| melonDS | window title `[fps/target]` (`EmuThread.cpp:414-424`) |
| pactl | `pactl -f json list sink-inputs`: `.volume`, `.mute`, `.sink` |
| Stream | `stats.json` and `stream.json` `reconnecting` |
| danstick | `state` (`status`) |

The rest show the value last applied, marked "set" rather than "now".

### Proven headless so far

These ran in this sandbox under cage on pixman with llvmpipe/lavapipe, the
same as `gotg qa`, and were measured from outside:

- **RetroArch filter, live.** `SET_SHADER sharp.slangp` / `smooth.slangp`
  over UDP, on the Vulkan driver. The screenshot has 211 colors before, 131,111
  after smooth and 245 after sharp. The log says `[Shaders] Applying shader`.
- **RetroArch aspect, by restart into a state.** A 56-byte NES test ROM of
  ours on fceumm: a red screen, with a frame counter at `$10` in RAM read over
  `READ_CORE_MEMORY`. Sequence:
  1. `QUIT` twice (GOTG sets `quit_press_twice`) writes `red.state.auto`.
  2. The relaunch with `aspect_ratio_index = 24` and `savestate_auto_load`
     logs `Auto-loading save state … succeeded`.
  3. The bounding box went from 940x720 (core aspect) to the full 1280x720.

  Contentless cores (mrboom) write no auto state, so the check uses content.
- **gamescope** headless needs `/dev/udmabuf`. On lavapipe, every flippable
  texture is an exported dma-buf (`rendervulkan.cpp:2108-2111`), and
  `vulkan_create_flat_texture` asserts without one. Neither this sandbox nor a
  Nix build sandbox has udmabuf. So its check is a NixOS VM test that loads
  the `udmabuf` module, which runs on KVM in CI (section 4).

## 2. One mechanism

### The table

The table lives in Nix, beside the emulator it drives (`retroarch.nix`,
`dolphin.nix`…, plus per platform and per game where they differ). It is
rendered to `share/gotg/settings.json` in each environment. A row:

```json
{ "id": "video.aspect", "section": "Video", "label": "Aspect ratio",
  "choices": [ {"value": "core", "label": "Original"},
               {"value": "4:3",  "label": "4:3"},
               {"value": "full", "label": "Stretch"} ],
  "default": "core",
  "apply": { "via": "restart",
             "config": { "aspect_ratio_index": { "core": "22", "4:3": "0", "full": "24" } } },
  "read":  { "via": "stored" } }
```

`apply.via` is one of a small closed set. Each is a backend:

| via | what it does | needs |
|---|---|---|
| `gamescope` | `XChangeProperty` on gamescope's root, `{atom, values}` | gamescope's display (`GAMESCOPE_WAYLAND_DISPLAY`, `:0` in Game Mode, #160) |
| `gamescopectl` | a ConVar through gamescope_control | the same |
| `retroarch` | one UDP datagram, `{command}` with `{value}` substituted, optional reply | `network_cmd_enable` |
| `keys` | hotkeys typed through XTEST into `class`'s window (`settings_keys.rs`): `{chord, order}` for a ring (it may pass places no choice offers), or `{reset, presses: {value: [keys]}}` to a known end and then the choice's own keys | the window on X11 and focused (Dolphin uses `pipe` instead) |
| `pipe` | `PRESS X` / `RELEASE X` into Dolphin's FIFO: `{fifo, reset, presses: {value: [buttons]}}`, or `{fifo, cycle: button, length}` for a ring, pressed until its screenshot reads as the choice; presses a busy Dolphin missed are made again | the FIFO made before launch, and Dolphin reading it (a press waits up to 20 s for that, so a remembered choice is restored as the game starts) |
| `pactl` | volume, mute or sink of the game's sink-inputs, by pid | a pulse server |
| `stream` | `apply.json`, as #155 does | the stream directory |
| `danstick` | a socket command | the overlay's connection |
| `restart` | the launch writes `config`; the overlay asks for a restart into a state | a state path (below) |

Two more are named in the schema but built later: `sail` for SoH (the overlay
listens and SoH connects) and `ipc` for shadPS4 (the launcher would own its
stdin).

`read.via` is `stored`, `gamescope`, `pactl`, `log {file, regex}`,
`stream`, `danstick`, `retroarch {command, regex}` or `screenshot {button,
dir, measure, values}`: the button pressed on the row's FIFO, the PNG that
appears under `dir/<game id>/` measured (`scale`, height over 480 rounded;
`shape`, 1 when wider than 3:2) and then deleted. It is retaken until it
says the choice, since the first can be of the frame before.

A row is shown only when its backend is present in this session: no
gamescope display means no gamescope rows, and no stream directory means no
Stream rows.

An environment leaves out a gamescope row that can do nothing for it with
`overlaySettings.without`. RetroArch and ares draw at the panel's size, so
gamescope's Scaling has nothing to scale: they drop `video.scaler` and carry
an Aspect row of their own instead, `via: launch` (RetroArch's
`aspect_ratio_index`, ares' `Video/Output`), until `restart` is built.

### Remembered

`~/.config/gotg/settings.json` is written only by the client (`.part`, then
rename). It is keyed by `<machine>-<display>` (`deck-handheld`,
`deck-docked`, `desktop-docked`, from `GOTG_MACHINE` and
`GOTG_EXTERNAL_DISPLAY`, machine.sh), then by console, then by game.

Layers, each over the last:
1. the table's `default`;
2. the machine's (the existing `machineSettings`);
3. the console's;
4. the game's.

This is the order of #188's per-game RetroArch table. A change from the
overlay is the game's; Y held makes it the console's and clears the game's.

`gotg settings get <attr> [--json]` gives each row's value and the layer it
came from. `gotg settings set <attr> id=value… [--console]` changes them. The
launch reads the resolved values into each emulator's config, and into
gamescope's atoms when the game starts. The overlay persists a change by
running `gotg settings set` on its worker, so the file has one writer.

### Overlay

- **`settings.rs`** (pure, tested): parses the table, the stored values and
  the session's `settings-now.json`, and turns them into sections and rows
  with the value in effect. It turns a choice into a plan of `Step`s:
  - an atom set;
  - a datagram;
  - N key presses (a cycle's count from the current value);
  - a pactl call;
  - a restart;
  - plus "persist via the client".
- **`settings_apply.rs`**: one trait, which each backend implements and
  `settings_apply.rs` alone calls:

  ```rust
  trait Backend {
      fn apply(&self, step: &Step, deadline: Instant) -> Result<(), String>;
      fn read(&self, read: &Read, deadline: Instant) -> Option<String>;
  }
  ```

  Applies run on a worker thread fed by a channel, with a 2 s deadline per
  step (10 s for a restart). Results come back as `Applied { id, value }` or
  `Failed { id, why }`. The chord loop only sends and polls, never waits.
- **Menu.** `menu.rs` gets `Stop::Section(n)` rows above Back/Exit, in place of
  today's `Stop::Stream`. A opens a section. Inside it:
  - up/down choose a row and left/right a choice;
  - A applies (A held 0.5 s on a row that restarts, whose value says
    "restarts");
  - Y held applies for every game of this console;
  - X puts back the default;
  - B steps back.

  Each row shows the value now, "applying…", or "failed: why" for 2 s. It is
  driven by the owner's pad through danstick `focus` (SDL names), so game
  bindings never touch it. These controls are fixed, by the owner's rule.
- **Painter.** The frame carries numbers: section, row, each row's choice
  index and state. The painter reads labels from the session's copy of the
  table, as it reads the saves' words today (`frame.rs` header). It is a
  generic panel in `scene.rs`, and the Stream panel's code becomes it.
- **New modules** keep clear of `seating`, `rebind` and the Steam gate, which
  cards fc56bf92 and 4559c013 are changing. `menu.rs`, `main.rs` and
  `scene.rs` change in a few lines each.

### Restart into the same moment

The restart path extends `loading.rs`. The overlay writes `restart` as
`settings:` and stops the game in the backend's graceful way. The wrapper in
`lib.nix` skips the saves push and restore for a `settings:` pick and
re-execs. The relaunch reads the new values.

| backend | how the state is kept |
|---|---|
| RetroArch | `savestate_auto_save = true` always; `QUIT` twice; the relaunch adds `savestate_auto_load = true` once (verified above). Card 8d56674c/513f10be's states work touches the same lines: rebase on it. |
| ares, melonDS | the overlay presses save-state into a reserved slot (the manifest's last, so the States row lists one fewer), then load-state once the new `game.pid` has drawn |
| Ryujinx, the ports | no states: the row says "next launch" and does not restart |

### Stream

Stream (#155) is a section whose rows are `via: stream`, built from
`stream.json`'s presets (`stream::rows`). A pick writes `apply.json` with the
other rows kept; the read-back is Moonlight's own words in `stats.json`, waited
on through the reconnect (20 s). The client keeps the choice per display, as
before, so these rows are not `gotg settings`'. Auto-balance stays in
`stream.rs`; its suggestion is a line in the section.

## 3. Picker

The game page gets a Settings row that lists the same table through
`gotg settings get --json`, as a model in `gotg_ui/settings.py` tested in
`tests/ui`. A change is the next launch's, through `gotg settings set`.

## 4. Real testing

Unit tests on `settings.rs` and the menu are necessary, but they are not the
proof. Each backend has a check that:
1. starts the real program headless;
2. applies through the overlay's own code path: `gotg-killswitch --apply
   <settings.json> <id>=<value>`, which is the same `settings_apply.rs` worker
   the menu uses;
3. asserts the effect from outside, by read-back **and** by observation.

A row with no such check is not offered as live. Its value then says "set",
not "now".

| check | runs | apply | read-back | observation |
|---|---|---|---|---|
| `settings-retroarch` (`nix/checks`) | cage headless, pixman, lavapipe, retroarch-bare plus fceumm with our test ROM, and mrboom | `video.filter` (SET_SHADER), `video.aspect` and `video.integer` (restart) | log lines; counter at `$10` not reset after the restart | bbox 940 to 1280 px; color count for sharp/smooth |
| `settings-gamescope` (NixOS VM test, `udmabuf` loaded) | gamescope `--backend headless` -W1280 -H800 -w640 -h480 with a solid window | `video.scaler`, `video.filter`, `video.fps_limit` | `xprop -root` | `gamescopectl screenshot`: bbox 4:3 versus full; edge colors |
| `settings-pcsx2` | cage, pixman, lavapipe; env-ps2's launch on a GS dump of ours (`tests/fixtures/gs-dump`), which needs no BIOS | `video.resolution` (Decrease upscale x11, Increase x N-1), `video.aspect` (the 5-step ring) | `emulog.txt` OSD lines | cage's frame (4:3 or 16:9 wide) and PCSX2's internal-resolution screenshot (640N x 480N) |
| `settings-dolphin` | cage, pixman, lavapipe through foreign-gl's `GOTG_VK_DRIVER_FILES`, Dolphin's memory as a memfd (`LD_PRELOAD`, since a build's `/dev/shm` can be 64 MiB); env-gamecube's launch on `tests/fixtures/gx-dol`, our GPU-only homebrew | `video.resolution` (Decrease IR x8, then Increase IR x N), `video.aspect` (the aspect ring) | the screenshot's measure | each screenshot's size, and its two halves' colours |
| `settings-melonds` | cage, pixman, env-nds's launch on `tests/fixtures/nds-halves` (each screen two halves from registers alone, the edge moving a pixel every 16 frames); no GL | `video.swap` (kept ring), `emulator.speed` (stepped until read) | `now=set` and the kept file; the title's speed | which screen is on the left; frames a second from the edge's motion; a relaunch starts swapped |

The test ROMs are ours, a few dozen bytes of 6502 kept as hex in `tests/`,
so nothing copyrighted is in CI. Every check is listed in
`nix/checks/default.nix`, so CI's matrix runs it; card 47b34eab is making CI
run every check, and these join it. VM tests want KVM, which GitHub's
runners have; where it is missing they run under TCG and are slow.

**`gotg qa <id> --settings`** walks every row the game's table offers on this
machine. For each choice it applies through `gotg-killswitch --apply`, waits,
reads back, takes a frame from the recording, and grades:

- `pass`: read-back equal, and the frame changed as the row says (bbox,
  colors, or nothing expected);
- `set-only`: no read-back exists;
- `fail`.

It ends with a table: row, choice, apply time, read-back, frame check. It
needs no uinput, so it runs in a sandbox, and the owner runs it on the Deck,
where gamescope is Steam's.

As built (`src/client/lib/qa-settings.sh`): the walk starts after
`--boot-wait`, and the run is made long enough for it. A row's `observe`
(`bbox`, `colors`, or none) says what its frame should show. Each
choice's frame, a second after its apply, is compared with one taken just
before it: the trimmed picture's size for `bbox`, the spread of its edges
moving by a fifth for `colors`, and for none only that something is drawn.
A `colors` row is a RetroArch shader, walked with the game paused
(`PAUSE_TOGGLE`): on SM64's animated title the scene moved the detail as much
as bilinear did, so it passed on some runs and failed on others. Paused,
RetroArch redraws one frame through each shader (`runloop.c`,
`video_driver_cached_frame`). Two frames a second apart prove the pause
(under 1 pixel in 10000 differ by over 2%); each choice must then change at
least 1 pixel in 2000. On SM64, three runs: 0 pixels moved while paused,
bilinear changed 1293-1853 of 921600, crt about 25000, lcd 8000-9800. A row
not shown still is `skip`, "not verifiable by frames", never pass or fail.
Nothing in GOTG may send `GET_STATUS` to RetroArch's command port: it
segfaults RetroArch 1.22.2 with mupen64plus-next (one probe at 60 s killed
an SM64 run that otherwise ran 150 s), so the pause is confirmed from the
recording instead. A row whose backend is missing, or whose `via` is not live
(`restart`), is listed as `skip` with the reason. gamescope rows are graded
on read-back alone, because the recording is cage's output and gamescope
composites outside it. The results land in `verdict.json` as the
`settings` axis and in `settings/` in the run, with every frame taken.

## 5. Slices, each a mergeable PR

- **(a)** `settings.rs`, `settings_apply.rs` with the trait, the generic
  section panel, `--apply`, the store and `gotg settings`, and the gamescope
  backend with `settings-gamescope`.
- **(b)** The RetroArch backend (live filter, restart for the rest),
  `settings-retroarch`, the `settings:` restart, and `gotg qa --settings`.
- **(c)** Stream moved onto the table; `settings-audio` and the pactl
  backend ride along.
- **(d)** Dolphin, Ryujinx, melonDS and PCSX2 in that order, then Azahar,
  shadPS4 IPC and SoH Sail.

Each PR carries its captures: menu screenshots over cage, and before/after
frames from its check, on `pr-visuals`.

## 6. Open on the Deck

- Steam's gamescope owns these atoms in Game Mode, and its Quick Access Menu
  rewrites them on focus change. The overlay re-asserts them when
  `GAMESCOPE_FOCUSED_APP` returns to the game. `gotg qa --settings` on the
  Deck has to show whether that holds after a QAM open and close.
- `pactl` is not in SteamOS's base image. The client ships nixpkgs'
  (`qa/tools.nix` already does).

## melonDS

Two live rows, `via: keys`: hotkeys typed through **XTEST** into melonDS's
window (`settings_keys.rs`), not the uinput keyboard, because XTEST works the
same on every Xwayland (cage in a check, sway, gamescope on the Deck) and
needs no `/dev/uinput`. So the environment runs melonDS on xcb. A press waits
until the focused window's `WM_CLASS` is melonDS.

- **Swap screens** (`HK_SwapScreens`, Page Up). A toggle with no read-back, so
  where it is lives in `{state}/settings/video.swap`: the preLaunch starts
  melonDS from it, and each press moves it. It shows "set".
- **Speed** (`HK_FastForwardToggle`, Home). It starts off on every run
  (`EmuThread.cpp`). Read back from the title's `[fps/target]`: fast when past
  5/4 of the target. It is pressed until the title says the choice. A game the
  machine cannot run past 75 fps reads back as normal.

Two things seen on real melonDS. Qt drops the first key XTEST sends, so a
Shift tap goes first. A hotkey with a modifier whose modifier comes up first
never releases (`EmuInstance::onKeyRelease` compares the release with the
modifiers held then), so the keys are unmodified.

Not offered live:
- frame limit: it looks the same as fast-forward, and the title cannot tell
  them apart;
- screen emphasis: from even sizing the hotkey goes to top and never back
  (`Window.cpp` `onScreenEmphasisToggled`);
- the restart rows: they wait on the `settings:` restart, which is not built
  yet.


## Ryujinx

Ryubing 1.3.3, on X11 (Avalonia under Xwayland), so the melonDS `keys`
backend reaches it. Hotkeys work only while its window has the focus
(`AppHost.cs:1247`). The preLaunch binds them every launch: ResScaleUp to F6
(unbound by default; F9 is the menu's dock toggle, `MainWindow.axaml:40`) and
Screenshot to F8.

- **Resolution**, live. F6 steps the scale round 1-4
  (`AppHost.cs:1343-1349`). Read back by `via: screenshot` with
  `measure: switch` (`settings_switch.rs`): F8 saves the frame the game
  queued, at the render scale (`Gpu/Window.cs:211-214`), to
  `screenshots/` (`AppHost.cs:408`). Its height over 1080 docked or 720
  handheld (`AndroidSurfaceComposerClient.cs`, `docked_mode` in Config.json)
  is the scale. The picture is removed once measured.
- **Aspect** and **Mode** (docked/handheld), next launch. Ryujinx reads them
  at boot and has no save states, so the rows are `via: launch`: the choice is
  kept in `{state}/settings/<id>`, shows "set", and the preLaunch writes it
  into Config.json after the Deck's defaults. Their labels say "(next launch)".

`checks.settings-ryujinx` runs this on real Ryujinx in the build sandbox:
`tests/fixtures/nx-nro`, a freestanding NRO built there with nixpkgs' aarch64
gcc, clears the frame am says (1920x1080 docked, 1280x720 handheld) orange and
blue through nvdrv and queues it to vi. Each pick goes through
`gotg-killswitch --apply`, is read back, and is seen: a screenshot taken there
(size and both halves) for the scale, the homebrew's own log for the mode, and
the picture's width over height in a grim shot for the aspect.

What the check changes: an empty `prod.keys` (Ryujinx needs the file,
`Program.cs:149`; a homebrew needs no keys), Vulkan (lavapipe), and
`SoftwarePageTable`, since the other memory modes map guest memory from a
64 MiB `/dev/shm` and fault. A homebrew is copied out of the store because
Ryujinx opens it read-write (`ProcessLoader.cs:177`).

Not offered:
- Mode live: F9 toggles it, but the homebrew asks once, so the check cannot
  see a game follow it.
- Aspect live: only a status-bar click; no hotkey.
- On a Deck the Mode row shows Docked by default while the Deck's own default
  is handheld; a choice made there does win.
## PCSX2

No game runs without Sony's BIOS, but a GS dump replays with none
(`VMManager.cpp:1250-1254`), so the check draws a dump we write
(`tests/fixtures/gs-dump/gsdump.py`: two sprites, the orange and blue halves
of a 640x448 NTSC frame). Its rows are hotkeys env-ps2 binds in `[Hotkeys]`
(F9/F10 upscale, F11 aspect, F12 screenshot), typed by `keys` with PCSX2 on
XWayland. An internal-resolution screenshot takes its aspect from the config,
not the hotkey (`GSRenderer.cpp` `GetCurrentAspectRatioFloat`), so the check
sees the aspect in cage's frame and the resolution in that screenshot.

## 7. Every setting, its backend, and how it is verified

What is offered live as of slice (d), and the check that proves each row. A
row is verified when its check applies it through `gotg-killswitch --apply`
on the real program and asserts it by read-back and by observation.

| setting | where | backend (`via`) | read-back | observed by | check |
|---|---|---|---|---|---|
| `video.scaler` | every platform | gamescope atoms | `xprop -root` | screenshot bbox, 4:3 vs full | `settings-gamescope` |
| `video.filter` | every platform | gamescope atoms | `xprop -root` | screenshot edge colours | `settings-gamescope` |
| `video.fps_limit` | every platform | gamescope atoms | `xprop -root` | none: read-back only | `settings-gamescope` |
| `video.sharpness` | every platform | gamescope atoms | `xprop -root` | none: not applied in any check yet | none |
| `video.shader` | RetroArch platforms (not ports) | RetroArch `SET_SHADER` | RetroArch log, preset applied | shaded frame; in `gotg qa`, pixels of a paused frame | `settings-retroarch` |
| `stream.preset`, `stream.fps`, `stream.bitrate` | Stream section while streaming | Sunshine / Moonlight | Moonlight stats | Sunshine log: mode and bitrate asked | `settings-stream` |
| `video.resolution` | GameCube, Wii (Dolphin) | Pipes FIFO, IR ring | screenshot measure | screenshot size | `settings-dolphin` |
| `video.aspect` | GameCube, Wii (Dolphin) | Pipes FIFO, aspect ring | screenshot measure | screenshot halves' colours | `settings-dolphin` |
| `video.swap` | DS (melonDS) | `keys` hotkey, kept ring | stored (`set`) and the kept file | which screen is left; relaunch starts swapped | `settings-melonds` |
| `emulator.speed` | DS (melonDS) | `keys` hotkey, stepped | the title's speed | frames a second from the test ROM's edge | `settings-melonds` |
| `video.resolution` | PS2 (PCSX2) | `keys` F9/F10 | `emulog.txt` OSD line | internal-resolution screenshot, 640N x 480N | `settings-pcsx2` |
| `video.aspect` | PS2 (PCSX2) | `keys` F11 ring | `emulog.txt` OSD line | cage's frame, 4:3 or 16:9 | `settings-pcsx2` |
| `video.res_scale` | Switch (Ryujinx) | `keys` F6 | screenshot height over 1080/720 | screenshot size and halves | `settings-ryujinx` |
| `video.docked` | Switch (Ryujinx) | `launch` (next launch) | stored (`set`) | the homebrew's log of the mode at boot | `settings-ryujinx` |
| `video.aspect` | Switch (Ryujinx) | `launch` (next launch) | stored (`set`) | grim shot's width over height | `settings-ryujinx` |

Games on a port (Animal Crossing, Pikmin, Donkey Kong 64, SM64 PC, ...) get
only the gamescope rows (#268). No Audio row is offered yet.

`gotg qa <id> --settings` grades the same rows on a real game (section 4).
A shader row is judged on a paused picture, pixel for pixel, or skipped as
"not verifiable by frames". gamescope rows are graded on read-back alone
there, as the recording is inside gamescope.
