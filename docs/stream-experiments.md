# Stream experiments E1-E5

The "not sure"s of `docs/streaming-per-game.md`, written out as runs. Each
one is a script to paste, what a pass and a fail look like, how to undo it, and
a verdict table left empty for whoever runs it. E6 (node3's GPU) is card 8's.

| | Question | Where | Cards waiting |
|---|---|---|---|
| E1 | Sunshine captures a sway headless output, with NVENC, at the client's mode | desktop + Deck | 3, 7 |
| E2 | gamescope nested in sway on that output, and the overlay over it | desktop + Deck | 3, 7 |
| E3 | the stream carries the game's sound only, and the desktop keeps its own | desktop + Deck | 3 |
| E4 | a KDE desktop can stream a virtual output instead of a monitor | Deck (Desktop Mode) + desktop | 12 |
| E5 | nixpkgs' moonlight-qt on the Deck: pair by PIN, HEVC on VAAPI, the pad | Deck (Game Mode) + desktop | 4 |

Versions read for what is claimed here: GOTG's nixpkgs pin `c59305ba`
(Sunshine 2026.914, gamescope 3.16.29, moonlight-qt 6.1.0, mesa 26.2.3), and sway
1.12 with wlroots 0.19. The desktop's sway is its own NixOS system's; a
different minor version could behave differently on the sway points below.

**Results so far.** E1-E3 were run on the owner's desktop on 2026-12-18 (sway
on NixOS, RTX 3080 Ti, driver 620.85, GOTG's Sunshine 2026.914). The client
was the Deck's Moonlight Flatpak, started over ssh in Game Mode, so its window
was hidden: what the stream showed was read with `grim -o HEADLESS-1` on the
desktop, and no pad or ear on the Deck was involved. E1 and E3 pass. E2 passes
except its interactive half (a pad joining, the menu, Exit), which is
deferred to card 5: it is checked in card 5's owner test, through the
picker's Stream and its machine chooser, not as a hand-made Moonlight app.

**Deck runs, 2026-12-19.** E5 passes with two fixes now in its `run.sh`
(Steam's overlay preload, SDL's audio driver), and E4 passes. Both were
driven over the tailnet with the Deck off-site: Steam shortcuts written with
`client/steam/shortcuts.py` while Steam was stopped and started with
`steam://rungameid/`, the screen read with `gamescopectl screenshot`, presses
from a uinput pad through Steam Input, sound measured with `pw-record` on the
Deck's speaker sink, and E4's VNC login and Moonlight run headless on the
desktop. Both were undone afterwards.

**Generic runs, 2026-12-19.** With no Deck to hand, the parts of E4 and E5
that do not need one were run in a Linux sandbox with no GPU, from the same
nixpkgs pin. They do not fill the Deck verdict tables. Each section has its
own table under "Generic run". What they settled:
E5's `pair --pin` needs no typing, but Moonlight then stays open on a
"Pairing completed successfully" dialog until someone presses OK. A window
closed during `stream --quit-after` ends the host's app. E4's step 1 made
no output until a VNC client logged in to krfb, so the script now has that
login. The verdicts are in each
section's table, and what they change is in "What each verdict changes".

## What the sources already say

Reading the code answered some questions before anything ran. These are
predictions, and the runs are there to confirm or overturn them.

1. **The first headless output is `HEADLESS-2`, not `HEADLESS-1`.** sway
   makes a headless output for itself at startup and renames it `FALLBACK`
   (`sway/server.c`). wlroots numbers headless outputs from one counter that
   never goes back (`backend/headless/output.c`), so a sway session's first
   `create_output` gets `HEADLESS-2`. Every `unplug` + `create_output` after
   that gets a new number. Card 3 has to read the name back, not assume it.
   **Overturned on the desktop (E1):** its sway's first `create_output` gave
   `HEADLESS-1`, which Sunshine lists as "Headless output 2" (the counter
   behind the description did count the fallback; the name did not). Reading
   the name back still stands, since later outputs get new numbers.
2. **Sunshine picks the wlr output again at every session, and quietly takes
   another one if the name is missing.** The capture thread lists outputs
   when a session starts (`video.cpp` `captureThread`: "rather than at boot").
   `wlgrab` matches `output_name` against each `wl_output`'s name, then tries
   it as an index, then takes monitor 0 (`wlgrab.cpp` `init`). A disabled
   sway output has no `wl_output`, so if `HEADLESS-n` is disabled when the
   session starts, **the stream shows a real monitor**. The output has to be
   enabled before the capture starts, and the log line
   `[wlgrab] Selected monitor [...]` shows which one was taken.
   **Confirmed (E1):** at startup, with the output disabled, it probed DP-3;
   at the session, after `prep-cmd` enabled it, it took "Headless output 2".
3. **Sunshine sets the default sink whatever `audio_sink` says.** At the
   first session (`audio.cpp` `capture`) it switches the default sink to its own
   `sink-sunshine-stereo` when Moonlight's "Play audio on host" is off (the
   default), or to `audio_sink` when it is on. It switches back when the
   stream stops. It *records* from `audio_sink`'s monitor either way
   (`linux/audio.cpp` `microphone`). **Confirmed (E3):**
   `Setting default sink to: [sink-sunshine-stereo]`, and back when it ended.
4. **`audio_sink` is a sink's name: `gotg-stream`, not `gotg-stream.monitor`.**
   Sunshine looks the sink up by that name and takes its monitor
   (`get_monitor_name`). With `.monitor` the lookup finds nothing and the
   recording comes from no named source. §1 of the design says `.monitor`.
   E3 uses the name. **Confirmed (E3):** `Found default monitor by name:
   gotg-stream.monitor`.
5. **The killswitch's gamescope path would draw on the desk, not in the
   stream.** Inside gamescope it opens its window on *Steam's* display: the
   `DISPLAY` of a process named `steam`, else `:0` (`overlay.rs`
   `steam_display`). That is right in a Deck's Game Mode. In a gamescope
   nested in sway, `:0` is sway's own Xwayland, so the bar would be a window
   on the owner's monitor. Its layer-shell path asks for no particular
   output, and sway then uses the focused one (`layer_shell.c`), which is
   also the owner's. Neither reaches `HEADLESS-n` today. E2 checks the
   gamescope path by pointing it at the nested display with a stand-in
   `steam` process. **Confirmed (E2c):** with no `steam` process the bar
   opened on `:0` at DP-3's 2560x1440; with a stand-in carrying the nested
   `DISPLAY` it opened at 1280x800 and showed in the stream.
6. **Sunshine's portal capture asks only for monitors, but it also has a
   `kwin` capture.** `portalgrab.cpp` asks for `SOURCE_TYPE_MONITOR` and
   cannot ask KWin to create anything. `capture = kwin` (`kwingrab.cpp`,
   built by nixpkgs) streams any KWin output by its name. So E4 becomes:
   does a virtual output made by someone else show up by name, and stream?
7. **moonlight-qt 6.1 takes `pair <host> --pin NNNN`** (`cli/commandlineparser.cpp`).
   It still opens its window to show the pairing, but nothing has to be
   typed. Its stats overlay names the codec but not the decoder, so "VAAPI" is
   read from its log (`Initialized VAAPI`, `Driver: ...`).
8. **foreign-GL does not point libva anywhere.** `env/foreign-gl.nix`
   exports GL, EGL, GBM and Vulkan paths but no `LIBVA_DRIVERS_PATH`, and
   nixpkgs' libva looks in `/run/opengl-driver`, which SteamOS does not
   have. E5 sets it by hand, and card 4 will need it.

---

## Desktop setup (E1-E3)

Run it once, in a terminal **inside the sway session** (it needs
`SWAYSOCK` and `WAYLAND_DISPLAY`, so not over ssh). Nothing here touches the
screen yet.

Before starting:

- **Don't run any of E1-E3 while someone is streaming from the desktop.**
  The setup stops GOTG's Sunshine. The experiments run their own Sunshine
  under the same pairing, so the Deck's Moonlight Flatpak needs nothing new.
