# A personal stream host

> **Setting a device up to stream?** Start at [streaming-onboarding.md](streaming-onboarding.md).

A person's own computer, streamable from Moonlight whenever it is on and
logged in. Nothing GOTG runs until a Moonlight client connects; the
connection starts the picker (`gotg-stream-session`). The shared plan is
`docs/streaming-plan.md`; this is the personal-host half.

Status: built, not yet run on a desktop by `host` (2026-12-17). The hand-driven run that this follows is in
GOTG #39's last comment.

## What a person runs

```
gotg stream host [--name <n>] [--port <p>] [--keep-awake]
                 [--end-after <seconds>|never]
gotg stream pair <pin> [--client <name>]   # after Moonlight shows a PIN
gotg stream status                          # one screen: backend, encoder, screen, clients, app, bridge, registry
gotg stream end                             # end the running session here: game stopped, saves pushed
gotg stream stop                            # undoes all of it
```

`host` is the only setup. After it, a reboot and a login bring everything
back with nothing typed.

## The pieces

**The backend comes from the library.** Two flake outputs, both exposed by
`mkLibrary`:

- `stream-backend`: nixpkgs' Sunshine plus `gotg-stream-session`, joined, so
  one root names both. Encodes with VAAPI (AMD, Intel) or libx264. With an
  AMD or Intel GPU the conf says `encoder = vaapi`: left to probe, Sunshine
  picked Vulkan on the Deck, and its HEVC streamed green bands.
- `stream-backend-nvidia`: the same with `sunshine.override { cudaSupport =
  true; }`, which is what lets Sunshine use NVENC on a wlroots capture.

`host` builds one of them to `~/.local/state/gotg/stream` and names only that
root in the units. `gotg update` rebuilds that root when it exists, the same
way it moves `app` and `picker`. Nothing goes on PATH. Which one is in
`--encoder nvidia|default`; without it, see NVENC below.

### NVENC

An NVIDIA GPU is found by its PCI vendor id (`0x10de`) under
`/sys/class/drm`, then by `lspci` if there is one. Only asking `lspci` is why
the owner's RTX 3080 Ti was given software encoding at first: GOTG does not
ship `lspci`, and NixOS has none unless `pciutils` is installed.

With an NVIDIA GPU, `host` asks Nix (`--dry-run`) whether the CUDA Sunshine
would be built here. Hydra builds no CUDA (it is unfree), so with only
`cache.nixos.org` it would be. In that case `host` uses the plain backend and
says so in one line, which `gotg stream status` repeats beside the encoder:

```
warning: encoding in software: NVIDIA GPU, but the NVENC build is in no cache this machine uses (13 derivations to build, 973.6 MiB to fetch); ...
```

To get the cached build, trust the NixOS CUDA cache. On NixOS, in the
system configuration, then `nixos-rebuild switch`:

```nix
nix.settings = {
  extra-substituters = [ "https://cache.nixos-cuda.org" ];
  extra-trusted-public-keys = [ "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M=" ];
};
```

Elsewhere, the same two lines go in `/etc/nix/nix.conf` (`extra-substituters
= ...`, `extra-trusted-public-keys = ...`) and the daemon is restarted. The key
is the one the NixOS wiki gives (CUDA, "Setting up CUDA Binary Cache"), and
it verifies the signature on the cached Sunshine. Then run `gotg stream host`
again: it now finds the build cached and switches to NVENC (a 34 MB download).

Or build it here: `gotg stream host --encoder nvidia` says what it will
build and then does it, under `--max-jobs 2 --cores 4`. The CUDA parts are
NVIDIA's archives unpacked (about 1 GiB fetched, with the compilers); the work
is Sunshine compiled with nvcc. As of 2026-12-17 that build does not get that
far at this nixpkgs pin: a patch nixpkgs fetches for `cuda_cccl`
(NVIDIA/cccl@2c2276d8) comes back from GitHub gzip-compressed, `fetchpatch`
reads it as empty, and the build stops after about three minutes. No cache
has that patch on its own, so until nixpkgs or GitHub changes, the CUDA cache
is the way to NVENC.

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
| sway / wlroots | `wlr`, `output_name = HEADLESS-N` (made by `run`) | `gotg stream picker` runs it in gamescope on that output, placed by pid; the desk's focus never moves |
| KDE Plasma (SteamOS desktop) | `kwin`, `output_name = Virtual-gotg`, made by `gotg-kwin-output` at `prep` and dropped at `undo`; `portal` when KWin will not let it | gamescope sent there by pid by a KWin script (`stream-kwin.sh`), which hands back every activation KWin or gamescope gives it, so the desk keeps its focus |
| gamescope (SteamOS game mode) | `x11` on gamescope's Xwayland | gamescope has one output |

