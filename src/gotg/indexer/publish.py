"""Publishing catalog rows to the GOTG service — the indexer's new back half.

Where execute.py materializes files under /Games, this names the raw sources
in the catalog: every published entry points at the bytes the torrent already
has, plus the classifier's handler so the client knows what recipe turns them
into a runnable game. Both halves run side by side (dual-publish) until the
cutover; nothing here writes to any filesystem.

Hashing is the expensive pass, so the full catalog view is fetched once at
run start and a member whose (path, size, mtime) matches its stored row keeps
the stored hash. A hardlink entry gets its digest for free — execute.py
already hashed the destination, which is the same inode.
"""

from __future__ import annotations

import errno
import json
import logging
import socket
import ssl
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

from .._http import NO_REDIRECT_OPENER
from ..contract import EXTRAS_PREFIX, LINK_HANDLERS, SHA256_RE, is_extra, valid_filename
from . import execute as ex
from . import plan as pl
from .slugify import title_slug

log = logging.getLogger("gotg.publish")

TIMEOUT = 30

# Seconds slept before each retry of a transient failure. A one-off DNS miss
# on the cluster (2026-12-30) skipped three entries until the next weekly run.
RETRY_DELAYS = (1, 2, 4)
RETRY_STATUSES = frozenset({502, 503, 504})
_UNREACHABLE_ERRNOS = frozenset({errno.ENETUNREACH, errno.EHOSTUNREACH})


class PublishError(Exception):
    """One entry could not be published — per-entry, never fatal to a run."""


class Collision(PublishError):
    """The service holds this id for different bytes — the same error the
    hardlink no-clobber used to surface, answered as a 409."""


def _transient(error: Exception) -> bool:
    """Whether a failed request is worth sending again."""
    if isinstance(error, urllib.error.HTTPError):
        return error.code in RETRY_STATUSES
    if isinstance(error, urllib.error.URLError):
        error = error.reason
    # SSLError is an OSError, but a bad certificate stays bad.
    if not isinstance(error, OSError) or isinstance(error, ssl.SSLError):
        return False
    return isinstance(error, socket.gaierror | ConnectionError | TimeoutError) or error.errno in _UNREACHABLE_ERRNOS


def _error_body(error: urllib.error.HTTPError) -> dict:
    try:
        return json.loads(error.read() or b"{}")
    except json.JSONDecodeError:
        return {}


