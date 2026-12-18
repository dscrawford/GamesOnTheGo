# When the stream closes

Closing a stream ends what it started on the host, so nothing GOTG keeps a
GPU, CPU or sound busy for somebody who has left. The grace is 30 s (`gotg
stream host --end-after`, `GOTG_STREAM_END_AFTER` on the cluster). A client
back inside it resumes the same session. The backend (Sunshine, Wolf) and the
bridge stay up, idle, so the host can be streamed again.

| The client... | Desktop (Sunshine) | Cluster (Wolf) |
|---|---|---|
| quits the app (Moonlight's Quit) | Sunshine SIGTERMs the picker's group at once. `gotg stream undo` then stops anything still carrying the session's id: TERM, then KILL after 10 s | Wolf stops the session, and the watcher pushes a game's saves |
| closes without Quit | `CLIENT DISCONNECTED` in Sunshine's log; after the grace, the kill switch's Exit (saves pushed), then Sunshine's close | Wolf pauses; `inputs` stops the session after the grace |
| sleeps or loses Wi-Fi | `Ping Timeout` after ~10 s, then as above | Wolf's own timeout pauses it, then as above (see TEST) |
| browser Stop, or tab closed | the bridge's Moonlight leaves Sunshine: as "closes without Quit" | the same, through Wolf |

What a session may leave, and what removes it:

- **Game, gamescope, emulator.** The kill switch's Exit after the grace, or `undo`'s sweep after a Quit.
- **Picker, overlay, danstick.** Sunshine's close. danstick follows the picker's pid.
- **Headless output.** `undo` disables it.
- **Session dir.** `undo` sweeps it.
- **Null sink.** Sunshine restores the default sink itself.
- **Saves watcher.** It is left alone: it pushes once the game is gone and then exits.
- **Cluster request.** Ends `ended` "the stream closed". Its token is revoked.
- **Desktop "GOTG game".** That app is card 3's (#90). Its own leftovers are fixed there.

`gotg stream status` shows the countdown: `no client for 12s; ends in 18s`.

## Checking it on a real host

On the desktop, for each way of leaving, with a game running:

```
gotg stream status                     # app: a game, a client watching
# leave the stream that way, then wait 45 s
gotg stream status                     # app: none
pgrep -af 'gamescope|ares|dolphin|ryujinx|gotg-killswitch|danstick|gotg-ui' # nothing of the session
journalctl --user -u gotg-stream-backend --since -5min | grep -E 'nobody has watched|left running|SIGTERM'
swaymsg -t get_outputs | jq -r '.[] | select(.name|startswith("HEADLESS")) | "\(.name) \(.active)"'  # false
```

On node3 (the cluster's GPU pod):

```
kubectl -n default logs deploy/gotg-stream-dscrawford -c wolf --since=5m | grep -E 'left|ended|came back'
kubectl -n default exec deploy/gotg-stream-dscrawford -c wolf -- pgrep -af "gamescope|gotg-ui|danstick|gotg-killswitch"
```
