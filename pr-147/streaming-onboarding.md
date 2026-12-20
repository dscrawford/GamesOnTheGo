# Streaming onboarding: from nothing to a game on your Deck

One path, in order. At the end you pick a game on a Deck, a phone or a
browser, and it streams from your desktop. Each step gives the command and
what it prints. The design behind it is in `docs/streaming-per-game.md`, the
host's internals in `docs/stream-personal-host.md`.

The output below comes from real runs of `gotg` against a real GOTG service.
Paths are shortened to `~`. The server is `gotg.example`. Claim codes and
tokens are redacted. On the desktop, the Nix build, systemd and Sunshine
were the test suite's stand-ins (`tests/client/stream.bats`). So the rows
that depend on the hardware (encoder, screen, paired, reach) are screenshots
from the owner's desktop, marked **[P*n*]** until they arrive.

| Who | Machine | Runs |
|---|---|---|
| admin | any machine with `GOTG_ADMIN_TOKEN` | steps 1 and 2 |
| you | desktop (the host) | steps 1, 3 and 4 |
| you | Deck, phone, browser (the clients) | steps 1, 4 and 5 |

## 1. One GOTG user for every device you own

Your desktop, Deck and phone must all sign in as the **same GOTG user**.
A host registers under the user of its token. `gotg stream hosts`, the
picker and the website list only that user's hosts. Saves are per user too.

Pick one user per person before you start. If you move a device to another
user later, an admin has to move its saves on the server. No command does
that yet.

The admin mints one invite per device, all with the same `--user`:

```console
$ gotg admin invite dscrawford-desktop --user dscrawford
one claim, 7 day(s), then it is gone:
https://gotg.example/claim/gotgi_<redacted>

they run: gotg login --claim <that url>
a claim that fails as already-used means someone else got there — revoke and re-invite
$ gotg admin invite dscrawford-deck --user dscrawford
one claim, 7 day(s), then it is gone:
https://gotg.example/claim/gotgi_<redacted>

they run: gotg login --claim <that url>
a claim that fails as already-used means someone else got there — revoke and re-invite
```

On the desktop, the host's token goes in a file of its own. The desktop's
`api.json` (saves, picker) stays as it is:

```console
$ GOTG_API_FILE=~/.config/gotg/stream-api.json gotg login --claim <claim url>
saved ~/.config/gotg/stream-api.json (mode 600) — you are dscrawford-desktop
Nix will fetch the catalog with ~/.config/gotg/netrc (netrc-file, in ~/.config/nix/nix.conf)
```

On the Deck:

```console
$ gotg login --claim <claim url>
saved ~/.config/gotg/api.json (mode 600) — you are dscrawford-deck
Nix will fetch the catalog with ~/.config/gotg/netrc (netrc-file, in ~/.config/nix/nix.conf)
```

The token name is `<user>-<device>`. Check the USER column, not the name:

```console
$ gotg admin tokens
NAME                 USER         TOKEN        CREATED               LAST USED             REVOKED
daniel-deck          daniel       gotg_…<redacted> 2026-12-20T13:33:52Z  2026-12-20T13:33:52Z  -
dscrawford-deck      dscrawford   gotg_…<redacted> 2026-12-20T13:33:53Z  2026-12-20T13:33:53Z  -
dscrawford-desktop   dscrawford   gotg_…<redacted> 2026-12-20T13:33:52Z  2026-12-20T13:33:53Z  -
```

**Symptom:** the Deck lists no machines, but the desktop is hosting.
**Cause:** the Deck signed in as `daniel`. The desktop registered as `dscrawford`.

```console
$ gotg stream hosts                 # on the Deck, as daniel (granted too)
no stream hosts; make this machine one with: gotg stream host
$ gotg stream hosts                 # on the Deck, signed in as dscrawford
desktop	sunshine	100.122.87.62:47989	yours	1 session	-	seen 1s ago
```

**Fix:** invite the device again under the right user and claim it on the device:

```console
gotg admin invite dscrawford-deck --user dscrawford
gotg login --claim <claim url>      # on the Deck
gotg admin revoke daniel-deck
```

## 2. The stream grant

Streaming is off for every user until an admin grants it:

```console
$ gotg admin stream grant dscrawford
dscrawford may stream
$ gotg admin stream list
USER                 SINCE
dscrawford           2026-12-20T13:33:54Z
```

**Symptom:** `gotg stream host` stops at once.

```console
$ gotg stream host --as ~/.config/gotg/stream-api.json --name desktop --address 100.122.87.62,192.168.0.59
warning: this account may not host streams (HTTP 403): dscrawford may not stream: the owner grants it with `gotg admin stream grant dscrawford`
```

**Symptom:** a client gets 403 listing hosts. The grant is checked on both
sides, so `daniel` gets this too:

