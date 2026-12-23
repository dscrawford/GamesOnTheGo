# Streaming a desktop (plan)

> **Setting a device up to stream?** Start at [streaming-onboarding.md](streaming-onboarding.md).

> **Superseded in direction (2026-12-18):** GOTG now streams one game, picked
> in the picker on the device you hold ("Stream from <machine>"). The design is
> `docs/streaming-per-game.md`; it says which parts of this plan are kept,
> changed or retired. The registry, grant and browser sections below still
> describe what is built.

Goal: a person opens Moonlight on a TV, phone or Deck, picks a GOTG host, and
gets **their own** desktop with the picker on it. Games start from there the
way they do in the living room. Status: plan plus a spike. Nothing below ships
yet except what "Spike" says.

## Two kinds of host

| | Cluster host | Personal host |
|---|---|---|
| What it is | a GPU node in the cluster | a person's own computer that is already on |
| What is streamed | a **new** headless session per user | the desktop **already running** there, Steam Remote Play style |
| Who may connect | GOTG users with the **`stream` grant**, each to their own session | only the **same user** that host is signed in as |
| Default backend | Wolf (games-on-whales) | Sunshine |
| Saves | the saves store, under the user | the saves store, as now |

Backends are configurable per host (`stream.backend = "wolf" | "sunshine"`).
The default follows what each backend does: Wolf starts a fresh container for
each Moonlight client on a shared GPU, and Sunshine mirrors a display that
already exists. Both speak the GameStream protocol, so Moonlight is the one
client.

## A session is the picker, a daemon and a token

What runs inside one streamed session, on either kind of host:

1. The backend's display: the desktop Sunshine streams, or Wolf's own
   compositor. The session brings none (see "The session launcher").
2. `danstick` started `--fresh --follow <picker pid>`, as in every session
   today, so seats start empty and end with the session.
3. `gotg-ui` with the user's `api.json`. On a cluster host this is a token
   the service mints for the session: `tokens.issue("<user>-stream-<id>",
   user, ttl)`, so it is listed and revocable like any device. A personal host
   already has its own token.
4. The overlay (`gotg-killswitch`) beside it, unchanged.

The picker starts each game as its child and waits for it, so nothing about
launching changes, and a game left with Back to GOTG returns to the same picker.

## Controllers: the one real risk

The backend makes a virtual uinput pad for each Moonlight client. On a host
with several sessions, every `/dev/input` node is visible to every daemon
unless it is hidden. Without isolation, user A's danstick seats user B's pad
when B holds a button. Same failure as the e2e pad that landed in a real
game, now between two people.

Rule: **a session sees only its own client's input nodes.** Wolf's Docker runner
starts each session in its own container and passes in only that client's
devices. A process runner does not, so a cluster host on one would need its
own way to hide nodes, which is one more reason the spike settles the runner. A personal host has one session, and the pad joins the one
danstick there like any other controller. The controllers e2e gains a case:
two sessions, each with a fake pad, and neither daemon is offered the other's
pad (`nix run .#controllers-cluster -- -k stream`).

Latency budget: the e2e's under-a-frame press-to-clone stays where it is. The
network adds Moonlight's own figure on top, and Moonlight shows that on screen.

## Finding hosts: a small registry in the service

Steam finds a user's machines because they are signed in to the same
account. GOTG has the same thing: a token belongs to a user.

```
POST   /stream/hosts         {name, backend, address, port, gpu, capacity}   heartbeat, 60 s
GET    /stream/hosts         -> the caller's own hosts + shared (cluster) hosts
DELETE /stream/hosts/<name>
```

- A host is registered under the **user of the token that posts it**. `GET`
  returns that user's hosts and those registered by a new reserved `stream`
  principal (cluster hosts). Nobody sees another person's machine.
- An entry is dropped when it has missed 3 heartbeats.
- Stdlib only, SQLite like `tokens.py`. It is listed under `/admin`.
- Every `/stream/*` route needs the caller's user to hold the `stream` grant
  (below), and answers 403 without it.

Wire format, v1 (`src/gotg/hosts.py`, `routes_stream.py`); the picker and the
web UI read it, and only the registry changes it:

- `POST` body: `name` (`[a-z0-9][a-z0-9_-]{0,31}`), `backend` (`wolf` |
  `sunshine`), `address` (a hostname or IP, no scheme or port), `port`
  (1-65535, GameStream's HTTP port, 47989 by default), `gpu` (text up to 64,
  `""` for none), `capacity` (1-64 sessions). Answers the record. Keyed by
  owner and name, so the same POST again is the heartbeat.
- `GET` answers `{"version": 1, "heartbeat": 60, "hosts": [record, ...]}`, the
  caller's own hosts first, then the shared ones, each by name.
