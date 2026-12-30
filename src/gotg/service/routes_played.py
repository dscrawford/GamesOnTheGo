"""`/played`: what the caller's user last played, newest first.

    GET    /played                      {version, played: [{platform, id, last_played, plays}]}
    POST   /played/<platform>/<id>      (no body) a play, now
    GET    /stars                       {version, stars: [{platform, id, variant, starred_at}]}
    PUT    /stars/<platform>/<id>       {variant}: the build a launch naming none runs ("" plain)
    DELETE /stars/<platform>/<id>       the game's star, gone

The user is the token's, never anything in the path. `gotg play` and the
browser player post. The first GET for a user reads their save pushes in as
plays, once.
"""

from __future__ import annotations

import json

from ..played import WIRE_VERSION, from_saves

# Tokens that are a service, not a person: nobody's plays.
NOT_PEOPLE = ("indexer", "library", "admin", "stream")


class PlayedRoutes:
    def _played(self, rest: str, body: bytes | None, principal: str) -> None:
        if self.played is None:
            self._problem(503, "this service keeps no play history")
            return
        if principal in NOT_PEOPLE:
            self._problem(403, "only a person's token has plays")
            return
        user = self._saves_user(principal)
        segments = [s for s in rest.partition("?")[0].split("/") if s]
        if not segments and self.command in ("GET", "HEAD"):
            self._played_seed(user)
            self._json(200, {"version": WIRE_VERSION, "now": self.played.now(), "played": self.played.recent(user)})
        elif len(segments) == 2 and self.command == "POST":
            if body:
                self._problem(400, "a play carries no body")
                return
            try:
                record = self.played.play(user, *segments)
            except ValueError as error:
                self._problem(400, str(error))
                return
            self._json(200, record)
        else:
            self._problem(404, "GET /played, or POST /played/<platform>/<id>")

    def _played_seed(self, user: str) -> None:
        if self.store is None or self.played.seeded(user):
            return
        try:
            listing = self.store.listing(user)
        except (OSError, ValueError):
            return
        self.played.seed(user, from_saves(listing))

    def _stars(self, rest: str, body: bytes | None, principal: str) -> None:
        if self.played is None:
            self._problem(503, "this service keeps no stars")
            return
        if principal in NOT_PEOPLE:
            self._problem(403, "only a person's token has stars")
            return
        user = self._saves_user(principal)
        segments = [s for s in rest.partition("?")[0].split("/") if s]
        if not segments and self.command in ("GET", "HEAD"):
            self._json(200, {"version": WIRE_VERSION, "stars": self.played.stars(user)})
            return
        if len(segments) != 2 or self.command not in ("PUT", "DELETE"):
            self._problem(404, "GET /stars, or PUT or DELETE /stars/<platform>/<id>")
            return
        try:
            if self.command == "DELETE":
                self._json(200, {"removed": self.played.unstar(user, *segments)})
                return
            said = json.loads(body or b"null")
            variant = said.get("variant") if isinstance(said, dict) else None
            if not isinstance(variant, str):
                self._problem(400, 'a star is {"variant": "<name>"}, "" for the plain game')
                return
            self._json(200, self.played.star(user, *segments, variant))
        except ValueError as error:
            self._problem(400, str(error))
