"""`/machines`: what GOTG each of a user's machines runs, and asking one to update.

    POST   /machines/me                {rev, current, busy}         a machine reports itself
    POST   /machines/me/outcome        {state, rev, reason}         what it did with an ask
    GET    /machines                   the caller's user's machines, then the cluster's
    POST   /machines/<name>/update     (no body) ask one of them to update
    DELETE /machines/<name>            forget one

A machine is its token's name, under its token's user, never anything a body
says; the cluster's `stream` token reports a named, managed machine and can do
nothing else here. docs/machine-updates.md has the rest.
"""

from __future__ import annotations

import json

from ..machines import NAME_RE, SHARED_OWNER, parse_outcome, parse_report
from ..tokens import is_stream_session

WIRE_VERSION = 1


class MachineRoutes:
    def _machines_owner(self, principal: str) -> str | None:
        """Whose machines these are, or None once the refusal has been sent."""
        if principal == "stream":
            return SHARED_OWNER
        if principal in ("legacy", "indexer", "library", "admin"):
            self._problem(403, "only a person's own device token has machines")
            return None
        if self.token_store is None:
            self._problem(503, "this deployment cannot tell whose machine this is")
            return None
        return self._saves_user(principal)

    def _machines(self, rest: str, body: bytes | None, principal: str) -> None:
        if self.machines is None:
            self._problem(503, "this service holds no machines store")
            return
        owner = self._machines_owner(principal)
        if owner is None:
            return
        segments = [s for s in rest.partition("?")[0].split("/") if s]
        method = self.command
        if principal == "stream" and (segments != ["me"] or method != "POST"):
            self._problem(403, "the cluster's token only reports its own machine")
            return
        if not segments:
            if method not in ("GET", "HEAD"):
                self._problem(405, "/machines answers GET")
                return
            listing = self.machines.visible(owner)
            for machine in listing:
                machine["self"] = machine["owner"] == owner and machine["name"] == principal
            self._json(200, {"version": WIRE_VERSION, "now": self.machines.now(), "machines": listing})
        elif segments == ["me"] and method == "POST":
            self._machines_report(owner, principal, body)
        elif segments == ["me", "outcome"] and method == "POST":
            self._machines_outcome(owner, principal, body)
        elif len(segments) == 2 and segments[1] == "update" and method == "POST":
            self._machines_ask(owner, principal, segments[0], body)
        elif len(segments) == 1 and segments[0] != "me" and method == "DELETE":
            self._machines_forget(owner, segments[0])
        else:
            self._problem(404, "nothing lives here; see /machines")

    def _machines_body(self, body: bytes | None) -> object:
        # json's own ValueError says where the syntax broke; ours say which field.
        return json.loads(body or b"null")

    def _machines_report(self, owner: str, principal: str, body: bytes | None) -> None:
        cluster = principal == "stream"
        try:
            report = parse_report(self._machines_body(body), named=cluster)
        except ValueError as error:
            self._problem(400, str(error))
            return
        name = report.pop("name") if cluster else principal
        if is_stream_session(name):
            # A stream's token lives for one session: recorded, it was a "machine"
            # `gotg update` offered to update long after it was gone.
            self._json(200, {**report, "name": name, "owner": owner, "wanted": False, "outcome": None})
            return
        self._json(200, self.machines.report(owner, name, report, managed=cluster))

    def _machines_outcome(self, owner: str, principal: str, body: bytes | None) -> None:
        try:
            outcome = parse_outcome(self._machines_body(body))
        except ValueError as error:
            self._problem(400, str(error))
            return
        record = self.machines.outcome(owner, principal, outcome)
        if record is None:
            self._problem(404, "this machine has not reported itself yet")
            return
        self._json(200, record)

    def _machines_ask(self, owner: str, principal: str, name: str, body: bytes | None) -> None:
        # Nothing an asker says reaches the machine but the ask itself.
        if body:
            self._problem(400, "an ask carries no body: the machine updates to its own library's newest gotg")
            return
        if not NAME_RE.match(name):
            self._problem(400, "not a machine name")
            return
        if name == principal:
            self._problem(400, "this is the machine asking; run gotg update self")
            return
        try:
            record = self.machines.ask(owner, name, principal)
        except PermissionError as error:
            self._problem(409, str(error))
            return
        if record is None:
            # Another user's machine answers the same as none at all.
            self._problem(404, f"no machine of yours named {name!r}")
            return
        self._json(200, record)

    def _machines_forget(self, owner: str, name: str) -> None:
        if not NAME_RE.match(name):
            self._problem(400, "not a machine name")
            return
        if self.machines.forget(owner, name):
            self._json(200, {"deleted": name})
        else:
            self._problem(404, f"no machine of yours named {name!r}")
