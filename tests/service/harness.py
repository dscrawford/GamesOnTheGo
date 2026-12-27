"""One way to start the service and one way to talk to it, on one clock.

`serve()` binds port 0 and reads the port back, so no port is chosen before it
is bound; `world()` adds every store on one `FakeClock` and one `SeededIds`;
`call()` always answers `(status, headers, body)`.

It is a module and not `conftest.py` because test files import from it by
name (as they do `test_proxy`), and `tests/conftest.py` already owns that name
(two `conftest` modules shadow each other).
"""

from __future__ import annotations

import base64
import os
import random
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import unittest
import urllib.error
import urllib.request
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

from gotg.hosts import HostStore
from gotg.machines import MachineStore
from gotg.played import PlayedStore
from gotg.saves import SavesStore
from gotg.service.app import Config, make_server
from gotg.tokens import TokenStore

CLIENT_TOKEN = "client-token"


@contextmanager
def refusing_port() -> Iterator[int]:
    """A port that refuses every connection until exit: bound and never listened on, so nothing else can take it."""
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        yield s.getsockname()[1]


def send(
    url: str,
    method: str | None = None,
    token: str | None = CLIENT_TOKEN,
    body: bytes | None = None,
    headers: dict[str, str] | None = None,
    timeout: float = 10,
) -> tuple[int, dict[str, str], bytes]:
    """`(status, headers, body)` for any status: an HTTP error is an answer here, not an exception."""
    req = urllib.request.Request(url, data=body, method=method)
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    for name, value in (headers or {}).items():
        req.add_header(name, value)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as response:
            return response.status, dict(response.headers), response.read()
    except urllib.error.HTTPError as error:
        return error.code, dict(error.headers or {}), error.read()


@dataclass(frozen=True)
class Served:
    """A running service: the server (for `RequestHandlerClass`, `server_close`), its address, and a bound `call`."""

    server: HTTPServer
    url: str
    token: str | None = CLIENT_TOKEN

    @property
    def port(self) -> int:
        return self.server.server_port

    def call(
        self,
        method: str,
        path: str,
        body: bytes | None = None,
        headers: dict[str, str] | None = None,
        token: str | None = ...,  # type: ignore[assignment]
    ) -> tuple[int, dict[str, str], bytes]:
        """`token` defaults to the service's client token; pass None to send no Authorization at all."""
        return send(
            f"{self.url}{path}",
            method=method,
            token=self.token if token is ... else token,
            body=body,
            headers=headers,
        )


def _run(server: HTTPServer, token: str | None = CLIENT_TOKEN) -> Served:
    threading.Thread(target=lambda: server.serve_forever(poll_interval=0.05), daemon=True).start()
    return Served(server, f"http://127.0.0.1:{server.server_port}", token)


@contextmanager
def serve(config: Config, *args, **kwargs) -> Iterator[Served]:
    """The service on port 0 with `config` (the rest goes to `make_server` as given), stopped on exit."""
    server = make_server("127.0.0.1", 0, config, *args, **kwargs)
    try:
        yield _run(server, config.token or None)
    finally:
        server.shutdown()
        server.server_close()


@contextmanager
def serve_stub(handler: type[BaseHTTPRequestHandler]) -> Iterator[Served]:
    """A stub upstream (a bare `HTTPServer`) on port 0, stopped on exit."""
    server = HTTPServer(("127.0.0.1", 0), handler)
    try:
        yield _run(server, None)
    finally:
        server.shutdown()
        server.server_close()


class FakeClock:
    """One clock for every store and the handler. Never moves unless a test moves it."""

    def __init__(self, now: float = 1_800_000_000.0):
        self.now = now

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


class SeededIds:
    """Deterministic stand-ins for `secrets.token_hex` / `token_urlsafe`."""

    def __init__(self, seed: int = 0):
        self.seed = seed
        self._rng = random.Random(seed)
        self._lock = threading.Lock()

    def _bytes(self, n: int) -> bytes:
        with self._lock:
            return self._rng.randbytes(n)

    def hex(self, n: int) -> str:
        return self._bytes(n).hex()

    def urlsafe(self, n: int) -> str:
        return base64.urlsafe_b64encode(self._bytes(n)).rstrip(b"=").decode()


def eventually(predicate: Callable[[], object], timeout: float = 10, every: float = 0.05) -> object:
    """Poll `predicate` until it is truthy; the one place a test waits on something outside the process."""
    deadline = time.monotonic() + timeout
    while True:
        found = predicate()
        if found or time.monotonic() >= deadline:
            return found
        time.sleep(every)


