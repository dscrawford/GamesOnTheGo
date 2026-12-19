"""gotg-stream-bridge: the browser client's end on a stream host.

    gotg-stream-bridge serve    moonlight-web-stream on loopback, and the gate in front of it
    gotg-stream-bridge pair     pair the bridge with this host's Sunshine (a PIN, entered there),
                                or with Wolf, which takes the PIN over its socket (--wolf);
                                --json says the PIN and the outcome as JSON lines
    gotg-stream-bridge paired   whether the bridge is paired (exit 0), not yet (1) or not running (3)
    gotg-stream-bridge check    whether the GOTG service reaches this gate, said plainly

The gate is the only thing listening on the network (TCP 48100 unless --port says
otherwise; the registry tells the service which). It passes on the
WebRTC signalling the service relays for this host's owner, and nothing else: no
pairing, no hosts, no users. A request counts only if the service, asked with this
host's own token, says its ticket is good. docs/streaming-plan.md, "Browser client".
"""

from __future__ import annotations

import argparse
import hashlib
import http.client
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

GATE_PORT = 48100
BRIDGE_PORT = 48101
UDP_PORTS = (48110, 48119)
MOONLIGHT_HTTP_PORT = 47989
MAX_BODY = 64 * 1024
# The bridge's one user: a personal host has one owner, and the gate has already
# decided it is them.
BRIDGE_USER = "gotg"
APP_TITLE = "GOTG"
# Wolf names a session, its pipelines and its stop by the client's id: "GOTG game"
# gets clients of its own, taken in turn (Identities).
GAME_USERS = ("gotg-game-1", "gotg-game-2", "gotg-game-3")
# The page asks for one game with this offer attribute; the request it posted
# first says which game, so the attribute names an app and nothing else.
GAME_TITLE = "GOTG game"
APP_ATTR = "x-gotg-app"
APPS = {"picker": APP_TITLE, "game": GAME_TITLE}
STREAM_PATH_RE = re.compile(r"^/webrtc(/[0-9]{1,10})?$")
SDP_TYPES = {"POST": "application/sdp", "DELETE": ""}
# A POST waits for Sunshine to start the app; the bridge answers once it has.
BRIDGE_TIMEOUT = 25
ASK_TIMEOUT = 5
# A refusal the host's prep wrote this long before the launch failed is this
# launch's (`gotg stream prep`, stream-refusal.json).
REFUSAL_FRESH = 2
# Cloudflare, in front of the service, turns Python's own user agent away (error 1010).
USER_AGENT = "gotg-stream-bridge"


def config_dir() -> Path:
    if os.environ.get("GOTG_CONFIG_DIR"):
        return Path(os.environ["GOTG_CONFIG_DIR"])
    return Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "gotg"


def state_dir() -> Path:
    base = os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state"
    return Path(os.environ.get("GOTG_BRIDGE_STATE", Path(base) / "gotg" / "bridge"))


def refusal_file() -> Path:
    return Path(os.environ.get("GOTG_STREAM_REFUSAL") or state_dir().parent / "stream-refusal.json")


def host_refusal(since: float) -> str:
    """Why the host refused the session asked for at `since`, or ""."""
    try:
        said = json.loads(refusal_file().read_text())
    except (OSError, ValueError):
        return ""
    if not isinstance(said, dict) or not isinstance(said.get("reason"), str):
        return ""
    at = said.get("at")
    if not isinstance(at, (int, float)) or at < since - REFUSAL_FRESH:
        return ""
    return " ".join(said["reason"].split())[:200]


def read_api(path: Path) -> tuple[str, str]:
    """`(service url, this host's token)`: a cluster host's env and token file, else the client's api.json."""
    token_file = os.environ.get("GOTG_STREAM_HOST_TOKEN_FILE")
    if os.environ.get("GOTG_SERVICE_URL") and token_file:
        try:
            return os.environ["GOTG_SERVICE_URL"].rstrip("/"), Path(token_file).read_text().strip()
        except OSError as error:
            sys.exit(f"gotg-stream-bridge: no host token at {token_file} ({error.strerror})")
    try:
        api = json.loads(path.read_text())
        return api["url"].rstrip("/"), api["token"]
    except (OSError, ValueError, KeyError, AttributeError, TypeError):
        sys.exit(f"gotg-stream-bridge: no service url and token in {path}; run `gotg login` first")


