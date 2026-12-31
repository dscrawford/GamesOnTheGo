"""The GOTG service: one endpoint holding the credentials and the saves.

Two jobs, one bearer token, one deployment.

The first is a reverse proxy for the artwork APIs. Every machine that runs
`gotg steam art` otherwise needs its own SteamGridDB key, and IGDB is worse:
its access token is minted from a client id and secret and expires in about
sixty days, so each client would have to hold two secrets and implement a
refresh. Putting one service in front of both turns that into a single
credential to rotate, in a Secret, in one place. It is a reverse proxy rather
than a forward one: a client does not configure it and then reach arbitrary
destinations through it, it simply *is* the API as far as the client is
concerned — it sends its own token, and this swaps in the real one.

Which makes the important property this: **the client's token must never reach
an upstream, and an upstream's key must never reach a client.** Most of the
proxy half is in service of that.

The second is the saves store — see saves.py. It lives here rather than on a
separate WebDAV endpoint because a store with one process in front of it can
decide conflicts atomically, which a dumb blob store never could, and because
one service means a client is configured once: the same url and token that
fetch artwork carry saves.

Authentication is not optional. This sits on the public internet behind an
ingress, and an open relay would be somebody else's free SteamGridDB quota,
somebody else's save hosting and, eventually, our banned key.

Only the standard library. It is a few hundred requests a week from a handful of
machines; a framework and a WSGI server would be more moving parts than the job
has.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
import hmac
import importlib.metadata
import json
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Callable
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .._http import NO_REDIRECT_OPENER
from ..catalog import CatalogStore
from ..contract import HANDLERS
from ..hosts import HostStore
from ..logs import LogsStore
from ..machines import MachineStore
from ..played import PlayedStore
from ..ports import PortsStore
from ..saves import SavesStore
from ..tokens import TOKEN_RE, TokenStore, valid_scope
from . import admin_page, install_page, web_install
from .artcache import ArtCache
from .config import TIMEOUT, USER_AGENT, Config
from .oauth import OAuth
from .play_builds import PlayBuilds
from .ratelimit import RateLimiter
from .routes_admin import AdminRoutes
from .routes_art import ArtRoutes
from .routes_catalog import CatalogRoutes
from .routes_files import FileRoutes
from .routes_logs import LogsRoutes
from .routes_machines import MachineRoutes
from .routes_oauth import ROUTES as OAUTH_ROUTES
from .routes_oauth import OAuthRoutes
from .routes_play import PlayRoutes
from .routes_played import PlayedRoutes
from .routes_ports import PortsRoutes
from .routes_saves import SavesRoutes
from .routes_static import STATIC_DIR, StaticRoutes, static_file
from .routes_stream import StreamRoutes
from .routes_stream_play import StreamPlayRoutes
from .routes_stream_sessions import StreamSessionRoutes
from .token_cache import TokenCache


def package_version() -> str:
    try:
        return importlib.metadata.version("gotg")
    except importlib.metadata.PackageNotFoundError:
        return "unknown"


# Introspection is an in-cluster hop on every cache miss; a wedged api pod
# must not pin library threads for the full upstream TIMEOUT.
AUTH_TIMEOUT = 3

# The largest request body worth accepting. An IGDB query is a line or two; a
# caller claiming megabytes is broken or trying to make the proxy hold it all
# in memory. nginx caps this too, but the proxy also runs without it — under a
# port-forward, or if the ingress annotation is ever dropped.
MAX_BODY = 64 * 1024

# A catalog entry lists every member file of a game; decrypted WiiU trees run
# to five figures of rows.
CATALOG_MAX_BODY = 8 * 1024 * 1024
# PUT /stream/hosts/<name>/games: up to hosts.MAX_GAMES keys of ~50 bytes.
STREAM_GAMES_MAX_BODY = 2 * 1024 * 1024

# A tile picture. SteamGridDB's 600x900 grids run to a few hundred kilobytes
# and the thumbnails the warmer prefers are a tenth of that; a megabyte is
# already an upload that is not a tile.
ART_MAX_BODY = 4 * 1024 * 1024


def safe_content_type(value: str) -> str:
    """An upstream's Content-Type, made safe to write into our own headers.

    It is the one upstream-controlled value that is echoed back, and a folded
    header arrives with the CRLF still in it — writing that out again is
    response splitting. Truncated at the first control character rather than
    stripped, because everything after one in a folded value was a separate
    header the upstream chose, not part of the type.
    """
    cut = min((i for i, c in enumerate(value) if c in "\r\n"), default=len(value))
    return value[:cut].strip() or "application/octet-stream"


def _cache_get(directory: str, key: str) -> tuple[bytes, str] | None:
    """A remembered answer, or None. A missing kind file is a half-written
    entry from a crash mid-put — treated as absent, rewritten on the miss."""
    try:
        payload = Path(directory, key).read_bytes()
        kind = Path(directory, key + ".kind").read_text().strip()
    except OSError:
        return None
    return (payload, kind or "application/json")


def _cache_put(directory: str, key: str, payload: bytes, kind: str) -> None:
    """Best-effort, atomically: a full or broken disk must cost the cache,
    never the answer. The kind lands first so a reader who can see the body
    can always see its type."""
    try:
        base = Path(directory)
        base.mkdir(parents=True, exist_ok=True)
        for name, data in ((key + ".kind", kind.encode()), (key, payload)):
            tmp = base / (name + ".part")
            tmp.write_bytes(data)
            os.replace(tmp, base / name)
    except OSError:
        pass


def path_climbs(rest: str) -> bool:
    """Whether a path tries to escape the API prefix it will be appended to.

    The path is attacker-controlled input to a request that carries a real
    credential, and it is forwarded still percent-encoded — the upstream is the
    one that decodes it. So the check is on the decoded form, or `%2e%2e`
    climbs exactly as well as `..` while the check watches nothing happen.
    """
    decoded = urllib.parse.unquote(rest.split("?")[0])
    return any(segment == ".." for segment in decoded.split("/"))


def strip_prefix(rest: str, prefix: str) -> str:
    """Allow a caller to include the upstream's own path prefix, or not.

    `gotg steam art --base-url <proxy>/steamgriddb` builds `/api/v2/...` itself,
    because that is what it builds for the real service — so without this the
    proxy would need a client change to be usable at all, which is the one thing
    it was supposed to avoid.
    """
    return rest[len(prefix) :] if rest.startswith(prefix) else rest


def split_route(path: str) -> tuple[str, str]:
    """`(prefix, rest)` of a path with its leading slash removed."""
    prefix, _, rest = path.partition("/")
    # A query on a bare prefix — /catalog?full=1 — otherwise rides along
    # in the prefix and matches no route.
    if "?" in prefix:
        prefix, _, query = prefix.partition("?")
        rest = f"?{query}"
    return prefix, rest


def admin_token_reaches(prefix: str, command: str, listener: str) -> bool:
    """Whether the admin token is taken for this route at all.

    /admin, and the read side of /logs -- but not on the public listener, which
    must not answer to the admin token for anything (an admin session may use
    /admin there; the token stays on the admin listener).
    """
    if prefix == "admin":
        return listener != "public"
    return prefix == "logs" and command in ("GET", "DELETE") and listener != "public"


def scope_reaches(scope: str, prefix: str, rest: str, command: str) -> bool:
    """Whether a download token for `scope` (`<platform>/<id>`) may make this request: reads of
    that game's files and catalog row, and whoami (how a byte host learns the scope), nothing else."""
    if command not in ("GET", "HEAD"):
        return False
    path = rest.partition("?")[0]
    if prefix == "auth":
        return path == "whoami"
    segments = [urllib.parse.unquote(s) for s in path.split("/") if s]
    wanted = scope.split("/")
    if prefix == "games":
        return segments[:2] == wanted
    if prefix == "catalog":
        return segments == wanted
    return False


