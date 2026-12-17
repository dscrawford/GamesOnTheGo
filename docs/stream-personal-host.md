# A personal stream host

A person's own computer, streamable from Moonlight whenever it is on and
logged in. Nothing GOTG runs until a Moonlight client connects; the
connection starts the picker (`gotg-stream-session`). The shared plan is
`docs/streaming-plan.md`; this is the personal-host half.

Status: built, not yet run on a desktop by `host` (2026-12-17). The hand-driven run that this follows is in
GOTG #39's last comment.

## What a person runs

```
gotg stream host [--output <name>] [--name <n>] [--port <p>] [--keep-awake]
gotg stream pair <pin> [--client <name>]   # after Moonlight shows a PIN
gotg stream status                          # one screen: backend, encoder, screen, clients, registry
gotg stream stop                            # undoes all of it
```

`host` is the only setup. After it, a reboot and a login bring everything
back with nothing typed.

## The pieces

**The backend comes from the library.** Two flake outputs, both exposed by
`mkLibrary`:

- `stream-backend`: nixpkgs' Sunshine plus `gotg-stream-session`, joined, so
  one root names both. Encodes with VAAPI (AMD, Intel) or libx264.
- `stream-backend-nvidia`: the same with `sunshine.override { cudaSupport =
  true; }`, which is what lets Sunshine use NVENC on a wlroots capture. Hydra
  does not build it (CUDA is unfree); `cache.nixos-cuda.org` has it (34 MB
  NAR). Without that substituter it is a local CUDA build: long, and on the
  desktop it runs under `--max-jobs 2 --cores 4` like everything else.

`host` picks `-nvidia` when `lspci` shows an NVIDIA GPU (or `--encoder
nvidia|default`), builds it to `~/.local/state/gotg/stream` and names only
that root in the units. `gotg update` rebuilds that root when it exists,
the same way it moves `app` and `picker`. Nothing goes on PATH.

**GOTG's own Sunshine.** All of it lives under
`$GOTG_CONFIG_DIR/stream/sunshine/` (Sunshine is started with
`CONFIGURATION_DIRECTORY` there, so even its portal token lands there):
`sunshine.conf`, `apps.json` (the one GOTG app), `state.json`,
`credentials.json` and the TLS key and cert. The log is
`$GOTG_STATE_DIR/stream-sunshine.log`. `~/.config/sunshine` is never read or
written. The web UI answers this machine only (`origin_web_ui_allowed = pc`).
The app names the launcher under the root
(`~/.local/state/gotg/stream/bin/gotg-stream-session`), since nothing puts a
bare `gotg-stream-session` on PATH. The web UI's user and password are generated at `host` time,
written to `$GOTG_CONFIG_DIR/stream.json` (0600) and set with `sunshine
<conf> --creds`. A person's own Sunshine on the same ports is a conflict
`host` reports, not one it resolves.

**A host made by hand.** The desktop was made a host by hand on 2026-12-17
(`~/.local/state/gotg/stream-host/`). If that directory's `sunshine.conf` is
there and GOTG's Sunshine has no state yet, `host` copies its `file_state`,
`pkey` and `cert`: Moonlight knows a host by those, so the Deck stays paired.
The old directory is left for the owner to remove.

**Units belong to the graphical session.** Both units are
`PartOf=graphical-session.target`, `After=` it and `WantedBy=` it, so they
start when a desktop does and stop at logout. The backend runs `gotg stream
run`, which finds the display (the manager's `WAYLAND_DISPLAY`/`DISPLAY`,
else the one socket in `$XDG_RUNTIME_DIR`), the session bus and the
compositor, picks Sunshine's capture, and execs Sunshine on GOTG's conf:

| Desktop | Capture | How the picker reaches the chosen screen |
|---|---|---|
| sway / wlroots | `wlr`, `output_name = <name>` | the app's `prep-cmd` runs `swaymsg focus output <name>` first |
| KDE Plasma (SteamOS desktop) | `portal` (one permission prompt, then its restore token) | where KWin opens it; KDE is one screen on a Deck |
| gamescope (SteamOS game mode) | `x11` on gamescope's Xwayland | gamescope has one output |

sway only reaches `graphical-session.target` when its config starts a
session target; `status` says when the target is not active, and this doc
carries the two lines a sway config needs. KDE and gamescope start it
themselves.

**Which screen.** `--output DP-2` names it; without it, `host` records the
output focused when it ran, so the choice does not move with focus after a
reboot. Sunshine matches `output_name` by name on wlroots. The same name goes
to the app's `prep-cmd`, so capture and picker agree.

**Pairing from a terminal.** Moonlight shows a PIN; `gotg stream pair 1234`
asks the local Sunshine `GET /api/pin` for pending requests, and with one
(or the `--client` named) posts `{pairing_id, pin, name}` with GOTG's
credentials, over HTTPS pinned to GOTG's own cert. No pending request, or
two without `--client`, is said plainly.

**Leftovers.** The GOTG app gets an `undo` `prep-cmd`,
`gotg-stream-session --sweep`, which removes session directories whose pid is
gone (the launcher's existing `sweep_dead`, made a flag). This is the one
change to `src/stream`.

**`/dev/uhid`.** Without it Sunshine gives a Deck's pad to the desktop as an
Xbox pad. The rule is the uinput one with `uhid`:
`KERNEL=="uhid", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uhid"`.
The install card adds it to `install.sh` beside uinput; on the owner's NixOS
desktop it is in dotfiles#76. Without it nothing fails: Sunshine falls back
to an Xbox pad, and `status` says the node is not writable.

**Sound.** For the length of a stream Sunshine makes its virtual sink the
default and puts the old one back afterwards: the desktop's speakers go
quiet while somebody streams. That is left as Sunshine does it, and said in
`host`'s closing line and here.

**Who may.** `host` already stops on a refused first beat. The heartbeat,
refused with 403, logs the service's own words (who has to grant whom) and
exits with a status the unit does not restart on; `status` shows it.

## Staying up

- **Logout:** units stop with the session; the registry drops the host once
  its heartbeats stop. No lingering is wanted: without a session there is
  nothing to capture.
- **Lock screen:** Sunshine streams what is on screen, so a locked sway
  arrives as swaylock, and keys typed in Moonlight go to it. Unlock from the
  client or keep the desktop unlocked.
- **Suspend:** an asleep host is not a host. `--keep-awake` makes the
  heartbeat unit hold `systemd-inhibit --what=sleep:idle` while it runs;
  off by default. Wake-on-LAN is out of scope.
- **Reboot:** the units are enabled into `graphical-session.target.wants`;
  logging in starts them.

## Tested here, tried there

`tests/client/stream.bats` records every tool (`GOTG_SYSTEMCTL`,
`GOTG_SUNSHINE`, `GOTG_CURL_SUNSHINE`, `GOTG_SWAYMSG`, `GOTG_NIX`…) and
checks: the root, the units, the conf and the one app; that the user's
Sunshine dir is untouched; pairing's two requests against a stub; status;
stop removing units, conf and registry entry; a 403 heartbeat exiting once
with the reason. Sunshine, Moonlight and a GPU are the owner's desktop:
`gotg stream host`, pair, connect from the Deck, reboot, connect again.