```console
$ gotg stream hosts
warning: the GOTG service answered HTTP 403 listing stream hosts: daniel may not stream: the owner grants it with `gotg admin stream grant daniel`
```

**Fix:** `gotg admin stream grant <user>` for the user every device signs in as.

## 3. Make the desktop a host

```console
$ gotg stream host --as ~/.config/gotg/stream-api.json --name desktop --address 100.122.87.62,192.168.0.59
building stream-backend from ~/.config/gotg/library
building gotg-stream-bridge from ~/.config/gotg/library
desktop is streaming with sunshine at 100.122.87.62:47989
pair a client: choose desktop in Moonlight, then run: gotg stream pair <the PIN it shows>
while a client is connected, this desktop's sound plays there, not here
```

`--address` lists the addresses the host can be reached on, in order:

- **The first one is the only address Moonlight clients get.** The registry
  keeps one address per host (PR #143, "a host registers all its addresses",
  changes that). If any device streams from outside your LAN, put the
  tailnet IP (`tailscale ip -4`) first.
- **Browsers get every address**, through the bridge. The `offers` row in
  `status` shows them.

`--as` names the token the host registers as. If the desktop's own
`api.json` is already your streaming user, use `--as default`.
`--name` is optional. It defaults to the machine's hostname. A re-run keeps
every setting you leave out.

Check it with `gotg stream status`. The rows that come from the service:

```console
$ gotg stream status | grep -E '^(owner|offers|registry)'
owner      dscrawford (~/.config/gotg/stream-api.json)
offers     100.122.87.62, 192.168.0.59 (as --address gave)
registry   listed, seen 1s ago
```

> **[P1] `gotg stream status` on the desktop, full output.** Read these rows:
> `backend active`, `encoder` (nvenc or vaapi, not software), `screen
> HEADLESS-N` (a headless output, never a monitor), `paired`, `offers` (the
> tailnet and LAN IPs), `reach reachable`, `registry listed`.

Every other client of this user now sees the host:

```console
$ gotg stream hosts                 # on the Deck
desktop	sunshine	100.122.87.62:47989	yours	1 session	-	seen 1s ago
```

## 4. Pair a Moonlight client

**The Deck's picker pairs by itself.** The first time you stream to a host,
the picker sends a PIN to the host through the GOTG service, and the host
enters it. You type nothing. The client logs `pairing this Moonlight with
desktop through the GOTG service`, then `paired with desktop`.