def default_name(hostname: str) -> str:
    """The name `gotg stream host` registers when it is given none (cmd-stream.sh)."""
    name = re.sub(r"[^a-z0-9_-]", "-", hostname.split(".")[0].lower())[:32]
    return name or "gotg"


def host_name(explicit: str | None) -> str:
    if explicit:
        return explicit
    if os.environ.get("GOTG_STREAM_HOST_NAME"):
        return os.environ["GOTG_STREAM_HOST_NAME"]
    try:
        return json.loads((config_dir() / "stream.json").read_text())["name"]
    except (OSError, ValueError, KeyError, TypeError):
        return default_name(socket.gethostname())


def with_session_attrs(sdp: str, attrs: dict[str, str]) -> str:
    """The offer with these session-level `a=` lines set, replacing any it had.

    The page never picks the bridge's host or app: those are this machine's to say.
    """
    newline = "\r\n" if "\r\n" in sdp else "\n"
    lines = [line for line in sdp.split(newline) if not any(line.startswith(f"a={k}:") for k in attrs)]
    first_media = next((i for i, line in enumerate(lines) if line.startswith("m=")), len(lines))
    added = [f"a={k}:{v}" for k, v in attrs.items()]
    return newline.join(lines[:first_media] + added + lines[first_media:])


def first_ndjson(body: bytes) -> object:
    """The bridge streams some answers as JSON lines; the first is the whole of what we read."""
    return json.loads(body.split(b"\n", 1)[0] or b"null")


def port_range(text: str) -> tuple[int, int]:
    """`48110-48119` as a pair, for argparse."""
    low, _, high = text.partition("-")
    try:
        ports = int(low), int(high)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not a port range: {text}") from None
    if not 1 <= ports[0] <= ports[1] <= 65535:
        raise argparse.ArgumentTypeError(f"not a port range: {text}")
    return ports


def asked_app(sdp: str) -> str:
    """Which of APPS the offer asks for: `a=x-gotg-app:<kind>`, else the picker."""
    for line in sdp.splitlines():
        if line.startswith(f"a={APP_ATTR}:"):
            return line.partition(":")[2].strip()
    return "picker"


def pick_app(apps: list[dict], title: str = APP_TITLE) -> int | None:
    """That app if this host has it; for the picker, else its first app.

    A game never falls back: another app would stream something other than the game asked for.
    """
    for app in apps:
        if app.get("title") == title:
            return app["app_id"]
    return apps[0]["app_id"] if apps and title == APP_TITLE else None


class Bridge:
    """moonlight-web-stream's HTTP API, on loopback, as the bridge's one user."""

    def __init__(self, port: int = BRIDGE_PORT, user: str = BRIDGE_USER):
        self.base = f"http://127.0.0.1:{port}/api"
        self.user = user

    def as_user(self, user: str) -> Bridge:
        other = Bridge(user=user)
        other.base = self.base
        return other

    def call(self, method: str, path: str, body: bytes | None = None, headers: dict | None = None, timeout=10):
        request = urllib.request.Request(self.base + path, data=body, method=method)
        request.add_header("X-Forwarded-User", self.user)
        for key, value in (headers or {}).items():
            request.add_header(key, value)
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:  # noqa: S310
                return response.status, response.read(), response.headers
        except urllib.error.HTTPError as error:
            return error.code, error.read(), error.headers
        except (urllib.error.URLError, OSError) as error:
            reason = getattr(error, "reason", error)
            return 503, f"moonlight-web-stream is not answering on this host ({reason})".encode(), None

    def paired_host(self) -> int | None:
        status, body, _ = self.call("GET", "/hosts")
        if status != 200:
            return None
        hosts = (first_ndjson(body) or {}).get("hosts", [])
        return next((h["host_id"] for h in hosts if h.get("paired") == "Paired"), None)

    def app_for(self, host_id: int, title: str = APP_TITLE) -> int | None:
        status, body, _ = self.call("GET", f"/apps?host_id={host_id}")
        return pick_app(json.loads(body).get("apps", []), title) if status == 200 else None


