"""A game another machine installs for this picker, so it can be streamed.

`gotg stream request <host> <game> --install` posts it and `--state <id>`
reads how it goes (docs/streaming-per-game.md §2); this holds what was last
heard and says it on the chip. No pygame.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, replace

from . import client

ASK_TIMEOUT = 20
POLL_SECONDS = 2.0
# A host that restarted mid-install leaves its request claimed for ever.
QUIET_SECONDS = 600.0
RUNNING = ("asking", "pending", "claimed")


@dataclass(frozen=True)
class HostInstall:
    host: str
    game: str
    title: str
    variant: str = ""
    id: str | None = None
    state: str = "asking"
    reason: str = ""
    heard_at: float = 0.0

    @classmethod
    def begun(cls, host: str, game: str, title: str, now: float, variant: str = "") -> HostInstall:
        """Asked for at `now`, the quiet clock's start (a monotonic clock is far from 0)."""
        return cls(host, game, title, variant, heard_at=now)

    def landed(self, answer: object, now: float) -> HostInstall:
        """What the worker came back with: the post's id first, then each read."""
        if self.id is None:
            return self.posted(answer if isinstance(answer, str) else None, now)
        return self.heard(answer if isinstance(answer, dict) else None, now)

    def going(self, now: float) -> bool:
        """Still worth following: running and not gone quiet."""
        return self.running and not self.stale(now)

    def due(self, now: float, polled_at: float) -> bool:
        """Whether to read the request again: posted, going, and a poll's while since the last."""
        return self.id is not None and self.going(now) and now - polled_at >= POLL_SECONDS

    def posted(self, request_id: str | None, now: float) -> HostInstall:
        """The request's id, or None when the client could not post it."""
        if not request_id:
            return replace(self, state="refused", reason="the request did not reach the GOTG service", heard_at=now)
        return replace(self, id=request_id, state="pending", heard_at=now)

    def heard(self, record: dict | None, now: float) -> HostInstall:
        """A read of the request; nothing, garbage or no change keeps the quiet clock running."""
        if not self.running or not isinstance(record, dict):
            return self
        state, reason = record.get("state"), record.get("reason") or ""
        if state not in (*RUNNING, "playing", "ended", "refused") or not isinstance(reason, str):
            return self
        if (state, reason) == (self.state, self.reason):
            return self
        return replace(self, state=state, reason=reason, heard_at=now)

    @property
    def running(self) -> bool:
        return self.state in RUNNING

    def stale(self, now: float) -> bool:
        return self.running and now - self.heard_at > QUIET_SECONDS

    @property
    def progress(self) -> str:
        """How far it has got, short enough for the chooser's row: `downloading 45%`."""
        return self.reason.split(" · ")[0] if self.state == "claimed" else ""

    def words(self, now: float) -> str:
        """The chip's sentence."""
        if self.stale(now):
            return f"{self.host} stopped answering about {self.title}"
        if self.state in ("asking", "pending"):
            return f"{self.host}: asking to install {self.title}"
        if self.state == "claimed":
            return " · ".join(filter(None, (f"{self.host}: installing {self.title}", self.reason)))
        if self.state in ("ended", "playing"):
            return f"{self.title} is ready on {self.host}"
        return f"{self.host} did not install {self.title}" + (f": {self.reason}" if self.reason else "")


def post(host: str, game: str, variant: str | None) -> str | None:
    """The request's id, or None."""
    out = client.ask(["stream", "request", host, game, *([variant] if variant else []), "--install"], ASK_TIMEOUT)
    lines = (out or "").split()
    return lines[0] if lines and len(lines[0]) == 16 else None


def read(request_id: str) -> dict | None:
    try:
        record = json.loads(client.ask(["stream", "request", "--state", request_id], ASK_TIMEOUT) or "")
    except ValueError:
        return None
    return record if isinstance(record, dict) else None
