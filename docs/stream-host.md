# Cluster host (Wolf on the GPU node)

> **Setting a device up to stream?** Start at [streaming-onboarding.md](streaming-onboarding.md).

A person opens Moonlight, picks **GOTG &lt;user&gt;**, and gets a desktop of
their own with the picker on it, run on the cluster's GPU. The plan is
`docs/streaming-plan.md` ("Cluster host"); this is what was built and how it
is rolled out. Manifests: KubeServer `config/GOTG/stream.yaml`.

## Who streams: dscrawford only, for now

The owner's decision: **dscrawford is the only user who streams.** The
service enforces it with the `stream` grant (`docs/streaming-plan.md`, "Who
may stream"): a per-user grant, off by default, kept with the tokens. Every
`/stream` route that acts for a user (`/stream/hosts`, `/stream/sessions`,
`/stream/play`) answers 403 without it, so another person's token can neither
register a host nor mint a session nor see the cluster's. The rollout grants
exactly one user:

```
gotg admin stream grant dscrawford
gotg admin stream list        # dscrawford, and nobody else
```

The grant is per user name, and nothing in the service knows "dscrawford"
by name. The owner has two names in the token store: `dscrawford` (the
GitHub sign-in, and the pod's host token) and `daniel` (the desktop's
`daniel-desktop`). A host is shown only to its own user, so the desktop's
`gotg stream hosts` lists no cluster host. The owner either grants `daniel`
too, or signs the desktop in as `dscrawford`
(`gotg admin invite dscrawford-desktop --user dscrawford`). The grant
doesn't decide this either way.

So there is one pod, `gotg-stream-dscrawford`, on slot 0 and the standard
ports. The design below still holds for several users, and the slot
arithmetic is merged, but a second user is deferred: see "Deferred" at the end.

## One pod per user

```
node3 (GTX 1080 Ti), hostNetwork
└─ gotg-stream-<user>
   ├─ seed (init)  gotg-stream-host seed: closure → PVC /nix, Wolf config, stale tokens revoked
   ├─ wolf         upstream Wolf (nix/wolf.nix), process runner; app "GOTG" =
   │               gotg-stream-host session → gotg-stream-session → gotg-ui
   ├─ inputs       Wolf's plug events → this pod's /dev/input
   ├─ beat         POST /stream/hosts every 60 s while Wolf answers
   └─ bridge       gotg-stream-host bridge: the browser's gate, paired with Wolf
PVC gotg-stream:  nix/ (one store and library for everyone), wolf/<user>/, home/<user>/,
                  bridge/<user>/ (the bridge's pairing)
```

- **Runner: Wolf's process runner**, chosen in `nix/wolf.nix` (image digest,
  revision) and `src/stream-host/wolf.sh` (ports, config, API, events). The
  Spike's verdict; swapping it touches those two files and the manifest's
  image line.
- **Controllers.** The process runner hands an app none of its client's
  devices, and every pod on the node shares one kernel, so the pod's
  `/dev/input` is an emptyDir tmpfs with one writer: `gotg-stream-host
  nodes`, beside Wolf in the wolf container. Every pass, it finds each open
  `/dev/uinput` in that container's `/proc`, duplicates it with
  `pidfd_getfd` and asks the kernel which device it made (`UI_GET_SYSNAME`).
  `/dev/input` then holds exactly those devices' `event*`/`js*` nodes, with
  sysfs's numbers: Wolf's pads and danstick's clones, and nothing else.
  Anything else found there is removed and logged (`…: not this pod's`).
  After #60's TEST found node3's own devices in it (`event0`-`17`, `mice`),
  that is the rule rather than a hope. The pruning runs only on the pod's
  own tmpfs: under a privileged container lies node3's devtmpfs, and there
  it removes nothing and says so. `gotg-stream-host inputs` only logs Wolf's
  plug events, each with its session. One user's sessions share a pod and
  their seats, the living room's rule.
- **The session's own devices.** danstick's clones (and Wolf's pads, mouse
  and keyboard) are uinput devices no plug event names. `gotg-stream-host
  nodes`, started beside Wolf in the wolf container, finds every open
  `/dev/uinput` in that container's `/proc`, duplicates each with
  `pidfd_getfd` and asks the kernel which device it made (`UI_GET_SYSNAME`),
  then keeps `/dev/input` holding those devices' `event*`/`js*` nodes. The
  container has its own pid namespace (no `hostPID`), so another pod's
  processes, and so its devices, are not there to be found; names, which
  every user's danstick shares, are never used. Another user's pads
  are never in this pod. One user's sessions share a pod and their seats, the
  living room's rule.