class Gate(BaseHTTPRequestHandler):
    server_version = "gotg-stream-bridge"
    udp: tuple[int, int] = UDP_PORTS
    name: str
    service: str
    token: str
    bridge: Bridge
    identities: Identities | None = None

    def log_message(self, format, *args):  # noqa: A002
        sys.stderr.write(f"gate: {self.address_string()} {format % args}\n")

    def _plain(self, code: int, text: str) -> None:
        body = (text + "\n").encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        if self.path == "/healthz":
            # The service reads the UDP range off this, so the page can say what to open.
            # `game`: this bridge starts "GOTG game" when an offer asks (APP_ATTR).
            self._plain(200, f"gotg-stream-bridge {self.name} udp {self.udp[0]}-{self.udp[1]} game")
        else:
            self._plain(404, "the gate answers the service's stream requests only")

    def do_POST(self):  # noqa: N802
        self._signal()

    do_DELETE = do_POST

    def _signal(self) -> None:
        path = self.path
        if not STREAM_PATH_RE.match(path) or (path == "/webrtc") != (self.command == "POST"):
            self._plain(404, "the gate answers the service's stream requests only")
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = -1
        if not 0 <= length <= MAX_BODY:
            self._plain(413, "too big for a stream request")
            return
        body = self.rfile.read(length) if length else b""
        refusal = self.ticket_refusal(path.lstrip("/"), body)
        if refusal:
            self._plain(403, refusal)
            return
        headers = {}
        if SDP_TYPES[self.command]:
            headers["Content-Type"] = SDP_TYPES[self.command]
        if self.command == "POST":
            asked = asked_app(body.decode("utf-8", "replace"))
            title = APPS.get(asked)
            if title is None:
                self._plain(400, f"the offer asks for an app this bridge does not start ({asked!r})")
                return
            if self.identities is None:
                self._offer(Launch(self.bridge), title, body, headers)
                return
            with self.identities.launch(title == GAME_TITLE) as launch:
                self._offer(launch, title, body, headers)
            return
        user = self.identities.streams.get(path.rpartition("/")[2], BRIDGE_USER) if self.identities else BRIDGE_USER
        status, payload, answer = self.bridge.as_user(user).call("DELETE", "/host/stream" + path, None, headers)
        self._relay(status, payload, answer)

    def _offer(self, launch: Launch, title: str, body: bytes, headers: dict) -> None:
        bridge = launch.bridge
        host_id = bridge.paired_host()
        if host_id is None:
            self._plain(409, f"{self.name} is not paired with its bridge yet: run `gotg-stream-bridge pair` there")
            return
        app_id = bridge.app_for(host_id, title)
        if app_id is None:
            self._plain(409, f"{self.name} has no {title!r} app yet: it streams its GOTG picker only")
            return
        launch.clear(app_id)
        attrs = {"x-moonlight-host-id": str(host_id), "x-moonlight-app-id": str(app_id)}
        sdp = body.decode("utf-8", "replace")
        sdp = "\n".join(line for line in sdp.split("\n") if not line.startswith(f"a={APP_ATTR}:"))
        started = time.time()
        status, payload, answer = bridge.call(
            "POST", "/host/stream/webrtc", with_session_attrs(sdp, attrs).encode(), headers, timeout=BRIDGE_TIMEOUT
        )
        # Sunshine fails a launch its prep refused, and the bridge says only 500.
        refused = host_refusal(started) if status >= 400 else ""
        if refused:
            self._plain(409, refused)
            return
        location = answer.get("Location", "") if answer else ""
        launch.done(location.rstrip("/").rpartition("/")[2] if status == 201 else "")
        self._relay(status, payload, answer)

    def _relay(self, status: int, payload: bytes, answer) -> None:
        self.send_response(status)
        location = answer.get("Location", "") if answer else ""
        if status == 201 and location:
            self.send_header("Location", "/webrtc/" + location.rstrip("/").rpartition("/")[2])
        self.send_header("Content-Type", (answer.get("Content-Type") if answer else None) or "text/plain")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def ticket_refusal(self, path: str, body: bytes) -> str:
        """Why the service says no to this request's ticket, or "" when it says yes."""
        request = service_request(f"{self.service}/stream/play/-/ticket", self.token)
        request.add_header("X-GOTG-Ticket", self.headers.get("X-GOTG-Ticket", ""))
        request.add_header("X-GOTG-Request", f"{self.command} {path} {hashlib.sha256(body).hexdigest()}")
        try:
            with urllib.request.urlopen(request, timeout=ASK_TIMEOUT) as response:  # noqa: S310
                said = json.loads(response.read())
        except urllib.error.HTTPError as error:
            # Only the service's own refusal is JSON; anything else never reached it.
            if is_problem(error.read(MAX_BODY)):
                return "the service did not vouch for this request"
            return f"the service could not be asked about this request (http {error.code} on the way to it)"
        except (urllib.error.URLError, OSError, ValueError) as error:
            return f"the service could not be asked about this request ({error})"
        if said.get("host") != self.name:
            return f"that ticket is for {said.get('host')!r}, not this host"
        return ""