class CatalogAPI:
    def __init__(self, url: str, token: str, *, opener=NO_REDIRECT_OPENER, sleep=time.sleep, delays=None):
        self.url = url.rstrip("/")
        self.token = token
        self.opener = opener
        self.sleep = sleep
        self.delays = RETRY_DELAYS if delays is None else tuple(delays)

    def _call(self, method: str, path: str, payload: dict | None = None, *, retry: bool = True) -> tuple[int, dict]:
        delays = self.delays if retry else ()
        for attempt, delay in enumerate((*delays, None), start=1):
            try:
                return self._once(method, path, payload)
            except (urllib.error.URLError, OSError) as error:
                if delay is not None and _transient(error):
                    log.info("%s %s: %s; retrying in %ss", method, path, error, delay)
                    self.sleep(delay)
                    continue
                if isinstance(error, urllib.error.HTTPError):
                    return error.code, _error_body(error)
                tries = f" after {attempt} attempts" if attempt > 1 else ""
                raise PublishError(f"the catalog API is unreachable{tries}: {error}") from error
        raise AssertionError("the last attempt always returns or raises")

    def _once(self, method: str, path: str, payload: dict | None) -> tuple[int, dict]:
        request = urllib.request.Request(
            f"{self.url}{path}",
            data=json.dumps(payload).encode() if payload is not None else None,
            method=method,
        )
        request.add_header("Authorization", f"Bearer {self.token}")
        try:
            with self.opener.open(request, timeout=TIMEOUT) as response:  # noqa: S310
                return response.status, json.loads(response.read() or b"{}")
        except urllib.error.HTTPError as error:
            if error.code in RETRY_STATUSES:
                raise
            return error.code, _error_body(error)
        except json.JSONDecodeError as error:
            raise PublishError(f"the catalog API is unreachable: {error}") from error

    def full_view(self) -> dict:
        status, body = self._call("GET", "/catalog?full=1")
        if status != 200:
            raise PublishError(f"could not fetch the catalog (HTTP {status})")
        return body

    def put(self, platform: str, game_id: str, payload: dict) -> dict:
        status, body = self._call("PUT", f"/catalog/{platform}/{game_id}", payload)
        if status == 409:
            raise Collision(f"{platform}/{game_id} already points at different bytes: {body.get('error', 'conflict')}")
        if status != 200:
            raise PublishError(f"PUT {platform}/{game_id} failed (HTTP {status}): {body.get('error', '')}")
        return body

    def touch(self, keys: list[tuple[str, str]]) -> int:
        """Say "still here" for entries this run did not change.

        One request for all of them: the rows are identical to what is stored,
        and re-PUTting each one to advance a timestamp is what made an import
        of an unchanged library take minutes.
        """
        if not keys:
            return 0
        games = [f"{platform}/{game_id}" for platform, game_id in keys]
        status, body = self._call("POST", "/catalog/seen", {"games": games})
        if status != 200:
            raise PublishError(f"could not mark {len(games)} entries as seen (HTTP {status})")
        return int(body.get("seen", 0))

    def sweep(self, since: str) -> dict:
        # Not retried: a sweep that timed out may already have run.
        status, body = self._call("POST", "/catalog/sweep", {"since": since}, retry=False)
        if status == 409:
            # The rail: too much of the catalog would read as vanished. That
            # verdict belongs to a person, so it is reported, never confirmed
            # away automatically.
            raise PublishError(body.get("error", "sweep refused"))
        if status != 200:
            raise PublishError(f"sweep failed (HTTP {status}): {body.get('error', '')}")
        return body


@dataclass(frozen=True)
class _Member:
    name: str
    path: Path


def extras_prefix(op: pl.Op) -> str:
    """Where one update or DLC release's members live on the base entry.

    Named by role and version, so a re-released update of the same version
    replaces the earlier one; an unversioned release falls back to its own name.
    """
    tail = op.version or title_slug(Path(op.src).name.rsplit(".", 1)[0]) or "release"
    return f"{EXTRAS_PREFIX}{op.role}_{tail}/"


def _kept_extras(stored: dict | None, *, dropping: str = "") -> list[dict]:
    """The extras a stored entry carries that still exist, minus one release."""
    if not stored:
        return []
    return [
        f
        for f in stored.get("files", [])
        if is_extra(f["name"]) and not (dropping and f["name"].startswith(dropping)) and Path(f["path"]).is_file()
    ]


def _members(op: pl.Op) -> list[_Member]:
    """The raw source files behind one op, named as the catalog will name them.

    A hardlinked single file travels under its canonical filename — the whole
    point of the catalog is that the id contract stops depending on renames.
    Everything else keeps its real names: a recipe needs the volume set or
    the archive exactly as released.
    """
    src = Path(op.src)
    if op.action == pl.ACTION_ATTACH:
        prefix = extras_prefix(op)
        files = [src] if src.is_file() else [f for f in sorted(src.iterdir()) if f.is_file()]
        return [_Member(prefix + f.name, f) for f in files]
    if op.action == pl.ACTION_HARDLINK:
        return [_Member(Path(op.dst).name, src)]
    if op.action in (pl.ACTION_CONVERT,) or (op.action == pl.ACTION_EXTRACT and src.is_file()):
        return [_Member(src.name, src)]
    if op.action == pl.ACTION_EXTRACT:
        # A scene release: the volume set, the sfv beside it, and whatever
        # else shipped — the client's recipe picks what it needs.
        return [_Member(f.name, f) for f in sorted(src.iterdir()) if f.is_file()]
    if op.action == pl.ACTION_ARCHIVE:
        # A game that is a tree, fetched as a tree: names are relative paths.
        return [_Member(f.relative_to(src).as_posix(), f) for f in sorted(src.rglob("*")) if f.is_file()]
    return []