- **Close Steam on the desktop before E2** (see E2).
- Builds follow `CLAUDE.md`: one at a time, `--max-jobs 2 --cores 4`.

```bash
EXP=~/gotg-exp; mkdir -p "$EXP"
cat >"$EXP/lib.sh" <<'EOF'
EXP=~/gotg-exp
NP=github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa
GOTG_CONF=${XDG_CONFIG_HOME:-$HOME/.config}/gotg
GOTG_STATE=${XDG_STATE_HOME:-$HOME/.local/state}/gotg
GOTG=$GOTG_STATE/app/bin/gotg
PATH=$EXP/jq-bin/bin:$EXP/pulseaudio/bin:$PATH
HL=$(cat "$EXP/headless" 2>/dev/null || true)
# What the person at the desk sees: outputs and workspaces, to diff before/after.
snap() {
  swaymsg -t get_outputs | jq -c '.[] | {name, active, rect, mode: .current_mode, focused}' >"$EXP/outputs.$1"
  swaymsg -t get_workspaces | jq -c '.[] | {name, output, focused, visible}' >"$EXP/workspaces.$1"
}
# GOTG's own Sunshine by hand: its keys, port and paired clients, with an
# experiment's apps and extra conf lines (stdin). Ctrl-C stops it.
exp_sunshine() {
  local conf=$EXP/sunshine.conf
  grep -vE '^(output_name|log_path|file_apps|audio_sink|min_log_level) =' \
    "$GOTG_CONF/stream/sunshine/sunshine.conf" >"$conf"
  cat >>"$conf"
  printf 'file_apps = %s\nlog_path = %s\nmin_log_level = debug\n' "$1" "$EXP/sunshine.log" >>"$conf"
  CONFIGURATION_DIRECTORY=$GOTG_CONF/stream exec "$GOTG_STATE/stream/bin/sunshine" "$conf"
}
EOF
. "$EXP/lib.sh"

# Tools from the nixpkgs GOTG builds with, kept as roots under $EXP.
# jq has two outputs, so its roots are jq-bin and jq-man, not jq.
for p in jq pulseaudio vulkan-tools mesa-demos gamescope mangohud sound-theme-freedesktop; do
  nix build --max-jobs 2 --cores 4 "$NP#$p" -o "$EXP/$p" || echo "FAILED: $p"
done

# GOTG's Sunshine must be the NVENC one, or E1 measures the wrong thing.
"$GOTG" stream status | grep -E '^(encoder|screen|paired)'
nvidia-smi --query-gpu=name,driver_version,encoder.stats.sessionCount --format=csv
```

Pass: `encoder` contains `nvenc`, `paired` lists the Deck, and `nvidia-smi`
shows the 3080 Ti with `0` encoder sessions. If the encoder is not NVENC, E1-E3
are **blocked**. Record that and stop: `docs/stream-personal-host.md`, "NVENC",
says how to get the cached build.

### The headless output, made without touching the desk

`create_output` alone would enable a 1920x1080 output next to the real ones.
sway would give it a workspace and the pointer could slide onto it. To avoid
that, configure the names first (sway keeps the configuration for an output
that does not exist yet), so the output is born **disabled** and far from
the monitors:

```bash
. ~/gotg-exp/lib.sh
snap before
for n in $(seq 1 16); do swaymsg -q "output HEADLESS-$n disable pos 20000 0"; done
swaymsg -t get_outputs | jq -r '.[].name' | sort >"$EXP/names.before"
swaymsg create_output
swaymsg -t get_outputs | jq -r '.[].name' | sort >"$EXP/names.after"
comm -13 "$EXP/names.before" "$EXP/names.after" | tee "$EXP/headless"
. "$EXP/lib.sh"; echo "HL=$HL"
swaymsg "workspace gotg-exp output $HL"      # its workspace gets a name, not your next number
snap created; diff "$EXP/outputs.before" "$EXP/outputs.created"; diff "$EXP/workspaces.before" "$EXP/workspaces.created"
```

Expected: one new name. The desktop's sway gave `HEADLESS-1` (prediction 1
said `HEADLESS-2`); a later `create_output` in the same session gets a new
number. `outputs.created` should differ from `outputs.before`
by exactly one line: that name with `"active":false`. The workspace diff
should be empty. DP-1/2/3's lines should not change at all. If they do,
something moved on the desk: write it in the table and run "Undo, desktop"
before going on.

### Stop GOTG's Sunshine for the experiments

```bash
systemctl --user stop gotg-stream-backend gotg-stream-heartbeat
```

### Undo, desktop (after E1-E3, or at any point)

```bash
. ~/gotg-exp/lib.sh
pkill -f "$EXP/sunshine.conf"                           # the experiment Sunshine, if still up
[ -f "$EXP/sink.module" ] && pactl unload-module "$(cat "$EXP/sink.module")"   # E3's sink only
[ -f "$EXP/sink.before" ] && pactl set-default-sink "$(cat "$EXP/sink.before")"
[ -n "$HL" ] && swaymsg "output $HL unplug"
systemctl --user start gotg-stream-backend gotg-stream-heartbeat
"$GOTG" stream status | grep -E '^(backend|encoder|app)'
snap undone; diff "$EXP/outputs.before" "$EXP/outputs.undone"
```

The `output HEADLESS-n disable pos …` settings, and the `assign`/`for_window`
rules E1/E2 add for one pid each, last until sway reloads. They only touch
headless outputs and those pids. To drop them: `swaymsg reload`. That
re-reads your config but does not re-run its `exec` lines (only
`exec_always`), so the safe default is to leave them. Keep `~/gotg-exp`
until the verdicts are written into the design doc.

---

## E1. Sunshine captures the headless output, with NVENC

The question (cards 3, 7): with `output_name = HEADLESS-n` and the wlr capture,
does the stream show that output and nothing else, encoded on the GPU? Does
it follow the client's mode when `prep-cmd` sets it? And can the output stay
disabled between sessions?

One app, "E1 vkcube". Its `prep-cmd` enables the output at the client's mode
(`SUNSHINE_CLIENT_WIDTH/HEIGHT/FPS`, which Sunshine gives prep and app alike).
The app puts `vkcube` on that output by pid, with no focus change, and the
undo disables the output again. This is the shape card 3 builds.

```bash
. ~/gotg-exp/lib.sh
cat >"$EXP/e1-prep.sh" <<'EOF'
#!/usr/bin/env bash
. ~/gotg-exp/lib.sh
mode="${SUNSHINE_CLIENT_WIDTH}x${SUNSHINE_CLIENT_HEIGHT}@${SUNSHINE_CLIENT_FPS}Hz"
echo "$(date +%T) prep: client=$SUNSHINE_CLIENT_NAME mode=$mode" >>"$EXP/e1.log"
swaymsg "output $HL enable mode $mode pos 20000 0" >>"$EXP/e1.log" 2>&1
EOF
cat >"$EXP/e1-app.sh" <<'EOF'
#!/usr/bin/env bash
. ~/gotg-exp/lib.sh
# $$ survives the exec: the window is placed on the output as it maps, and
# never takes focus (sway focuses a new view only on the focused workspace).
swaymsg "assign [pid=$$] output $HL" >>"$EXP/e1.log" 2>&1
swaymsg "for_window [pid=$$] fullscreen enable" >>"$EXP/e1.log" 2>&1
exec "$EXP/vulkan-tools/bin/vkcube" --wsi wayland >>"$EXP/e1.log" 2>&1
EOF
cat >"$EXP/e1-undo.sh" <<'EOF'
#!/usr/bin/env bash
. ~/gotg-exp/lib.sh
echo "$(date +%T) undo" >>"$EXP/e1.log"
swaymsg "output $HL disable" >>"$EXP/e1.log" 2>&1
EOF
chmod +x "$EXP"/e1-*.sh
jq -n --arg app "$EXP/e1-app.sh" --arg prep "$EXP/e1-prep.sh" --arg undo "$EXP/e1-undo.sh" \
  '{env: {}, apps: [{name: "E1 vkcube", cmd: $app, "auto-detach": "false", "wait-all": "true",
    "prep-cmd": [{do: $prep, undo: $undo, elevated: "false"}]}]}' >"$EXP/e1-apps.json"
```

