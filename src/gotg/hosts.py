"""Streaming hosts: where a user's Moonlight can point, kept alive by heartbeat.

A host is registered under the user whose token posts it, and lives while it
keeps posting: one that missed `MISSED_BEATS` heartbeats is gone. The registry
says where to point Moonlight and, since v2 (docs/streaming-per-game.md §3),
which games the host can run; nothing here is an auth path. SQLite as tokens.py keeps it.
"""

from __future__ import annotations

import hashlib
import ipaddress
import json
import re
import sqlite3
import threading
import time
from collections.abc import Callable
from contextlib import contextmanager
from pathlib import Path

from ._db import connect
from .contract import ENTRY_ID_RE, PLATFORM_RE
from .stream_requests import RequestStore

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
# Every address a host answers on (LAN, tailnet), tried in order by a client.
MAX_ADDRESSES = 8
FIELDS = ("name", "backend", "address", "port", "gpu", "capacity")
# The browser bridge's gate (src/bridge). Optional: a host without one is still a
# Moonlight host, and a personal host's gate is on the bridge's default port.
GATE_PORT = 48100
# The service connects to a host's gate, so an address here would turn the relay
# into a probe of its own pod and cluster: loopback, link-local, multicast and
# unspecified addresses, and the pod and service ranges. A LAN on one of these
# is let in by GOTG_STREAM_ALLOW_NETWORKS.
REFUSED_NETWORKS = tuple(ipaddress.ip_network(n) for n in ("0.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12"))

# v2's fields, all optional in a beat: a v1 host reads back as one that streams
# no games (protocol 0, no platforms).
# `builds_on_play`: a game it lacks is built by its first play, with nobody there
# (the cluster pod), so a client may ask to stream it rather than to install it.
V2_FIELDS = ("platforms", "games_hash", "protocol", "busy", "builds_on_play")
MAX_PLATFORMS = 64
MAX_PROTOCOL = 999
MAX_BUSY = 64
MAX_GAMES = 20000
GAME_RE = re.compile(rf"^{PLATFORM_RE.pattern[1:-1]}/{ENTRY_ID_RE.pattern[1:-1]}$")
# A mod or port of a game: its own build, `gotg play <id> <variant>`.
VARIANT_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,63}$")
SHA256_HEX = re.compile(r"^[0-9a-f]{64}$")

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
CREATE TABLE IF NOT EXISTS host_games (
    owner TEXT NOT NULL,
    name TEXT NOT NULL,
    game TEXT NOT NULL,
    PRIMARY KEY (owner, name, game),
    FOREIGN KEY (owner, name) REFERENCES hosts (owner, name) ON DELETE CASCADE
);
"""

# Columns added after v1 shipped; an existing database gains them on start.
_LATER_COLUMNS = {
    "gate": f"INTEGER NOT NULL DEFAULT {GATE_PORT}",
    "platforms": "TEXT NOT NULL DEFAULT '[]'",
    "games_hash": "TEXT NOT NULL DEFAULT ''",
    "protocol": "INTEGER NOT NULL DEFAULT 0",
    "busy": "TEXT NOT NULL DEFAULT ''",
    "builds_on_play": "INTEGER NOT NULL DEFAULT 0",
    # The hash of what the last PUT sent, computed here, so a beat can be told "stale".
    "games_held": "TEXT NOT NULL DEFAULT ''",
    # JSON list, `address` first; '[]' for a row from before it, read as [address].
    "addresses": "TEXT NOT NULL DEFAULT '[]'",
}


def games_hash(games) -> str:
    """sha256 hex of the unique keys sorted bytewise, each ending in a newline:
    `printf '%s\\n' "${keys[@]}" | LC_ALL=C sort -u | sha256sum` in bash."""
    text = "".join(f"{g}\n" for g in sorted(set(games), key=str.encode))
    return hashlib.sha256(text.encode()).hexdigest()


def parse_game(value: object) -> str:
    if not isinstance(value, str) or not GAME_RE.match(value):
        raise ValueError("a game is <platform>/<catalog id>, as n64/usa.the_legend_of_zelda")
    return value


def parse_variant(value: object) -> str:
    """A variant's name, "" for the plain game."""
    if value is None or value == "":
        return ""
    if not isinstance(value, str) or not VARIANT_RE.match(value):
        raise ValueError("a variant is lowercase letters, digits, - and _, as darner")
    return value


def parse_build(value: object) -> str:
    """One entry of a host's games list: <platform>/<id>, or <platform>/<id>.<variant>
    for a variant's build -- its root's name under games/, with a slash."""
    if isinstance(value, str) and value.count(".") == 2:
        game, _, variant = value.rpartition(".")
        if GAME_RE.match(game) and VARIANT_RE.match(variant):
            return value
    try:
        return parse_game(value)
    except ValueError:
        raise ValueError(
            "a build is <platform>/<catalog id>[.<variant>], as n64/usa.the_legend_of_zelda"
            " or xboxseries/world.grand_theft_auto_vi.darner"
        ) from None