def body_cap(prefix: str, command: str, store: SavesStore | None, logs: LogsStore | None = None) -> int:
    """The largest request body a route may send.

    A save bundle and a catalog entry are the two bodies allowed to be
    big — a retail WiiU tree runs to ~10k file rows at ~350 bytes each.
    Everything else keeps the small cap, because an IGDB query is a line
    or two.
    """
    if prefix == "saves" and command == "PUT" and store is not None:
        return store.max_bytes
    if prefix == "logs" and command == "PUT" and logs is not None:
        return logs.max_upload_bytes
    if prefix == "catalog" and command in ("PUT", "POST"):
        # PUT: a decrypted WiiU tree runs to five figures of file rows.
        # POST: /catalog/seen names every unchanged entry in one request,
        # which for this library is a few hundred kilobytes of ids.
        return CATALOG_MAX_BODY
    if prefix == "art" and command == "PUT":
        return ART_MAX_BODY
    if prefix == "stream" and command == "PUT":
        return STREAM_GAMES_MAX_BODY
    return MAX_BODY


class Handler(
    PlayRoutes,
    StaticRoutes,
    ArtRoutes,
    SavesRoutes,
    PortsRoutes,
    StreamPlayRoutes,
    StreamSessionRoutes,
    StreamRoutes,
    MachineRoutes,
    PlayedRoutes,
    LogsRoutes,
    CatalogRoutes,
    FileRoutes,
    AdminRoutes,
    OAuthRoutes,
    BaseHTTPRequestHandler,
):
    config: Config
    tokens: TokenCache
    store: SavesStore | None
    logs: LogsStore | None
    ports: PortsStore | None = None
    hosts: HostStore | None = None
    machines: MachineStore | None = None
    played: PlayedStore | None = None
    catalog: CatalogStore | None
    files_dir: Path | None
    ejs_dir: Path | None = None
    play_patches_dir: Path | None = None
    play_roms_dir: Path | None = None
    play_recipes_dir: Path | None = None
    play_builds: PlayBuilds | None = None
    games_dir: Path | None = None
    runtimes_dir: Path | None = None
    streams: threading.BoundedSemaphore
    scans: threading.BoundedSemaphore
    token_store: TokenStore | None
    oauth: OAuth | None
    art: ArtCache | None
    limits: dict[str, RateLimiter]
    auth_cache: dict
    auth_cache_lock: threading.Lock
    listener: str = "both"
    auth_cache_ttl: float
    auth_neg_ttl: float
    clock = staticmethod(time.time)
    monotonic = staticmethod(time.monotonic)
    revision: str = "unknown"
    # The game a download token is for, set by _principal; None for any other principal.
    scope: str | None = None

    server_version = USER_AGENT
    # A stalled stream must not hold a slot forever: without this the socket
    # blocks indefinitely on a client that stopped reading, and a handful of
    # half-dead downloads would pin every stream slot until a restart.
    timeout = 300
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):  # noqa: A002
        # One line per request, without the client token ever being one of the
        # things logged. The path is raw attacker input, so control characters
        # are replaced — a crafted request-target must not write live escape
        # sequences into whoever is tailing the pod logs.
        path = self.path.split("?")[0]
        # A claim code is a live credential riding the URL — a link-preview
        # GET must not park it in the pod log past its single use. (The
        # ingress access log still sees the full path; single-use-atomic
        # claiming is the mitigation there.)
        if path.startswith("/claim/"):
            path = f"/claim/…{path[-4:]}"
        line = f"{self.command} {path} {args[1] if len(args) > 1 else ''}".strip()
        print("".join(c if c.isprintable() else "�" for c in line))

    # --- replies ------------------------------------------------------------

    CORS_METHODS = "GET, HEAD, PUT, POST, DELETE, OPTIONS"
    CORS_HEADERS = "Authorization, Content-Type, Range, If-Range, X-Gotg-Parent, X-Gotg-Device, X-Gotg-Sha256"
    CORS_EXPOSE = (
        "Content-Length, Content-Range, Accept-Ranges, ETag, Retry-After,"
        " X-Gotg-Generation, X-Gotg-Hash, X-Gotg-Revision"
    )

    def _cors_origin(self) -> str | None:
        """The Access-Control-Allow-Origin value for this request, or None.

        Same-origin is the default and needs nothing: a browser sends no
        cross-origin Origin for it, and none of this is ever added. Only an
        Origin the operator listed is echoed, and never on /admin."""
        origin = self.headers.get("Origin")
        allowed = self.config.cors_origins
        if not origin or not allowed or self.path.lstrip("/").startswith("admin"):
            return None
        if "*" in allowed:
            return "*"
        return origin if origin in allowed else None

    def end_headers(self) -> None:
        self.send_header("X-Content-Type-Options", "nosniff")
        # Any client's log of a failure can then say which build it talked to.
        self.send_header("X-Gotg-Revision", self.revision)
        origin = self._cors_origin()
        if origin:
            self.send_header("Access-Control-Allow-Origin", origin)
            self.send_header("Access-Control-Expose-Headers", self.CORS_EXPOSE)
            if origin != "*":
                self.send_header("Vary", "Origin")
        super().end_headers()

    def do_OPTIONS(self) -> None:  # noqa: N802
        """A CORS preflight, answered before authentication: it carries no
        credentials by design. Without a listed Origin it is a bare 204 with no
        Allow-* headers, which the browser reads as a refusal."""
        self.close_connection = True
        self.send_response(204)
        self.send_header("Content-Length", "0")
        if self._cors_origin():
            self.send_header("Access-Control-Allow-Methods", self.CORS_METHODS)
            self.send_header("Access-Control-Allow-Headers", self.CORS_HEADERS)
            self.send_header("Access-Control-Max-Age", "600")
        self.end_headers()

    def _send(self, code: int, body: bytes, content_type: str, extra: dict[str, str] | None = None) -> None:
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for name, value in (extra or {}).items():
            self.send_header(name, value)
        self.end_headers()
        # A HEAD response is bodiless whatever the code: writing the JSON of a
        # 404 here would sit on the kept-alive connection and be parsed as the
        # start of the next response.
        if self.command != "HEAD":
            self.wfile.write(body)

    def _json(self, code: int, obj: object, extra: dict[str, str] | None = None) -> None:
        """Reply with `obj` as JSON.

        Replaces twenty-four hand-written `self._send(code, json.dumps(obj)
        .encode(), "application/json")` calls, each of which had to remember
        the encode and the content type; one place now decides how this
        service spells a JSON answer. `extra` is for the few that add a header
        (Retry-After, X-Gotg-Art). The few literal `b'{"ok":true}'` replies are
        left as they are: their compact spelling is what clients and probes see.
        """
        self._send(code, json.dumps(obj).encode(), "application/json", extra)

    def _problem(self, code: int, message: str, *, close: bool = False) -> None:
        # close: for rejections raised before the request body is read. On a
        # kept-alive HTTP/1.1 connection the unread body would otherwise frame
        # the next request, so the client sees a reset instead of this reply.
        if close:
            self.close_connection = True
        self._json(code, {"error": message})

    # --- who is asking ------------------------------------------------------

    def _bearer(self) -> bytes:
        # Bytes, because compare_digest on str raises on non-ASCII — and the
        # header arrives latin-1 decoded, so a stray \xff from an
        # unauthenticated caller would otherwise crash the thread instead of
        # earning its 401.
        header = self.headers.get("Authorization", "")
        if header.startswith("Bearer "):
            return header[len("Bearer ") :].encode("latin-1", "replace")
        if header.startswith("Basic ") and self._basic_allowed():
            return self._basic_password(header[len("Basic ") :])
        if not header:
            return self._query_token()
        return b""

    def _query_token(self) -> bytes:
        """A personal token as `?token=`, on a game file read and nowhere else.

        The web UI's Download is a plain link to the byte host, on another
        origin: a navigation cannot carry a header, and the byte host never
        sees this site's cookie. Only a personal token (TOKEN_RE) is taken
        from a URL -- the shared secrets stay header-only -- and the UI uses a
        short-lived one from POST /auth/bearer. log_message drops the query.
        """
        if self.command not in ("GET", "HEAD"):
            return b""
        try:
            parts = urllib.parse.urlsplit(self.path)
        except ValueError:
            return b""
        if not parts.path.lstrip("/").startswith("games/"):
            return b""
        values = urllib.parse.parse_qs(parts.query).get("token", [])
        if len(values) != 1 or not TOKEN_RE.match(values[0]):
            return b""
        return values[0].encode()

    def _split(self, rest: str) -> urllib.parse.SplitResult | None:
        """The route's path and query, or None once a 400 has been sent.

        urlsplit raises on an unbalanced "[" -- /catalog//[x -- and an
        uncaught raise in a route kills its thread and drops the connection
        with no status. The catalog and the saves each caught it; the games,
        the files and the art did not, so this is where every route parses.
        """
        try:
            return urllib.parse.urlsplit("/" + rest)
        except ValueError:
            self._problem(400, "malformed request path")
            return None

    def _basic_allowed(self) -> bool:
        """The catalog's client read, and nothing else. A library flake pins
        the catalog as an input, and Nix authenticates a fetch only through
        its netrc-file -- HTTP Basic. Everywhere else a token is a bearer."""
        parts = urllib.parse.urlsplit(self.path)
        return self.command == "GET" and parts.path == "/catalog" and not parts.query

    @staticmethod
    def _basic_password(encoded: str) -> bytes:
        """The password of `user:password`, which is where netrc puts the
        token; the user is not read. Anything malformed is no token at all."""
        try:
            decoded = base64.b64decode(encoded.strip(), validate=True)
        except (ValueError, binascii.Error):
            return b""
        _, sep, password = decoded.partition(b":")
        return password if sep else b""

    def _principal(self) -> str | None:
        """Who this bearer is: "legacy" (the shared env token), "indexer",
        "admin", "library", "stream", a per-person token's name, or None. The names the
        store can mint exclude the sentinels by RESERVED_NAMES, so they cannot
        collide.
        """
        # compare_digest rather than ==: a plain comparison returns early on the
        # first wrong byte, which leaks the secret a character at a time.
        self.scope = None
        bearer = self._bearer()
        if not bearer:
            return self._cookie_principal()
        if hmac.compare_digest(bearer, self.config.token.encode()):
            return "legacy"
        if self.config.index_token and hmac.compare_digest(bearer, self.config.index_token.encode()):
            return "indexer"
        if self.config.admin_token and hmac.compare_digest(bearer, self.config.admin_token.encode()):
            return "admin"
        if self.config.library_token and hmac.compare_digest(bearer, self.config.library_token.encode()):
            return "library"
        if self.config.stream_token and hmac.compare_digest(bearer, self.config.stream_token.encode()):
            return "stream"
        if self.token_store is not None:
            found = self.token_store.verify_scoped(bearer.decode("latin-1"))
            if found:
                name, self.scope = found
                return name
        # Only a plausibly-real personal token earns the network hop: during
        # an api-pod outage the failure path is uncached, and a 3s stall per
        # junk bearer would be a library-thread famine.
        if self.config.auth_url and TOKEN_RE.match(bearer.decode("latin-1")):
            return self._introspect(bearer)
        return None

    def _cookie_principal(self) -> str | None:
        """The session cookie as a principal: a personal token and nothing else,
        so a cookie can never be one of the shared secrets."""
        self.scope = None
        value = self._cookie(self.config.cookie_name)
        if not TOKEN_RE.match(value):
            return None
        if self.token_store is not None:
            found = self.token_store.verify_scoped(value)
            if not found:
                return None
            name, self.scope = found
            return name
        if self.config.auth_url:
            return self._introspect(value.encode())
        return None

    def _introspect(self, bearer: bytes) -> str | None:
        """Ask the pod that holds the token store. Cached by token hash — a
        revocation lands here one positive TTL late, which is the accepted
        cost of not building cross-pod invalidation. Network failure is
        unauthenticated and uncached, so the break-glass legacy token (checked
        before this) keeps working through an api-pod outage."""
        key = hashlib.sha256(bearer).hexdigest()
        now = self.monotonic()
        with self.auth_cache_lock:
            hit = self.auth_cache.get(key)
            if hit is not None and hit[2] > now:
                self.scope = hit[1]
                return hit[0]

        request = urllib.request.Request(f"{self.config.auth_url}/auth/whoami")
        request.add_header("Authorization", f"Bearer {bearer.decode('latin-1')}")
        try:
            with urllib.request.urlopen(request, timeout=AUTH_TIMEOUT) as response:
                reply = json.loads(response.read())
            name, scope = reply.get("name"), reply.get("scope")
        except urllib.error.HTTPError as error:
            error.close()
            name, scope = None, None
        except (urllib.error.URLError, OSError, ValueError, AttributeError):
            return None
        # A peer that names a scope this side cannot read is refused, never widened.
        if scope is not None and not (isinstance(scope, str) and valid_scope(scope)):
            name = None

        ttl = self.auth_cache_ttl if name else self.auth_neg_ttl
        with self.auth_cache_lock:
            # Keys are attacker-supplied hashes; a bound beats reasoning about
            # growth under the ingress rate limit.
            if len(self.auth_cache) > 1024:
                self.auth_cache.clear()
            self.auth_cache[key] = (name, scope, self.monotonic() + ttl)
        self.scope = scope if name else None
        return name

    def _is_index(self) -> bool:
        return bool(self.config.index_token) and hmac.compare_digest(self._bearer(), self.config.index_token.encode())

    # --- forwarding ---------------------------------------------------------

    def _fetch(self, url: str, headers: dict[str, str], body: bytes | None) -> tuple[int, bytes, str] | None:
        """Ask the upstream and return `(status, payload, content_type)`, or None once a 502 has been sent.

        `_forward` and the cached SteamGridDB branch each carried their own
        copy of this request, error relay and 502; they differed only in what
        they did with the answer, which is the part that stays with them. Every
        deliberate property lives here once: our User-Agent, the caller's
        headers (the credential), the no-redirect opener, the one timeout, and
        an upstream Content-Type made safe before it is echoed.

        An upstream error status is an answer, not a failure: a 404 from
        SteamGridDB means the game is not there, which the client needs to
        hear as a 404 -- so it comes back here with its own body, and only an
        upstream that could not be reached is turned into our 502. A 3xx is
        also an error status here (see `gotg._http`).
        """
        request = urllib.request.Request(url, data=body, method=self.command)
        request.add_header("User-Agent", USER_AGENT)
        for name, value in headers.items():
            request.add_header(name, value)

        try:
            with NO_REDIRECT_OPENER.open(request, timeout=TIMEOUT) as response:  # noqa: S310
                return (
                    response.status,
                    response.read(),
                    safe_content_type(response.headers.get("Content-Type", "")),
                )
        except urllib.error.HTTPError as error:
            kind = safe_content_type(error.headers.get("Content-Type", "")) if error.headers else "application/json"
            return error.code, error.read(), kind
        except (urllib.error.URLError, OSError, ValueError) as error:
            self._problem(502, f"upstream unreachable: {error}")
            return None

    def _forward(self, url: str, headers: dict[str, str], body: bytes | None) -> None:
        answer = self._fetch(url, headers, body)
        if answer is not None:
            self._send(*answer)

    def _paced(self, upstream: str) -> bool:
        """Wait for this upstream's turn, or answer 429 and say so.

        Every call that actually leaves the cluster passes through here; a
        cache hit does not, because it costs the upstream nothing and
        throttling it would only make the cache useless.
        """
        limiter = self.limits.get(upstream)
        if limiter is None:
            return True
        allowed, delay = limiter.reserve(self.config.upstream_wait)
        if not allowed:
            self._json(
                429,
                {"error": f"{upstream} is being asked too fast; retry shortly"},
                {"Retry-After": str(max(1, int(delay + 0.999)))},
            )
            return False
        if delay:
            time.sleep(delay)
        return True

    def _steamgriddb(self, rest: str) -> None:
        if not self.config.steamgriddb_key:
            self._problem(503, "this proxy holds no steamgriddb key")
            return
        url = f"{self.config.steamgriddb_url}/api/v2/{strip_prefix(rest, 'api/v2/')}"
        headers = {"Authorization": f"Bearer {self.config.steamgriddb_key}"}
        if not self.config.upstream_cache_dir or self.command != "GET":
            if not self._paced("steamgriddb"):
                return
            self._forward(url, headers, None)
            return

        # The cache is permanent and keyed on the whole question — path and
        # query — because the answer is art that does not change and quota
        # that does not come back. Only a 200 is remembered: a 404 today may
        # be somebody uploading the grid tomorrow, and an error never earns
        # permanence. Every client already caches its own hits forever; this
        # is the fleet-wide copy, so N machines cost one upstream question.
        key = hashlib.sha256(rest.encode()).hexdigest()
        cached = _cache_get(self.config.upstream_cache_dir, key)
        if cached is not None:
            payload, kind = cached
            self._send(200, payload, kind, {"X-Gotg-Cache": "hit"})
            return

        if not self._paced("steamgriddb"):
            return
        answer = self._fetch(url, headers, None)
        if answer is None:
            return
        status, payload, kind = answer
        if status >= 300:
            # urllib raised for these: an error (or an unfollowed redirect)
            # is relayed and never remembered.
            self._send(status, payload, kind)
            return
        _cache_put(self.config.upstream_cache_dir, key, payload, kind)
        self._send(200, payload, kind, {"X-Gotg-Cache": "miss"})

    def _igdb(self, rest: str, body: bytes | None) -> None:
        if not (self.config.igdb_client_id and self.config.igdb_client_secret):
            self._problem(503, "this proxy holds no igdb credentials")
            return
        try:
            token = self.tokens.get(self.config)
        except (urllib.error.URLError, OSError, ValueError, KeyError) as error:
            self._problem(502, f"could not mint an igdb token: {error}")
            return
        if not self._paced("igdb"):
            return
        self._forward(
            f"{self.config.igdb_url}/v4/{strip_prefix(rest, 'v4/')}",
            {"Client-ID": self.config.igdb_client_id, "Authorization": f"Bearer {token}"},
            body,
        )

    def _handle(self) -> None:
        """Only routes: each decision below is a method or a pure function, and
        the order is the contract -- listener, then the pre-auth routes, then
        authentication, then the body, then the route."""
        path = self.path.lstrip("/")
        clean = path.split("?")[0]

        if (
            self._serve_admin_tab(clean)
            or self._listener_refuses(clean.split("/")[0])
            or self._serve_pre_auth(clean)
            or self._serve_stream_play_page(clean)
        ):
            return

        # Checked before the route is looked at, so an unauthenticated caller
        # cannot learn which upstreams this proxy holds keys for by watching
        # which paths answer 404 and which answer 503.
        principal = self._principal()
        if principal is None:
            self._problem(401, "a bearer token is required", close=True)
            return

        # A browser session rides on ambient credentials, so its writes are
        # held to the page that made them being ours.
        if not self._bearer() and self.command not in ("GET", "HEAD") and self._csrf_refused():
            self._problem(403, "cross-origin request", close=True)
            return

        prefix, rest = split_route(path)

        # The admin token opens /admin and the read side of /logs, nothing else:
        # outside them it is indistinguishable from a wrong token, so it cannot
        # be used to read saves -- and nobody else reaches /admin (the 403 lives there).
        if principal == "admin" and not admin_token_reaches(prefix, self.command, self.listener):
            self._problem(401, "a bearer token is required", close=True)
            return

        # A download token reads one game, and is a wrong token anywhere else.
        if self.scope is not None and not scope_reaches(self.scope, prefix, rest, self.command):
            self._problem(401, "a bearer token is required", close=True)
            return

        # The stream token registers cluster hosts and machines, and is a wrong token anywhere else.
        if principal == "stream" and prefix not in ("stream", "machines"):
            self._problem(401, "a bearer token is required", close=True)
            return

        # A portable build runs to gigabytes: its route streams it to disk.
        if prefix == "ports" and self.command == "PUT":
            sent, body = True, None
        else:
            sent, body = self._read_body(body_cap(prefix, self.command, self.store, self.logs))
        if not sent:
            return

        if path_climbs(rest):
            self._problem(400, "the path climbs out of the API it is proxied to", close=body is None)
            return
        self._dispatch(prefix, rest, body, principal)

    def _listener_refuses(self, top: str) -> bool:
        """Which half of the service this listener is. "public" never has
        /admin -- gotg-api.dcraw.net reaches it straight from the internet,
        past anything Cloudflare could put in front -- and "admin" has
        nothing else: one more door to the saves and the upstream keys is not
        what a second listener is for. Decided before authentication, so
        neither answers differently for a token it should not take."""
        if self.listener == "public" and top == "admin" and not self._public_admin_session():
            where = f": it is at {self.config.admin_url}/admin/" if self.config.admin_url else ""
            self._problem(404, f"administration is not on this listener{where}", close=True)
            return True
        if self.listener == "admin" and top not in ("admin", "healthz", "version", "logs", "ui"):
            self._problem(404, "this listener serves administration only", close=True)
            return True
        return False

    def _serve_admin_tab(self, clean: str) -> bool:
        """<web>/admin on the public listener: the web UI's Admin tab, where admins
        sign in rather than hold the token. Relative, so a path prefix stays."""
        if not (self.listener == "public" and self.config.admin_users and self.command in ("GET", "HEAD")):
            return False
        if clean not in ("admin", "admin/"):
            return False
        self.close_connection = True
        self._redirect(("../" if clean.endswith("/") else "") + "ui/#/admin")
        return True

    def _public_admin_session(self) -> bool:
        """Whether /admin may be tried here: a cookie and no bearer, on a deployment
        that names admin users. `_needs_admin` still decides who that session is."""
        return bool(self.config.admin_users) and not self._bearer() and bool(self._cookie(self.config.cookie_name))

    def _serve_pre_auth(self, clean: str) -> bool:
        """The routes answered before anybody is authenticated: the admin and
        install pages, healthz, version and a claim. Whether one answered."""
        # The page and its parts: static, and holding no secret -- the token
        # is typed into it -- so before authentication, as healthz is. Not on
        # a deployment that holds no admin token (gotg-library): a page with
        # nothing behind it is only a question.
        if (
            self.listener != "public"
            and self.config.admin_token
            and self.command in ("GET", "HEAD")
            and clean in admin_page.ROUTES
        ):
            self.close_connection = True
            body, content_type = admin_page.ROUTES[clean]
            self._send_page(body, content_type)
            return True

        # The page an invite links to; the code is in its fragment, never here.
        if (
            self.listener != "admin"
            and self.token_store is not None
            and self.command in ("GET", "HEAD")
            and clean in install_page.ROUTES
        ):
            self.close_connection = True
            self._send_page(*install_page.ROUTES[clean])
            return True

        # Relative URLs in the page resolve against /ui/, so bare /ui goes there.
        # A relative Location ("ui/"), so it lands right under a path prefix too.
        if self.command in ("GET", "HEAD") and clean == "ui":
            self.close_connection = True
            query = self.path.partition("?")[2]
            self._redirect("ui/" + (f"?{query}" if query else ""))
            return True

        # The web UI's files: static, and the session (not these) is the credential.
        if self.command in ("GET", "HEAD") and clean.startswith("ui/"):
            found = static_file(clean, Path(self.config.web_dir) if self.config.web_dir else STATIC_DIR)
            self.close_connection = True
            if found is None:
                self._problem(404, "no such file under /ui/", close=True)
            else:
                self._send_static(*found)
            return True

        # Before authentication, and the only thing that is: kubelet has no
        # token, and a health check is not a credentialed operation.
        # Both replies below go out before the body is read, so they close the
        # connection: on kept-alive HTTP/1.1 the unread body would frame the
        # next request — behind an ingress that shares upstream connections,
        # that is request smuggling, not just the caller's own confusion.
        if clean in OAUTH_ROUTES:
            self._oauth_route(clean)
            return True
        if self._serve_play_page(clean):
            return True
        if self.command in ("GET", "HEAD") and clean == "sw.js" and self.listener != "admin":
            self.close_connection = True
            web_root = Path(self.config.web_dir) if self.config.web_dir else STATIC_DIR
            self._send_worker(web_install.worker(web_root, self.revision))
            return True

        if clean == "healthz":
            self.close_connection = True
            self._send(200, b'{"ok":true}', "application/json")
            return True
        if clean == "version":
            self.close_connection = True
            self._json(200, {"version": package_version(), "revision": self.revision, "handlers": sorted(HANDLERS)})
            return True

        # The other pre-auth route: the claim code IS the credential, and only
        # as a POST — any other verb falls through to the 401 below. Same
        # close-before-body rule as healthz.
        if self.command == "POST" and clean.split("/")[0] == "claim":
            self.close_connection = True
            if clean == "claim":
                self._claim_from_body()
            elif clean == "claim/peek":
                self._claim_peek()
            else:
                # Kept for clients that predate the body form: it puts a live
                # credential in the request line, which access logs keep.
                self._claim(clean[len("claim/") :])
            return True
        return False

    def _read_body(self, max_body: int) -> tuple[bool, bytes | None]:
        """`(proceed, body)`. When not proceeding, the refusal has been sent
        (and closes the connection: the unread body would frame the next
        request). Auth has already passed by now, so the bigger caps are spent
        only on credentialed callers."""
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            self._problem(400, "malformed Content-Length", close=True)
            return False, None
        if length < 0:
            self._problem(400, "negative Content-Length", close=True)
            return False, None
        if length > max_body:
            self._problem(413, "request body too large", close=True)
            return False, None
        return True, self.rfile.read(length) if length else None

    def _dispatch(self, prefix: str, rest: str, body: bytes | None, principal: str) -> None:
        if prefix == "steamgriddb":
            self._steamgriddb(rest)
        elif prefix == "igdb":
            self._igdb(rest, body)
        elif prefix == "saves":
            self._saves(rest, body, self._saves_user(principal))
        elif prefix == "ports":
            self._ports(rest, principal)
        elif prefix == "stream" and rest.startswith("play/"):
            self._stream_play(rest, body, principal)
        elif prefix == "stream" and rest.partition("?")[0].split("/")[0] == "sessions":
            self._stream_sessions(rest, principal)
        elif prefix == "stream":
            self._stream(rest, body, principal)
        elif prefix == "machines":
            self._machines(rest, body, principal)
        elif prefix == "played":
            self._played(rest, body, principal)
        elif prefix == "stars":
            self._stars(rest, body, principal)
        elif prefix == "logs":
            self._logs(rest, body, principal)
        elif prefix == "catalog":
            self._catalog(rest, body)
        elif prefix == "art":
            self._art(rest, body)
        elif prefix == "games":
            self._games(rest)
        elif prefix == "files":
            self._files(rest)
        elif prefix == "play":
            self._play(rest)
        elif prefix == "auth":
            self._auth(rest, principal)
        elif prefix == "admin":
            self._admin(rest, body, principal)
        else:
            self._problem(404, f"nothing is proxied at /{prefix}")

    def do_GET(self) -> None:  # noqa: N802
        self._handle()

    def do_POST(self) -> None:  # noqa: N802
        self._handle()

    def do_PUT(self) -> None:  # noqa: N802
        self._handle()

    def do_DELETE(self) -> None:  # noqa: N802
        self._handle()

    def do_HEAD(self) -> None:  # noqa: N802
        self._handle()