def bridge_config(udp: tuple[int, int], port: int = BRIDGE_PORT, address: str = "") -> dict:
    """moonlight-web-stream's config: loopback only, header auth, no STUN off the LAN.

    With an address, that is the only ICE candidate offered: a hostNetwork pod
    sees every interface on its node, and the browser would try them all.
    """
    webrtc = {
        "ice_servers": [],
        "port_range": {"min": udp[0], "max": udp[1]},
        "include_loopback_candidates": False,
    }
    if address:
        webrtc["nat_1to1"] = {"ips": [address], "ice_candidate_type": "host"}
    return {
        "web_server": {
            "bind_address": f"127.0.0.1:{port}",
            "first_login_create_admin": False,
            "first_login_assign_global_hosts": False,
            "forwarded_header": {"username_header": "X-Forwarded-User", "auto_create_missing_user": True},
        },
        "webrtc": webrtc,
    }


def serve(args) -> None:
    url, token = read_api(Path(os.environ.get("GOTG_API_FILE") or config_dir() / "api.json"))
    name = host_name(args.name)
    state = state_dir()
    (state / "server").mkdir(parents=True, exist_ok=True)
    (state / "static").mkdir(exist_ok=True)
    config = bridge_config(args.udp, args.bridge_port, args.address or "")
    (state / "server" / "config.json").write_text(json.dumps(config, indent=2))
    web_server = os.environ.get("GOTG_WEB_SERVER") or shutil.which("web-server") or "web-server"
    child = subprocess.Popen([web_server], cwd=state)
    Gate.name, Gate.service, Gate.token, Gate.udp = name, url, token, args.udp
    Gate.bridge = Bridge(args.bridge_port)
    if args.wolf:
        Gate.identities = Identities(args.wolf, Gate.bridge, state)
    server = ThreadingHTTPServer(("", args.port), Gate)
    print(f"gotg-stream-bridge: {name} is ready for the browser on TCP {args.port}", file=sys.stderr)
    threading.Thread(target=lambda: _outlive(child), daemon=True).start()
    if args.wolf:
        threading.Thread(target=lambda: _pair_until_done(args), daemon=True).start()
    threading.Thread(target=lambda: check(args, quiet_ok=True), daemon=True).start()
    try:
        server.serve_forever()
    finally:
        child.terminate()


def _outlive(child: subprocess.Popen) -> None:
    # A gate with no bridge behind it answers every offer with an error; exiting
    # lets the unit or the pod start both again.
    code = child.wait()
    print(f"gotg-stream-bridge: moonlight-web-stream exited ({code}); stopping", file=sys.stderr)
    os._exit(1)


