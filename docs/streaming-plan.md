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
- Every `/stream/*` route needs the caller's user to hold the `stream` grant
  (below), and answers 403 without it.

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
- **A personal host is the owner's own Sunshine**, paired by them and
  outside the server's reach. The grant governs what the server offers: the
  registry and cluster hosts.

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

1. Host registry (`/stream/hosts`) + `gotg stream host|hosts`, and the
   `stream` grant that gates it (`tokens.py`, `/admin/grants`,
   `gotg admin stream`, `whoami`).
2. Cluster host: Wolf on the GPU node, pairing through GOTG, per-session
   grant check and token, a library PVC.
3. Session isolation e2e (`-k stream`).
4. Picker: "Stream to…" and showing who is connected.
5. Web UI: your hosts, with a `moonlight://` link per host.

## Open questions

- Which cluster node has the GPU, and is it shared with other work?
- Wolf on k8s: a process runner in one pod, or wildlife?
- Wolf exposes pairing in its API (`/api/v1/pair/client`); confirm a
  pending pair can be completed, and a client removed, from outside.
- Audio: is a PipeWire per session enough under Wolf? QA's audio router
  already reads a session by its pid.
- Is a personal host's desktop locked while it streams? Sunshine streams
  whatever is on screen.
