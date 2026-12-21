# Stream settings from the overlay (design)

A Stream section in the client's overlay menu: change resolution, fps and
bitrate in game. Applying a change reconnects Moonlight; the host's game keeps running.

## What the code and upstream say

- **Sunshine `/resume`** (nvhttp.cpp `resume`) takes a new `mode=WxHxFPS`
  and bitrate while the app runs, and re-probes encoders when no session is
  left. `/launch` with an app running is refused ("already running").
  Prep-cmd does **not** run on resume.
- **Moonlight CLI** `stream <host> "GOTG game"` resumes when the host's
  `currentGameId` is that app (cli/startstream.cpp), so a plain relaunch is a
  resume.
- **`--quit-after`** makes *any* Moonlight exit quit the host app, so a
  reconnect cannot keep it. Moonlight runs without it; the client quits the
  app on its final exit (`gotg-moonlight quit <target>`), after a TERM too.
- **The host's picture keeps its launch size.** `stream_game_play` starts
  gamescope `-W/-H` from `SUNSHINE_CLIENT_*` once, so a resume at another
  size makes Sunshine scale. Down (4K to 720p) still saves encode, network and
  decode time, which is where the lag was. Up gives no sharpness until the next
  launch (see Open questions).
- **The host ends an unwatched game 10 s after its last client leaves**
  (`STREAM_GAME_END_AFTER`, #132). E5 measured Moonlight at ~8 s from launch
  to its first frame on a Deck (~6 s probing decoders). That is too close.
- **Moonlight 6.x logs no live stats.** Latency and loss show only in its
  performance overlay and in "Global video stats" at the end. Live lines
  are `Video stream is WxHxFPS`, `Video bitrate: N kbps`, the codec, and
  common-c's "IDR frame request sent" on loss.

## Pieces

1. **The client's stream directory**, `$XDG_RUNTIME_DIR/gotg/stream/`, made by
   `gotg stream play` for its lifetime. The overlay beside the picker
   started before the stream, so it cannot get it through env (unlike
   `GOTG_SESSION_DIR`); it finds this fixed path and checks `pid` is alive.
   - `stream.json` (client writes): pid, host, display (`handheld|docked`),
     native `WxH`, the setting in effect, the preset.
   - `stats.json` (client writes, from Moonlight's log): resolution, fps,
     bitrate, codec, latency, loss, IDR waits in the last 30 s, `reconnecting`.
   - `apply.json` (overlay writes, `.part` then rename, like `restart`):
     `{preset, fps, bitrate}`.
2. **Client** (`stream-client.sh`, bats). `stream_play_moonlight` loops: it
   watches `apply.json` while Moonlight runs. On a change it saves the
   choice, asks the host to hold, TERMs Moonlight (no quit), and relaunches
   with the new `--resolution/--fps/--bitrate`. On the final exit (Moonlight
   gone with no apply pending, or TERM to us) it runs `quit`. Presets resolve
   in bash (`stream_preset_mode <preset> <native>`). The choice is saved
   per display in `~/.config/gotg/stream/client-settings.json`
   (`{"handheld": {...}, "docked": {...}}`) and read by the next `stream play`
   (an explicit `--resolution/--fps` still wins). The same machine
   detection as `stream_external_display`.
3. **Host hold during a reconnect.** At the deadline, `stream_watch` checks the
   live session's request; if `hold_until` is in the future, it moves the
   deadline there (capped at 30 s). The next `CLIENT CONNECTED` clears it. A
   crashed client still ends at 10 s.
4. **Overlay** (Rust). `stream.rs` (pure, tested): presets and their modes,
   fps choices clipped to the display refresh the overlay's SDL reports,
   bitrate steps, parsing `stream.json`/`stats.json`, and the auto-balance
   policy. The section is a settings section (docs/overlay-settings.md):
   `stream::rows` builds its three rows (`stream.preset`, `stream.fps`,
   `stream.bitrate`, `via: stream`) from `stream.json`, only while a stream is
   live, and the menu shows them like any other. A applies one row: the
   `stream` backend writes `apply.json` with the other two kept, and reads the
   value back from `stats.json`, which is what Moonlight's log says. The painter
   builds the same rows from the same files and adds the "now" line and the
   suggestion. `checks.settings-stream` runs it on a real Sunshine and Moonlight.
5. **Auto-balance** (`stream.rs`). Over a 10 s window: loss > 5 %, or a round
   trip 40 ms over the lowest this stream has had (a steady WAN link is not
   struggling), or 3+ IDR requests in 30 s. It never acts within 60 s of a
   reconnect. A preset picked by hand gets a bar: "Stream struggling: Low
   latency? hold Select". Auto applies the next lower preset by itself,
   keeping a picked bitrate cap, and marks `stream.json` `auto` so it still
   steers. After 5 clean minutes it steps back up one preset, never sharper
   than the game was started at; each later step down doubles that wait
   (to 40 min). Only the overlay beside Moonlight balances, never the
   picker's (`--overlay-only`).

| preset | mode | fps | bitrate |
|---|---|---|---|
| Low latency | 720p, the display's shape | 60 | 10 Mbps |
| Balanced | 1080p | 60 | 20 Mbps |
| Sharp | native, at most 1440p | 60 | 40 Mbps |
| Auto | #153's cap (`GOTG_STREAM_MAX_HEIGHT`) | display | Moonlight's default, plus auto step-down |

fps: 30/60/90/120 up to the refresh rate. bitrate: Moonlight's default, or 5/10/20/40/80 Mbps.

## Test / QA plan

- Rust: `stream.rs`, the stream backend in `settings_apply.rs`, and the driver's
  Stream section. `nix build .#checks.x86_64-linux.rust`.
- `checks.settings-stream`: Sunshine on Xvfb with x264, GOTG's Moonlight under
  cage, `stream_play_moonlight` as the client, each pick through
  `gotg-killswitch --apply`; Sunshine's log shows the mode and bitrate asked for.
- Bats: `tests/client/stream-settings.bats` covers presets, the saved choice
  per display, an apply relaunching without `--quit-after`, the final exit
  sending `quit`, a TERM sending `quit`, and the host hold. Fast loop from gotg-snags, then
  `client-tests`, `shellcheck`.
- Reconnect measured in the sandbox: Sunshine (software x264) on headless
  sway, a `sleep`-like game with a frame counter, and Moonlight (software
  decode) on a second headless sway, recorded. Black seconds come from the
  recording, and the game's pid and counter are checked before and after.
  Then the owner on the Deck: `gotg qa` with the overlay, plus one docked
  reconnect.
- Menu screenshots: the killswitch over cage/headless sway with `grim`, fed a fake
  stream directory (handheld and docked).

## Decisions (owner, 2026-12-20)

- Live stats: **patch Moonlight** (`nix/patches/`) to log
  `net latency: N ms | packet loss: P%` every 2 s from the stats its overlay
  already computes. The Deck builds moonlight-qt once per pin.
- Host hold: **through the service**. An optional `hold_until` on
  `POST /stream/requests/<id>`, capped at 30 s, read by `stream_watch`. It needs a
  gotg-proxy pin.
- Resolution: **v1 as designed**. A step up mid-game says "sharper from the next
  stream"; the saved choice makes the next launch render at it.

## Input latency (client)

- **V-Sync off when docked.** `gotg stream play` passes `--no-vsync
  --no-frame-pacing` when an external display is connected; V-Sync waits up to a
  frame for the client's refresh. In hand it keeps `--vsync`.
  `GOTG_STREAM_VSYNC=on|off` overrides either.
- **Tailnet route.** A host picked at a tailnet address (100.64.0.0/10,
  fd7a:115c:a1e0::/48) is pinged first (`tailscale ping -c 5`). A path still
  through DERP warns, since a relay added most of E5's 87 ms; the pings
  also give Tailscale a chance to find a direct path before Moonlight starts.
- **Where the time goes.** The Moonlight patch's 2 s line also carries `host`
  (Sunshine's capture and encode), `decode`, `queue` (the pacer) and `render`, in ms.
  They go into `stats.json` as `host_ms`, `decode_ms`, `queue_ms` and
  `render_ms`, and the stream's end logs one `stream latency:` line from them.