**Any other Moonlight** (a phone's Moonlight app, a TV): add the host by its
tailnet or LAN IP, pick it, and Moonlight shows a PIN.

> **[P2] Moonlight on a phone showing the PIN for `desktop`.**

Enter that PIN on the desktop:

```console
$ gotg stream pair 1234
pixel-phone is paired with this host
```

Run with nobody waiting, or with two clients waiting:

```console
$ gotg stream pair 1234
error: no Moonlight client is waiting to pair; choose this host in Moonlight first, then run this with the PIN it shows
$ gotg stream pair 1234
error: 2 clients are waiting to pair: pixel-phone, steamdeck; say which with --client <name>
```

For two clients waiting, add `--client <name>` to say which one.

## 5. Stream a game

### From the Deck's picker

Game, then mod, then **Stream**, then the host.

> **[P3] Deck picker: a game's menu, with the `Mods:` row and `Stream`.**

> **[P4] Deck picker: the Stream chooser, `desktop · ready`.** Other states:
> `busy: <game>`, `installs first`, `does not run <platform>`, `older GOTG`.

> **[P5] Deck: the game streaming from the desktop.**

Close the stream and the game ends on the desktop, with its saves pushed
(`docs/stream-leaving.md`).

### From the website

On `dcraw.net/games`, open a game. Choose a build in **Mods:**, then
**⇶ Stream** and the host. **+ Install on desktop** installs that build on
the desktop without streaming it.

> **[P6] Website game page: `Mods:`, `⇶ Stream` and `+ Install on desktop`.**

> **[P7] Website chooser: `Stream <game> from…` with `desktop`.**

### From a phone, over Tailscale

Install Tailscale on the phone and sign in to the same tailnet as the
desktop. Then use either one:

- the website, as above. The browser reaches the bridge at the tailnet
  address the `offers` row lists.
- the Moonlight app: add the desktop's tailnet IP, pair (step 4), and
  pick **GOTG**.

> **[P8] The website stream playing on a phone, over the tailnet.**

## Troubleshooting

| Symptom | Fix |
|---|---|
| `gotg stream hosts` on a client: `no stream hosts`, while the desktop hosts | Wrong user. Compare the USER column in `gotg admin tokens` with the `owner` row of `gotg stream status`. Re-invite the device under that user (step 1). |
| `status`: `registry   not listed: refused (HTTP 403) … may not stream` | No grant: `gotg admin stream grant <user>` (step 2), then `systemctl --user restart gotg-stream-heartbeat`. |
| `status`: `registry   not listed (the last beat was accepted)` | The heartbeat stopped. The host drops off the list 3 minutes after its last beat. `systemctl --user status gotg-stream-heartbeat`, then `systemctl --user restart gotg-stream-heartbeat`. |
| Browser: `The connection to desktop failed: UDP 48110-48119 has to be open on it, and this device must be on the home network or the tailnet.` | The browser is on neither network. Put the device on Tailscale. On the LAN, open UDP 48110-48119 on the desktop's firewall. |
| `status`: `reach      not reachable: … is TCP 48100 open in its firewall?` | The service can't reach the bridge. Open TCP 48100 to the service and UDP 48110-48119 to browsers (the row below it says so). |
| Moonlight from outside the LAN tries `192.168.x.x` and times out | Address order. Moonlight gets only the first `--address`. Run `gotg stream host --address <tailnet-ip>,<lan-ip>`. |
| Black flicker on NVIDIA + sway with Vulkan games | Needs a Sunshine patch (the dmabuf fence). In progress on branch `fix/sunshine-dmabuf-fence`. Until it lands, no workaround. |
| Deck back buttons (L4, L5, R4, R5) can't be bound | danstick has no controls for them yet: danstick#9. |
| A binding made on the Deck isn't there in the stream | Bindings and seats don't follow you across devices yet: GOTG #144. |

The address-order row, before and after. What a client is given:

```console
$ gotg stream host --address 192.168.0.59,100.122.87.62
building stream-backend from ~/.config/gotg/library
building gotg-stream-bridge from ~/.config/gotg/library
desktop is streaming with sunshine at 192.168.0.59:47989
pair a client: choose desktop in Moonlight, then run: gotg stream pair <the PIN it shows>
while a client is connected, this desktop's sound plays there, not here
$ gotg stream hosts
desktop	sunshine	192.168.0.59:47989	yours	1 session	-	seen 1s ago
$ gotg stream host --address 100.122.87.62,192.168.0.59
building stream-backend from ~/.config/gotg/library
building gotg-stream-bridge from ~/.config/gotg/library
desktop is streaming with sunshine at 100.122.87.62:47989
pair a client: choose desktop in Moonlight, then run: gotg stream pair <the PIN it shows>
while a client is connected, this desktop's sound plays there, not here
$ gotg stream hosts
desktop	sunshine	100.122.87.62:47989	yours	1 session	-	seen 1s ago
```

The two registry rows, as `status` prints them:

```console
$ gotg stream status | grep -E '^registry'
registry   not listed (the last beat was accepted)
$ gotg stream hosts
no stream hosts; make this machine one with: gotg stream host
$ gotg admin stream revoke dscrawford
dscrawford no longer streams; their stream sessions are ended
$ gotg stream beat
warning: this account may not host streams (HTTP 403): dscrawford may not stream: the owner grants it with `gotg admin stream grant dscrawford`
$ gotg stream status | grep -E '^registry'
registry   not listed: refused (HTTP 403) dscrawford may not stream: the owner grants it with `gotg admin stream grant dscrawford`
```

## Reference

```console
$ gotg stream help
usage: gotg stream <command>

  hosts [--json] [--game <platform>/<id> [--variant <v>]]
                              the hosts this account can stream from; with
                              --game, whether each can run it now (JSON v2),
                              its installed meaning that variant's build;
                              this machine's own host is marked "self"
  host [--backend sunshine|wolf] [--name <n>] [--address <a>[,<b>…]] [--port <p>]
       [--gpu <g>] [--capacity <c>] [--encoder nvidia|default]
       [--keep-awake|--no-keep-awake] [--end-after <seconds>|never]
       [--as <api file>|default]
                              make this machine one: build the backend from the
                              library, give it GOTG's app, and run it and the
                              heartbeat with the desktop session from now on,
                              and Sunshine's browser bridge, paired by itself;
                              a session nobody watches ends after --end-after
                              (default 30 s; 0 at once, never to keep it);
                              run again, it keeps every setting not given;
                              --as registers it as the user of another
                              credential (GOTG_API_FILE=<f> gotg login makes one);
                              --address 192.168.0.59,100.122.87.62 registers the
                              first and offers browsers all (LAN and tailnet);
                              without --address, browsers are offered the
                              default route's address and the tailnet's, if any
  pair <pin> [--client <name>]
                              pair the Moonlight client showing that PIN
  status                      backend, encoder, screen, paired clients, the app, the browser
                              bridge and whether the service reaches it, registry
  end                         end the running session: its game stopped and saves pushed
  stop                        undo `host`: units, GOTG's Sunshine, the registry entry
  beat [--loop]               post this host once (or every 60 s); what the unit runs
  run                         start GOTG's Sunshine on this session's display; what the unit runs
  request <host> <platform>/<id> [variant] [--version <v>] [--install] [--follow]
                              ask <host> for one game; then start "GOTG game"
                              on it from Moonlight within 60 s; --install has
                              <host> install it instead
  request --state <id>        one request's record, as JSON
  game                        what Sunshine runs as "GOTG game": the requested
                              game in gamescope on this host's own display
  picker                      what Sunshine runs as "GOTG": the picker, the same way
  inbox [--wait <s>]          pair the PINs and start the installs sent here, once
  prep [--game] | undo        what Sunshine runs as an app starts and ends

  client                      build GOTG's Moonlight from the library
  play <host> <platform>/<id> [variant] [--version <v>] [--resolution WxH] [--fps <n>]
                              stream one game from <host>: saves pushed, paired
                              through the service if need be, Moonlight until the
                              game ends, saves pulled. The last line is a sentence;
                              the status: 0 played, 3 service unreachable, 4 no
                              such host on, 5 host cannot run it, 6 busy or locked,
                              7 saves not pushed, 8 not paired, 9 refused, 10 never
                              started, 11 Moonlight failed, 12 saves not pulled
```

```console
$ gotg admin help
usage: gotg admin <command> [args]

  invite <name> [--ttl <days>] [--user <user>]
                                mint a single-use claim link for a person and
                                device — "alice-deck" — valid 7 days. The user
                                (default: the part before the first hyphen) is
                                whose saves the token reads and writes; every
                                device of one user shares them.
  tokens                        every token: name, display, last use
  revoke <name>                 end one token now, and cancel any invite
                                still outstanding for it; the person re-claims
  stream grant <user>           let a user stream: register hosts, mint
                                session tokens, see the cluster's hosts.
                                Off for everybody until granted
  stream revoke <user>          take it back, and end their stream sessions
  stream list                   who may stream, since when
  import [--follow] [--timeout <seconds>] [--match <regex>]
                                run the importer now instead of waiting for
                                Sunday: a one-off Job cloned from the CronJob,
                                same image, same mounts. Needs kubectl and the
                                cluster, not the admin token. Prints what the
                                run flagged and its summary line.
                                --match indexes only the sources whose name
                                the pattern is found in (case-insensitive),
                                and skips the sweep: seconds, not twenty minutes
  art warm [--rate <n>] [--limit <n>] [--platform <p>] [--retry-misses] [--refresh]
           [--retry-misses-after <days>]
                                resolve tile pictures for the whole catalog
                                and store them in the service, so no client
                                ever asks SteamGridDB again. Slow on purpose
                                (default 0.5 games/second) and resumable: a
                                second run only looks at what is still unknown.
                                --retry-misses asks again about every recorded
                                miss; misses older than --retry-misses-after
                                <days> (default 30) are asked again anyway,
                                after the games nobody has asked about yet.
                                Needs GOTG_INDEX_TOKEN
  art status                    per platform: games, pictures, recorded misses,
                                and games never looked at
  art search <title> [--assets N] [--limit N]
                                what SteamGridDB has under that name, through
                                the service's proxy — the first half of fixing
                                a tile that came out wrong
  art set <platform>/<id> <file|url>
                                this picture is the one, for everybody
  art miss <platform>/<id>      record that nobody has art for it
  art show <platform>/<id> [--out <file>]
                                what the cache holds for it, and which kind of
                                nothing when it holds none
  art forget <platform>/<id>    drop it, so the next warm looks again
  scan [--since <when>] [--all] [--json]
                                what the library has gained since you last ran
                                this (+), and which games the bytes have gone
                                from under (-). <when> is 7d, 12h, 2w or a full
                                2026-08-01T00:00:00Z; --all counts the whole
                                catalog as new. Neither moves the mark, so a
                                plain run still reports everything since the
                                last one.

  logs                          players' session logs: user, sessions, MiB
  logs <user>                   that user's sessions: id, MiB, device
  logs get <user> <session-id> [dir]
                                download and unpack one (default ./<session-id>/)
  logs rm <user> <session-id>   delete one

The admin token comes from GOTG_ADMIN_TOKEN:
  export GOTG_ADMIN_TOKEN="$(kubectl get secret gotg-api -o jsonpath='{.data.admin-token}' | base64 -d)"

A service can keep administration on a listener of its own, off the public
url: GOTG_ADMIN_URL, or `admin_url` in api.json, names it. The same address
in a browser is a page that does all of the above.
```

```console
$ gotg login --help
usage: gotg login [--claim <url>] [--server <url>]    — save the server URL and token (a claim url is a single-use invite; --server skips the url question), stored mode 600
```