In a **second terminal (S)**, with the output still disabled (that is the
"starts disabled" half of the question):

```bash
bash -c '. ~/gotg-exp/lib.sh; printf "capture = wlr\noutput_name = %s\n" "$HL" | exp_sunshine "$EXP/e1-apps.json"'
```

Back in the first terminal, once S has settled (about 10 s):

```bash
. ~/gotg-exp/lib.sh
grep -E 'Found (H.264|HEVC) encoder|wlgrab\] (Monitor|Selected)|Unable to find display' "$EXP/sunshine.log"
```

Then **on the Deck**: Moonlight (the Flatpak), the desktop, **E1 vkcube**, at
its default 1280x800 60 fps. While it streams, on the desktop:

```bash
. ~/gotg-exp/lib.sh
snap e1
grep -E 'wlgrab\] (Monitor|Selected|Resolution)|CLIENT CONNECTED' "$EXP/sunshine.log" | tail -n 8
nvidia-smi --query-gpu=encoder.stats.sessionCount,encoder.stats.averageFps --format=csv
nvidia-smi | grep -iE 'sunshine|vkcube'
diff "$EXP/outputs.created" "$EXP/outputs.e1"; diff "$EXP/workspaces.created" "$EXP/workspaces.e1"
cat "$EXP/e1.log"
```

**Second connect, another mode.** Quit the stream from Moonlight (Quit
app, not just disconnect). In the Flatpak's settings set 1920x1080 (any
mode other than 1280x800). Connect to **E1 vkcube** again, and repeat the
block above as `snap e1b`.

**Optional, mid-stream mode change.** While streaming, run
`swaymsg "output $HL mode 1024x768@60Hz"` and watch the Deck for 10 s. Then
quit.

After quitting:

```bash
. ~/gotg-exp/lib.sh
snap e1end; diff "$EXP/outputs.created" "$EXP/outputs.e1end"
nvidia-smi --query-gpu=encoder.stats.sessionCount --format=csv
```