- **Xbox pads only.** A Deck reports gyro, so Wolf made it a DualSense over
  uhid; on node3 that HID device got no input nodes (no driver bound when
  Wolf looked), and the pad never reached the session. `inputs` and `pair`
  set every paired client's `controllers_override` to Xbox (uinput, no HID
  driver), which Wolf saves in its config. Gyro is lost. `kubectl exec … -c
  wolf -- …/gotg-stream-host pads` lists Wolf's uhid devices, whether each has
  input nodes, and whether `uhid`/`hid_playstation` are loaded.
- **One GOTG per session.** A game is built from the PVC's library, so the
  client and the killswitch beside it are the library's locked GOTG, which
  lagged the image's (a game's killswitch lacked the picker's overlay fixes). `session` pins the library's `gotg` input to the
  commit the image was built from (`GOTG_REV`, the flake's `self.rev`).
- **No walk that cannot be seen.** The killswitch starts the automatic
  button walk for an unmapped pad only where it could draw it. Elsewhere it
  says so once, and the pad plays with danstick's own mapping instead of
  being held back.
- **The picker, in gamescope on the GPU.** Wolf's compositor
  (gst-wayland-display at `016b4fc`) offers `xdg_shell` alone: no
  layer-shell, no Xwayland, and a new window takes focus and is never given
  it back. "GOTG" therefore runs as "GOTG game" does: `session` hands
  `gotg-stream-session` a picker that is `game-run`, gamescope on Wolf's
  display at Wolf's `GAMESCOPE_WIDTH`x`GAMESCOPE_HEIGHT`, with what `gpu`
  found for the node's driver. Inside it the picker runs without Wolf's
  `WAYLAND_DISPLAY`, so it and its games are X clients of gamescope's
  Xwayland, and the killswitch draws through gamescope's external overlay,
  as on a Deck in Game Mode. The wolf log says where each program draws
  (`GPU: gotg-ui … has NVIDIA's GL and the GPU open`) and what GLX the
  Xwayland has. Until #57-#60 the picker ran in a pixman cage with nixpkgs'
  mesa in software; cage, `wlr-randr`, `xprop -spy` and
  `GOTG_OVERLAY_DISPLAY` went with it (card 10). The picker still asks for
  SDL's software renderer on an X server without GLX (`gotg_ui/glx.py`):
  with no glamor (`gpu` says when), gamescope's Xwayland has none, and an
  accelerated renderer there segfaulted. With gamescope's `DISPLAY` and no
  session bus, libdbus autolaunched one: a forked `dbus-daemon` and the
  portals it activated outlived the session, held Wolf's pipe to the app (Wolf
  calls an app ended only at EOF), so the next launch started nothing, and left a
  document portal's FUSE mount that failed the sweep after it (node3, #109).
  `game-run` now names a bus that is not there (`unix:path=/dev/null`), and
  each session's watcher ends whatever still has its runtime dir and unmounts
  what is mounted under it. In a stream session the killswitch
  says, even with `--quiet`, when a painter starts and exits, where its
  window is, when the menu goes down and up, and what danstick says about
  seats (`danstick: <pad> (<node>) is holding to join …`, `… took seat N`,
  `seats [...]`). The menu exists over a game only: beside the picker the
  killswitch runs `--overlay-only` and reads no chord. danstick's own log is
  the session's `$XDG_RUNTIME_DIR/danstick/danstick.log`
  (`/run/user/wolf/gotg-stream/<id>/runtime/…`).
- **Encoder.** Upstream's image has no nvrtc, and GStreamer registers
  `cudaconvertscale`, which every nvcodec pipeline checks for, only with one;
  Wolf fell back to x264/x265. `wolf` hands it CUDA 12's nvrtc
  (`nix/wolf.nix`; 13 dropped the 1080 Ti) via `GST_CUDA_NVRTC_LIBNAME`.