- A record is the six fields plus `owner` (the user), `shared` (owner is
  `stream`), `registered_at`, `last_seen` and `expires_at` (`last_seen` + 180),
  all epoch seconds. Past `expires_at` it is gone.
- `DELETE /stream/hosts/<name>`: `{"deleted": name}`, or 404 when the caller
  has no host of that name.
- Errors are `{"error": ...}`: 400 a bad field (the message names it), 403 the
  indexer, library or admin token, 503 no `GOTG_HOSTS_DB` on this pod.
- Cluster hosts post with `GOTG_STREAM_TOKEN`, the `stream` principal, which
  opens `/stream` and nothing else. `GET /admin/hosts` lists every host.

Client side: `gotg stream host [--backend wolf|sunshine]` starts the backend,
writes its config (apps: "GOTG" = the session above) and runs the heartbeat as
a `systemd --user` unit. `gotg stream hosts` lists what you can reach. The
picker gets a "Stream to…" row later, not in the first cut.

## Who may stream: the `stream` grant

A token says who you are. Streaming also needs the owner's approval, because
a cluster session spends the GPU and runs a desktop under that user's name.

- **A grant per user, off by default.** It is stored with the tokens (a
  `grants (user, grant, granted_at, revoked_at)` table in `tokens.py`), not
  in an env list like `GOTG_ADMIN_USERS`, so granting needs no redeploy.
  Every token that user holds inherits it.
- `gotg admin stream grant|revoke <user>` and `gotg admin stream list`
  (`/admin/grants`). `/auth/whoami` gains `"stream": true|false`, so the
  picker and the web UI hide what you cannot use.
- **Pairing goes through GOTG on a cluster host.** Moonlight's PIN alone
  would let anybody who reached the port pair. `gotg stream pair <host>`
  (or the web UI) asks the service for a short-lived PIN bound to the user,
  refused without the grant. The service then completes the backend's
  pending pairing through Wolf's API and records the client certificate
  against the user. A revoke unpairs that user's clients and ends their
  sessions, and so does revoking every token they hold.
- **Each session is checked when it starts.** Before the picker starts, the
  host asks the service whether the paired client's user still holds the
  grant, then mints the session token. A grant revoked after pairing is
  enforced at the next session at the latest.
- **Built:** the grant, `/admin/grants`, `gotg admin stream` and `whoami`'s
  `stream`, checked on `/stream/hosts`, `/stream/sessions` and
  `/stream/play`; a revoke also ends the user's session tokens. Pairing
  through GOTG and the per-session re-check are not built: for now the owner
  grants exactly one user, dscrawford (`docs/stream-host.md`).
- **A personal host is the owner's own Sunshine**, paired by them and
  outside the server's reach. The grant governs what the server offers: the
  registry and cluster hosts.

## Cluster host

- A Deployment pinned to the GPU node (nodeSelector + `/dev/dri` or the device
  plugin), `hostNetwork` for GameStream's UDP ports, image built by Nix and
  pushed the way `gotg-web` is.
- **Runner: Wolf's process runner, one Wolf pod per user.** The app is
  `gotg-stream-session --backend wolf` (`--print wolf` writes the stanza).
  - Not "wildlife": that is games-on-whales' catalogue of Docker app images
    for the docker runner, not a way to run Wolf on Kubernetes.
  - Not Fenrir, their Kubernetes controller for Wolf (moonlight-proxy +
    operator + a Wolf per session pod), which describes itself as "NOT IN A
    USEABLE STATE". Its pod layout is the one used here, though, and worth
    following.
  - Not the docker runner: it needs a Docker socket inside the cluster.
  - The process runner does not hide one session's input nodes from
    another (see Controllers). A pod per user does: another user's pads are
    in another pod. One user's own clients share a pod and that user's seats,
    which is the living room's rule anyway, and each session still gets its
    own danstick through its runtime dir.
  - Ports: a pod per user means GameStream ports per user. The cluster has
    no LoadBalancer, so each pod is on the node's network with a slot of
    ports of its own: slot 0 on the standard ports, any other `host:port` in
    Moonlight. Built as `docs/stream-host.md`.
  - Risks for the cluster card: Wolf's virtual pads have to appear in the
    pod's `/dev/input` with no udev (Fenrir calls `fake-udev` for this).
    Emulators that need X need Xwayland on Wolf's compositor, or the nested
    sway the split-screen environments already bring.
- Library in the image: a GOTG library flake (`templates/library`), with
  games built on first play and kept on a PVC, so the second person does not
  wait for it.

## Spike (this card)

One user, one host, end to end:

