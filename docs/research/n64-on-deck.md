# ares N64 on the Steam Deck: stutter, renderer, resolution

*2026-12-21. ares v148 (the flake's pin). Sources: ares' own source first,
because almost nothing Deck-specific about ares is published.*

## The complaint

Mario Party 3 combo-mp2, docked to a 4K TV (gamescope at 1280x720@60). It
**stutters at full game speed**. The ares thread uses ~55% of one core at
2.4 GHz, with no thermal limit. settings.bml: OpenGL 3.2, ThreadedRenderer on,
Quality SD, Video/Blocking false, PulseAudio, Latency 60 (pinned by ares.nix),
Audio/Blocking true, Dynamic false.

An A/B with Video/Blocking=true, Audio/Blocking=false and Audio/Dynamic=true
made it worse: the audio broke up and the game ran slow. It was rolled back.

## What the source says

1. **Pacing is the audio buffer's, in bursts.** With Audio/Blocking on and
   Video/Blocking off, the emulation thread runs until PulseAudio's buffer is
   full, then spins in `output()` until a period's worth is writable
   (`ruby/audio/pulseaudio.cpp`). Frames are emulated in bursts as long as
   that period, and presented as they finish. gamescope shows the newest frame
   at each vblank, so a burst of frames followed by a wait shows as judder,
   even though the average speed is exactly 60. A 60 ms buffer is about 3.6
   N64 frames. Lower latency means shorter bursts.
2. **PulseAudio's latencies are {20, 40, 60, 80, 100}**
   (`hasLatencies()`). SDL also offers 10, but the PulseAudio driver doesn't.
   Any value outside the list resets to the broken 0 that ares.nix pins
   against.
3. **Why the A/B broke the audio.** With Audio/Blocking off, PulseAudio's
   `output()` *throws away the whole pending period* (`_offset = 0; return;`)
   whenever the server's buffer has no room. Pacing on video then decides how
   much audio is lost, and that is the broken-up sound. Audio/Blocking=false
   is never right with this driver. ares itself never uses that combination:
   after fast-forward it goes back to video blocking + audio blocking +
   dynamic rate (`desktop-ui/program/platform.cpp`), so that combination is a
   bench candidate.
4. **"Running slow" with vsync on** means the swap was blocking at under
   60 Hz. On a 4K TV that is usually a 30 Hz mode, or Steam's frame limiter
   (Quick Access → Performance). The bench records gamescope's command line,
   its root-window atoms (FPS limit, refresh) and each connector's mode.
5. **Renderer.** N64 video is always paraLLEl-RDP on Vulkan
   (`ares/n64/vulkan`). The frame is read back and shown through ruby's video
   driver. On Linux the only video driver is GLX, "OpenGL 3.2"
   (`ruby/video/glx.cpp`). **There is no Vulkan display driver to switch to.**
   The knobs are Video/ThreadedRenderer and Video/Flush (glFinish).
6. **Internal resolution.** Video/Quality is SD/HD/UHD = 1x/2x/4x upscaling
   in paraLLEl-RDP. ares has no 3x. Supersampling scales back down to native
   for output, so it adds no sharpness on a large screen. Leave it off.
7. **CPU.** The recompiler is already on (`General/ForceInterpreter` false
   → option "Recompiler" true). Rewind and RunAhead default off. At 55% of a
   core nothing here limits speed.

Outside sources agree in general terms: ares runs N64 through paraLLEl-RDP and
needs Vulkan 1.1. The upscale settings cost GPU and VRAM. When ares misses
60 VPS it stutters and the audio skips.
([OoT Randomizer wiki: Ares](https://wiki.ootrandomizer.com/index.php?title=Ares),
[r/emulation: ares v141](https://nyc1.lr.ggtyler.dev/r/emulation/comments/1gk7x7h/ares_v141_release/lxi2nw0/?context=3),
[libretro: paraLLEl N64](https://docs.libretro.com/library/parallel_n64/)).
None of them measure ares on a Deck, so the bench does.

## The bench

`scripts/deck-n64-bench.sh` runs on the Deck in Game Mode, over ssh, with
nobody playing. It launches the game through its own Steam shortcut with
one extra `--setting` per run, after loading save-state slot 1 so every run
shows the same board scene. It logs 60 s of MangoHud frame times, the xruns
and quantum of ares' PipeWire node, ares' CPU and the GPU's busy percentage.
`--list` prints the variants. Candidates: latency 20/40/80, dynamic rate,
vsync, vsync + dynamic, ThreadedRenderer off, Flush, the SDL audio driver,
and Quality SD/HD/UHD. The baseline runs first and last, to show the noise.

What wins: `sd_ms` and `off_pace_pct` (frames more than 4 ms off 16.7)
lowest, with fps at 60 and no new xruns. Then the highest Quality that keeps
that, handheld and docked.

## The machine profile

`n64.nix` → `machineSettings`, reaching ares through `{machine}` in the args
(`emulators/ares.nix`, `machinery/lib.nix`), by GOTG_MACHINE (`deck`, with
`deck-external` available for a connected TV, and `desktop`). Every ares N64
environment and variant inherits it. A machine with no entry gets nothing.

| | Deck (panel and TV) | desktop |
|---|---|---|
| Video/Quality | HD (2x) | UHD (4x) |
| Video/DisableVideoInterfaceProcessing | true | true |
| pacing | pending bench | unchanged |

The owner chose 2x on the Deck and 4x on a desktop, and the VI filter off.
DisableVideoInterfaceProcessing makes paraLLEl-RDP scan out without the
console's VI anti-aliasing, divot and dither filters (`ares/n64/vulkan`:
`options.vi`). Those filters blur the image, which undoes the upscale.
Interlacing is still handled. If the Deck can't hold 60 at HD, the bench's
`sd` run shows it and the Deck falls back to SD. A docked Deck might hold
UHD, and the bench's `uhd` run would show that too.

## Results

*(Deck numbers go here.)*