def _pair_until_done(args, wait: float = 5.0) -> None:
    """Pair each of the bridge's clients with Wolf as the pod starts; Wolf may come up later, so keep asking."""
    users = [BRIDGE_USER, *GAME_USERS]
    while users:
        try:
            if pair(args, users[0]):
                users.pop(0)
                continue
        except SystemExit as said:
            if isinstance(said.code, str):
                print(said.code, file=sys.stderr)
        except (OSError, ValueError) as error:
            print(f"gotg-stream-bridge: pairing with Wolf failed ({error}); trying again", file=sys.stderr)
        time.sleep(wait)


class UnixHTTPConnection(http.client.HTTPConnection):
    def __init__(self, path: str, timeout: float = 10):
        super().__init__("localhost", timeout=timeout)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


def wolf_api(path: str, method: str, route: str, body: dict | None = None) -> dict:
    """One call to Wolf's API over its socket, which only this pod can open."""
    conn = UnixHTTPConnection(path)
    try:
        data = json.dumps(body).encode() if body is not None else None
        conn.request(method, route, body=data, headers={"Content-Type": "application/json"} if data else {})
        response = conn.getresponse()
        payload = response.read()
    finally:
        conn.close()
    if response.status != 200:
        raise OSError(f"Wolf answered {response.status} to {method} {route}")
    return json.loads(payload or b"{}")


# Wolf sees the bridge's own Moonlight come from loopback; nothing else is
# paired without a person typing the PIN.
LOOPBACK = {"127.0.0.1", "::1", "::ffff:127.0.0.1"}


def enter_pin_in_wolf(socket_path: str, pin: str, tries: int = 50, wait: float = 0.2) -> None:
    """Hand Wolf the PIN for the one pairing the bridge itself started."""
    for _ in range(tries):
        pending = wolf_api(socket_path, "GET", "/api/v1/pair/pending").get("requests", [])
        ours = [r for r in pending if r.get("client_ip") in LOOPBACK]
        if ours:
            wolf_api(socket_path, "POST", "/api/v1/pair/client", {"pair_secret": ours[0]["pair_secret"], "pin": pin})
            return
        time.sleep(wait)
    raise OSError("Wolf never showed the bridge's pairing request")


# Wolf answers a launch from a client that still has a session by resuming it,
# whatever app was asked for (rest/endpoints.hpp, launch). And a session it ends
# is not gone at once: on node3 a game whose compositor came up 93 ms after the
# picker's app was killed got no video (not-negotiated), on a client of its own.
# So a launch waits till the old session is off Wolf's list, its Wayland socket
# is gone and its app has exited (the runner's own StopStreamEvent), then settles.
SESSION_GONE = 15.0
SESSION_SETTLE = 3.0


def own_sessions(socket_path: str) -> dict[str, str]:
    """The bridge's own sessions in Wolf (its clients are on loopback): client id to app id."""
    try:
        sessions = wolf_api(socket_path, "GET", "/api/v1/sessions").get("sessions", [])
    except (OSError, ValueError) as error:
        print(f"gotg-stream-bridge: could not ask Wolf for its sessions ({error})", file=sys.stderr)
        return {}
    return {
        str(s["client_id"]): str(s.get("app_id"))
        for s in sessions
        if s.get("client_ip") in LOOPBACK and s.get("client_id")
    }


def wayland_sockets(runtime: Path) -> set[str]:
    return {p.name for p in runtime.glob("wayland-*") if not p.name.endswith(".lock")}