# What an entry says about which game it is a release of. Sent only when the
# planner knows; the catalog then falls back on the id (catalog.release_of).
RELEASE_FIELDS = ("group", "revision", "languages")


def _release_fields(source) -> dict:
    get = source.get if isinstance(source, dict) else lambda k: getattr(source, k, "")
    return {k: get(k) for k in RELEASE_FIELDS if get(k)}


def _rows_match(stored: dict | None, handler: str, title: str, files: list[dict], release: dict | None = None) -> bool:
    """Whether the catalog already holds exactly this entry.

    Compared field by field rather than by a hash of the payload: the stored
    view is the service's own shape, and a key it stops sending would
    otherwise read as "everything changed" and quietly undo the skip.
    """
    if stored is None:
        return False
    if stored.get("handler") != handler or stored.get("title") != title:
        return False
    if release is not None and any((stored.get(k) or "") != release.get(k, "") for k in RELEASE_FIELDS):
        return False

    def key(rows) -> list[tuple]:
        return sorted(
            (
                str(row.get("name")),
                str(row.get("path")),
                int(row.get("size_bytes") or 0),
                int(row.get("mtime") or 0),
                row.get("sha256"),
            )
            for row in rows
        )

    return key(stored.get("files", [])) == key(files)


class Publisher:
    def __init__(self, api: CatalogAPI, *, allow_unhashed: bool = False):
        self.api = api
        self.allow_unhashed = allow_unhashed
        # (platform, id, name) -> stored file row, for the hash skip.
        self.published_this_run: set[tuple[str, str]] = set()
        # Entries this run found unchanged. They still have to be marked as
        # seen, or the sweep reports the whole untouched library as vanished —
        # but that is one request at the end rather than one PUT each.
        self.unchanged: set[tuple[str, str]] = set()
        self.known: dict[tuple[str, str, str], dict] = {}
        # (platform, id) -> the whole stored entry: what an update attaches to,
        # and where a base being republished finds the extras it already has.
        self.rows: dict[tuple[str, str], dict] = {}
        for game in self.api.full_view().get("games", []):
            self.rows[(game["platform"], game["id"])] = game
            for row in game.get("files", []):
                self.known[(game["platform"], game["id"], row["name"])] = row

    def _digest(self, op: pl.Op, member: _Member, stat, checksum: bool) -> str | None:
        # The stored hash must exist to short-circuit: an entry published
        # under --allow-unhashed must acquire its hash on the next hashing
        # run, not match its way out of ever getting one.
        stored = self.known.get((op.platform, op.entry_id, member.name))
        if (
            stored
            and stored.get("sha256")
            and stored.get("path") == str(member.path)
            and stored.get("size_bytes") == stat.st_size
            and stored.get("mtime") == int(stat.st_mtime)
        ):
            return stored["sha256"]
        if not checksum:
            return None
        if op.action == pl.ACTION_HARDLINK:
            # The destination hash execute.py computed is this inode's hash —
            # but only if it still is this inode, and the sidecar is shaped
            # like a hash. Anything suspect falls through to hashing: this
            # value becomes the ETag resumes validate against, so a stale one
            # is worse than a slow one.
            sidecar = Path(op.dst + ".sha256")
            try:
                if sidecar.is_file():
                    text = sidecar.read_text().strip()
                    if SHA256_RE.fullmatch(text) and Path(op.dst).stat().st_ino == stat.st_ino:
                        return text
            except OSError:
                pass
        return ex.sha256_file(member.path)

    def publish(self, result: ex.Result, *, checksum: bool = True) -> None:
        """One executed op becomes one catalog entry. Raises PublishError."""
        op = result.op
        if op.action in (pl.ACTION_SKIP, pl.ACTION_MANUAL) or not result.ok or not op.entry_id:
            return

        try:
            members = _members(op)
        except OSError as error:
            # A torrent pruned between execute and publish: per-entry, like
            # every other publish failure, never the whole run's problem.
            raise PublishError(f"cannot enumerate {op.src!r}: {error}") from error

        files = []
        for member in members:
            if not valid_filename(member.name):
                raise PublishError(f"member name violates the contract: {member.name!r}")
            try:
                stat = member.path.stat()
            except OSError as error:
                raise PublishError(f"cannot stat {member.path}: {error}") from error
            digest = self._digest(op, member, stat, checksum)
            if digest is None and not self.allow_unhashed:
                raise PublishError(
                    f"no hash for {member.name} and --allow-unhashed is not set: "
                    "bytes served straight off the torrent tree deserve a verifier"
                )
            files.append(
                {
                    "name": member.name,
                    "path": str(member.path),
                    "size_bytes": stat.st_size,
                    "mtime": int(stat.st_mtime),
                    "sha256": digest,
                }
            )
        if not files:
            raise PublishError(f"{op.entry_id}: nothing to publish behind {op.src}")

        key = (op.platform, op.entry_id)
        stored = self.rows.get(key)
        if op.action != pl.ACTION_ATTACH:
            files = _stored_paths(files, stored)
        if op.action == pl.ACTION_ATTACH:
            if stored is None:
                raise PublishError(f"{op.entry_id}: no base game in the catalog to attach this {op.role} to")
            prefix = extras_prefix(op)
            before = {f["path"] for f in stored["files"] if f["name"].startswith(prefix)}
            if before and before != {f["path"] for f in files}:
                # A PROPER of the same version is the usual reason; a second
                # source claiming a release is the other, so it is said.
                log.warning("%s: %s now comes from %s, replacing %s", op.entry_id, prefix, op.src, sorted(before)[0])
            payload = {
                **_release_fields(stored),
                "handler": stored["handler"],
                "title": stored["title"],
                "files": [f for f in stored["files"] if not is_extra(f["name"])]
                + _kept_extras(stored, dropping=extras_prefix(op))
                + files,
            }
        else:
            payload = {
                **_release_fields(op),
                "handler": op.handler,
                "title": op.title or op.entry_id,
                "files": files + _kept_extras(stored),
            }

        release = {k: payload[k] for k in RELEASE_FIELDS if k in payload}
        if _rows_match(stored, payload["handler"], payload["title"], payload["files"], release):
            # Identical to what is stored. Nothing to write; it still has to be
            # said to have been seen, which happens once for all of these.
            self.unchanged.add(key)
            self.published_this_run.add(key)
            return

        self.api.put(op.platform, op.entry_id, payload)
        self.rows[key] = {"platform": op.platform, "id": op.entry_id, **payload}
        self.published_this_run.add(key)

    def touch(self) -> int:
        """Mark everything this run found unchanged as seen. One request."""
        seen = self.api.touch(sorted(self.unchanged))
        self.unchanged.clear()
        return seen

    def sweep(self, since: str) -> None:
        report = self.api.sweep(since)
        for row in report.get("vanished", []):
            log.warning(
                "catalog entry not seen by this scan: %s/%s (last seen %s)",
                row.get("platform"),
                row.get("id"),
                row.get("seen_at"),
            )