1. `nix build .#stream-session`: the launcher below.
2. Run it under Sunshine on the owner's desktop, connect with Moonlight from
   the Deck, seat the Deck's pad, and launch a game.
3. The owner runs `gotg qa <id>` on that game in the session, and the verdict
   goes on the PR.

### The session launcher: `.#stream-session` → `gotg-stream-session`

The backend owns the display. Sunshine streams the desktop that is already
there, and Wolf brings its own compositor. So the launcher starts no
compositor: it gives the picker a session of its own on that display, then
`exec`s it. The picker starts danstick and the overlay as it always does.

```
gotg-stream-session [--id <id>] [--backend sunshine|wolf]   start a session (exec's the picker)
gotg-stream-session --print sunshine|wolf                   the backend's app entry, on stdout
gotg-stream-session --list                                  live sessions, one JSON object per line
```

| In (environment) | |
|---|---|
| `WAYLAND_DISPLAY` / `DISPLAY` | the backend's display. One is required; it waits `GOTG_STREAM_WAIT` s (default 30) for the socket. |
| `GOTG_STREAM_TOKEN` + `GOTG_SERVICE_URL` | cluster: written to `<session>/config/api.json` (0600), and the variable is dropped. Unset, the user's own `api.json` is used. |
| `GOTG_STREAM_USER` | recorded owner (default `$USER`) |
| `GOTG_STREAM_DIR` | where sessions live (default `$XDG_RUNTIME_DIR/gotg-stream`) |
| `GOTG_PICKER` | the picker (default: the packaged `gotg-ui`) |

| Out | |
|---|---|
| `<dir>/<id>/runtime` | the picker's `XDG_RUNTIME_DIR` (0700), so **its own danstick socket and daemon**. The backend's Wayland, Pulse, PipeWire and D-Bus sockets are pinned by absolute path first. |
| `<dir>/<id>/session.json` | `{id, user, backend, pid, runtime, display, started_at}`. `pid` is the picker's; the game runs as its child, so the session outlives each game. A session is live while that pid is. A dead one is swept by the next start. |
| picker env | `GOTG_STREAM_SESSION=<id>`, `GOTG_UI_FULLSCREEN=1` |

The id defaults to `s<pid>` and must match `[A-Za-z0-9_-]{1,64}`. A live id
cannot be started twice. The backend is read from Sunshine's
`SUNSHINE_APP_ID`; `--print wolf` passes `--backend wolf`, since what Wolf
exports to a process app is not confirmed. Tested by
`checks.stream-session` (`tests/stream`).

## Browser client

The same hosts, played from a tab on the GOTG website: a signed-in person opens
`/stream/play/<host>` (the hosts page links it), presses Play, and gets the
host's desktop with sound and their controllers, without Moonlight installed.

```
browser ──HTTPS──▶ GOTG service ──HTTP, LAN──▶ gate :48100 ──loopback──▶ moonlight-web-stream :48101 ──▶ Sunshine
   ▲                (page, relay, tickets)       (gotg-stream-bridge)        (WebRTC bridge)
   └───────────── WebRTC: video, audio, pads, UDP 48110-48119 ─────────────────────┘
```

