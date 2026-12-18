"""Streaming hosts: where a user's Moonlight can point, kept alive by heartbeat.

A host is registered under the user whose token posts it, and lives while it
keeps posting: one that missed `MISSED_BEATS` heartbeats is gone. The registry
says where to point Moonlight and nothing more -- pairing stays with the host's
PIN, so nothing here is an auth path. SQLite as tokens.py keeps it.
"""

from __future__ import annotations

import ipaddress
import re
import sqlite3
import threading
import time
from contextlib import contextmanager
from pathlib import Path

from ._db import connect

HEARTBEAT = 60
MISSED_BEATS = 3
TTL = HEARTBEAT * MISSED_BEATS

# The principal cluster hosts post as; their hosts are offered to everybody.
SHARED_OWNER = "stream"

NAME_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
BACKENDS = ("wolf", "sunshine")
# A DNS name; an IP literal is checked by ipaddress instead.
_LABEL = r"[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
HOSTNAME_RE = re.compile(rf"^(?=.{{1,253}}$){_LABEL}(\.{_LABEL})*$")
MAX_GPU = 64
MAX_CAPACITY = 64
FIELDS = ("name", "backend", "address", "port", "gpu", "capacity")
# The browser bridge's gate (src/bridge). Optional: a host without one is still a
# Moonlight host, and a personal host's gate is on the bridge's default port.
GATE_PORT = 48100

_SCHEMA = """
CREATE TABLE IF NOT EXISTS hosts (
    owner TEXT NOT NULL,
    name TEXT NOT NULL,
    backend TEXT NOT NULL,
    address TEXT NOT NULL,
    port INTEGER NOT NULL,
    gpu TEXT NOT NULL,
    capacity INTEGER NOT NULL,
    registered_at INTEGER NOT NULL,
    last_seen INTEGER NOT NULL,
    gate INTEGER NOT NULL DEFAULT 48100,
    PRIMARY KEY (owner, name)
);
"""


def _address(value: object) -> str:
    if not isinstance(value, str):
        raise ValueError("address is a hostname or an IP address")
    try:
        return str(ipaddress.ip_address(value))
    except ValueError:
        pass
    if not HOSTNAME_RE.match(value):
        raise ValueError("address is a hostname or an IP address, with no scheme or port")
    return value.lower()


def _int(value: object, field: str, low: int, high: int) -> int:
    # bool is an int to Python, and `true` is not a port.
    if not isinstance(value, int) or isinstance(value, bool) or not low <= value <= high:
        raise ValueError(f"{field} is a whole number from {low} to {high}")
    return value


def parse_host(asked: object) -> dict:
    """A POSTed host, checked field by field; a ValueError's message is the 400."""
    if not isinstance(asked, dict):
        raise ValueError("the body is {" + ", ".join(f'"{f}": ...' for f in FIELDS) + "}")
    missing = [f for f in FIELDS if f not in asked]
    if missing:
        raise ValueError(f"missing: {', '.join(missing)}")
    name, backend, gpu = asked["name"], asked["backend"], asked["gpu"]
    if not isinstance(name, str) or not NAME_RE.match(name):
        raise ValueError("name is lowercase letters, digits, - and _, up to 32, starting with a letter or digit")
    if backend not in BACKENDS:
        raise ValueError(f"backend is one of {', '.join(BACKENDS)}")
    if not isinstance(gpu, str) or len(gpu) > MAX_GPU or not gpu.isprintable():
        raise ValueError(f"gpu is printable text up to {MAX_GPU} characters")
    return {
        "name": name,
        "backend": backend,
        "address": _address(asked["address"]),
        "port": _int(asked["port"], "port", 1, 65535),
        "gpu": gpu,
        "capacity": _int(asked["capacity"], "capacity", 1, MAX_CAPACITY),
        "gate": _int(asked.get("gate", GATE_PORT), "gate", 1, 65535),
    }


def _record(row: sqlite3.Row) -> dict:
    out = {f: row[f] for f in (*FIELDS, "gate")}
    out["owner"] = row["owner"]
    out["shared"] = row["owner"] == SHARED_OWNER
    out["registered_at"] = row["registered_at"]
    out["last_seen"] = row["last_seen"]
    out["expires_at"] = row["last_seen"] + TTL
    return out


class HostStore:
    def __init__(self, db: Path, clock=time.time):
        self.db = Path(db)
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self._clock = clock
        self._write_lock = threading.Lock()
        self._write = connect(self.db)
        with self._write_lock, self._write:
            self._write.executescript(_SCHEMA)
            columns = {r[1] for r in self._write.execute("PRAGMA table_info(hosts)")}
            if "gate" not in columns:
                self._write.execute(f"ALTER TABLE hosts ADD COLUMN gate INTEGER NOT NULL DEFAULT {GATE_PORT}")

    @contextmanager
    def _read(self):
        conn = connect(self.db)
        try:
            yield conn
        finally:
            conn.close()

    def _now(self) -> int:
        return int(self._clock())

    def _prune(self, now: int) -> None:
        self._write.execute("DELETE FROM hosts WHERE last_seen + ? < ?", (TTL, now))

    def beat(self, owner: str, host: dict) -> dict:
        """Register or refresh a host. A beat after expiry is a new registration."""
        now = self._now()
        with self._write_lock, self._write:
            self._prune(now)
            self._write.execute(
                "INSERT INTO hosts (owner, name, backend, address, port, gpu, capacity, gate, registered_at, last_seen)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                " ON CONFLICT (owner, name) DO UPDATE SET backend = excluded.backend,"
                " address = excluded.address, port = excluded.port, gpu = excluded.gpu,"
                " capacity = excluded.capacity, gate = excluded.gate, last_seen = excluded.last_seen",
                (owner, *(host[f] for f in (*FIELDS, "gate")), now, now),
            )
            row = self._write.execute(
                "SELECT * FROM hosts WHERE owner = ? AND name = ?", (owner, host["name"])
            ).fetchone()
        return _record(row)

    def visible(self, user: str) -> list[dict]:
        """The user's own hosts, then the shared ones; nobody else's."""
        now = self._now()
        with self._read() as conn:
            rows = conn.execute(
                "SELECT * FROM hosts WHERE owner IN (?, ?) AND last_seen + ? >= ? ORDER BY owner = ?, name",
                (user, SHARED_OWNER, TTL, now, SHARED_OWNER),
            ).fetchall()
        return [_record(r) for r in rows]

    def delete(self, owner: str, name: str) -> bool:
        now = self._now()
        with self._write_lock, self._write:
            self._prune(now)
            return self._write.execute("DELETE FROM hosts WHERE owner = ? AND name = ?", (owner, name)).rowcount > 0

    def all(self) -> list[dict]:
        """Every live host, for /admin."""
        now = self._now()
        with self._read() as conn:
            rows = conn.execute(
                "SELECT * FROM hosts WHERE last_seen + ? >= ? ORDER BY owner, name", (TTL, now)
            ).fetchall()
        return [_record(r) for r in rows]
