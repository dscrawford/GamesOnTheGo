"""`/stream/sessions`: a streamed session's own token (docs/streaming-plan.md).

    GET    /stream/sessions          the caller's user's live session tokens, by name
    POST   /stream/sessions          mint `<user>-stream-<id>` for the caller's user
    DELETE /stream/sessions/<name>   revoke one of the caller's session tokens

A cluster host holds one user's token and asks for a fresh one per Moonlight
session, so each session is listed and revocable like any device. The user is
the caller's, never the body's: a host can only mint for the person it is.
"""

from __future__ import annotations

from ..tokens import NAME_RE, TooManySessions, is_stream_session

# Each has no user to mint for, or must not grow one.
REFUSED = ("indexer", "library", "admin", "stream", "legacy")


class StreamSessionRoutes:
    def _stream_sessions(self, rest: str, principal: str) -> None:
        segments = [s for s in rest.partition("?")[0].split("/") if s]
        if self.token_store is None:
            self._problem(503, "this service holds no token store")
            return
        if principal in REFUSED or is_stream_session(principal):
            # A session token minting more would outlive the revocation of its own.
            self._problem(403, "this token does not start stream sessions")
            return
        user = self.token_store.user_for(principal)
        if user is None:
            self._problem(403, "this token belongs to nobody the store knows")
            return
        if not self._granted_stream(user):
            return
        if len(segments) == 1 and self.command in ("GET", "HEAD"):
            self._json(200, {"sessions": self.token_store.stream_sessions(user)})
        elif len(segments) == 1 and self.command == "POST":
            self._stream_session_mint(user)
        elif len(segments) == 2 and self.command == "DELETE":
            self._stream_session_revoke(user, segments[1])
        elif len(segments) in (1, 2):
            self._problem(405, "/stream/sessions answers GET and POST, and DELETE on a name")
        else:
            self._problem(404, "no such stream session route")

    def _stream_session_mint(self, user: str) -> None:
        try:
            name, token = self.token_store.issue_stream_session(user)
        except TooManySessions:
            self._problem(429, f"{user} holds the most live stream sessions allowed; end one first")
            return
        except ValueError as error:
            self._problem(403, str(error))
            return
        self._json(200, {"name": name, "user": user, "token": token})

    def _stream_session_revoke(self, user: str, name: str) -> None:
        # Another user's session is the same 404 as none at all.
        if not NAME_RE.match(name) or name not in self.token_store.stream_sessions(user):
            self._problem(404, f"no live stream session of yours named {name!r}")
            return
        self.token_store.revoke(name)
        self._json(200, {"revoked": name})
