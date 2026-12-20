"""Serves the real /play/ page, EmulatorJS and one ROM, for screenshots."""
import json, mimetypes, sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

repo, ejs, rom, port = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), int(sys.argv[4])
sys.path.insert(0, str(repo / "src"))
from gotg.service import play_page, routes_static  # noqa: E402

PLATFORM, GID = "nds", "usa.chrono_trigger"
CATALOG = {"version": 2, "games": [{"id": GID, "platform": PLATFORM, "handler": "no_intro_set", "title": "Chrono Trigger",
           "files": [{"name": rom.name, "size_bytes": rom.stat().st_size, "sha256": ""}]}]}
STATIC = play_page.routes()


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body=b"", kind="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802
        path = self.path.split("?")[0].lstrip("/")
        if path in STATIC:
            body, kind = STATIC[path]
            return self.send(200, body, kind)
        if path.startswith("play/plan/"):
            _, _, p, g = path.split("/")
            return self.send(200, json.dumps(play_page.play_plan(p, g)).encode())
        if path.startswith("play/ejs/"):
            f = ejs / path[len("play/ejs/"):]
            if f.is_file():
                return self.send(200, f.read_bytes(), mimetypes.guess_type(f.name)[0] or "application/octet-stream")
            return self.send(404)
        if path == "ui" or path.startswith("ui/"):
            got = routes_static.static_file(path if path.startswith("ui/") else "ui/")
            if got is None:
                got = routes_static.static_file("ui/index.html")
            return self.send(200, *got)
        if path == "auth/whoami":
            return self.send(200, b'{"name":"daniel","user":"daniel","admin":true}')
        if path == "stream/hosts":
            return self.send(200, b'{"version":1,"heartbeat":60,"hosts":[]}')
        if path == "catalog":
            return self.send(200, json.dumps(CATALOG).encode())
        if path == f"games/{PLATFORM}/{GID}/{rom.name}":
            return self.send(200, rom.read_bytes(), "application/octet-stream")
        if path.startswith("saves/"):
            return self.send(404)
        return self.send(404)

    def do_PUT(self):  # noqa: N802
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        self.send(200, b'{"hash":"x"}')

    do_POST = do_PUT


ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