| Observation | Pass | Fail |
|---|---|---|
| startup log | `Found H.264 encoder: h264_nvenc [nvenc]` (HEVC likewise), even with the output disabled | `Unable to find display or encoder during startup`, or a software (`libx264`) encoder |
| during the session | `[wlgrab] Monitor N is HEADLESS-n` listed, `[wlgrab] Selected monitor [Headless output n]`, `Resolution: 1280x800` | `Selected monitor [<a real monitor's description>]`: prep did not enable it in time (prediction 2) |
| the Deck | the spinning cube, full screen, nothing of the desk | a real monitor, a bar, a black screen |
| `nvidia-smi` | `encoder.stats.sessionCount` 1 while streaming, 0 after; `sunshine` and `vkcube` among the GPU processes | 0 sessions while streaming |
| `outputs.e1` vs `created` | only `HEADLESS-n` changed (`active:true`, the client's mode, `rect` at x=20000) | any line for DP-1/2/3 changed, or `focused` moved |
| `workspaces.e1` | `gotg-exp` on `HEADLESS-n` added, `focused` still where it was | focus moved to `gotg-exp`, or vkcube appeared on a real monitor first (watch the desk) |
| second connect | `Resolution: 1920x1080` (the new mode), and the Deck shows it unscaled | the old mode, or the capture fails after the mode change |
| mid-stream change (optional) | the stream carries on, scaled, after a reinit | the stream ends or freezes |
| after quitting | `HEADLESS-n` `active:false` again, 0 encoder sessions | still active (undo did not run), a session left |

Undo: Ctrl-C in S. The output is already disabled by the app's undo. Keep
it for E2/E3, or run "Undo, desktop".

### E1 verdict

| Item | Result | Notes / log lines |
|---|---|---|
| name `create_output` gave | `HEADLESS-1` | not `HEADLESS-2` (prediction 1 overturned); Sunshine calls it "Headless output 2". Born disabled at 20000,0: the outputs diff was that one line, the workspaces diff empty |
| NVENC at startup with the output disabled | pass | probed DP-3: `Selected monitor [LG … (DP-3)]`; `Found H.264 encoder: h264_nvenc [nvenc]`, HEVC likewise |
| captured HEADLESS, not a monitor | pass | `prep: client=steamdeck mode=1280x800@60Hz`, `[wlgrab] Selected monitor [Headless output 2]`, `Resolution: 1280x800`, offset 20000x0; `grim -o HEADLESS-1` shows the cube alone |
| desk untouched (outputs, workspaces, focus) | pass | outputs diff only `HEADLESS-1` (active, 1280x800, x=20000); workspace `gotg-exp` on it; focus stayed on the owner's workspace |
| one NVENC session (`nvidia-smi`) | pass | 1 encoder session at 60 fps while streaming (sunshine and vkcube on the GPU), 0 after |
| follows a new mode between connects | pass | second connect at 1920x1080: `Resolution: 1920x1080`, the output's mode followed |
| mid-stream mode change (optional) | pass | `output … mode 1024x768@60Hz`: `[wlgrab] Resolution: 1024x768` after a reinit; still 1 session at 60 fps, the client stayed connected |
| disabled again after | pass | `active:false` after Quit, 0 sessions |
| **E1** | **PASS** | Noise: vkcube loaded the owner's lsfg-vk Vulkan layer from the desktop's environment; a game session should start from a clean environment (card 3) |

---

## E2. gamescope nested in sway on the headless output, and the overlay

The question (cards 3, 7): does gamescope run nested on the headless output on
the NVIDIA desktop? Does its external-overlay slot work when it is nested?
And does the killswitch's overlay (`GAMESCOPE_EXTERNAL_OVERLAY`) show in the
stream: join bar, then the L+R+Select menu?

Three apps, one Sunshine. The prep and undo are E1's.

- **E2a** runs `glxgears` in gamescope.
- **E2b** runs the same with `--mangoapp`. MangoHud's `mangoapp` uses the same
  external-overlay slot as the killswitch, so it tests the slot with no GOTG
  code involved.
- **E2c** runs a real GOTG game through `gotg play` in gamescope. Majora's
  Mask (`usa.legend_of_zelda_majoras_mask`) is the N64 game QA already
  passes headless; any installed game will do. Install it first if it isn't.

**Before E2c, quit Steam on the desktop.** Prediction 5: the killswitch
opens its window on the display of a process named `steam`. With the real
Steam running that is sway's Xwayland, and the bar would appear **as a window
on your monitor**. E2c starts a stand-in `steam` process (a copy of the bash
binary named `steam` that only sleeps) carrying the nested gamescope's `DISPLAY`. That
shows whether the gamescope path works once it is given the right display,
which is the fix this would call for. The run as-is, with the real
Steam, is left out on purpose: the source already says where its window goes.

```bash
. ~/gotg-exp/lib.sh
GAME=usa.legend_of_zelda_majoras_mask
"$GOTG" install "$GAME"      # outside the stream: a build inside it would time Moonlight out
pgrep -x steam && echo "QUIT STEAM FIRST (E2c)"

cat >"$EXP/e2-app.sh" <<'EOF'
#!/usr/bin/env bash
# e2-app.sh a|b|c
. ~/gotg-exp/lib.sh
leg=$1; log=$EXP/e2$leg.log
W=${SUNSHINE_CLIENT_WIDTH:-1280} H=${SUNSHINE_CLIENT_HEIGHT:-800} R=${SUNSHINE_CLIENT_FPS:-60}
swaymsg "assign [pid=$$] output $HL" >>"$log" 2>&1
swaymsg "for_window [pid=$$] fullscreen enable" >>"$log" 2>&1
case $leg in
  a) exec "$EXP/gamescope/bin/gamescope" -W "$W" -H "$H" -r "$R" -f -- "$EXP/mesa-demos/bin/glxgears" >>"$log" 2>&1 ;;
  b) PATH=$EXP/mangohud/bin:$PATH exec "$EXP/gamescope/bin/gamescope" --mangoapp -W "$W" -H "$H" -r "$R" -f -- "$EXP/mesa-demos/bin/glxgears" >>"$log" 2>&1 ;;
  c) exec "$EXP/gamescope/bin/gamescope" -W "$W" -H "$H" -r "$R" -f -- "$EXP/e2c-inner.sh" >>"$log" 2>&1 ;;
esac
EOF
cat >"$EXP/e2c-inner.sh" <<'EOF'
#!/usr/bin/env bash
# Inside gamescope: its DISPLAY and wayland socket are this game's.
. ~/gotg-exp/lib.sh
echo "inner: DISPLAY=$DISPLAY GAMESCOPE_WAYLAND_DISPLAY=$GAMESCOPE_WAYLAND_DISPLAY"
DISPLAY=$DISPLAY "$EXP/steam" -c 'while :; do sleep 3600; done' &
decoy=$!
GOTG_FULLSCREEN=1 "$GOTG" play usa.legend_of_zelda_majoras_mask
rc=$?
kill "$decoy"
exit "$rc"
EOF
# The stand-in must have comm "steam" (what overlay.rs steam_display looks
# for). A script named steam has comm "bash", and coreutils' sleep is a
# multi-call binary that exits when renamed; a copy of bash itself works.
cp "$(readlink -f "$(command -v bash)")" "$EXP/steam"
chmod +x "$EXP"/e2-app.sh "$EXP"/e2c-inner.sh "$EXP/steam"
jq -n --arg app "$EXP/e2-app.sh" --arg prep "$EXP/e1-prep.sh" --arg undo "$EXP/e1-undo.sh" \
  '[["a","E2a gamescope"],["b","E2b mangoapp"],["c","E2c GOTG game"]] |
   {env: {}, apps: map({name: .[1], cmd: "\($app) \(.[0])", "auto-detach": "false", "wait-all": "true",
     "prep-cmd": [{do: $prep, undo: $undo, elevated: "false"}]})}' >"$EXP/e2-apps.json"
```

In S:

```bash
bash -c '. ~/gotg-exp/lib.sh; printf "capture = wlr\noutput_name = %s\n" "$HL" | exp_sunshine "$EXP/e2-apps.json"'
```

On the Deck, start **E2a gamescope**, then quit, then **E2b mangoapp**,
then quit, then **E2c GOTG game**. In E2c:

1. Hold a button on the Deck's pad to take a seat. The join bar should come
   down over the game.
2. Hold L1 + R1 + View (the Deck's Select) for half a second: the menu.
3. Hold B to close it.
4. Leave by the menu's Exit (A held), which also pushes the game's saves.

After each leg:

```bash
. ~/gotg-exp/lib.sh
snap e2; diff "$EXP/outputs.created" "$EXP/outputs.e2" | grep -v HEADLESS; diff "$EXP/workspaces.created" "$EXP/workspaces.e2"
tail -n 30 "$EXP"/e2?.log
grep -E 'gotg-killswitch: (gamescope overlay|overlay up|no DISPLAY|.*no walk)' "$EXP/e2c.log"
nvidia-smi | grep -iE 'gamescope|glxgears|mupen|ares|sunshine'
```

| Observation | Pass | Fail |
|---|---|---|
| E2a, the Deck | gears full screen at the client's size; gamescope's log has no `vulkan`/`drm` errors | black stream, gamescope exits (log: `Failed to create`/`vkCreate…` errors), or its window lands on a real monitor |
| E2a, `nvidia-smi` | `gamescope` and `glxgears` on the GPU | glxgears on llvmpipe (`GL_RENDERER` in its log) |
| E2b, the Deck | MangoHud's panel drawn over the gears | gears only; `mangoapp` errors in `e2b.log` |
| E2c, `e2c.log` | `inner: DISPLAY=:N`, then `gamescope overlay on Steam's display :N` with **the same `:N`**, then `overlay up (gamescope, …) … on DISPLAY=:N` | a different display, `no DISPLAY`, or `no walk will hold a pad back here` |
| E2c, the Deck | the join bar over the game; the menu with the N64 pad drawn; B closes it; Exit ends the game and the stream | nothing drawn although `overlay up` is logged (the slot does not composite nested: compare E2b) |
| the desk, all legs | no window anywhere but `HEADLESS-n`, focus unchanged | a gears, game or bar window on DP-1/2/3 |

If E2b fails, E2c's overlay cannot work nested either, so stop there. The
design's fallback is a layer-shell bar on `HEADLESS-n`, and that cannot be
tried as things are. The killswitch's layer surface names no output, so sway
puts it on the focused one, which is the owner's (prediction 5). It needs the
killswitch to bind the `wl_output` named `HEADLESS-n` in `get_layer_surface`
before there is anything to test. Record it as "fallback not testable yet".

Undo: Ctrl-C in S. Make sure the decoy is gone with `pkill -x steam` (Steam
itself is closed for E2c).
Start Steam again if you want it.

### E2 verdict

| Item | Result | Notes / log lines |
|---|---|---|
| E2a nested gamescope on HEADLESS, on the GPU | pass | gears on `HEADLESS-1`, 60 FPS in gamescope's log, gamescope and glxgears in `nvidia-smi` |
| E2b external-overlay slot in nested gamescope (mangoapp) | pass | MangoHud's panel over the gears in the grim capture. Harmless errors: `vkGetPhysicalDeviceFormatProperties2 returned zero modifiers for DRM format 0x38344241/0x38344258` |
| E2c killswitch display (`inner` vs `overlay on`) | pass, with a working stand-in | The doc's first stand-ins failed: a script named `steam` has comm `bash`, a renamed coreutils `sleep` exits. With no `steam` process: `gamescope overlay on Steam's display :0`, `gamescope paints at 2560x1440`, `width=2560`: the owner's Xwayland at DP-3's size (prediction 5). With a copy of bash named `steam`: `inner: DISPLAY=:1`, `gamescope overlay on Steam's display :1`, `gamescope paints at 1280x800`, `overlay up (gamescope, opengl) width=1280 bar=68` |
| E2c join bar in the stream | pass (seen in grim) | "No controllers connected / Hold a button on a controller to join", centred at the top over the game in `grim -o HEADLESS-1`. Not yet seen on the Deck |
| E2c L+R+Select menu, B closes, Exit ends | **deferred to card 5** | a pad joining, the menu and Exit are checked in card 5's owner test, through the picker's Stream and its machine chooser, not as a hand-made Moonlight app |
| desk untouched in all three | pass | desk diff 0 in every run |
| **E2** | **PASS; interactive half deferred to card 5** | Side finding: Majora's Mask through `gotg play` in the session stopped at "No O2R files found. Generate one now?", though it has been played on this desktop before; something in the session's environment or state made it look uninstalled (card 3) |

---

## E3. The stream carries the game's sound only

The question (card 3): with a null sink `gotg-stream` for the game and
`audio_sink = gotg-stream`, does the Deck hear only the game? Do the desktop's
speakers keep playing? Does the default sink stay put? Predictions 3 and 4
say: the Deck hears only the game, but **Sunshine moves the default sink at
the start of the stream**, which silences the desk until it is put back. E3
measures that, then the fix the design names: put the default back after the
stream starts.

**This step disturbs the session:** for part of the stream, music playing
at the desk goes silent. The safe variant is to run it while nobody else is
listening. Step 3 is the fix, and Sunshine restores the default itself when
the stream ends.

```bash
. ~/gotg-exp/lib.sh
pactl get-default-sink | tee "$EXP/sink.before"
pactl load-module module-null-sink sink_name=gotg-stream sink_properties=device.description=GOTG-stream | tee "$EXP/sink.module"
cat >"$EXP/e3-app.sh" <<'EOF'
#!/usr/bin/env bash
# A bell into gotg-stream every second, and E1's cube so there is a picture.
. ~/gotg-exp/lib.sh
snd=$EXP/sound-theme-freedesktop/share/sounds/freedesktop/stereo/bell.oga
( while :; do paplay --device=gotg-stream "$snd"; sleep 1; done ) &
exec "$EXP/e1-app.sh"
EOF
chmod +x "$EXP/e3-app.sh"
jq -n --arg app "$EXP/e3-app.sh" --arg prep "$EXP/e1-prep.sh" --arg undo "$EXP/e1-undo.sh" \
  '{env: {}, apps: [{name: "E3 sound", cmd: $app, "auto-detach": "false", "wait-all": "false",
    "prep-cmd": [{do: $prep, undo: $undo, elevated: "false"}]}]}' >"$EXP/e3-apps.json"
```

In S:

```bash
bash -c '. ~/gotg-exp/lib.sh; printf "capture = wlr\noutput_name = %s\naudio_sink = gotg-stream\n" "$HL" | exp_sunshine "$EXP/e3-apps.json"'
```

1. **Start music at the desk** (anything that plays to the default sink),
   and leave it playing.
2. On the Deck, Moonlight's "Play audio on host PC" **off** (the default):
   start **E3 sound**. Listen on the Deck and at the desk, then on the desktop:

   ```bash
   . ~/gotg-exp/lib.sh
   pactl get-default-sink
   grep -E 'Setting default sink|Found default monitor|pa_simple_new|no audio' "$EXP/sunshine.log" | tail -n 5
   pactl list short sink-inputs
   ```

3. **The fix**, still streaming: put the default back and listen again.

   ```bash
   . ~/gotg-exp/lib.sh
   pactl set-default-sink "$(cat "$EXP/sink.before")"
   pactl get-default-sink; pactl list short sink-inputs
   ```

4. Quit from Moonlight, then check `pactl get-default-sink` once more.
5. Optional: with "Play audio on host PC" **on** in the Flatpak's settings,
   repeat steps 2-4. Prediction 3 says the default becomes `gotg-stream`
   itself, so the desk's music goes *into* the stream until step 3.

| Observation | Pass | Fail |
|---|---|---|
| Deck, step 2 | the bell, no music | music too, or silence (log: `pa_simple_new() failed`) |
| desk, step 2 | music keeps playing | music stops (expected from source: the default moved) |
| default sink, step 2 | unchanged | `Setting default sink to: [sink-sunshine-stereo]` in the log; `get-default-sink` says so |
| Deck, step 3 | still the bell only | the bell is gone, or music comes in |
| desk, step 3 | music back on the speakers | still silent |
| after quitting | default = `sink.before` | another sink stays the default |
| optional, host audio on | as above, after step 3 | music in the stream after step 3 |

Undo:

```bash
. ~/gotg-exp/lib.sh
pkill -f "$EXP/e3-app.sh"    # the bell loop, if Sunshine left it
pactl set-default-sink "$(cat "$EXP/sink.before")"
pactl unload-module "$(cat "$EXP/sink.module")"
pactl list short sinks | grep -E 'gotg-stream|sink-sunshine' || echo clean
```

Ctrl-C in S. Sunshine unloads its own `sink-sunshine-*` sinks when it exits.
Then run "Undo, desktop" to give GOTG's Sunshine back.

### E3 verdict

| Item | Result | Notes / log lines |
|---|---|---|
| Deck hears the game sink only | pass (from the source-outputs, nobody listened) | `config: audio_sink = gotg-stream`, `Found default monitor by name: gotg-stream.monitor`; sunshine's only source-output is `gotg-stream.monitor`, before and after the fix |
| desk speakers during the stream, before the fix | silent (as predicted) | the desk's four Firefox streams moved onto `sink-sunshine-stereo`, which goes nowhere and is not in the stream |
| default sink moved by Sunshine (to what) | yes: `sink-sunshine-stereo` | `Setting default sink to: [sink-sunshine-stereo]` (prediction 3) |
| fix: default put back, desk plays, stream unchanged | pass | `pactl set-default-sink <before>` mid-stream: Firefox back on the analog sink, sunshine still recording `gotg-stream.monitor`, encoder session unaffected |
| default after the stream ends | pass | `Setting default sink to: [alsa_output…analog-stereo]`, as before |
| optional: host audio on | not run | |
| **E3** | **PASS with the fix** | |

---

## E4. KDE: stream a KWin virtual output

The question (card 12): can a KDE Plasma desktop host a per-game session on a
display of its own? Prediction 6 changes the test. Sunshine's portal capture
can only pick a monitor, but `capture = kwin` takes any output by name. So
the test is: make a KWin virtual output with KDE's own tool, and see whether
Sunshine lists it and streams it.

On the **Deck in Desktop Mode** (SteamOS 3.8: Plasma 6.4, Wayland by
default), in Konsole. The client is the desktop's Moonlight. Nothing here
touches the Deck's GOTG host setup: the Sunshine runs from `~/gotg-e4` with
its own state and keys, on the default port.

```bash
E=~/gotg-e4; mkdir -p "$E"; cd "$E"
NIX=/nix/var/nix/profiles/default/bin/nix
NP=github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa
echo "$XDG_SESSION_TYPE"; plasmashell --version; kwin_wayland --version
command -v krfb-virtualmonitor krdpserver; krdpserver --help 2>/dev/null | grep -i virtual
ss -ltn | grep -E ':4798[49]|:4799[0]' && echo "SOMETHING ALREADY ON SUNSHINE'S PORTS"

$NIX build "$NP#sunshine" -o "$E/sunshine"
$NIX build "$NP#mesa" -o "$E/mesa"
$NIX build "$NP#kdePackages.krfb" -o "$E/krfb"
cat >"$E/env.sh" <<'EOF'
# SteamOS's own GL will not load into nixpkgs' glibc (env/foreign-gl.nix); this is its exports, plus libva.
M=$HOME/gotg-e4/mesa
export LIBGL_DRIVERS_PATH=$M/lib/dri GBM_BACKENDS_PATH=$M/lib/gbm
export __EGL_VENDOR_LIBRARY_FILENAMES=$M/share/glvnd/egl_vendor.d/50_mesa.json
export VK_DRIVER_FILES=$M/share/vulkan/icd.d/radeon_icd.x86_64.json
export LIBVA_DRIVERS_PATH=$M/lib/dri LIBVA_DRIVER_NAME=radeonsi
export LD_LIBRARY_PATH=$M/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}
EOF
```

**1. A virtual output.** Use whichever tool the checks above found, the
system's first. If neither is on SteamOS, use nixpkgs' `krfb-virtualmonitor`.
KWin only lets a program use its screencast protocol when a `.desktop` file
names that program's executable, so the script writes one for the store binary:

```bash
E=~/gotg-e4; . "$E/env.sh"
KV=$(command -v krfb-virtualmonitor || echo "$E/krfb/bin/krfb-virtualmonitor")
real=$KV; [ -x "$(dirname "$KV")/.krfb-virtualmonitor-wrapped" ] && real=$(dirname "$KV")/.krfb-virtualmonitor-wrapped
mkdir -p ~/.local/share/applications
printf '[Desktop Entry]\nType=Application\nName=gotg-e4 virtual monitor\nNoDisplay=true\nExec=%s\nX-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1\n' \
  "$(readlink -f "$real")" >~/.local/share/applications/gotg-e4-krfb.desktop
sleep 3
"$KV" --resolution 1280x800 --name gotg --password e4e4e4e4 --port 5959 >"$E/krfb.log" 2>&1 &
echo $! >"$E/krfb.pid"; sleep 3
```

krfb asks KWin for its output only once a VNC client has logged in (the
generic run below: nothing at start, `stream_virtual_output` on login). So
log in from the desktop and leave the viewer open until the undo:
`nix shell github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa#tigervnc -c vncviewer 192.168.0.80::5959`,
password `e4e4e4e4`. Then, back on the Deck:

```bash
kscreen-doctor -o | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^Output|Geometry|enabled'
```

Look for a new output (KWin calls virtual ones `Virtual-<name>`; a KWin
started with `--virtual` also names its own screen `Virtual-0`) and note its
name and geometry. Plasma places it beside the Deck's panel, so the pointer
can reach it: that is a disturbance in Desktop Mode, harmless for the run.
If no output appeared, E4 ends here: write "no virtual output" with
`krfb.log`'s last lines.

**2. Sunshine on it**, in a second Konsole tab:

```bash
E=~/gotg-e4; . "$E/env.sh"
OUT=Virtual-gotg   # the name step 1 printed
mkdir -p "$E/conf"
printf '{"env":{},"apps":[{"name":"E4 desktop"}]}\n' >"$E/apps.json"
cat >"$E/sunshine.conf" <<EOF
sunshine_name = deck-e4
capture = kwin
output_name = $OUT
encoder = vaapi
origin_web_ui_allowed = pc
min_log_level = debug
file_apps = $E/apps.json
file_state = $E/state.json
credentials_file = $E/credentials.json
pkey = $E/key.pem
cert = $E/cert.pem
log_path = $E/sunshine.log
EOF
CONFIGURATION_DIRECTORY=$E/conf "$E/sunshine/bin/sunshine" "$E/sunshine.conf" --creds e4 e4e4e4e4
CONFIGURATION_DIRECTORY=$E/conf "$E/sunshine/bin/sunshine" "$E/sunshine.conf"
```

In the first tab, about 15 s later:

```bash
grep -E 'kwingrab\] (Found output|Screencasting|Pipewire stream created|zkde|Created temporary)|Found (H.264|HEVC) encoder|Unable to' ~/gotg-e4/sunshine.log
```

**3. Stream it to the desktop.** On the desktop:
`nix run github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa#moonlight-qt -- pair 192.168.0.80 --pin 4321`.
On the Deck, open `https://localhost:47990` in a browser (user `e4`, password
`e4e4e4e4`) and enter `4321` under PIN. Then on the desktop:
`nix run github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa#moonlight-qt -- stream 192.168.0.80 "E4 desktop" --display-mode windowed --quit-after`.

**4. Optional, the portal.** Stop Sunshine, change `capture = kwin` to
`capture = portal`, and start it again. When the screen-share dialog appears,
is the virtual output offered beside the Deck's panel? Pick it and stream
once more.

| Observation | Pass | Fail |
|---|---|---|
| step 1 | with the VNC viewer logged in, a `Virtual-…` output in `kscreen-doctor -o` | nothing; krfb errors; `WAYLAND_DEBUG=1` on krfb shows `zkde_screencast_stream_unstable_v1….failed(…)` |
| Sunshine log | `[kwingrab] Found output: Virtual-…`, `Screencasting output name Virtual-…`, `Found H.264 encoder: h264_vaapi` | `zkde_screencast_unstable_v1 not found` (permission file not picked up: restart Sunshine once), or `Screencasting output name eDP-1` (fell back to the panel) |
| the desktop's Moonlight | the virtual output: wallpaper or an empty desktop, not what is on the Deck's panel | the Deck's panel |
| a window moved there | `kwin`: drag a Konsole window onto the virtual output, and it appears in the stream | it does not |
| optional, portal | the dialog lists the virtual output and streams it | only the panel is offered |

Undo (close the desktop's VNC viewer first):

```bash
pkill -f "$HOME/gotg-e4/sunshine.conf"; kill "$(cat ~/gotg-e4/krfb.pid)"
rm -f ~/.local/share/applications/gotg-e4-krfb.desktop ~/.local/share/applications/dev.lizardbyte.app.Sunshine.kwin*.desktop
kscreen-doctor -o | grep -c Virtual    # 0
rm -rf ~/gotg-e4
```

On the desktop, the extra paired host can be removed in Moonlight's list
(the desktop Moonlight's config, not GOTG's).

Card 12 then needs one more thing: a virtual output **GOTG itself makes and
holds** (a small client of KWin's `zkde_screencast_unstable_v1`
`stream_virtual_output`, as krfb is). Running krfb or krdp, with their VNC or
RDP server, as part of the host is not acceptable.

### E4 verdict

| Item | Result | Notes / log lines |
|---|---|---|
| Plasma / KWin versions, session type | 6.4.3 / 6.4.3, wayland | SteamOS 3.8.16. The system has `krdpserver` (with `--virtual-monitor`), not `krfb-virtualmonitor` |
| a KWin virtual output (tool used, name) | pass | nixpkgs' `krfb-virtualmonitor`; once a VNC client (`vncdo` from the desktop) logged in, `Virtual-gotg` 1280x800 at 1280,0, wallpaper only |
| Sunshine `kwin` lists it by name | pass | `[kwingrab] Found output: Virtual-gotg order: 1 position: 1280x0 resolution: 1280x800`, `Screencasting output name Virtual-gotg` |
| it streams, the panel stays out | pass | the desktop's nixpkgs Moonlight showed the wallpaper with no Plasma panel, HEVC 1280x800; a Konsole moved there by a KWin script appeared in the stream |
| VAAPI encoder on the Deck | pass | `Found H.264 encoder: h264_vaapi [vaapi]`, `Found HEVC encoder: hevc_vaapi [vaapi]` |
| optional: the portal offers it | not run | needs clicks in the dialog |
| **E4** | **PASS** | krfb and Sunshine ran as `systemd-run --user` units (krfb died with the ssh session otherwise). Pairing went through `/api/pin` with a `pairing_id`, not the browser |

### E4 generic run (sandbox, no GPU)

KWin 6.7.5 (`kwin_wayland --virtual`, the headless backend) and krfb 26.08.1
from the pin, with a private dbus, PipeWire 1.6.9 and WirePlumber. No Plasma
and no `/dev/dri`. This only covers step 1, and it can't pass here:

| Item | Result | Notes / log lines |
|---|---|---|
| the `.desktop` permission file lets krfb use the screencast protocol | pass | KWin advertised `zkde_screencast_unstable_v1` to krfb (KWin hides it from programs without the permission) |
| krfb asks for its output at start | **no** | nothing until a VNC client logged in (password auth); then `stream_virtual_output(…, "gotg", 1280, 800, 1.0, 4)`. Step 1 now logs in from the desktop |
| KWin makes the output | not here | `failed("Unsupported compositing type")`: with no GPU, KWin composites with QPainter, and screencasting needs OpenGL. Plasma on the Deck composites with OpenGL, so this is the sandbox's limit, not a verdict |
| Sunshine `kwin` capture | not run | needs the output above |

---

## E5. nixpkgs' moonlight-qt on the Deck, in Game Mode

The question (card 4): can GOTG ship Moonlight from its own nixpkgs instead
of driving the Flatpak? It has to pair with a PIN given on the command line,
stream fullscreen with `--quit-after`, decode HEVC on VAAPI at 60 fps through
the foreign-GL path, and carry the pad through Steam Input. The host is the
desktop's real GOTG Sunshine and its "GOTG" app. The experiment Sunshine of
E1-E3 is not needed: run "Undo, desktop" first if it is still up.

Its settings and keys go under `~/gotg-e5`, so the Flatpak's pairing is not
touched (the same isolation card 4 plans with `XDG_CONFIG_HOME`).

Over ssh, or in Konsole in Desktop Mode:

```bash
E=~/gotg-e5; mkdir -p "$E/config"
NIX=/nix/var/nix/profiles/default/bin/nix
NP=github:NixOS/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa
for p in moonlight-qt mesa libva-utils; do $NIX build "$NP#$p" -o "$E/$p"; done
HOST=192.168.0.10        # the desktop's address: `gotg stream hosts` on any machine lists it
PORT=47989               # GOTG's Sunshine port; jq .port ~/.config/gotg/stream.json on the desktop
cat >"$E/run.sh" <<EOF
#!/usr/bin/env bash
# env/foreign-gl.nix's exports, plus libva, which it does not set (prediction 8).
M=$E/mesa
export LIBGL_DRIVERS_PATH=\$M/lib/dri GBM_BACKENDS_PATH=\$M/lib/gbm
export __EGL_VENDOR_LIBRARY_FILENAMES=\$M/share/glvnd/egl_vendor.d/50_mesa.json
export VK_DRIVER_FILES=\$M/share/vulkan/icd.d/radeon_icd.x86_64.json
export LIBVA_DRIVERS_PATH=\$M/lib/dri LIBVA_DRIVER_NAME=radeonsi
export LD_LIBRARY_PATH=\$M/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
export XDG_CONFIG_HOME=$E/config
# Steam preloads its overlay, which needs a libGL.so.1 nix's loader cannot find (the Deck run).
kept=; for e in \${LD_PRELOAD//:/ }; do [[ \$e == *gameoverlayrenderer* ]] || kept=\${kept:+\$kept:}\$e; done
if [ -n "\$kept" ]; then export LD_PRELOAD=\$kept; else unset LD_PRELOAD; fi
# SDL's pipewire output never wakes a suspended sink on SteamOS: silence (the Deck run).
export SDL_AUDIO_DRIVER=pulseaudio SDL_AUDIODRIVER=pulseaudio
exec $E/moonlight-qt/bin/moonlight "\$@"
EOF
cat >"$E/pair.sh" <<EOF
#!/usr/bin/env bash
exec $E/run.sh pair $HOST:$PORT --pin 4821 >>$E/pair.log 2>&1
EOF
cat >"$E/stream.sh" <<EOF
#!/usr/bin/env bash
exec $E/run.sh stream $HOST:$PORT "GOTG" --display-mode fullscreen --resolution 1280x800 --fps 60 \
  --video-codec HEVC --video-decoder hardware --performance-overlay --quit-after >>$E/stream.log 2>&1
EOF
chmod +x "$E"/*.sh

# VAAPI through the nixpkgs mesa, before anything draws:
. <(sed -n '/^M=/,/^export LD_LIBRARY_PATH/p' "$E/run.sh")
"$E/libva-utils/bin/vainfo" --display drm --device /dev/dri/renderD128 2>&1 | grep -E 'Driver version|HEVCMain *:.*VLD'
```

Pass so far: `Driver version: Mesa Gallium driver … radeonsi` and a
`VAProfileHEVCMain : VAEntrypointVLD` line. A fail here, `vaInitialize
failed` or no HEVC line, is E5's VAAPI fail already.

**Steam shortcuts.** In Desktop Mode: Steam → Games → Add a Non-Steam Game to
My Library → Browse → `~/gotg-e5/pair.sh`; again for `~/gotg-e5/stream.sh`.
Return to Game Mode. Steam gives the shortcuts Steam Input, which is what
card 4 would rely on.

1. **Pair.** Launch `pair.sh` from Game Mode. Moonlight shows a PIN screen
   with `4821` already filled in. On the desktop, run
   `gotg stream pair 4821` (add `--client <name>` if it says two are
   waiting; Moonlight's name there is the Deck's hostname). Then
   `gotg stream status | grep paired` there. Moonlight then shows
   "Pairing completed successfully" and stays open until A presses OK (the
   generic run). Note whether that one press is all it takes to get back to
   Game Mode. Launching `pair.sh` again within about a minute of an
   unfinished pairing gets `409 "A pairing session with this uniqueid
   already exists"` in `pair.log`.
2. **Stream.** Launch `stream.sh`. The desktop's picker comes up on the Deck.
   Hold a button to take a seat, move through the list, open a game's menu,
   and press nothing more. Watch the performance overlay for 30 s. Then quit
   from Moonlight (Steam button → exit game, or Moonlight's quit chord
   Start+Select+L1+R1).
3. After it, on the Deck:

   ```bash
   grep -E 'Initialized VAAPI|Driver:|Selected decoder|Codec|failed|Failed|error' ~/gotg-e5/stream.log | head -n 20
   grep -iE 'paired|fail' ~/gotg-e5/pair.log
   ```

   On the desktop: `gotg stream status | grep -E '^app'` should say no
   session (`--quit-after` closed "GOTG").

| Observation | Pass | Fail |
|---|---|---|
| pair | no prompt to type on the Deck; "Pairing completed successfully", closed with A; the desktop's `paired` lists a new client | Moonlight asks for input, or `pair.log` says failed |
| first frame | the picker, fullscreen, within ~5 s | black, a window, a Qt/EGL error in `stream.log` |
| decoder | `stream.log`: `Initialized VAAPI 1.x`, `Driver: Mesa Gallium driver … radeonsi`; overlay `Codec: HEVC` | `Codec: H.264`, software decode, or Moonlight refuses `--video-decoder hardware` |
| rate | overlay: incoming, decoding and rendering ≈ 60 FPS, decode time a few ms | rendering well under 60, rising frame drops |
| sound | the picker's sounds on the Deck | silence |
| pad | Steam Input's pad moves the picker and takes a seat (`gotg stream status` on the desktop: `uhid writable`) | no input, or keys instead of a pad |
| end | quitting returns to Game Mode, and the desktop's app line is `none` | Moonlight hangs, or "GOTG" keeps running on the desktop |

Undo: remove the two shortcuts in Steam, then `rm -rf ~/gotg-e5`. On the
desktop, the extra paired client can stay, since card 4's Moonlight pairs
anew anyway. To remove it, use Sunshine's web UI (the `port + 1` address,
credentials in `~/.config/gotg/stream.json`) → Troubleshooting → Clients.

### E5 verdict

| Item | Result | Notes / log lines |
|---|---|---|
| `vainfo` HEVC VLD on the nixpkgs mesa | pass | `Driver version: Mesa Gallium driver 26.2.3 for AMD Custom GPU 0932 (radeonsi, vangogh …)`, `VAProfileHEVCMain : VAEntrypointVLD` |
| launched from a Steam shortcut | **fail, then pass** | `libGL.so.1: cannot open shared object file`: Steam's `LD_PRELOAD` of `gameoverlayrenderer.so` needs `libGL.so.1`, which nix's loader does not look for in `/usr/lib`. Stripping it from `LD_PRELOAD`, as `cmd-steam.sh` and `danstick.sh` already do, fixed it (now in `run.sh`) |
| `pair --pin` with no prompt | pass | PIN screen pre-filled; `gotg stream pair 4821` on the desktop → `roth is paired with this host`; "Pairing completed successfully" on the Deck. Not closed with A: a SIGTERM (card 4's way) went straight back to Game Mode |
| the client's name | **`roth`, not the hostname** | Moonlight 6.1.0 sends a fixed `devicename=roth` (the desktop's own nixpkgs Moonlight did the same in E4), so `GET /api/pin` and the paired list say `roth` for every such client and `gotg stream pair --client` cannot tell two apart |
| fullscreen stream, `--quit-after` ends the app | pass | the picker, fullscreen. ~8 s from launch to the picker: ~6 s of Moonlight probing decoders (VDPAU, AMF fail) before `/launch`, then `Received first video packet after 100 ms`. A SIGTERM (what Steam's Exit sends) → `Quit response: <cancel>1</cancel>`, Moonlight gone in 3 s, Game Mode back, the desktop's `app none` |
| HEVC on VAAPI at 60 fps | pass | `Initialized VAAPI 1.24`, `Driver: Mesa Gallium driver 26.2.3 … radeonsi`; overlay `1280x800 60.35 FPS (Codec: HEVC)`, incoming = decoding = rendering 60, decode 0.3-0.5 ms, 0 % dropped |
| sound | **fail, then pass** | the picker has no sounds, so a tone was played into the desktop's `gotg-stream` sink. With SDL's default pipewire output it never reached the Deck's speaker: Moonlight's node sat in the graph unscheduled, the speaker sink stayed suspended (heard only while something else was playing). `SDL_AUDIO_DRIVER=pulseaudio` (now in `run.sh`): Moonlight drives the sink itself, the tone came through at its sent level |
| pad through Steam Input | pass | `Gamepad 0 … Steam Virtual Gamepad (0x28de/0x11ff)`; the host: `Gamepad 0 will be Sunshine (libvirtualhid) X-Box Series Controller` (uhid is not writable on the desktop). Presses came from a uinput Xbox pad on the Deck, which reached Moonlight only through Steam Input: a hold took a seat, the D-pad moved to Mario Tennis |
| **E5** | **PASS with two fixes** | `run.sh`'s `LD_PRELOAD` strip and `SDL_AUDIO_DRIVER=pulseaudio`. The Deck was off-site, on the tailnet (desktop `100.122.87.62`, 87 ms), not the LAN. Nobody pressed the Deck's own buttons |

### E5 generic run (sandbox, no GPU)

The pinned moonlight-qt 6.1.0, mesa 26.2.3 and Sunshine 2026.914. Sunshine
ran on a headless sway 1.12 (pixman renderer) with `encoder = software`, its
own state, and an app "E5 app" running `sleep 600`. Moonlight ran on a
second headless output of the same sway, with `XDG_CONFIG_HOME` of its own,
as `run.sh` above. Pairing went through Sunshine's API, as `gotg stream pair`
does: `GET /api/pin`, then `POST /api/pin {pairing_id, pin, name}`.

| Item | Result | Notes / log lines |
|---|---|---|
| the CLI flags `pair.sh` and `stream.sh` use | pass | `pair --pin`; `stream --display-mode --resolution --fps --video-codec --video-decoder --performance-overlay --quit-after` all in `--help` |
| VAAPI built in | pass (static) | moonlight links `libva`, `libva-drm`, `libva-wayland`; its FFmpeg 8.1.2 has `ff_hevc_vaapi_hwaccel` |
| the mesa has radeonsi's VAAPI driver | pass (static) | `lib/dri/radeonsi_drv_video.so` → `libgallium-26.2.3.so`, `__vaDriverInit_1_24`, built with `video-codecs=all`. `vainfo` needs the Deck: no `/dev/dri` here |
| prediction 8 | confirmed | nixpkgs' `moonlight` wrapper sets only Qt paths, no `LIBVA_DRIVERS_PATH`, so `run.sh` has to export it |
| `pair --pin` with no prompt | pass | the PIN screen came up pre-filled, `GET /api/pin` listed it (name: the machine's hostname), and after the POST Sunshine's client list had it |
| Moonlight exits after pairing | **no** | it shows "Pairing completed successfully" with an OK button and stays open (killed by `timeout` after 60 s). On a machine with no hardware decoder, a "No functioning hardware accelerated video decoder" dialog comes first |
| pairing again while one is pending | 409 | `A pairing session with this uniqueid already exists`, until the first one times out or Sunshine restarts |
| fullscreen stream | pass | sway: the window is fullscreen; `Received first video packet after 200 ms`; `FFmpeg-based video decoder chosen`, H.264 1280x800 |
| the picture | not here | black: Sunshine's wlr capture logs `[wayland] SHM capture not implemented` without a GPU, so it sent empty frames |
| HEVC | not here | the software encoder offered H.264 only (`ACTIVE_HEVC_MODE: 1`) |
| `--quit-after` ends the app | pass | `swaymsg '[app_id="com.moonlight_stream.Moonlight"] kill'` → `Quit response: <cancel>1</cancel>`, Moonlight exit 0, the app's `sleep 600` gone. A SIGTERM to Moonlight does the same |
| sound, pad | not here | no audio device; Sunshine: `virtualhid-not-available` |

---

## What each verdict changes

Written into `docs/streaming-per-game.md` once the runs come back. E1-E3 are
there ("Experiments"), and E4 and E5 since their Deck runs (2026-12-19).

What the Deck runs settled (2026-12-19):

- **E5 passed with two fixes** → card 4 ships `stream-client` from nixpkgs.
  Its launch, after the foreign-GL exports and `LIBVA_DRIVERS_PATH`, strips
  `gameoverlayrenderer` from `LD_PRELOAD` (or Moonlight does not start from
  a Steam shortcut) and sets `SDL_AUDIO_DRIVER=pulseaudio` (or the stream is
  silent on SteamOS). Closing Moonlight itself once the host reports the
  pairing returns cleanly to Game Mode. The host cannot name the client from
  Moonlight's pairing request (always `roth`): the name it saves has to come
  from card 4's inbox `client`, and two pending pairs are told apart by
  address or PIN, not by `--client`.
- **E4 passed** → card 12 exists: `capture = kwin` with `output_name` set to
  a KWin virtual output, VAAPI on the Deck. What it still needs is the
  output made and held by GOTG itself, as krfb does on a login.

What the generic runs settled (2026-12-19), before the Deck runs:

- **E5** → card 4 can't run `moonlight pair` and wait for it to exit:
  Moonlight stays on its success dialog. Card 4 either asks for the A press
  ("Paired. Press A.") or waits until the host reports the pairing done and
  then closes Moonlight itself. It also must not start a second pair within
  a minute of an unfinished one (409). `run.sh`'s `LIBVA_DRIVERS_PATH` export
  is needed (prediction 8).
- **E4** → card 12's own virtual-output client has to do what krfb does on a
  login: call `stream_virtual_output` and keep the stream open for the
  session, under a `.desktop` file that grants `zkde_screencast_unstable_v1`.

What the E1-E3 runs settled:

- **E1 passed** → card 3 as designed: the output configured disabled and far
  off before `create_output`, its name read back (`HEADLESS-1` on this sway),
  enabled at the client's mode by `prep-cmd`, disabled by its undo. Card 3
  also starts the game from a clean environment (the desktop's Vulkan layers,
  such as lsfg-vk, leaked into the test app). Card 7 can rely on the same
  output.
- **E2 passed but for its interactive half** → card 3 runs games in nested
  gamescope; the external-overlay slot composites nested, so no layer-shell
  fallback is needed. The killswitch fix is real: outside a Steam session it
  must take the nested gamescope's own `DISPLAY` (in its environment) instead
  of a `steam` process's. Card 3 also looks at why Majora's Mask asked to
  generate its O2R files in the session. A pad joining, the menu and Exit
  are deferred to card 5's owner test, through the picker.
- **E3 passed with the fix** → card 3 sets `audio_sink = gotg-stream` and puts
  the default sink back after the stream starts.

As planned before the runs:

- **E1 pass** → card 3 as designed, with the output's name read back (not
  `HEADLESS-1`), configured disabled before it is created, and enabled by
  `prep-cmd` before the capture starts. **Fail** on capture → card 3 and 7
  wait; a failed "starts disabled" leg → card 3 keeps the output enabled at
  20000,0 between sessions.
- **E2 pass** → card 3 runs games in nested gamescope. Whoever owns the
  killswitch opens the overlay on the nested gamescope's display, not Steam's
  (prediction 5). **E2b fail** → the overlay needs layer-shell bound to
  `HEADLESS-n` (a killswitch change) before card 3 ships an overlay.
- **E3**: the Deck hearing only the game is what card 3 needs. A moved default
  (expected) → card 3's `gotg stream game` puts it back after the stream starts,
  as §1 allows. `audio_sink = gotg-stream` replaces `.monitor` in §1.
- **E4 pass** → card 12 exists: `capture = kwin` on a virtual output GOTG
  makes itself. **Fail** → KDE stays a non-host, and card 12 is dropped.
- **E5 pass** → card 4 ships `stream-client` from nixpkgs, with
  `LIBVA_DRIVERS_PATH` added to the foreign-GL exports. **Fail** → card 4
  drives the Flatpak (§4's fallback).