class WolfStops:
    """Wolf's StopStreamEvents, counted per session id, from its event stream."""

    def __init__(self, socket_path: str):
        self.counts: dict[str, int] = {}
        self.ready = threading.Event()
        self.conn = UnixHTTPConnection(socket_path, timeout=SESSION_GONE + 30)
        threading.Thread(target=self._follow, daemon=True).start()
        self.ready.wait(2)

    def _follow(self) -> None:
        try:
            self.conn.request("GET", "/api/v1/events")
            response = self.conn.getresponse()
            self.ready.set()
            event = ""
            for raw in response:
                line = raw.decode("utf-8", "replace").rstrip("\r\n")
                if line.startswith("event: "):
                    event = line[7:]
                elif line.startswith("data: ") and event.endswith("StopStreamEvent"):
                    found = re.search(r'"session_id":\s*"?([0-9]{1,20})', line)
                    if found:
                        self.counts[found.group(1)] = self.counts.get(found.group(1), 0) + 1
        except (OSError, ValueError):
            pass
        finally:
            self.ready.set()

    def close(self) -> None:
        try:
            self.conn.sock and self.conn.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        self.conn.close()


def end_sessions(
    socket_path: str, ending: dict[str, str], wait: float = SESSION_GONE, settle: float | None = None
) -> None:
    """Stop these sessions, then wait till each is off Wolf's list, its socket gone and its app exited; then settle."""
    if not ending:
        return
    settle = float(os.environ.get("GOTG_BRIDGE_SETTLE", SESSION_SETTLE)) if settle is None else settle
    runtime = Path(socket_path).parent
    sockets = wayland_sockets(runtime)
    start = time.monotonic()

    def say(text: str) -> None:
        stamp = time.strftime("%H:%M:%S") + f".{int(time.time() * 1000) % 1000:03d}"
        print(f"gotg-stream-bridge: {stamp} +{time.monotonic() - start:.3f}s {text}", file=sys.stderr)

    stops = WolfStops(socket_path)
    try:
        for sid, app in ending.items():
            try:
                wolf_api(socket_path, "POST", "/api/v1/sessions/stop", {"session_id": sid})
                say(f"asked Wolf to end session {sid} (app {app})")
            except (OSError, ValueError) as error:
                say(f"Wolf would not end session {sid} ({error})")
        checks = {
            "off Wolf's session list": lambda: not set(ending) & set(own_sessions(socket_path)),
            f"Wayland socket gone (had {' '.join(sorted(sockets)) or 'none'})": lambda: (
                len(wayland_sockets(runtime)) <= len(sockets) - len(ending)
            ),
            "app exited (Wolf's second stop)": lambda: all(stops.counts.get(sid, 0) >= 2 for sid in ending),
        }
        deadline = start + wait
        while checks:
            for what in [w for w, done in checks.items() if done()]:
                say(what)
                del checks[what]
            if not checks or time.monotonic() >= deadline:
                break
            time.sleep(0.05)
        for what in checks:
            say(f"not seen after {wait:g}s: {what}")
    finally:
        stops.close()
    time.sleep(settle)
    say(f"settled {settle:g}s; launching")


def choose_identity(users: list[str], ids: dict, used: dict, live: set[str]) -> tuple[str, bool]:
    """The game client a launch takes, and whether its own session must end first.

    One with no session in Wolf, least recently used; with none free, the least recently used.
    """
    free = [u for u in users if ids.get(u) not in live]
    return min(free or users, key=lambda u: used.get(u, 0)), not free


class Launch:
    """One offer's client: which it is, what must end before it, and what it taught us."""

    def __init__(self, bridge: Bridge, identities: Identities | None = None, game: bool = False):
        self.bridge, self.identities, self.game = bridge, identities, game
        self.before: dict[str, str] = {}
        self.pool = False

    def clear(self, app_id: int) -> None:
        ids = self.identities
        if ids is None:
            return
        # A game ends every session of ours; the picker another app's, and comes back to its own.
        end_sessions(
            ids.wolf, {sid: app for sid, app in self.before.items() if self.pool or self.game or app != str(app_id)}
        )

    def done(self, stream: str) -> None:
        ids = self.identities
        if ids is None or not stream:
            return
        new = set(own_sessions(ids.wolf)) - set(self.before)
        if len(new) == 1:
            ids.ids[self.bridge.user] = new.pop()
        ids.used[self.bridge.user] = time.time()
        ids.streams[stream] = self.bridge.user