def parse_games(asked: object) -> list[str]:
    """A PUT's `{"games": [...]}`, checked; a ValueError's message is the 400."""
    games = asked.get("games") if isinstance(asked, dict) else None
    if not isinstance(games, list):
        raise ValueError('the body is {"games": ["<platform>/<id>[.<variant>]", ...]}')
    if len(games) > MAX_GAMES:
        raise ValueError(f"at most {MAX_GAMES} games")
    return sorted({parse_build(g) for g in games})


def allow_networks(values: object) -> tuple:
    """GOTG_STREAM_ALLOW_NETWORKS's CIDRs; a ValueError names the bad one."""
    try:
        return tuple(ipaddress.ip_network(v, strict=False) for v in values)
    except ValueError as error:
        raise ValueError(f"GOTG_STREAM_ALLOW_NETWORKS wants CIDRs like 10.1.2.0/24: {error}") from None


def refused(value: str, allow: tuple = ()) -> bool:
    """Whether an IP address is one the service must not connect to; a hostname is not judged here."""
    try:
        ip = ipaddress.ip_address(value.partition("%")[0])
    except ValueError:
        return False
    if ip.version == 6 and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    if any(ip in n for n in allow):
        return False
    special = ip.is_loopback or ip.is_link_local or ip.is_multicast or ip.is_unspecified
    return special or any(ip in n for n in REFUSED_NETWORKS)


def _address(value: object, allow: tuple = ()) -> str:
    if not isinstance(value, str):
        raise ValueError("address is a hostname or an IP address")
    try:
        address = str(ipaddress.ip_address(value))
    except ValueError:
        if not HOSTNAME_RE.match(value):
            raise ValueError("address is a hostname or an IP address, with no scheme or port") from None
        return value.lower()
    if refused(address, allow):
        raise ValueError(
            f"{address} is a loopback, link-local or cluster-internal address; "
            "register the LAN or tailnet address, or ask the operator to allow its network"
        )
    return address


def _addresses(first: str, value: object, allow: tuple = ()) -> list[str]:
    """`address` then the optional `addresses`, normalised and deduplicated."""
    if value is None:
        return [first]
    if not isinstance(value, list):
        raise ValueError("addresses is a list of hostnames or IP addresses")
    out = list(dict.fromkeys([first, *(_address(v, allow) for v in value)]))
    if len(out) > MAX_ADDRESSES:
        raise ValueError(f"addresses has at most {MAX_ADDRESSES} entries")
    return out


def _int(value: object, field: str, low: int, high: int) -> int:
    # bool is an int to Python, and `true` is not a port.
    if not isinstance(value, int) or isinstance(value, bool) or not low <= value <= high:
        raise ValueError(f"{field} is a whole number from {low} to {high}")
    return value


def parse_host(asked: object, allow: tuple = ()) -> dict:
    """A POSTed host, checked field by field; a ValueError's message is the 400.
    `allow` is networks let in despite REFUSED_NETWORKS."""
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
    address = _address(asked["address"], allow)
    return {
        "name": name,
        "backend": backend,
        "address": address,
        "addresses": _addresses(address, asked.get("addresses"), allow),
        "port": _int(asked["port"], "port", 1, 65535),
        "gpu": gpu,
        "capacity": _int(asked["capacity"], "capacity", 1, MAX_CAPACITY),
        "gate": _int(asked.get("gate", GATE_PORT), "gate", 1, 65535),
        **_parse_v2(asked),
    }


def _parse_v2(asked: dict) -> dict:
    platforms = asked.get("platforms", [])
    if (
        not isinstance(platforms, list)
        or len(platforms) > MAX_PLATFORMS
        or not all(isinstance(p, str) and PLATFORM_RE.match(p) for p in platforms)
    ):
        raise ValueError(f"platforms is a list of up to {MAX_PLATFORMS} platform names")
    digest, busy = asked.get("games_hash", ""), asked.get("busy", "")
    if not isinstance(digest, str) or not (digest == "" or SHA256_HEX.match(digest)):
        raise ValueError("games_hash is a sha256 in lowercase hex, or empty")
    if not isinstance(busy, str) or len(busy) > MAX_BUSY or not busy.isprintable():
        raise ValueError(f"busy is printable text up to {MAX_BUSY} characters, empty when idle")
    builds = asked.get("builds_on_play", False)
    if not isinstance(builds, bool):
        raise ValueError("builds_on_play is true or false")
    return {
        "platforms": list(dict.fromkeys(platforms)),
        "games_hash": digest,
        "protocol": _int(asked.get("protocol", 0), "protocol", 0, MAX_PROTOCOL),
        "busy": busy,
        "builds_on_play": builds,
    }