- **The bridge is [moonlight-web-stream](https://github.com/MrCreativ3001/moonlight-web-stream)**
  (GPL-3.0, Rust), adopted rather than written: a Moonlight client on the host
  that hands the GameStream session to a browser over WebRTC. It is built on
  moonlight-common-rust (Sunshine and Wolf; no C). Only its server is packaged
  (`nix/moonlight-web-stream.nix`); its protocol is documented
  ("Moonlight over WebRTC", WHEP-shaped: an SDP offer POSTed, `x-moonlight-*`
  attributes, `moonlight.control.*` data channels carrying the control packets
  Wolf documents), so the page is ours and its frontend is not shipped.
- **The page** (`stream_play_page.py`, `static/stream/`) is static. It asks for
  a mode and bitrate, sends its offer with every ICE candidate in it (nothing
  trickles), and turns the Gamepad API's standard mapping into the host's
  controller packets (`pads.js`): one arrival per pad, then its state on every
  change and every 100 ms, since the channel never resends. A pad arrives at
  the host as a virtual pad and takes a seat in danstick like any other.
  Keyboard and mouse are not passed through yet.
- **Signalling goes through the service, never straight to the host.**
  `POST /stream/play/<host>/webrtc` is authenticated like any route, and the
  host is looked up in the registry under the caller: someone else's host is
  the same 404 as no host at all, and no request leaves the service for it.
  Because the service talks to the host over the LAN, the host needs no
  certificate.
- **The gate trusts nothing it cannot check.** Each relayed request carries a
  ticket the service signs: who, which host, method, path and the hash of the
  body, valid for 30 s. The gate holds no key. It asks the service
  (`GET /stream/play/-/ticket`) with the host's own token, and the service says
  yes only if that token's user is the one in the ticket and owns that host.
  An overheard ticket fits only the offer it was made for, and that offer's
  DTLS fingerprint belongs to the browser that made it.
- **Pairing never touches the network.** The gate passes on `POST /webrtc` and
  `DELETE /webrtc/<id>` and nothing else. moonlight-web-stream listens on
  loopback only, and is paired from the host itself with
  `gotg-stream-bridge pair`: the PIN goes into Sunshine there, as with Moonlight.
- **Latency.** The bridge re-packetises on the host (well under a millisecond),
  asks for zero playout delay and sends 20 % FEC. What a browser adds over native
  Moonlight is its decoder and jitter buffer, so expect a frame or two more.
- **The page decodes the video itself** where the browser has WebCodecs and
  lets a page at the receiver's encoded frames (`stream/decode.js`,
  `decode-worker.js`). A worker takes each frame off the receiver before the
  browser's jitter buffer, hands it to a `VideoDecoder` (hardware preferred,
  tuned for latency) and draws it to a canvas over the `<video>`, which goes on
  playing the sound. A decoder more than 3 frames behind is emptied and a key
  frame asked for. If it cannot decode, the worker passes the frames on and the
  browser's decoder takes over. The bar says which codec, size, frame rate,
  decode time and whether it is hardware; "Decoder: GOTG / browser" switches
  for the next Play and is remembered.
- **Network.** TCP 48100 on a personal host, from the service (the cluster
  nodes); UDP 48110-48119 on the host, from the browser. A host registers its
  gate's port (`gate`), so the cluster host's slots each have their own
  (docs/stream-host.md). No STUN or TURN: LAN and tailnet only. A tailnet
  browser off the LAN works when the host offers its tailnet IP too (`--address
  <lan>,<tailnet>` on the bridge; `GOTG_STREAM_EXTRA_ADDRESSES` on the cluster,
  on a desktop `gotg stream host` by itself, or `--address`). A browser elsewhere would need a
  TURN server the bridge and the page both name.
  `gotg-stream-bridge check` asks the service whether it reaches the gate.
- **Failures read as sentences.** The page asks `GET <host>/reach` before it
  offers Play. The relay answers a gate it cannot reach with 503, because
  Cloudflare replaces an origin 502 or 504 with its own page, and the page
  shows a problem's message, never a body of markup.

Run on a personal host from a checkout, once `gotg stream host` has registered it:

```bash
nix run .#gotg-stream-bridge -- serve     # keep running; a systemd --user unit later
nix run .#gotg-stream-bridge -- pair      # once: enter the PIN in Sunshine
nix run .#gotg-stream-bridge -- check     # does the service reach this gate?
```

A cluster host runs it as its pod's `bridge` container, paired with Wolf
without a PIN (docs/stream-host.md).

Not yet: hosts off the LAN (TURN), keyboard and mouse, rumble.

## Follow-up cards

1. Host registry (`/stream/hosts`) + `gotg stream host|hosts`, and the
   `stream` grant that gates it (`tokens.py`, `/admin/grants`,
   `gotg admin stream`, `whoami`).
2. Cluster host: Wolf on the GPU node, pairing through GOTG, per-session
   grant check and token, a library PVC.
3. Session isolation e2e (`-k stream`).
4. Picker: "Stream to…" and showing who is connected.
5. Web UI: your hosts, with a `moonlight://` link per host.
6. Browser client: `/stream/play/<host>` and `gotg-stream-bridge` (above).

## Open questions

- Which cluster node has the GPU, and is it shared with other work?
  node3, a GTX 1080 Ti, advertised by generic-cdi-plugin as
  `nvidia.com/gpu-0` (Jellyfin holds it) and `nvidia.com/gpu-all` (agent
  sandboxes, the stream pods). Shared: the plugin allocates it again for each
  request.
- Wolf exposes pairing in its API (`/api/v1/pair/client`); confirm a
  pending pair can be completed, and a client removed, from outside.
  Yes, from Wolf's source: `/api/v1/pair/pending` lists the secrets,
  `/api/v1/pair/client {pair_secret, pin}` completes one, and
  `/api/v1/unpair/client {client_id}` removes a client. All of it is on the
  pod's unix socket (`gotg-stream-host pair`).
- Audio: is a PipeWire per session enough under Wolf? QA's audio router
  already reads a session by its pid.
- Is a personal host's desktop locked while it streams? Sunshine streams
  whatever is on screen.
