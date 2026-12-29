"""Composite entries: games made from other catalog entries (composites.yaml)."""

from __future__ import annotations

import logging
from dataclasses import dataclass
from pathlib import Path

import yaml

from ..contract import ENTRY_ID_RE, HANDLER_COMPOSITE, PLATFORM_RE

log = logging.getLogger(__name__)

DEFAULT_COMPOSITES_FILE = Path(__file__).with_name("composites.yaml")


class CompositesError(Exception):
    """composites.yaml is malformed."""


@dataclass(frozen=True)
class Composite:
    platform: str
    entry_id: str
    title: str
    requires: tuple[tuple[str, str], ...]

    @property
    def payload(self) -> dict:
        return {"handler": HANDLER_COMPOSITE, "title": self.title, "files": []}


def _key(text: object) -> tuple[str, str]:
    platform, _, entry_id = str(text).partition("/")
    if not PLATFORM_RE.match(platform) or not ENTRY_ID_RE.match(entry_id):
        raise CompositesError(f"not a <platform>/<id>: {text!r}")
    return platform, entry_id


def load(path: Path | None = None) -> list[Composite]:
    data = yaml.safe_load((path or DEFAULT_COMPOSITES_FILE).read_text()) or {}
    if not isinstance(data, dict):
        raise CompositesError("composites.yaml must map <platform>/<id> to an entry")
    found = []
    for name, body in data.items():
        platform, entry_id = _key(name)
        if not isinstance(body, dict):
            raise CompositesError(f"{name}: an entry is a mapping")
        title = body.get("title")
        requires = body.get("requires")
        if not isinstance(title, str) or not title.strip() or not title.isprintable():
            raise CompositesError(f"{name}: needs a printable title")
        if not isinstance(requires, list) or not requires:
            raise CompositesError(f"{name}: needs the games it is made from")
        found.append(Composite(platform, entry_id, title.strip(), tuple(_key(r) for r in requires)))
    return found


def publish(publisher, composites: list[Composite]) -> tuple[int, int]:
    """Put each composite whose games this run found. Returns (published, errors).

    Found by this run, not merely stored: a game that vanished is still in the
    catalog until the sweep, and a composite of it is left unseen to go with it.
    """
    from .publish import PublishError, _rows_match

    found = publisher.published_this_run | publisher.unchanged
    published = errors = 0
    for composite in composites:
        key = (composite.platform, composite.entry_id)
        missing = [f"{p}/{i}" for p, i in composite.requires if (p, i) not in found]
        if missing:
            log.warning("composite %s/%s: not published, missing %s", *key, ", ".join(missing))
            continue
        payload = composite.payload
        stored = publisher.rows.get(key)
        if _rows_match(stored, payload["handler"], payload["title"], payload["files"]):
            publisher.unchanged.add(key)
            continue
        try:
            publisher.api.put(composite.platform, composite.entry_id, payload)
        except PublishError as error:
            log.error("composite %s/%s: %s", *key, error)
            errors += 1
            continue
        publisher.rows[key] = {"platform": composite.platform, "id": composite.entry_id, **payload}
        published += 1
    return published, errors