def _record(row: sqlite3.Row, v2: bool = False) -> dict:
    """A host as the wire has it: v1's fields exactly, unless v2 is asked for."""
    out = {f: row[f] for f in (*FIELDS, "gate")}
    out["addresses"] = json.loads(row["addresses"]) or [row["address"]]
    out["owner"] = row["owner"]
    out["shared"] = row["owner"] == SHARED_OWNER
    out["registered_at"] = row["registered_at"]
    out["last_seen"] = row["last_seen"]
    out["expires_at"] = row["last_seen"] + TTL
    if v2:
        out["platforms"] = json.loads(row["platforms"])
        out["games_hash"] = row["games_hash"]
        out["protocol"] = row["protocol"]
        out["busy"] = row["busy"]
        out["builds_on_play"] = bool(row["builds_on_play"])
    return out


def runs(host: dict, game: str) -> bool:
    """Whether a host's v2 record takes per-game requests on the game's platform."""
    return host["protocol"] >= 1 and game.partition("/")[0] in host["platforms"]


class HostStore:
    def __init__(self, db: Path, clock=time.time, new_id: Callable[[], str] | None = None):
        self.db = Path(db)
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self._clock = clock
        self._write_lock = threading.Lock()
        self._write = connect(self.db)
        with self._write_lock, self._write:
            self._write.executescript(_SCHEMA)
            columns = {r[1] for r in self._write.execute("PRAGMA table_info(hosts)")}
            for column, kind in _LATER_COLUMNS.items():
                if column not in columns:
                    self._write.execute(f"ALTER TABLE hosts ADD COLUMN {column} {kind}")
        # Requests and PINs name hosts, so they live in the same database.
        self.requests = RequestStore(self.db, clock, new_id)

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

    def beat(self, owner: str, host: dict, v2: bool = False) -> dict:
        """Register or refresh a host. A beat after expiry is a new registration.
        A v2 answer with a `games_hash` says whether the service holds that list (`games`)."""
        now = self._now()
        columns = (*FIELDS, "gate", "addresses", *V2_FIELDS)
        values = [json.dumps(host[c]) if c in ("platforms", "addresses") else host[c] for c in columns]
        with self._write_lock, self._write:
            self._prune(now)
            self._write.execute(
                f"INSERT INTO hosts (owner, {', '.join(columns)}, registered_at, last_seen)"
                f" VALUES ({', '.join('?' * (len(columns) + 3))})"
                " ON CONFLICT (owner, name) DO UPDATE SET "
                + ", ".join(f"{c} = excluded.{c}" for c in (*columns[1:], "last_seen")),
                (owner, *values, now, now),
            )
            row = self._write.execute(
                "SELECT * FROM hosts WHERE owner = ? AND name = ?", (owner, host["name"])
            ).fetchone()
        out = _record(row, v2)
        if v2 and row["games_hash"]:
            out["games"] = "current" if row["games_hash"] == row["games_held"] else "stale"
        return out

    def visible(self, user: str, v2: bool = False, game: str | None = None, variant: str = "") -> list[dict]:
        """The user's own hosts, then the shared ones; nobody else's. With `game`,
        each (v2) record says whether that host has the build `variant` names
        ("" the plain game) installed, which of the game's builds it has, and
        whether it can run it."""
        now = self._now()
        with self._read() as conn:
            rows = conn.execute(
                "SELECT * FROM hosts WHERE owner IN (?, ?) AND last_seen + ? >= ? ORDER BY owner = ?, name",
                (user, SHARED_OWNER, TTL, now, SHARED_OWNER),
            ).fetchall()
            builds: dict[tuple[str, str], set[str]] = {}
            if game is not None:
                # An id holds one dot, so "<game>." starts only that game's variants.
                for r in conn.execute(
                    "SELECT owner, name, game FROM host_games WHERE owner IN (?, ?)"
                    " AND (game = ? OR substr(game, 1, ?) = ?)",
                    (user, SHARED_OWNER, game, len(game) + 1, game + "."),
                ):
                    builds.setdefault((r["owner"], r["name"]), set()).add(r["game"][len(game) + 1 :])
        records = [_record(r, v2 or game is not None) for r in rows]
        if game is not None:
            for record in records:
                have = builds.get((record["owner"], record["name"]), set())
                record["game"] = {
                    "installed": variant in have,
                    "runnable": runs(record, game),
                    "variant": variant,
                    "installed_variants": sorted(have),
                }
        return records

    def find(self, user: str, name: str) -> dict | None:
        """The live host of that name the user may stream from, theirs before a
        shared one, as a v2 record; None for somebody else's or nobody's."""
        return next((h for h in self.visible(user, v2=True) if h["name"] == name), None)

    def put_games(self, owner: str, name: str, games: list[str]) -> str | None:
        """Replace a live host's installed games; their hash, or None for no such host."""
        now = self._now()
        digest = games_hash(games)
        with self._write_lock, self._write:
            self._prune(now)
            if not self._write.execute(
                "UPDATE hosts SET games_held = ? WHERE owner = ? AND name = ?", (digest, owner, name)
            ).rowcount:
                return None
            self._write.execute("DELETE FROM host_games WHERE owner = ? AND name = ?", (owner, name))
            self._write.executemany(
                "INSERT INTO host_games (owner, name, game) VALUES (?, ?, ?)", ((owner, name, g) for g in games)
            )
        return digest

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