def diff_catalog(manifest_entries: dict, api: CatalogAPI) -> list[str]:
    """The Phase 3 gate: every manifest entry mapped in the catalog, or said why not.

    Equality only holds for the hardlink majority — a derived manifest entry
    (an RVZ, a WiiU zip) corresponds to a raw catalog entry whose recipe will
    produce the equivalent artifact, so those check id-presence and handler
    shape, not bytes.
    """
    catalog = {(game["platform"], game["id"]): game for game in api.full_view().get("games", [])}
    problems: list[str] = []

    seen = set()
    for entry in manifest_entries.values():
        key = (entry.platform, entry.game_id)
        seen.add(key)
        game = catalog.get(key)
        if game is None:
            problems.append(f"missing from catalog: {entry.platform}/{entry.game_id}")
            continue
        if game["handler"] not in LINK_HANDLERS:
            continue  # derived: the recipe replaces the byte comparison
        # A link entry is one member -- plus whatever extras ride on it, which
        # are attached releases, not the game: a Switch cartridge with its
        # update, an N64 game with a texture pack.
        members = [m for m in game.get("files", []) if not is_extra(m.get("name", ""))]
        if len(members) != 1:
            problems.append(f"link entry with {len(members)} members: {entry.platform}/{entry.game_id}")
            continue
        member = members[0]
        if entry.sha256 and member.get("sha256") and entry.sha256 != member["sha256"]:
            problems.append(f"hash mismatch: {entry.platform}/{entry.game_id}")
        elif entry.size_bytes != member.get("size_bytes"):
            problems.append(f"size mismatch: {entry.platform}/{entry.game_id}")

    for key in sorted(set(catalog) - seen):
        problems.append(f"in catalog but not the manifest: {key[0]}/{key[1]}")
    return problems


