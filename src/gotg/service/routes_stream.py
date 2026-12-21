"""`/stream/hosts` and `/stream/requests`: the registry and per-game requests
(docs/streaming-plan.md; v2 and requests in docs/streaming-per-game.md §2-§4).

    POST   /stream/hosts                    the 60 s heartbeat: {name, backend, address, addresses?,
                                            port, gpu, capacity, gate?} and v2's {platforms, games_hash, protocol, busy}
    GET    /stream/hosts[?version=2][&game=<platform>/<id>[&variant=<v>]]
                                            the caller's own hosts, then the shared (cluster) ones;
                                            with game, each says {installed, runnable, variant,
                                            installed_variants}: installed is that one build's
    DELETE /stream/hosts/<name>             the caller's own host, gone now rather than in three beats
    PUT    /stream/hosts/<name>/games       {games: [...]}, the host's builds: <platform>/<id> for
                                            the plain game, <platform>/<id>.<variant> for a mod
    GET    /stream/hosts/<name>/inbox[?wait=s]   PINs and installs for the host, long-polled
    POST   /stream/hosts/<name>/pair        {pin, client}, a PIN for the host to enter
    POST   /stream/requests                 {host, game, variant?, version?, client, install?}
    POST   /stream/requests/claim           {host}, the oldest live request for it, claimed
    GET    /stream/requests/<id>            how it is going
    POST   /stream/requests/<id>            {state, reason?}, as it goes; or {hold: s}: a client
                                            reconnecting asks its host to keep the game s seconds (<= 30)

The owner is the token's user, never the body's: nobody can register, see or ask
another person's machine. A user acts here only with the owner's `stream`
grant (`gotg admin stream grant <user>`); the cluster's `stream` token is
not a user and needs none. These are the contract the picker, the client, the hosts
and the web UI read; change them only on purpose. A bare GET answers v1 exactly,
because the picker that shipped refuses any other version. `addresses` (every
address a host answers on, `address` first) is in every record: added keys pass it.
"""

from __future__ import annotations

import json
from urllib.parse import parse_qs

from ..hosts import (
    HEARTBEAT,
    NAME_RE,
    SHARED_OWNER,
    allow_networks,
    parse_game,
    parse_games,
    parse_host,
    parse_variant,
    runs,
)
from ..stream_requests import APP, ID_RE, INBOX_WAIT, MAX_HOLD, MAX_REASON, PIN_RE, STATES, TooMany, text

WIRE_VERSION = 1
WIRE_VERSION_2 = 2


