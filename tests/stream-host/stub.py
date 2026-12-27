"""The service's /stream routes, Wolf's serverinfo and Wolf's API socket, as stubs.

    stub.py <log> service 0          /stream/sessions and /stream/hosts, on a
                                     port of its own, printed as its first line
    stub.py <log> serverinfo <port>  Wolf's HTTP port answering /serverinfo
    stub.py <log> wolf <socket>      Wolf's API: pair/pending, pair/client, clients, sessions, events

Every request is a JSON line in <log>. STUB_PENDING is the pending pairs as
JSON, STUB_SESSIONS the live session names, STUB_WOLF_SESSIONS Wolf's sessions;
STUB_REFUSE=1 answers every service request 403; STUB_EVENTS is a file
streamed as /api/v1/events; STUB_CLIENTS the paired clients. STUB_REQUEST is what a
claim answers (a 404 unset); STUB_INBOX a file the inbox answers once; STUB_GAMES
makes the first beat's answer say the games are stale.
"""

import json
import os
import socketserver
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

LOG, KIND, WHERE = sys.argv[1], sys.argv[2], sys.argv[3]
SESSIONS: list[str] = json.loads(os.environ.get("STUB_SESSIONS", "[]"))
BEATS: list[int] = []
DEFAULT_CLIENTS = '[{"client_id": "42", "app_state_folder": "1", "settings": {"controllers_override": []}}]'


def busy_fits(body: bytes) -> bool:
    """The registry's rule for a heartbeat's busy (src/gotg/hosts.py)."""
    busy = json.loads(body or b"{}").get("busy", "")
    return isinstance(busy, str) and len(busy) <= 64 and busy.isprintable()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def _record(self, body: bytes) -> None:
        with open(LOG, "a") as log:
            entry = {
                "method": self.command,
                "path": self.path,
                "auth": self.headers.get("Authorization", ""),
                "body": body.decode(),
            }
            log.write(json.dumps(entry) + "\n")

    def _answer(self, code: int, obj: object) -> None:
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _handle(self) -> None:
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.body = body
        self._record(body)
        getattr(self, f"_{KIND}")()

    do_GET = do_POST = do_PUT = do_DELETE = _handle

    def _service(self) -> None:
        if os.environ.get("STUB_REFUSE"):
            self._answer(403, {"error": "refused"})
        elif self.path == "/stream/sessions" and self.command == "POST":
            name = f"alice-stream-{len(SESSIONS):06x}"
            SESSIONS.append(name)
            self._answer(200, {"name": name, "user": "alice", "token": "gotg_session-token"})
        elif self.path == "/stream/sessions":
            self._answer(200, {"sessions": SESSIONS})
        elif self.path == "/stream/requests/claim":
            request = os.environ.get("STUB_REQUEST")
            if request:
                self._answer(200, json.loads(request))
            else:
                self._answer(404, {"error": "no request for this host"})
        elif self.path == "/stream/hosts" and self.command == "POST" and not busy_fits(self.body):
            self._answer(400, {"error": "busy is printable text up to 64 characters, empty when idle"})
        elif self.path == "/stream/hosts" and self.command == "POST" and os.environ.get("STUB_GAMES"):
            # The registry's copy of the games is stale once, then current.
            BEATS.append(1)
            self._answer(200, {"games": "stale" if len(BEATS) == 1 else "current"})
        elif self.path.startswith("/stream/hosts/") and "/inbox" in self.path:
            inbox = os.environ.get("STUB_INBOX", "")
            if inbox and os.path.exists(inbox):
                with open(inbox) as f:
                    answer = json.load(f)
                os.remove(inbox)
                self._answer(200, answer)
            else:
                self._answer(200, {"pair": [], "install": []})
        elif self.path.startswith("/stream/sessions/"):
            name = self.path.rsplit("/", 1)[1]
            SESSIONS.remove(name)
            self._answer(200, {"revoked": name})
        else:
            self._answer(200, {})

    def _serverinfo(self) -> None:
        self._answer(200, {})

    def _wolf(self) -> None:
        if self.path == "/api/v1/pair/pending":
            self._answer(200, {"requests": json.loads(os.environ.get("STUB_PENDING", "[]"))})
        elif self.path == "/api/v1/clients":
            self._answer(200, {"success": True, "clients": json.loads(os.environ.get("STUB_CLIENTS", DEFAULT_CLIENTS))})
        elif self.path == "/api/v1/sessions" and self.command == "GET":
            self._answer(200, {"success": True, "sessions": json.loads(os.environ.get("STUB_WOLF_SESSIONS", "[]"))})
        elif self.path == "/api/v1/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.end_headers()
            with open(os.environ["STUB_EVENTS"], "rb") as events:
                self.wfile.write(events.read())
        else:
            self._answer(200, {"success": True})


class UnixServer(socketserver.UnixStreamServer):
    def get_request(self):
        request, _ = super().get_request()
        return request, ("local", 0)


if KIND == "wolf":
    UnixServer(WHERE, Handler).serve_forever()
else:
    server = HTTPServer(("127.0.0.1", int(WHERE)), Handler)
    if WHERE == "0":
        print(server.server_port, flush=True)
    server.serve_forever()