class Identities:
    """The bridge's Moonlight clients on Wolf, and which Wolf id each turned out to have."""

    def __init__(self, wolf: str, bridge: Bridge, state: Path):
        self.wolf, self.bridge, self.file = wolf, bridge, state / "identities.json"
        self.lock = threading.Lock()
        self.streams: dict[str, str] = {}
        self.ids: dict[str, str] = {}
        self.used: dict[str, float] = {}

    @contextmanager
    def launch(self, game: bool):
        with self.lock:
            try:
                kept = json.loads(self.file.read_text())
                self.ids, self.used = dict(kept.get("ids", {})), dict(kept.get("used", {}))
            except (OSError, ValueError, AttributeError):
                self.ids, self.used = {}, {}
            launch = Launch(self.bridge, self, game)
            launch.before = own_sessions(self.wolf)
            users = [u for u in GAME_USERS if self.bridge.as_user(u).paired_host() is not None] if game else []
            if users:
                user, busy = choose_identity(users, self.ids, self.used, set(launch.before))
                if busy:
                    print(
                        f"gotg-stream-bridge: every game client has a session; {user}'s is ended first", file=sys.stderr
                    )
                launch.bridge, launch.pool = self.bridge.as_user(user), True
            try:
                yield launch
            finally:
                try:
                    self.file.write_text(json.dumps({"ids": self.ids, "used": self.used}))
                except OSError as error:
                    print(f"gotg-stream-bridge: could not keep {self.file} ({error})", file=sys.stderr)


# `pair` and `paired` exit with this when moonlight-web-stream does not answer,
# so a caller that has just started the unit knows to wait and ask again.
NOT_RUNNING = 3


def tell(args, text: str, **fields) -> None:
    """One line: a sentence for a person, or JSON for `gotg stream host` to read.

    Flushed: under `python -I` PYTHONUNBUFFERED is ignored, and a PIN left in a
    pipe's buffer is a PIN nobody can enter.
    """
    if getattr(args, "json", False):
        print(json.dumps(fields), flush=True)
    else:
        print(text, file=sys.stdout if "pin" in fields else sys.stderr, flush=True)


def fail(args, text: str, code: int = 1, **fields):
    if getattr(args, "json", False):
        print(json.dumps({"paired": False, "error": text, **fields}), flush=True)
        sys.exit(code)
    if code == 1:
        sys.exit(f"gotg-stream-bridge: {text}")
    print(f"gotg-stream-bridge: {text}", file=sys.stderr, flush=True)
    sys.exit(code)


def bridge_hosts(bridge: Bridge) -> list[dict] | None:
    """moonlight-web-stream's hosts, or None when it is not answering."""
    status, body, _ = bridge.call("GET", "/hosts")
    return (first_ndjson(body) or {}).get("hosts", []) if status == 200 else None


def paired(args) -> int:
    hosts = bridge_hosts(Bridge(args.bridge_port))
    if hosts is None:
        print("not running: moonlight-web-stream does not answer here")
        return NOT_RUNNING
    if any(h.get("paired") == "Paired" for h in hosts):
        print("paired")
        return 0
    print("not paired")
    return 1


