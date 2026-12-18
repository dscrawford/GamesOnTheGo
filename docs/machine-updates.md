# Updating your other machines

Updating GOTG on one machine offers the same update to your other machines,
one by one ("Update deck too?"). The GOTG service carries the request. No
machine connects to another.

## Pieces

**Service (`src/gotg/machines.py`, `routes_machines.py`).** It uses SQLite, the
same way `hosts.py` does. There is one row per device, keyed by the token's
user and *name* (`daniel-deck`). The token sets the row; the request body
never does.

    POST /machines/me        {rev, current, busy, managed}   report: what this machine runs
    GET  /machines           this user's machines: rev, last_seen, busy, wanted, outcome
    POST /machines/<name>/update                             ask a machine of this user to update
    POST /machines/me/outcome  {state, rev?, reason?}        what happened to the request

- A request is only a flag (`wanted_at`, `wanted_by`). It holds no revision, URL or
  command. The target runs its own `gotg update self`, which moves its library to
  the head of that library's own `gotg` input. A stolen token can make a machine
  update, and that is all it can make it do. Tests cover this: a body with
  extra fields gets a 400, and nothing in the stored request comes from a body.
- A device can only ask devices of its own user. Another user's device gets a 404
  (not a 403), so a caller can't learn which device names exist.
- `managed: true` marks a machine that reports but must not be asked, such as
  the cluster's stream pod (its GOTG is its image). It is listed and never
  offered, and asking it gets a 409.
- `/admin` lists every machine, next to the stream hosts.
- `GET /machines` is where "which revision is each of my machines on" can be
  read, for example by the stream redesign card. `/stream/hosts` is unchanged.

**Client (`src/client/lib/machines.sh`, `gotg machines …`).** Every external tool
can be replaced through an env var.

    gotg machines               list: name, rev, behind?, waiting/updated/failed
    gotg machines ask <name>    request an update
    gotg machines sync          report, then act on a request if one is waiting

`sync` runs from a `systemd --user` timer (`gotg-machines.timer`, every 5 min,
plus `OnStartupSec`, so a Deck that wakes answers right away). It also runs
from the picker's existing update check. When a request is waiting:

- If a game is running, it reports `waiting: in a game`. The launcher holds
  `locks/playing` (flock, taken just before the exec in `killswitch_start`, so
  the game inherits it). `sync` tests the lock with `flock -n`.
- If this machine is hosting a stream (`gotg-stream-session --list` is not empty),
  it reports `waiting: hosting a stream`.
- Otherwise it runs `gotg update self` and reports `updated <rev>` or
  `failed: <last line>`.

After a successful `gotg update self` in a terminal, the client lists the
user's other machines whose rev differs from the new one and asks
`Update <name> too? [y/N]` for each. `--all-machines` and the config key
`update_others: always` ask none and request every one. `never` turns the
prompt off.

**Picker (`gotg_ui/machines.py`, pure).** A frozen `Machines` model is
built from `gotg machines --json`. Each machine is `behind | asked | waiting
(why) | updated (rev) | failed (why) | current | managed`. After an update
restarts the picker, it shows the prompt one machine at a time (A: yes,
B: no, Y: all). Drawing lives in `draw_screens.py` and is not unit-tested.

## Turning it on, once per machine

- Service: roll out the proxy and web images (`proxy-image`, `web-image`) from the
  same commit. The importer is not touched.
- Each machine: `nix run gotg#update`, then `gotg machines enable` (installs
  and starts the timer). A machine that never ran it is never asked. It only
  shows up once it has reported.
- Stream pod: report with `managed: true` from its existing heartbeat
  container. This is optional: until it does, it is not listed.
