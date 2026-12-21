"""What each user last played, so every picker and the website open on it.

Kept by user, not by machine: a game started on the Deck is the first thing the
desktop and the browser show too. A play is an upsert of one row; nothing here
knows the catalog, so a game it has never heard of costs a row and is ignored
by whoever draws the list.
"""

from __future__ import annotations

import calendar
import sqlite3
import threading
import time
from contextlib import contextmanager
from pathlib import Path

from ._db import connect
from .contract import ENTRY_ID_RE, PLATFORM_RE

# A shelf, not a diary: the oldest beyond this are dropped on the next play.
KEEP = 500
WIRE_VERSION = 1

_SCHEMA = """
CREATE TABLE IF NOT EXISTS played (
    user TEXT NOT NULL,
    platform TEXT NOT NULL,
    id TEXT NOT NULL,
    last_played INTEGER NOT NULL,
    plays INTEGER NOT NULL,
    PRIMARY KEY (user, platform, id)
);
CREATE INDEX IF NOT EXISTS played_recent ON played(user, last_played DESC);
-- A user whose save pushes have been read in as plays, once.
CREATE TABLE IF NOT EXISTS seeded (
    user TEXT PRIMARY KEY
);
"""


def valid_game(platform: str, game_id: str) -> bool:
    return bool(PLATFORM_RE.match(platform) and ENTRY_ID_RE.match(game_id))


def game_of_attr(attr: str) -> tuple[str, str] | None:
    """`env-<platform>-<region>_<slug>` back to its game; None for a platform-wide one.

    Regions are letters only (the entry-id contract), so the first `_` after
    the platform is the id's dot. A browser save is `env-web-` plus the same,
    with any patch variant after a `-` the id cannot hold (play_page.save_attr).
    """
    if not attr.startswith("env-"):
        return None
    browser = attr.startswith("env-web-")
    platform, sep, tail = attr.removeprefix("env-web-" if browser else "env-").partition("-")
    region, dot, slug = tail.partition("_")
    if browser:
        slug = slug.partition("-")[0]
    if not (sep and dot):
        return None
    game_id = f"{region}.{slug}"
    return (platform, game_id) if valid_game(platform, game_id) else None


def _epoch(stamp: str) -> int | None:
    try:
        return calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ"))
    except (TypeError, ValueError):
        return None


def from_saves(listing: list[dict]) -> list[tuple[str, str, int]]:
    """(platform, id, epoch) for each game of a saves listing with its own saves, at its last push."""
    found = []
    for item in listing:
        game = game_of_attr(item.get("attr", ""))
        when = _epoch((item.get("head") or {}).get("written_at", ""))
        if game and when is not None:
            found.append((*game, when))
    return found


def _record(row: sqlite3.Row) -> dict:
    return {"platform": row["platform"], "id": row["id"], "last_played": row["last_played"], "plays": row["plays"]}


class PlayedStore:
    def __init__(self, db: Path, clock=time.time, keep: int = KEEP):
        self.db = Path(db)
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self._clock = clock
        self.keep = max(1, keep)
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

    def play(self, user: str, platform: str, game_id: str) -> dict:
        """Note a play now. Raises ValueError for something that is not a game id."""
        if not valid_game(platform, game_id):
            raise ValueError("not a platform and game id")
        now = self.now()
        with self._write_lock, self._write:
            self._write.execute(
                "INSERT INTO played (user, platform, id, last_played, plays) VALUES (?, ?, ?, ?, 1)"
                " ON CONFLICT (user, platform, id) DO UPDATE SET last_played = excluded.last_played,"
                " plays = plays + 1",
                (user, platform, game_id, now),
            )
            self._write.execute(
                "DELETE FROM played WHERE user = ? AND rowid NOT IN"
                " (SELECT rowid FROM played WHERE user = ? ORDER BY last_played DESC, rowid DESC LIMIT ?)",
                (user, user, self.keep),
            )
            row = self._write.execute(
                "SELECT * FROM played WHERE user = ? AND platform = ? AND id = ?", (user, platform, game_id)
            ).fetchone()
        return _record(row)

    def seeded(self, user: str) -> bool:
        with self._read() as conn:
            return conn.execute("SELECT 1 FROM seeded WHERE user = ?", (user,)).fetchone() is not None

    def seed(self, user: str, found: list[tuple[str, str, int]]) -> None:
        """Read in older plays once; a game already played since keeps its own time."""
        with self._write_lock, self._write:
            if self._write.execute("SELECT 1 FROM seeded WHERE user = ?", (user,)).fetchone():
                return
            self._write.executemany(
                "INSERT OR IGNORE INTO played (user, platform, id, last_played, plays) VALUES (?, ?, ?, ?, 0)",
                [(user, p, i, when) for p, i, when in sorted(found, key=lambda f: -f[2]) if valid_game(p, i)][
                    : self.keep
                ],
            )
            self._write.execute("INSERT INTO seeded (user) VALUES (?)", (user,))

    def recent(self, user: str) -> list[dict]:
        """This user's games, last played first."""
        with self._read() as conn:
            rows = conn.execute(
                "SELECT * FROM played WHERE user = ? ORDER BY last_played DESC, platform, id LIMIT ?",
                (user, self.keep),
            ).fetchall()
        return [_record(r) for r in rows]