def pair(args, user: str = BRIDGE_USER) -> bool:
    who = "" if user == BRIDGE_USER else f"{user}: "
    bridge = Bridge(args.bridge_port, user)
    hosts = bridge_hosts(bridge)
    if hosts is None:
        fail(args, "the bridge is not running here; start `gotg-stream-bridge serve` first", NOT_RUNNING)
    backend = "Wolf" if args.wolf else "Sunshine"
    if any(h.get("paired") == "Paired" for h in hosts):
        tell(args, f"gotg-stream-bridge: {who}already paired with this host's {backend}", paired=True, already=True)
        return True
    if hosts:
        host_id = hosts[0]["host_id"]
    else:
        asked = {"address": "127.0.0.1", "http_port": args.host_port}
        status, body, _ = bridge.call("POST", "/host", json.dumps(asked).encode(), {"Content-Type": "application/json"})
        if status != 200:
            fail(args, f"the bridge could not reach {backend} on this machine ({status})")
        host_id = json.loads(body)["host"]["host_id"]
    # The answer is two JSON lines: the PIN now, the outcome once it is entered.
    request = urllib.request.Request(
        bridge.base + "/pair", data=json.dumps({"host_id": host_id}).encode(), method="POST"
    )
    request.add_header("X-Forwarded-User", user)
    request.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(request, timeout=300) as response:  # noqa: S310
        first = json.loads(response.readline() or b"null")
        if not isinstance(first, dict) or "Pin" not in first:
            fail(args, f"the bridge could not start pairing ({first})")
        pin = str(first["Pin"])
        if args.wolf:
            enter_pin_in_wolf(args.wolf, pin)
        else:
            tell(args, f"Enter PIN {pin} in Sunshine (https://localhost:47990, PIN tab) on this machine.", pin=pin)
        outcome = json.loads(response.readline() or b"null")
    if not (isinstance(outcome, dict) and "Paired" in outcome):
        fail(args, f"pairing failed ({outcome}); run it again")
    tell(args, f"gotg-stream-bridge: {who}paired with {backend}. Your browser can play this host now.", paired=True)
    return True


def service_request(url: str, token: str) -> urllib.request.Request:
    request = urllib.request.Request(url)
    request.add_header("Authorization", f"Bearer {token}")
    request.add_header("User-Agent", USER_AGENT)
    return request


def is_problem(body: bytes) -> bool:
    try:
        return "error" in json.loads(body)
    except (ValueError, TypeError):
        return False


def check(args, quiet_ok: bool = False) -> int:
    url, token = read_api(Path(os.environ.get("GOTG_API_FILE") or config_dir() / "api.json"))
    name = host_name(args.name)
    request = service_request(f"{url}/stream/play/{urllib.parse.quote(name)}/reach", token)
    try:
        with urllib.request.urlopen(request, timeout=10) as response:  # noqa: S310
            said = json.loads(response.read())
    except urllib.error.HTTPError as error:
        print(f"gotg-stream-bridge: the service would not check {name}: {error.read().decode(errors='replace')}")
        return 1
    except (urllib.error.URLError, OSError, ValueError) as error:
        print(f"gotg-stream-bridge: the service at {url} did not answer ({error})")
        return 1
    if said.get("reachable"):
        if not quiet_ok:
            print(f"gotg-stream-bridge: the service reaches {name} at {said['address']}:{said['port']}")
        return 0
    print(f"gotg-stream-bridge: browsers cannot play {name} yet: {said.get('error')}", file=sys.stderr)
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="gotg-stream-bridge", description=__doc__.split("\n\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    for command in ("serve", "pair", "paired", "check"):
        each = sub.add_parser(command)
        each.add_argument("--name", help="the name this host is registered as (default: what gotg stream host used)")
        if command in ("serve", "pair", "paired"):
            each.add_argument("--bridge-port", type=int, default=BRIDGE_PORT, help="moonlight-web-stream, on loopback")
        if command in ("serve", "pair"):
            each.add_argument("--host-port", type=int, default=MOONLIGHT_HTTP_PORT, help="the host's Moonlight port")
            each.add_argument("--wolf", metavar="SOCKET", help="pair with Wolf through its API socket, no PIN typed")
        if command == "pair":
            each.add_argument("--json", action="store_true", help="the PIN, then the outcome, as a JSON line each")
        if command == "serve":
            each.add_argument("--port", type=int, default=GATE_PORT, help="the gate, the one port on the network")
            each.add_argument("--udp", type=port_range, default=UDP_PORTS, help="WebRTC's ports, as LOW-HIGH")
            each.add_argument("--address", help="the one address offered to browsers (default: every interface's)")
    args = parser.parse_args(argv)
    if args.command == "serve":
        serve(args)
        return 0
    if args.command == "pair":
        pair(args)
        return 0
    if args.command == "paired":
        return paired(args)
    return check(args)


if __name__ == "__main__":
    sys.exit(main())
