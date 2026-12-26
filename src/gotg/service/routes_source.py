"""`/source`: GOTG's own repository, for a library flake to pin while it is private.

    GET /source/<branch or commit>   the tree at that commit, as a tarball
    GET /install.sh, /uninstall.sh   master's scripts, before authentication

A tarball answers with Nix's lockable-tarball `Link: <...>; rel="immutable"`,
so `nix flake update` locks the commit a branch is at, and `gotg update` asks
the same URL what is latest. Any token reads it: the source holds no secret,
and a person's GOTG token is the only credential they are given.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import tempfile
import threading
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime
from pathlib import Path

from .config import TIMEOUT, USER_AGENT

REV_RE = re.compile(r"^[0-9a-f]{40}$")
# A branch as git allows it closely enough; no "..", no leading "-" or "/".
REF_RE = re.compile(r"^(?!.*\.\.)(?![-/])[A-Za-z0-9._/-]{1,200}(?<!/)$")
SCRIPTS = ("install.sh", "uninstall.sh")
SCRIPT_BRANCH = "master"
CHUNK = 1 << 16
# Before authentication, so anybody can ask: a minute's copy keeps polling
# from spending the server's GitHub rate limit.
SCRIPT_TTL = 60.0

_fill_lock = threading.Lock()
_scripts: dict[str, tuple[float, bytes]] = {}
_scripts_lock = threading.Lock()


class SourceMissing(Exception):
    """GitHub knows no such branch or commit."""


def source_ref(rest: str) -> str | None:
    """The branch or commit a /source path names, or None; `.tar.gz` is optional."""
    ref = urllib.parse.unquote(rest.partition("?")[0]).strip("/")
    ref = ref.removesuffix(".tar.gz")
    return ref if REF_RE.match(ref) else None


def immutable_url(base: str, rev: str, last_modified: int) -> str:
    """The locked URL Nix records; its rev and lastModified become the input's."""
    return f"{base}/source/{rev}.tar.gz?rev={rev}&lastModified={last_modified}"


def commit_stamp(commit: dict) -> int:
    """A GitHub commit's committer date as seconds, which flakes call lastModified."""
    date = commit.get("commit", {}).get("committer", {}).get("date", "")
    try:
        return int(datetime.fromisoformat(date.replace("Z", "+00:00")).timestamp())
    except ValueError:
        return 0


class SourceRoutes:
    def _github(self, path: str, accept: str = "application/vnd.github+json"):
        request = urllib.request.Request(f"{self.config.source_api_url}/repos/{self.config.source_repo}/{path}")
        request.add_header("Accept", accept)
        request.add_header("User-Agent", USER_AGENT)
        if self.config.source_token:
            request.add_header("Authorization", f"Bearer {self.config.source_token}")
        try:
            return urllib.request.urlopen(request, timeout=TIMEOUT)
        except urllib.error.HTTPError as error:
            error.close()
            # 422 is GitHub's answer for a ref that is not one.
            if error.code in (404, 422):
                raise SourceMissing(path) from None
            raise

    def _source_commit(self, ref: str) -> tuple[str, int]:
        with self._github(f"commits/{urllib.parse.quote(ref, safe='')}") as response:
            commit = json.loads(response.read())
        return commit["sha"], commit_stamp(commit)

    def _source_tarball(self, rev: str) -> Path:
        """The tarball of `rev`, fetched once into the cache (or a scratch file)."""
        cache = Path(self.config.source_cache_dir) if self.config.source_cache_dir else None
        if cache is not None:
            kept = cache / f"{rev}.tar.gz"
            if kept.is_file():
                return kept
        where = cache or Path(tempfile.gettempdir())
        where.mkdir(parents=True, exist_ok=True)
        # One fill at a time: a dozen Decks updating at once cost one download.
        with _fill_lock:
            if cache is not None and kept.is_file():
                return kept
            fd, partial = tempfile.mkstemp(dir=where, prefix=".source-", suffix=".part")
            try:
                with os.fdopen(fd, "wb") as out, self._github(f"tarball/{rev}") as response:
                    shutil.copyfileobj(response, out, CHUNK)
                if cache is None:
                    return Path(partial)
                os.replace(partial, kept)
                return kept
            except BaseException:
                Path(partial).unlink(missing_ok=True)
                raise

    def _source_base(self) -> str:
        if self.config.public_url:
            return self.config.public_url
        host = self.headers.get("Host", "")
        proto = self.headers.get("X-Forwarded-Proto", "http")
        return f"{proto}://{host}"

    def _source(self, rest: str) -> None:
        if self.command not in ("GET", "HEAD"):
            self._problem(405, "/source is read-only")
            return
        if not self.config.source_repo:
            self._problem(503, "this service serves no source")
            return
        ref = source_ref(rest)
        if ref is None:
            self._problem(404, "/source/<branch or commit> is all there is")
            return
        try:
            rev, stamp = self._source_commit(ref)
        except SourceMissing:
            self._problem(404, f"the repository has no {ref}")
            return
        except (urllib.error.URLError, OSError, ValueError, KeyError) as error:
            self._problem(502, f"github unreachable: {error}")
            return

        headers = {
            "Link": f'<{immutable_url(self._source_base(), rev, stamp)}>; rel="immutable"',
            "ETag": f'"{rev}"',
            # A branch moves; a commit never does. Never "public": the source
            # is private, and a shared cache must not hand it to a caller with no token.
            "Cache-Control": "private, max-age=31536000, immutable" if ref == rev else "private, no-cache",
        }
        if self.headers.get("If-None-Match", "").strip() == f'"{rev}"':
            self.send_response(304)
            for name, value in headers.items():
                self.send_header(name, value)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.command == "HEAD":
            self._send(200, b"", "application/gzip", headers)
            return
        try:
            path = self._source_tarball(rev)
        except (urllib.error.URLError, OSError, SourceMissing) as error:
            self._problem(502, f"could not fetch {rev}: {error}")
            return
        try:
            self._send_source_file(path, headers)
        finally:
            if not self.config.source_cache_dir:
                path.unlink(missing_ok=True)

    def _send_source_file(self, path: Path, headers: dict[str, str]) -> None:
        with path.open("rb") as body:
            self.send_response(200)
            self.send_header("Content-Type", "application/gzip")
            self.send_header("Content-Length", str(path.stat().st_size))
            for name, value in headers.items():
                self.send_header(name, value)
            self.end_headers()
            try:
                shutil.copyfileobj(body, self.wfile, CHUNK)
            except OSError:
                self.close_connection = True

    def _source_script(self, name: str) -> None:
        """master's install or uninstall script: it holds no secret, and comes first."""
        self.close_connection = True
        if not self.config.source_repo:
            self._problem(503, "this service serves no source")
            return
        now = self.monotonic()
        with _scripts_lock:
            kept = _scripts.get(name)
        if kept is not None and now - kept[0] < SCRIPT_TTL:
            body = kept[1]
        else:
            try:
                with self._github(f"contents/{name}?ref={SCRIPT_BRANCH}", "application/vnd.github.raw") as response:
                    body = response.read()
            except SourceMissing:
                self._problem(404, f"master has no {name}")
                return
            except (urllib.error.URLError, OSError) as error:
                self._problem(502, f"github unreachable: {error}")
                return
            with _scripts_lock:
                _scripts[name] = (now, body)
        self._send(200, body, "text/x-shellscript; charset=utf-8", {"Cache-Control": "no-cache"})
