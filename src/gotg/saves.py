"""The saves store: generations of content-addressed bundles, per environment.

The clients used to decide conflicts among themselves — read the remote's
pointer, compare generations, upload, and hope nobody else published in
between. A dumb blob store cannot close that window, because WebDAV has no
compare-and-swap. This server is one process holding one lock, so it can:
a push carries the hash of the generation it descends from, and the store
either advances the head atomically or answers 409 with what is actually
there. That answer *is* the conflict model; the client's whole job is to
repeat it to a person.

What is stored is opaque here on purpose. A bundle is a tar of files relative
to an environment's state directory — no path from any machine — but the
server never opens it: verification and extraction belong to the machine whose
disk it lands on. The store knows sizes, hashes, generations and nothing else.

Layout, under one data directory, namespaced by the user the token belongs
to — the user arrives from authentication, never from the request path, so no
client can name another user's saves at all:

    <root>/daniel/env-n64/current.json
    <root>/daniel/env-n64/gen/000042-3f9a1c2b4d5e.tar.zst
    <root>/daniel/env-n64/history/000042-3f9a1c2b4d5e.json

The newest few generations are kept and the rest pruned — retention is the
server's job now, so every client stops needing delete rights on anything.
Each kept generation has a record beside it in history/, the same meta the
pointer held when it was the head, so that a person can be shown who wrote
which and when, and pick one to go back to. Bundles pushed before records
existed are listed from their names and their files, with no device.
"""

from __future__ import annotations

import hashlib
import json
import re
import threading
import time
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path

from .contract import utc_now

# The same shapes the client validates. An attr becomes a directory name and a
# bundle name becomes a file name, so nothing that does not match is touched.
ATTR_RE = re.compile(r"^env-[a-z0-9][a-z0-9_-]*$")
# The token store's name shape. A user becomes a directory beside other
# users' directories, so nothing looser may pass; the leading class also
# keeps it from ever colliding with the dot-prefixed .tokens dir.
USER_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
GEN_RE = re.compile(r"^\d{6}-[0-9a-f]{12}\.tar\.zst$")

# Three was enough to recover from a bad sync, not to pick a save to go back
# to; bundles are kilobytes to a few megabytes.
DEFAULT_KEEP = 10
DEFAULT_MAX_BYTES = 64 * 1024 * 1024


@dataclass
class Publish:
    """What a save() decided: the meta that is now current, and whether the
    caller's bundle became it. `status` is 200 when it did (or was already the
    head), 409 when it was refused, and then `meta` is the head that was
    already there -- everything a client needs to explain the refusal."""

    status: int
    meta: dict