class StreamRoutes:
    def _stream_owner(self, principal: str) -> str | None:
        """Whose hosts these are, or None once the refusal has been sent."""
        if principal == "stream":
            return SHARED_OWNER
        if principal in ("indexer", "library", "admin"):
            self._problem(403, "this token does not stream")
            return None
        if principal != "legacy" and self.token_store is None:
            # Without the store a device name's user would be a guess, and a
            # wrong guess files one person's host under another.
            self._problem(503, "this deployment cannot tell whose host this is")
            return None
        user = self._saves_user(principal)
        return user if self._granted_stream(user) else None

    def _granted_stream(self, user: str) -> bool:
        """Whether `user` holds the stream grant; when not, the refusal has been sent."""
        if self.token_store is None:
            self._problem(503, "this deployment holds no grants, so it streams for nobody")
            return False
        if not self.token_store.has_grant(user, "stream"):
            self._problem(403, f"{user} may not stream: the owner grants it with `gotg admin stream grant {user}`")
            return False
        return True

    def _stream(self, rest: str, body: bytes | None, principal: str) -> None:
        if self.hosts is None:
            self._problem(503, "this service holds no stream hosts store")
            return
        path, _, query = rest.partition("?")
        segments = [s for s in path.split("/") if s]
        if not segments or segments[0] not in ("hosts", "requests") or len(segments) > 3:
            self._problem(404, "nothing lives at /stream but hosts, requests, sessions and play")
            return
        owner = self._stream_owner(principal)
        if owner is None:
            return
        if segments[0] == "requests":
            self._stream_requests(owner, segments[1:], body)
        elif len(segments) == 3:
            self._stream_host_item(owner, segments[1], segments[2], body, parse_qs(query))
        elif len(segments) == 2:
            self._stream_delete(owner, segments[1])
        elif self.command in ("GET", "HEAD"):
            self._stream_list(owner, parse_qs(query))
        elif self.command == "POST":
            self._stream_beat(owner, body)
        else:
            self._problem(405, "/stream/hosts answers GET and POST")

    def _stream_list(self, owner: str, query: dict) -> None:
        game = query.get("game", [None])[-1]
        variant = query.get("variant", [""])[-1]
        try:
            if game is not None:
                parse_game(game)
            elif variant:
                raise ValueError("a variant is asked about with its game")
            variant = parse_variant(variant)
        except ValueError as error:
            self._problem(400, str(error))
            return
        v2 = game is not None or query.get("version", [""])[-1] == str(WIRE_VERSION_2)
        self._json(
            200,
            {
                "version": WIRE_VERSION_2 if v2 else WIRE_VERSION,
                "heartbeat": HEARTBEAT,
                "hosts": self.hosts.visible(owner, v2=v2, game=game, variant=variant),
            },
        )

    def _stream_beat(self, owner: str, body: bytes | None) -> None:
        try:
            asked = json.loads(body or b"null")
            host = parse_host(asked, allow_networks(self.config.stream_allow_networks))
        except ValueError as error:
            # json's own ValueError says where the syntax broke; ours says which field.
            self._problem(400, str(error))
            return
        # A host that sends v2's protocol reads v2's answer; a v1 host's stays as it was.
        self._json(200, self.hosts.beat(owner, host, v2="protocol" in asked))

    def _stream_delete(self, owner: str, name: str) -> None:
        if self.command != "DELETE":
            self._problem(405, "a host is removed with DELETE")
            return
        if not NAME_RE.match(name):
            self._problem(400, "not a host name")
            return
        if self.hosts.delete(owner, name):
            self._json(200, {"deleted": name})
        else:
            self._problem(404, f"no host of yours named {name!r}")

    def _stream_host_item(self, owner: str, name: str, item: str, body: bytes | None, query: dict) -> None:
        allowed = {"games": "PUT", "inbox": "GET", "pair": "POST"}
        if item not in allowed:
            self._problem(404, "a host has games, an inbox and pair")
            return
        if self.command != allowed[item]:
            self._problem(405, f"/stream/hosts/<name>/{item} answers {allowed[item]}")
            return
        if not NAME_RE.match(name):
            self._problem(400, "not a host name")
            return
        if item == "games":
            self._stream_games(owner, name, body)
        elif item == "inbox":
            self._stream_inbox(owner, name, query)
        else:
            self._stream_pair(owner, name, body)

    def _stream_games(self, owner: str, name: str, body: bytes | None) -> None:
        try:
            games = parse_games(json.loads(body or b"null"))
        except ValueError as error:
            self._problem(400, str(error))
            return
        digest = self.hosts.put_games(owner, name, games)
        if digest is None:
            # Not before its first beat: games are kept only while the host lives.
            self._problem(404, f"no live host of yours named {name!r}")
            return
        self._json(200, {"name": name, "games": len(games), "games_hash": digest})

    def _stream_inbox(self, owner: str, name: str, query: dict) -> None:
        try:
            wait = float(query.get("wait", [INBOX_WAIT])[-1])
        except ValueError:
            wait = -1.0
        if not 0 <= wait <= INBOX_WAIT:
            self._problem(400, f"wait is seconds from 0 to {INBOX_WAIT}")
            return
        self._json(200, self.hosts.requests.inbox(name, wait, **self._as_host(owner)))

    def _stream_pair(self, owner: str, name: str, body: bytes | None) -> None:
        if owner == SHARED_OWNER:
            self._problem(403, "the cluster's token pairs nobody: a person's device does")
            return
        try:
            asked = json.loads(body or b"null")
            if not isinstance(asked, dict) or not isinstance(asked.get("pin"), str) or not PIN_RE.match(asked["pin"]):
                raise ValueError('the body is {"pin": "<4 digits>", "client": "<this device>"}')
            client = text(asked.get("client"), "client", required=True)
        except ValueError as error:
            self._problem(400, str(error))
            return
        host = self.hosts.find(owner, name)
        if host is None:
            self._problem(404, f"no live host of yours named {name!r}")
            return
        try:
            expires_at = self.hosts.requests.pair(owner, host["owner"], name, asked["pin"], client)
        except TooMany:
            self._problem(429, f"{owner} has PINs waiting already; let them lapse first")
            return
        self._json(200, {"host": name, "expires_at": expires_at})

    def _as_host(self, owner: str) -> dict:
        """How a host's own token finds its items: its user's, or every shared host's."""
        return {"host_owner": SHARED_OWNER} if owner == SHARED_OWNER else {"user": owner}

    def _stream_requests(self, owner: str, segments: list[str], body: bytes | None) -> None:
        if not segments:
            if self.command != "POST":
                self._problem(405, "/stream/requests answers POST")
            else:
                self._stream_request_create(owner, body)
        elif segments == ["claim"]:
            if self.command != "POST":
                self._problem(405, "/stream/requests/claim answers POST")
            else:
                self._stream_request_claim(owner, body)
        elif len(segments) == 1 and ID_RE.match(segments[0]):
            self._stream_request_one(owner, segments[0], body)
        else:
            self._problem(404, "no such stream request route")

    def _stream_request_create(self, owner: str, body: bytes | None) -> None:
        if owner == SHARED_OWNER:
            self._problem(403, "the cluster's token asks for no games: a person's device does")
            return
        try:
            asked = json.loads(body or b"null")
            if not isinstance(asked, dict):
                raise ValueError('the body is {"host": ..., "game": "<platform>/<id>", "client": ...}')
            name = asked.get("host")
            if not isinstance(name, str) or not NAME_RE.match(name):
                raise ValueError("host is a host name")
            game = parse_game(asked.get("game"))
            install = asked.get("install", False)
            if not isinstance(install, bool):
                raise ValueError("install is true or false")
            fields = {
                "client": text(asked.get("client"), "client", required=True),
                "variant": parse_variant(asked.get("variant")) or None,
                "version": text(asked.get("version"), "version"),
            }
        except ValueError as error:
            self._problem(400, str(error))
            return
        host = self.hosts.find(owner, name)
        if host is None:
            self._problem(404, f"no live host of yours named {name!r}")
            return
        if not runs(host, game):
            why = "takes no per-game requests" if host["protocol"] < 1 else f"does not run {game.partition('/')[0]}"
            self._problem(409, f"{name} {why}")
            return
        if host["busy"] and not install:
            self._problem(409, f"{name} is busy: {host['busy']}")
            return
        try:
            record = self.hosts.requests.create(owner, host["owner"], name, game, install=install, **fields)
        except TooMany:
            self._problem(429, f"{owner} has requests waiting already; let them lapse first")
            return
        self._json(200, {**record, "app": APP})

    def _stream_request_claim(self, owner: str, body: bytes | None) -> None:
        try:
            asked = json.loads(body or b"null")
            name = asked.get("host") if isinstance(asked, dict) else None
            if not isinstance(name, str) or not NAME_RE.match(name):
                raise ValueError('the body is {"host": "<this host\'s name>"}')
        except ValueError as error:
            self._problem(400, str(error))
            return
        record = self.hosts.requests.claim(name, **self._as_host(owner))
        if record is None:
            self._problem(404, f"no request waits for {name}")
            return
        self._json(200, record)

    def _stream_request_one(self, owner: str, request_id: str, body: bytes | None) -> None:
        found = self.hosts.requests.get(request_id)
        # Somebody else's request is the same 404 as none.
        if found is None or not (found[0]["user"] == owner or (owner == SHARED_OWNER and found[1] == SHARED_OWNER)):
            self._problem(404, f"no request of yours with id {request_id}")
            return
        if self.command in ("GET", "HEAD"):
            self._json(200, found[0])
            return
        if self.command != "POST":
            self._problem(405, "a request answers GET, and POST of its state")
            return
        try:
            asked = json.loads(body or b"null")
        except ValueError as error:
            self._problem(400, str(error))
            return
        if isinstance(asked, dict) and "hold" in asked and "state" not in asked:
            self._stream_request_hold(request_id, asked["hold"])
            return
        try:
            state = asked.get("state") if isinstance(asked, dict) else None
            if state not in STATES:
                raise ValueError(f'the body is {{"state": one of {", ".join(STATES)}, "reason": "..."}}')
            reason = text(asked.get("reason") or None, "reason", MAX_REASON) or ""
        except ValueError as error:
            self._problem(400, str(error))
            return
        try:
            self._json(200, self.hosts.requests.advance(request_id, state, reason))
        except LookupError:
            self._problem(404, f"no request of yours with id {request_id}")
        except ValueError as error:
            self._problem(409, str(error))

    def _stream_request_hold(self, request_id: str, seconds: object) -> None:
        if isinstance(seconds, bool) or not isinstance(seconds, int) or not 0 <= seconds <= MAX_HOLD:
            self._problem(400, f"hold is whole seconds, 0 to {MAX_HOLD}")
            return
        try:
            self._json(200, self.hosts.requests.hold(request_id, seconds))
        except LookupError:
            self._problem(404, f"no request of yours with id {request_id}")
        except ValueError as error:
            self._problem(409, str(error))