- **A session's home** is the PVC's `home/<user>`, mounted at `/home/retro`;
  Wolf's own HOME is the container's `/root`. `session` refuses to start if
  `/home/retro` is not a mount, writes a netrc with the session's token for
  the library's catalog input (`netrc-file`), and runs `gotg refresh` when
  the home has no catalog (the first session takes a while: it locks the
  library).
- **Ports.** No LoadBalancer exists here, so each user has a slot: a block of
  ports from GameStream's 47989, 1000 apart. Slot 0 is Moonlight's default,
  and slot n is `node3:<47989+1000n>` in Moonlight. Wolf reads every port from
  `WOLF_*_PORT` and reports each one to the client (serverinfo `HttpsPort` and
  `ExternalPort`, the launch reply's `sessionUrl0`, RTSP `server_port`), and
  moonlight-common-c uses what it is told. That is from Wolf's source at
  `1794ab4` (`state/data-structures.hpp`, `rest/endpoints.hpp`,
  `rtsp/commands.hpp`). It has not been run yet: step 5 below is the first
  time. `gotg-stream-host ports <slot>` lists a slot. 300-319 above each
  slot's base are the browser bridge's: the gate on TCP +300 (registered as
  the host's `gate`), moonlight-web-stream on loopback +301, WebRTC on UDP
  +310 to +319.
- **Browser play.** The `bridge` container runs `gotg-stream-bridge serve` on
  those ports and offers browsers the node's address alone (a hostNetwork pod
  sees every interface), plus `GOTG_STREAM_EXTRA_ADDRESSES` (comma-separated).
  There is no STUN, so a browser on the tailnet but off the LAN connects only
  when the node's tailnet IP is offered there (`stream.yaml` sets node3's). It pairs with Wolf itself: it starts pairing, then
  hands Wolf the PIN over the API socket, for a request from loopback only. A
  Moonlight elsewhere still pairs with a person's PIN. Its pairing is kept in
  the PVC's `bridge/<user>`, so a restart does not pair again.
- **Session tokens.** `gotg-stream-host session` asks `POST /stream/sessions`
  with the user's host token, which mints `<user>-stream-<id>` for that user
  only (at most 8 live per user, 24 h). The picker gets it through
  `GOTG_STREAM_TOKEN`. Wolf ends a session by SIGKILLing its process group,
  so a `setsid` watcher outside the group revokes the token when the session's
  pid is gone. `seed` revokes whatever a previous run left behind.
- **Registry.** The pod registers **as its user**, not as the shared `stream`
  principal: a per-user pod is that person's host, and the registry shows a
  user's hosts to that user alone. The route is unchanged.
- **Busy.** Each game session has a file in `gotg-stream-host/busy.d`, and the beat
  sends the newest one's text. It sends no text while every Wolf session has lost
  its client (the 30 s grace). The owner's next launch ends those sessions, because
  the bridge hands over before it launches, so a closed game does not make his own
  host busy to him. A game waits for an earlier session of the same game to push
  its saves before it plays. The beat runs whenever busy changes, not only every
  60 s.
- **Pairing.** Wolf's PIN prompt is a log line with a secret in it, so nobody
  without log or pod access can pair. Pair from the pod:
  `kubectl exec deploy/gotg-stream-<user> -c inputs -- gotg-stream-host pair <PIN>`.
  Pairing through GOTG (a PIN the service issues) is not built yet.
- **Library and store.** One GOTG library flake on the PVC
  (`/nix/var/gotg/library`, from `templates/library`), and one Nix store that
  every pod writes without a daemon. A game one person built is there for the
  next. Builds run sandboxed: the wolf container is privileged and runs as root,
  so Nix needs no build users. Unsandboxed, a builder that made
  `/homeless-shelter` failed every build after it. A session removes a stray one
  and logs it. The image seeds the ports' SDL (`pkgs/sdl3.nix`), which no cache
  serves.

## Rollout

Each step stops on failure. Do not fall back to one shared pod.