sway only reaches `graphical-session.target` when its config starts a
session target; `status` says when the target is not active, and this doc
carries the two lines a sway config needs. KDE and gamescope start it
themselves.

**Which screen.** On sway, only the headless output `run` makes
(`docs/streaming-per-game.md`, §1); `--output` is gone, and a backend still
capturing a monitor is refused at `prep`. On Plasma, only `Virtual-gotg`:
`run` writes a `.desktop` file for `gotg-kwin-output` and for Sunshine under
`~/.local/share/applications` (KWin gives its screencast protocol only to a
program one names) and asks KWin whether it may; `prep` makes the output at
the client's size and refuses the session if KWin will not, since kwingrab
would otherwise stream the panel. On SteamOS, `run` points Sunshine and every
gamescope at the backend's own mesa and VA-API drivers (`share/gotg/foreign-gl.sh`).

**Pairing from a terminal.** Moonlight shows a PIN; `gotg stream pair 1234`
asks the local Sunshine `GET /api/pin` for pending requests, and with one
(or the `--client` named) posts `{pairing_id, pin, name}` with GOTG's
credentials, over HTTPS pinned to GOTG's own cert. No pending request, or
two without `--client`, is said plainly.

**Browsers.** With Sunshine, `host` also builds the library's
`gotg-stream-bridge` to `~/.local/state/gotg/stream-bridge` (moved by
`gotg update` like the backend's root) and writes
`gotg-stream-bridge.service`, bound to the backend and wanted by it. The
gate is TCP 48100; WebRTC uses UDP 48110-48119. A bridge unit made by hand
at the same path is overwritten, and its pairing (`~/.local/state/gotg/bridge`)
is kept.

Without `--address`, `host` registers the default route's address and,
when Tailscale is up (`tailscale ip -4`, else the address on `tailscale0`),
has the bridge offer browsers both (`serve --address <lan>,<tailnet>`).
Left to pick for itself, the bridge skipped `tailscale0`, and with no STUN a
tailnet browser off the LAN found no candidate pair. Off the tailnet the bridge
offers every interface it finds. `gotg update` brings a list `host` picked up
to date and restarts the bridge if no stream runs; `gotg stream status` shows
the list on its `offers` row and where it came from.
`--address 192.168.0.59,100.122.87.62` gives the list yourself: the first is
the registry's `address`, the bridge offers them all, and neither
a re-run nor `gotg update` changes it (`stream-host.json`, `browser_auto:
false`). One `--address` registers it and leaves the bridge on every interface.

Moonlight clients get every address too: each heartbeat posts `addresses`,
the `--address` list as given, else this host's address and its tailnet one
(looked up at every beat). `gotg stream play` tries them in order, about two
seconds each on Sunshine's `/serverinfo`, streams from the first that answers
and says which; with none answering it exits 13 naming each. So put the LAN
address first: at home that is the one used, and off-site the tailnet one.
`gotg stream status` shows the list on its `addresses` row.

The service connects to a host's bridge, so it refuses a heartbeat with a
loopback, link-local, multicast or unspecified address, or one in 10.0.0.0/8
or 172.16.0.0/12 (the cluster's pod and service ranges); a hostname is
checked when the service resolves it. A LAN on one of those ranges is let in
by the operator with `GOTG_STREAM_ALLOW_NETWORKS=10.0.5.0/24` (comma-separated CIDRs).

`host` then pairs the bridge with GOTG's Sunshine when `gotg-stream-bridge
paired` says it is not: it runs `gotg-stream-bridge pair --json`, which
prints the PIN as a flushed JSON line (`python -I` ignores
`PYTHONUNBUFFERED`, and a buffered PIN never arrives), and posts it to the
one pairing in `GET /api/pin` that was not waiting before, as `GOTG browser`.
A Moonlight client waiting beside it is left alone. A second `host` finds
the bridge paired and does nothing. A `pair` killed while it waits leaves
Sunshine holding that session (409), and every later PIN is "incorrect"
until Sunshine restarts. So a failed pairing restarts the backend, the bridge
and the heartbeat and tries once more, but only when no client is connected
and no session runs. Otherwise `host` says to run it again once the stream
ends. `status` has `bridge`, `browser` (paired or not) and `reach` (the
service's `GET /stream/play/<name>/reach`). When the service cannot reach the
gate, `reach` names the ports a firewall must let in. A Wolf host gets no
bridge from `host`.

**Whose host.** The website lists only the hosts of the user it signed in,
which need not be the user of this machine's `gotg login` (saves and the
picker stay that one's). `host --as <api file>` registers the host as another
credential's user: `GOTG_API_FILE=~/.config/gotg/stream-api.json gotg login
--claim <url>` makes one (0600). The heartbeat and bridge units get
`Environment=GOTG_API_FILE=<file>`, and `status` (its `owner` row, the
registry, `reach`) and `stop` ask as it. It is kept in `stream-owner.json`,
so a later `host` keeps it, and `--as default` goes back to api.json. A host
whose owner was set by hand with an `owner.conf` drop-in on the heartbeat is
adopted as that owner. A drop-in naming another file than the one `host`
writes is warned about, since it overrides the unit. A new name or a new owner
takes the old entry off the list. Without a flag, a re-run of `host` keeps
every setting the last one gave, the address included (it says when the
default route disagrees).

**Leftovers.** The GOTG app's `undo` is `gotg stream undo`: it runs
`gotg-stream-session --sweep`, which removes session directories whose pid is
gone (the launcher's existing `sweep_dead`, made a flag), and disables the
headless output.

**Closing Moonlight ends the session.** Sunshine keeps an app running when
its client goes, so that Moonlight can resume it, and only Moonlight's Quit
ends it. On this desktop the app is a picker or a game holding a screen, the
sound and a danstick for somebody who has left, so GOTG ends it instead, once
nobody has watched for `--end-after` seconds (30 by default; `0` ends it at
once, `never` keeps Sunshine's behaviour). A quick reconnect or a network
blip inside that window cancels it, and Moonlight resumes the same session.
A picker with no game in it ends as soon as its client leaves: a resume would
only get a fresh picker, and while the app runs Sunshine refuses the next
launch ("An app is already running"), so a game picked on the website right
after would not start. `undo` posts a beat as the app ends, so the
registry says the host is free straight away.

Moonlight's Quit closes the app at once. `gotg stream undo` then stops whatever the session left running; every way of leaving is in `docs/stream-leaving.md`.

Sunshine 2026.914 tells an app nothing about a disconnect: `prep-cmd`
undo and `global_prep_cmd` run only when the app ends, and its API has no
list of sessions. Its log does say it, at info: `CLIENT CONNECTED`, then
`CLIENT DISCONNECTED` when Moonlight closes. When Moonlight is killed,
Sunshine logs that line too, about 5 s later; if not, it logs
`<addr>: Ping Timeout` after 10 s. `gotg stream run` starts a watcher beside
Sunshine that follows `stream-sunshine.log` for those lines and counts
clients. An app that ends by itself (`App exited with code [N]`, `Process
terminated`) takes its clients with it and Sunshine logs no `CLIENT
DISCONNECTED` for them, so those lines set the count back to zero; the only
session count Sunshine logs (`active sessions: N`) comes as one starts, never
as one goes. When the count is zero for the grace period, it ends the session
the way `gotg stream end` does:

1. A game is stopped by its kill switch, sent `SIGUSR1`, which is the
   overlay menu's Exit. The game's process tree (or game scope) gets SIGTERM
   and its grace, and then `gotg saves push <env>` runs.
2. Whatever is left (the picker) is closed with Sunshine's own
   `POST /api/apps/close`, the path Moonlight's Quit takes. Sunshine
   SIGTERMs the app, then runs the undo above.

Sunshine puts the default sink back itself when the stream stops. `status`
has an `app` line: none, or the session, whether it is the picker or a game,
and whether a client watches it or for how long none has, and when it ends.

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
