"""A user's machines: what GOTG revision each runs, and an update asked of it.

Each machine reports itself under its token's user and name; another machine
of the same user may ask it to update. The ask is a flag and nothing else --
no revision, URL or command -- so the most a stolen token can do is make a
machine run its own `gotg update self` (docs/machine-updates.md).
"""

from __future__ import annotations

import re
import sqlite3
import threading
import time
from contextlib import contextmanager
from pathlib import Path

from ._db import connect
from .tokens import is_stream_session

NAME_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
REV_RE = re.compile(r"^[0-9a-f]{40}$")
BUSY = ("", "game", "stream")
# `asked` is the service's own; a machine reports the rest.
STATES = ("waiting", "updating", "updated", "failed")
MAX_REASON = 200
# The cluster's machines: shown to every user, never asked.
SHARED_OWNER = "stream"

_SCHEMA = """
CREATE TABLE IF NOT EXISTS machines (
    owner TEXT NOT NULL,
    name TEXT NOT NULL,
    rev TEXT NOT NULL,
    current INTEGER NOT NULL,
    busy TEXT NOT NULL,
    managed INTEGER NOT NULL,
    last_seen INTEGER NOT NULL,
    wanted_at INTEGER,
    wanted_by TEXT,
    state TEXT,
    state_rev TEXT,
    reason TEXT,
    state_at INTEGER,
    PRIMARY KEY (owner, name)
);
"""


def _exact(asked: object, allowed: tuple[str, ...]) -> dict:
    if not isinstance(asked, dict):
        raise ValueError("the body is {" + ", ".join(f'"{f}": ...' for f in allowed) + "}")
    extra = sorted(set(asked) - set(allowed))
    if extra:
        raise ValueError(f"not a field here: {', '.join(extra)}")
    return asked


def _rev(value: object) -> str:
    if value == "" or (isinstance(value, str) and REV_RE.match(value)):
        return value
    raise ValueError("rev is a full git commit hash, or empty when this machine has none")


def parse_report(asked: object, named: bool = False) -> dict:
    """A POSTed report; only a cluster machine names itself, everybody else is its token."""
    fields = ("rev", "current", "busy", "name") if named else ("rev", "current", "busy")
    asked = _exact(asked, fields)
    current, busy = asked.get("current", False), asked.get("busy", "")
    if not isinstance(current, bool):
        raise ValueError("current is true or false")
    if busy not in BUSY:
        raise ValueError("busy is empty, game or stream")
    report = {"rev": _rev(asked.get("rev", "")), "current": current, "busy": busy}
    if named:
        name = asked.get("name")
        if not isinstance(name, str) or not NAME_RE.match(name):
            raise ValueError("name is lowercase letters, digits, - and _, up to 32")
        report["name"] = name
    return report


def parse_outcome(asked: object) -> dict:
    asked = _exact(asked, ("state", "rev", "reason"))
    state, reason = asked.get("state"), asked.get("reason", "")
    if state not in STATES:
        raise ValueError(f"state is one of {', '.join(STATES)}")
    if not isinstance(reason, str) or len(reason) > MAX_REASON or not reason.isprintable():
        raise ValueError(f"reason is printable text up to {MAX_REASON} characters")
    return {"state": state, "rev": _rev(asked.get("rev", "")), "reason": reason}


def _record(row: sqlite3.Row) -> dict:
    return {
        "name": row["name"],
        "owner": row["owner"],
        "rev": row["rev"],
        "current": bool(row["current"]),
        "busy": row["busy"],
        "managed": bool(row["managed"]),
        "last_seen": row["last_seen"],
        "wanted": row["wanted_at"] is not None,
        "wanted_by": row["wanted_by"],
        "wanted_at": row["wanted_at"],
        "outcome": None
        if row["state"] is None
        else {"state": row["state"], "rev": row["state_rev"], "reason": row["reason"], "at": row["state_at"]},
    }


class MachineStore:
    def __init__(self, db: Path, clock=time.time):
        self.db = Path(db)
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self._clock = clock
        self._write_lock = threading.Lock()
        self._write = connect(self.db)
        with self._write_lock, self._write:
            self._write.executescript(_SCHEMA)

    @contextmanager
    def _read(self):
        conn = connect(self.db)
        try:
            yield conn
        finally:
            conn.close()

    def now(self) -> int:
        return int(self._clock())

    def _get(self, conn, owner: str, name: str) -> sqlite3.Row | None:
        return conn.execute("SELECT * FROM machines WHERE owner = ? AND name = ?", (owner, name)).fetchone()

    def report(self, owner: str, name: str, report: dict, managed: bool = False) -> dict:
        """Record what a machine runs; the answer says whether it has been asked."""
        now = self.now()
        with self._write_lock, self._write:
            self._write.execute(
                "INSERT INTO machines (owner, name, rev, current, busy, managed, last_seen)"
                " VALUES (?, ?, ?, ?, ?, ?, ?)"
                " ON CONFLICT (owner, name) DO UPDATE SET rev = excluded.rev, current = excluded.current,"
                " busy = excluded.busy, managed = excluded.managed, last_seen = excluded.last_seen",
                (owner, name, report["rev"], int(report["current"]), report["busy"], int(managed), now),
            )
            return _record(self._get(self._write, owner, name))

    def ask(self, owner: str, name: str, by: str) -> dict | None:
        """Ask `name` to update; None when this user has no such machine. Raises on a managed one."""
        now = self.now()
        with self._write_lock, self._write:
            row = self._get(self._write, owner, name)
            if row is None:
                return None
            if row["managed"]:
                raise PermissionError(f"{name} moves with its image, not by asking")
            self._write.execute(
                "UPDATE machines SET wanted_at = ?, wanted_by = ?, state = NULL, state_rev = NULL,"
                " reason = NULL, state_at = NULL WHERE owner = ? AND name = ?",
                (now, by, owner, name),
            )
            return _record(self._get(self._write, owner, name))

    def outcome(self, owner: str, name: str, outcome: dict) -> dict | None:
        """What a machine did with the ask. A finished one clears it, so a failure is not retried forever."""
        now = self.now()
        done = outcome["state"] in ("updated", "failed")
        with self._write_lock, self._write:
            if self._get(self._write, owner, name) is None:
                return None
            self._write.execute(
                "UPDATE machines SET state = ?, state_rev = ?, reason = ?, state_at = ?,"
                " wanted_at = CASE WHEN ? THEN NULL ELSE wanted_at END WHERE owner = ? AND name = ?",
                (outcome["state"], outcome["rev"], outcome["reason"], now, done, owner, name),
            )
            return _record(self._get(self._write, owner, name))

    def forget(self, owner: str, name: str) -> bool:
        with self._write_lock, self._write:
            return self._write.execute("DELETE FROM machines WHERE owner = ? AND name = ?", (owner, name)).rowcount > 0

    def visible(self, owner: str) -> list[dict]:
        """The user's own machines, then the cluster's; nobody else's."""
        with self._read() as conn:
            rows = conn.execute(
                "SELECT * FROM machines WHERE owner IN (?, ?) ORDER BY owner = ?, name",
                (owner, SHARED_OWNER, SHARED_OWNER),
            ).fetchall()
        # Sessions reported before the route stopped recording them.
        return [_record(r) for r in rows if not is_stream_session(r["name"])]

    def all(self) -> list[dict]:
        """Every machine, for /admin."""
        with self._read() as conn:
            rows = conn.execute("SELECT * FROM machines ORDER BY owner, name").fetchall()
        return [_record(r) for r in rows]