def make_server(
    host: str,
    port: int,
    config: Config,
    store: SavesStore | None = None,
    catalog: CatalogStore | None = None,
    files_dir: Path | None = None,
    stream_slots: int = 4,
    token_store: TokenStore | None = None,
    art: ArtCache | None = None,
    auth_cache_ttl: float = 60.0,
    auth_neg_ttl: float = 5.0,
    listener: str = "both",
    logs: LogsStore | None = None,
    ejs_dir: Path | None = None,
    play_patches_dir: Path | None = None,
    play_roms_dir: Path | None = None,
    play_recipes_dir: Path | None = None,
    play_builds_dir: Path | None = None,
    games_dir: Path | None = None,
    runtimes_dir: Path | None = None,
    ports: PortsStore | None = None,
    hosts: HostStore | None = None,
    machines: MachineStore | None = None,
    played: PlayedStore | None = None,
    clock: Callable[[], float] = time.time,
    monotonic: Callable[[], float] = time.monotonic,
    revision: str = "unknown",
) -> ThreadingHTTPServer:
    """Threading, because one slow upstream must not block every other client.

    `listener` is which half of the service this socket is: "public" (no
    /admin), "admin" (only /admin), or "both" -- one socket, as every
    deployment was before administration moved to the tailnet."""
    if listener not in ("public", "admin", "both"):
        raise ValueError(f"not a listener: {listener!r}")
    handler = type(
        "BoundHandler",
        (Handler,),
        {
            "config": config,
            "tokens": TokenCache(clock=clock),
            # staticmethod: a plain function on the class would be bound to the handler.
            "clock": staticmethod(clock),
            "monotonic": staticmethod(monotonic),
            "store": store,
            "logs": logs,
            "ports": ports,
            "hosts": hosts,
            "machines": machines,
            "played": played,
            "catalog": catalog,
            "files_dir": files_dir,
            "ejs_dir": ejs_dir,
            "play_patches_dir": play_patches_dir,
            "play_roms_dir": play_roms_dir,
            "play_recipes_dir": play_recipes_dir,
            # Only the pod with the catalog builds: it is the one with the ROMs.
            "play_builds": PlayBuilds(play_recipes_dir, play_builds_dir, catalog)
            if play_recipes_dir and play_builds_dir and catalog
            else None,
            # A ports store's own games_dir wins, so the two never disagree.
            "games_dir": ports.games_dir if ports else games_dir,
            "runtimes_dir": runtimes_dir,
            "streams": threading.BoundedSemaphore(stream_slots),
            "scans": threading.BoundedSemaphore(1),
            "token_store": token_store,
            "oauth": OAuth(config, monotonic) if config.oidc_enabled else None,
            "art": art,
            # One bucket per upstream: they are different quotas, and a warm
            # run against SteamGridDB must not throttle an IGDB lookup.
            "limits": {
                name: RateLimiter(config.upstream_rate, config.upstream_burst) for name in ("steamgriddb", "igdb")
            },
            "auth_cache": {},
            "auth_cache_lock": threading.Lock(),
            "auth_cache_ttl": auth_cache_ttl,
            "auth_neg_ttl": auth_neg_ttl,
            "listener": listener,
            "revision": revision,
        },
    )
    return ThreadingHTTPServer((host, port), handler)
