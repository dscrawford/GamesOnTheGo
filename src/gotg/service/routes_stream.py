"""`/stream/hosts`: where a user's Moonlight can point (docs/streaming-plan.md).

    POST   /stream/hosts           {name, backend, address, port, gpu, capacity}   the 60 s heartbeat
    GET    /stream/hosts           the caller's own hosts, then the shared (cluster) ones
    DELETE /stream/hosts/<name>    the caller's own host, gone now rather than in three beats

The owner is the token's user, never the body's: nobody can register or see
another person's machine. A user acts here only with the owner's `stream`
grant (`gotg admin stream grant <user>`); the cluster's `stream` token is
not a user and needs none. The wire format is the contract the picker and the
web UI read; change it only on purpose.
"""

from __future__ import annotations

import json

from ..hosts import HEARTBEAT, NAME_RE, SHARED_OWNER, parse_host

WIRE_VERSION = 1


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
        path = rest.partition("?")[0]
        segments = [s for s in path.split("/") if s]
        if not segments or segments[0] != "hosts" or len(segments) > 2:
            self._problem(404, "nothing lives at /stream but hosts")
            return
        owner = self._stream_owner(principal)
        if owner is None:
            return
        if len(segments) == 2:
            self._stream_delete(owner, segments[1])
        elif self.command in ("GET", "HEAD"):
            self._json(200, {"version": WIRE_VERSION, "heartbeat": HEARTBEAT, "hosts": self.hosts.visible(owner)})
        elif self.command == "POST":
            self._stream_beat(owner, body)
        else:
            self._problem(405, "/stream/hosts answers GET and POST")

    def _stream_beat(self, owner: str, body: bytes | None) -> None:
        try:
            host = parse_host(json.loads(body or b"null"))
        except ValueError as error:
            # json's own ValueError says where the syntax broke; ours says which field.
            self._problem(400, str(error))
            return
        self._json(200, self.hosts.beat(owner, host))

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
