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