def _stored_paths(files: list[dict], stored: dict | None) -> list[dict]:
    """Members named by the stored path when it is the same file, so a hardlink is not re-pointed.

    The games-root pass names a hardlink by its /Games path; the torrent pass by the
    torrent's. The catalog refuses the second as different bytes (2026-12-30).
    """
    kept = [Path(f["path"]) for f in (stored or {}).get("files", []) if not is_extra(f["name"])]
    out = []
    for f in files:
        same = next((p for p in kept if _samefile(p, Path(f["path"]))), None)
        out.append({**f, "path": str(same)} if same is not None else f)
    return out


def _samefile(a: Path, b: Path) -> bool:
    try:
        return a.samefile(b)
    except OSError:
        return False


def held_paths(rows: dict) -> frozenset[str]:
    """Every path a stored entry names as the game itself: what the planner must not re-point."""
    return frozenset(f["path"] for row in rows.values() for f in row.get("files", []) if not is_extra(f["name"]))


def _same_bytes(local: Path, stored: dict | None) -> bool:
    """Whether the stored entry already names these bytes, through the torrent the hardlink came from."""
    return any(not is_extra(f["name"]) and _samefile(Path(f["path"]), local) for f in (stored or {}).get("files", []))


def publish_games_root(publisher: Publisher, entries: dict, cfg) -> tuple[int, int]:
    """Publish rows for manifest entries whose bytes now live only in /Games.

    The torrent pass covers what still seeds; everything older survives as the
    hardlinks the importer made, so the tree itself is the raw source. The
    manifest gates the walk — keys and firmware never entered it, so they can
    never become catalog entries here. Returns (published, errors).
    """
    published = errors = 0
    for entry in entries.values():
        key = (entry.platform, entry.game_id)
        if key in publisher.published_this_run or entry.type != "file":
            continue
        local = cfg.games_root / Path(entry.path).relative_to(cfg.path_prefix)
        try:
            if not valid_filename(local.name):
                raise PublishError(f"member name violates the contract: {local.name!r}")
            st = local.stat()
            sha = entry.sha256
            if not sha and not publisher.allow_unhashed:
                sha = ex.sha256_file(local)
            handler = "single_file"
            title = entry.title or entry.game_id
            files = [
                {
                    "name": local.name,
                    "path": str(local),
                    "size_bytes": st.st_size,
                    "mtime": int(st.st_mtime),
                    "sha256": sha,
                }
            ] + _kept_extras(publisher.rows.get(key))
            # A hardlink still published under its torrent's path is the same
            # bytes: re-PUTting it under /Games is a 409 (414 of them, 2026-12-30).
            if _rows_match(publisher.rows.get(key), handler, title, files) or _same_bytes(
                local, publisher.rows.get(key)
            ):
                # The common case by a mile: most of the library is hardlinks
                # nobody has touched since the day they were made.
                publisher.unchanged.add(key)
                continue
            payload = {"handler": handler, "title": title, "files": files}
            publisher.api.put(entry.platform, entry.game_id, payload)
            # Known to the rest of this run: an attach that follows -- a pack
            # for a game this pass just created on a fresh catalog -- finds
            # its base here rather than failing for want of it.
            publisher.rows[key] = {"platform": entry.platform, "id": entry.game_id, **payload}
            published += 1
        except (OSError, PublishError) as error:
            log.error("games-root publish %s: %s", entry.game_id, error)
            errors += 1
    return published, errors