1. **Service.** `/stream/sessions` ships in `web-image` from `4de7519` on
   (KubeServer #141), and the `stream` grant in the image after it. Pin
   `gotg-web` and `gotg-proxy` in `api.yaml` as usual. The moment the image
   with the grant is live, grant the one user:
   `gotg admin stream grant dscrawford`. Until then the pod's sessions and
   heartbeat are refused with 403, and its log names that command.
2. **Image.** `nix build .#stream-host-image`, push it as `gotg-stream-host`,
   and put its digest in `stream.yaml` (three places).
3. **node3's firewall** (NixOS host config): slot 0 is TCP 47984, 47989 and
   48010, and UDP 47999, 48100 and 48200. Add 1000 for each slot in use.
   Browser play adds TCP 48289 (the gate, from the service's pods) and UDP
   48299-48308 (WebRTC, from browsers on the LAN or tailnet).
   Check node3's free disk first: Wolf's image is several GB, and node3 has
   evicted pods for ephemeral storage before.
4. **Host token** for the user: `gotg admin invite <user>-wolf --user <user>`,
   claimed into Secret `gotg-stream-<user>` (command in `stream.yaml`).
5. **Scale to 1**, then check the moved ports first:
   `curl http://192.168.0.6:47989/serverinfo` (slot 0), and for a second user,
   then pair and stream. (Checking a moved slot needs a second user's pod:
   deferred.)
6. **Pair** Moonlight (above), launch GOTG, and check:
   - `kubectl exec … -c wolf -- ls -l /dev/input` lists only this pod's pads
   - `gotg admin tokens` shows `<user>-stream-…`, gone after the session ends
   - `gotg stream hosts` as dscrawford shows `cluster`
   - another person's token gets 403 from `/stream/hosts`, the grant at work
7. **Controllers e2e** (owner): `nix run .#controllers-cluster -- -k stream`.
8. **QA** (owner, in a streamed session): `gotg qa <game.id>`.

## First run (2026-12-16, 17:22 UTC)

Secret `gotg-stream-dscrawford` (token `dscrawford-wolf`), scaled to 1.

- The pod reached 3/3 Running on node3, and seed exited 0.
- Wolf listened on HTTP 47989, HTTPS 47984, RTSP 48010, control 47999 and
  RTP 48100/48200.
- `/serverinfo` from the wolf container answered 200: `GOTG dscrawford`,
  unpaired, `SUNSHINE_SERVER_FREE`. `nvidia-smi` there sees the GTX 1080 Ti.
- `/admin/hosts` lists `cluster`, owner `dscrawford`, `192.168.0.6:47989`.
- From another machine the port times out, because node3's firewall isn't
  open yet (step 3).
- Seed's sweep got a 404: the running service predated `/stream/sessions`
  (#141 re-pins it). Stale tokens are left to their 24 h expiry.
- The first heartbeat ran before Wolf listened. Later beats registered
  silently; `beat` now logs the registration once, and every refusal with the
  service's reason.

Next: open the firewall, pair, stream, then steps 6 to 8.

## Deferred: a second user

Not built or tested until the owner grants someone else. The design stays as
written above; what a second user needs first:

- **Verify a moved slot.** Slot 1 (`node3:48989`) is untested: Wolf reporting
  moved ports to Moonlight is read from source only. Scale a second pod,
  open its slot's ports, and check Moonlight streams from it.
- **"As anyone else, nothing."** Two users' pods side by side: neither sees
  the other's host in `gotg stream hosts`, nor the other's pads in
  `/dev/input`.
- **Pairing through GOTG** (a PIN the service issues, bound to the user) and
  the **per-session grant re-check** of the plan. With one granted user, the
  grant on the routes is the gate; a revoke already ends the user's session
  tokens and refuses their next session.

## Not known until it runs

- NVIDIA through CDI inside upstream's image: NVENC and Wolf's zero-copy CUDA
  path need the driver libraries `nvidia.com/gpu-all` injects. CUDA works
  there (Wolf made a CUDA context on 2026-12-17); if NVENC still fails with
  nvrtc in place, set `WOLF_USE_ZERO_COPY=FALSE` first.
- Device nodes on a tmpfs emptyDir, and Wolf's compositor: touch and pen
  nodes are handed to the compositor at the moment they are made, possibly
  before `inputs` has made the node. Gamepads do not go through the
  compositor.
- Games that need udev to find pads: no fake-udev in a process runner.
- A Nix store shared by several pods with no daemon relies on Nix's own
  locks, on one node's filesystem.
- A game in a session can read the host token file. It is the same user's
  token, but a longer-lived one than the session's.
