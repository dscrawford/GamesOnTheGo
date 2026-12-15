# Streaming a desktop (plan)

Goal: a person opens Moonlight on a TV, phone or Deck, picks a GOTG host, and
gets **their own** desktop with the picker on it. Games start from there the
way they do in the living room. Status: plan plus a spike. Nothing below ships
yet except what "Spike" says.

## Two kinds of host

| | Cluster host | Personal host |
|---|---|---|
| What it is | a GPU node in the cluster | a person's own computer that is already on |
| What is streamed | a **new** headless session per user | the desktop **already running** there, Steam Remote Play style |
| Who may connect | any GOTG user, each to their own session | only the **same user** that host is signed in as |
| Default backend | Wolf (games-on-whales) | Sunshine |
| Saves | the saves store, under the user | the saves store, as now |

Backends are configurable per host (`stream.backend = "wolf" | "sunshine"`).
The default follows what each backend does: Wolf starts a fresh container for
each Moonlight client on a shared GPU, and Sunshine mirrors a display that
already exists. Both speak the GameStream protocol, so Moonlight is the one
client.

## A session is the picker, a daemon and a token

What runs inside one streamed session, on either kind of host:

1. A headless compositor (gamescope, or sway as the split-screen sessions
   use) on the backend's virtual output.
2. `danstick` started `--fresh --follow <picker pid>`, as in every session
   today, so seats start empty and end with the session.
3. `gotg-ui` with the user's `api.json`. On a cluster host this is a token
   the service mints for the session: `tokens.issue("<user>-stream-<id>",
   user, ttl)`, so it is listed and revocable like any device. A personal host
   already has its own token.
4. The overlay (`gotg-killswitch`) beside it, unchanged.

Because the picker `execvp`s into the game, nothing about launching changes.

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
- Pairing stays with Moonlight: the PIN is entered on the host. The registry
  only says where to point Moonlight. It is not an auth path.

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

## Cluster host

- A Deployment pinned to the GPU node (nodeSelector + `/dev/dri` or the device
  plugin), `hostNetwork` for GameStream's UDP ports, image built by Nix and
  pushed the way `gotg-web` is.
- Wolf normally starts sessions through the Docker socket. On k8s that means
  either its process runner inside one privileged pod, or games-on-whales'
  Kubernetes work (wildlife). **The spike decides which.**
- Library in the image: a GOTG library flake (`templates/library`), with
  games built on first play and kept on a PVC, so the second person does not
  wait for it.

## Spike (this card)

One user, one host, end to end:

1. `nix build .#stream-session`: the session in "A session is…" as one
   launcher (compositor + danstick + picker), usable as a Wolf process app
   or a Sunshine app.
2. Run it under Sunshine on the owner's desktop, connect with Moonlight from
   the Deck, seat the Deck's pad, and launch a game.
3. The owner runs `gotg qa <id>` on that game in the session, and the verdict
   goes on the PR.

## Follow-up cards

1. Host registry (`/stream/hosts`) + `gotg stream host|hosts`.
2. Cluster host: Wolf on the GPU node, session tokens, a library PVC.
3. Session isolation e2e (`-k stream`).
4. Picker: "Stream to…" and showing who is connected.
5. Web UI: your hosts, with a `moonlight://` link per host.

## Open questions

- Which cluster node has the GPU, and is it shared with other work?
- Wolf on k8s: a process runner in one pod, or wildlife?
- Audio: is a PipeWire per session enough under Wolf? QA's audio router
  already reads a session by its pid.
- Is a personal host's desktop locked while it streams? Sunshine streams
  whatever is on screen.