@dataclass
class SavesStore:
    root: Path
    keep: int = DEFAULT_KEEP
    max_bytes: int = DEFAULT_MAX_BYTES
    clock: Callable[[], float] = time.time
    # One lock for the whole store: a handful of machines pushing kilobytes do
    # not need finer grain, and one lock cannot deadlock with itself.
    _lock: threading.Lock = field(default_factory=threading.Lock)

    # --- reading -------------------------------------------------------------

    def _attr_dir(self, user: str, attr: str) -> Path:
        if not USER_RE.match(user):
            raise ValueError(f"invalid user name: {user}")
        if not ATTR_RE.match(attr):
            raise ValueError(f"invalid environment name: {attr}")
        return self.root / user / attr

    def meta(self, user: str, attr: str) -> dict | None:
        """The current pointer, or None when nothing has been pushed."""
        path = self._attr_dir(user, attr) / "current.json"
        try:
            loaded = json.loads(path.read_text())
        except FileNotFoundError:
            return None
        except (OSError, ValueError) as error:
            raise OSError(f"unreadable pointer for {attr}: {error}") from error
        bundle = loaded.get("bundle", "")
        # The pointer is data on disk, and disks get edited: nothing in it is
        # trusted to become a path without passing the same shape checks a
        # request would.
        if not (isinstance(bundle, str) and bundle.startswith("gen/") and GEN_RE.match(bundle[4:])):
            raise OSError(f"the pointer for {attr} names a bundle it should not: {bundle!r}")
        return loaded

    def bundle_path(self, user: str, attr: str) -> Path | None:
        """Where the current bundle's bytes are, or None when there are none."""
        meta = self.meta(user, attr)
        if meta is None:
            return None
        path = self._attr_dir(user, attr) / meta["bundle"]
        return path if path.is_file() else None

    def history(self, user: str, attr: str) -> list[dict]:
        """The kept generations, newest first, each marked whether it is the
        head. Empty when nothing has been pushed."""
        gen_dir = self._attr_dir(user, attr) / "gen"
        if not gen_dir.is_dir():
            return []
        current = self.meta(user, attr)
        head = current["generation"] if current is not None else None
        names = sorted((p.name for p in gen_dir.iterdir() if GEN_RE.match(p.name)), reverse=True)
        return [{**self._record(user, attr, name), "current": int(name[:6]) == head} for name in names]

    def listing(self, user: str, known: dict[str, str] | None = None) -> list[dict]:
        """Every environment this user has pushed, with what a browser needs to
        show conflicts: the head, who has written, forced overwrites, and --
        when the caller says which hash it holds per environment (`known`) --
        where that copy stands against the head.

        `sync` is "in_sync" (the caller holds the head), "behind" (it holds an
        older kept generation, so a pull fast-forwards), "diverged" (it holds
        something the server does not keep as an ancestor: pushing needs a
        decision) or None (the caller did not say).
        """
        known = known or {}
        user_dir = self.root / user
        if not USER_RE.match(user):
            raise ValueError(f"invalid user name: {user}")
        if not user_dir.is_dir():
            return []
        out = []
        for attr_dir in sorted(p for p in user_dir.iterdir() if ATTR_RE.match(p.name) and p.is_dir()):
            attr = attr_dir.name
            head = self.meta(user, attr)
            if head is None:
                continue
            kept = self.history(user, attr)
            hashes = {r["generation"]: r["hash"] for r in kept}
            overwritten = self._forced_over(user, attr)
            mine = known.get(attr)
            if mine is None:
                sync = None
            elif mine == head["hash"]:
                sync = "in_sync"
            elif mine in hashes.values():
                sync = "behind"
            else:
                sync = "diverged"
            out.append(
                {
                    "attr": attr,
                    "head": {k: head.get(k, "") for k in ("generation", "hash", "size", "device", "written_at")},
                    "generations": len(kept),
                    "devices": sorted({r["device"] for r in kept if r["device"]}),
                    "overwritten_generations": overwritten,
                    "has_conflict": bool(overwritten) or sync == "diverged",
                    "sync": sync,
                }
            )
        return out

    def _forced_over(self, user: str, attr: str) -> list[int]:
        """Generations that a forced push replaced, from the kept records."""
        replaced = set()
        for path in (self._attr_dir(user, attr) / "history").glob("*.json"):
            try:
                over = json.loads(path.read_text()).get("forced_over")
            except (OSError, ValueError, AttributeError):
                continue
            if isinstance(over, int):
                replaced.add(over)
        return sorted(replaced)

    def generation_path(self, user: str, attr: str, generation: int) -> tuple[Path, dict] | None:
        """A kept generation's bytes and record, or None when retention has
        dropped it or it never was."""
        gen_dir = self._attr_dir(user, attr) / "gen"
        prefix = f"{generation:06d}-"
        if generation < 1 or not gen_dir.is_dir():
            return None
        for path in gen_dir.iterdir():
            if path.name.startswith(prefix) and GEN_RE.match(path.name):
                return path, self._record(user, attr, path.name)
        return None

    def _record(self, user: str, attr: str, name: str) -> dict:
        """What is known of one generation: its record, or what its name and
        file say when it predates records."""
        stem = name.removesuffix(".tar.zst")
        try:
            loaded = json.loads((self._attr_dir(user, attr) / "history" / f"{stem}.json").read_text())
            if loaded.get("bundle") == f"gen/{name}":
                return {key: loaded[key] for key in ("generation", "hash", "size", "device", "written_at")}
        except (OSError, ValueError, KeyError):
            pass
        bundle = self._attr_dir(user, attr) / "gen" / name
        stat = bundle.stat()
        return {
            "generation": int(name[:6]),
            "hash": hashlib.sha256(bundle.read_bytes()).hexdigest(),
            "size": stat.st_size,
            "device": "",
            "written_at": utc_now(stat.st_mtime),
        }

    # --- writing -------------------------------------------------------------

    def save(self, user: str, attr: str, body: bytes, parent: str, device: str, *, force: bool = False) -> Publish:
        """Advance the head, or refuse with what is there.

        The rules, in the order they are applied:
          * the same bytes again is a success that changes nothing — pushing
            twice must stay free;
          * a parent that is not the current head is a 409, unless forced —
            and even forced, the losing generation stays until retention ages
            it out;
          * the bundle is durable on disk before the pointer names it, so the
            worst an interruption can leave behind is an orphan file.
        """
        with self._lock:
            current = self.meta(user, attr)
            digest = hashlib.sha256(body).hexdigest()

            if current is not None and digest == current["hash"]:
                return Publish(200, current)
            if current is not None and not force and parent != current["hash"]:
                return Publish(409, current)

            generation = (current["generation"] if current is not None else 0) + 1
            name = f"{generation:06d}-{digest[:12]}.tar.zst"
            gen_dir = self._attr_dir(user, attr) / "gen"
            gen_dir.mkdir(parents=True, exist_ok=True)

            bundle = gen_dir / name
            tmp = bundle.with_suffix(".part")
            tmp.write_bytes(body)
            tmp.replace(bundle)

            meta = {
                "version": 1,
                "attr": attr,
                "generation": generation,
                "parent": current["hash"] if current is not None else "",
                "hash": digest,
                "bundle": f"gen/{name}",
                "size": len(body),
                "device": device,
                "written_at": utc_now(self.clock()),
            }
            if current is not None and parent != current["hash"]:
                # Only reachable forced: the caller did not descend from the
                # head, and the generation it replaced is marked so a listing
                # can show that a fork was overwritten.
                meta["forced_over"] = current["generation"]
            history_dir = self._attr_dir(user, attr) / "history"
            history_dir.mkdir(exist_ok=True)
            record = history_dir / f"{name.removesuffix('.tar.zst')}.json"
            tmp = record.with_suffix(".part")
            tmp.write_text(json.dumps(meta))
            tmp.replace(record)

            pointer = self._attr_dir(user, attr) / "current.json"
            tmp = pointer.with_suffix(".part")
            tmp.write_text(json.dumps(meta))
            tmp.replace(pointer)

            self._prune(user, attr, keep_name=name)
            return Publish(200, meta)

    def _prune(self, user: str, attr: str, keep_name: str) -> None:
        """Drop all but the newest few generations.

        The one the pointer names is never deleted whatever the arithmetic
        says, and a file not shaped like a generation is not ours to delete.
        Zero-padded names make lexical order age order.
        """
        gen_dir = self._attr_dir(user, attr) / "gen"
        names = sorted(p.name for p in gen_dir.iterdir() if GEN_RE.match(p.name))
        history_dir = self._attr_dir(user, attr) / "history"
        for name in names[: max(0, len(names) - self.keep)]:
            if name != keep_name:
                (gen_dir / name).unlink(missing_ok=True)
                (history_dir / f"{name.removesuffix('.tar.zst')}.json").unlink(missing_ok=True)