@dataclass(frozen=True)
class World:
    served: Served
    clock: FakeClock
    ids: SeededIds
    tokens: TokenStore
    saves: SavesStore
    hosts: HostStore
    machines: MachineStore
    played: PlayedStore
    root: Path

    def token_for(self, name: str, user: str | None = None, ttl: float | None = None) -> str:
        """A bearer for `name` (user `user`, default the same), minted on the world's clock."""
        return self.tokens.issue(name, user or name, ttl)

    def call(self, method: str, path: str, as_: str | None = None, **kwargs) -> tuple[int, dict[str, str], bytes]:
        """`served.call`, as the person `as_` when given (a token is minted for them once)."""
        if as_ is not None:
            kwargs["token"] = self._bearers.setdefault(as_, self.token_for(as_))
        return self.served.call(method, path, **kwargs)

    @property
    def _bearers(self) -> dict[str, str]:
        return self.__dict__.setdefault("_bearer_cache", {})


@contextmanager
def world(
    root: Path,
    *,
    seed: int = 0,
    now: float = 1_800_000_000.0,
    listener: str = "both",
    config: Config | None = None,
    **kwargs,
) -> Iterator[World]:
    """Every store under `root`, one FakeClock, one SeededIds, the server bound to port 0.

    The seed is in the assertion message of anything that fails inside, via the
    `ids` fixture's report; pass the same seed to see the same ids again.
    """
    clock = FakeClock(now)
    ids = SeededIds(seed)
    tokens = TokenStore(root / "state" / "tokens.db", clock=clock, token_urlsafe=ids.urlsafe, token_hex=ids.hex)
    saves = SavesStore(root / "saves", clock=clock)
    hosts = HostStore(root / "state" / "hosts.db", clock=clock, new_id=lambda: ids.hex(8))
    machines = MachineStore(root / "state" / "machines.db", clock=clock)
    played = PlayedStore(root / "state" / "played.db", clock=clock)
    config = config or Config(token=CLIENT_TOKEN, admin_token="admin-token")
    with serve(
        config,
        store=saves,
        token_store=tokens,
        hosts=hosts,
        machines=machines,
        played=played,
        listener=listener,
        clock=clock,
        monotonic=clock,
        **kwargs,
    ) as served:
        yield World(served, clock, ids, tokens, saves, hosts, machines, played, root)


_LISTENING = re.compile(r"^gotg service on :(\d+),")


@contextmanager
def world_subprocess(root: Path, timeout: float = 30, nofile: int | None = None, **env: str) -> Iterator[Served]:
    """The packaged entry point (`gotg-proxy`) with PORT=0, ready when it prints the port it bound.

    It runs on the real clock: a test here must not depend on a TTL. `nofile` caps its open files.
    """
    exe = shutil.which("gotg-proxy")
    entry = "import sys; from gotg.service.cli import main; sys.exit(main())"
    argv = [exe] if exe else [sys.executable, "-c", entry]
    src = str(Path(__file__).resolve().parents[2] / "src")
    environment = {
        "PATH": os.environ.get("PATH", ""),
        "PYTHONPATH": src,
        "PYTHONUNBUFFERED": "1",
        "HOME": str(root),
        "PORT": "0",
        "GOTG_PROXY_TOKEN": CLIENT_TOKEN,
        **env,
    }

    def limit() -> None:
        if nofile is not None:
            import resource

            resource.setrlimit(resource.RLIMIT_NOFILE, (nofile, nofile))

    child = subprocess.Popen(
        argv, env=environment, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, preexec_fn=limit
    )
    lines: list[str] = []
    port: list[int] = []

    def read() -> None:
        assert child.stdout is not None
        for line in child.stdout:
            lines.append(line)
            found = _LISTENING.match(line)
            if found and not port:
                port.append(int(found.group(1)))

    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    try:
        if not eventually(lambda: port or child.poll() is not None, timeout=timeout) or not port:
            raise RuntimeError(f"gotg-proxy never said its port:\n{''.join(lines)}")
        yield Served(_Remote(port[0]), f"http://127.0.0.1:{port[0]}", CLIENT_TOKEN)  # type: ignore[arg-type]
    finally:
        child.terminate()
        try:
            child.wait(10)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


@dataclass(frozen=True)
class _Remote:
    """What `Served.port` reads, for a server in another process."""

    server_port: int


def replay(machine: type) -> None:
    """Run `machine` on the committed failing cases only (tests/hypothesis-examples), nothing new."""
    from hypothesis import Phase, settings
    from hypothesis.database import DirectoryBasedExampleDatabase, ReadOnlyDatabase
    from hypothesis.stateful import run_state_machine_as_test

    examples = Path(__file__).resolve().parents[1] / "hypothesis-examples"
    if not any(p.is_dir() for p in examples.iterdir()):
        return
    try:
        run_state_machine_as_test(
            machine,
            settings=settings(
                derandomize=False,
                database=ReadOnlyDatabase(DirectoryBasedExampleDatabase(examples)),
                phases=[Phase.explicit, Phase.reuse],
            ),
        )
    except unittest.SkipTest:
        pass  # Examples are committed for another machine only: nothing to replay here.
