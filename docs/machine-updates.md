# Updating your other machines

After GOTG updates on one of your machines, you are asked about each of your
other machines that is behind: "Update deck too?". Nothing connects from one
machine to another. The GOTG service passes the request along, the same way it
already handles saves and stream hosts.

## What each machine does

- **Reports.** `gotg machines sync` posts `{rev, current, busy}` to
  `POST /machines/me`:
  - `rev`: the library's locked `gotg` revision.
  - `current`: whether the client and picker roots match the lock.
  - `busy`: `game` or `stream` while it is in use.

  A `systemd --user` timer (`gotg machines enable`) runs it 1 minute after
  start and every 5 minutes after that. A picker that opens also runs it once.
  A Deck that was asleep answers within 5 minutes of waking, or as soon as its
  picker opens.
- **Updates when asked.** If the report's answer says `wanted`, the machine runs
  its own `gotg update self`, then posts `updated <rev>` or `failed: <last
  line>` to `/machines/me/outcome`. It never updates during a game: the
  launcher holds `locks/playing` (a shared flock taken just before the exec,
  which the emulator inherits). It never updates while hosting a stream
  either (`gotg-stream-session --list` is not empty). In both cases it posts
  `waiting: in a game` or `waiting: hosting a stream` and tries again on the
  next tick.
- **Asks.** After `gotg update self` or `gotg update` in a terminal, it asks
  `Update <machine> too? [y/N]` for each of your machines that has a pin on
  another revision. `--all-machines`, or `"update_others": "always"` in
  `config.json`, asks all of them with no prompt. `"never"` turns the prompt
  off. The picker that restarts after **Update GOTG** shows the same question
  (A yes, B no, Y all). After that it keeps the list on screen, refreshed
  every 5 s, until B.

`gotg machines` lists your machines with each one's revision and state:
current, behind, asked, waiting: …, updated to …, failed: …, or moves with
its image. A machine you have asked that has not reported for 15 minutes shows
`asked; waiting: asleep`.

## The request carries only "update"

An ask (`POST /machines/<name>/update`) has no body; a body gets a 400. The
service stores who asked and when, and nothing else. The machine that was
asked runs its own `gotg update self`, which moves its library to the head of
that library's own `gotg` input. A stolen token can therefore make your
machines update to the GOTG they already follow. It cannot make them build
anything else. `tests/service/test_machines.py` tests this.

A machine is identified by its token's name (`daniel-deck`) under its token's
user, never by a name in the body. A device can ask only machines of its own
user. Another user's machine answers 404, the same as a name that doesn't
exist.

## The cluster's stream pod

The stream pod is listed but never offered an update. Its GOTG moves with its
image. Its heartbeat already posts to `/stream/hosts` with the `stream` token.
When that post comes back `shared`, the client also reports the pod under
`/machines/me` with the host's name. The service marks any machine the
`stream` token reports as `managed`, shows it to every user, and refuses an
ask for it. `/stream/hosts` is unchanged.

## For other features

`GET /machines` (or `gotg machines --json`) says which revision each of a
user's machines runs and when each last reported. A stream that needs host and
client on the same revision can read it from there.

## Rollout

- **Service:** set `GOTG_MACHINES_DB` (e.g. `/data/state/machines.db`, next to
  `GOTG_HOSTS_DB`) on the deployment. Then roll out `proxy-image` and
  `web-image` built from the same commit. The importer is unchanged. Without
  the variable, `/machines` answers 503 and nothing else changes.
- **Each of your machines, once:** `nix run gotg#update`, then
  `gotg machines enable`. A machine is offered updates only after it has
  reported, so one that never ran `enable` is never asked.
- **Stream pod:** nothing to run. It reports itself once its image includes
  this change.
