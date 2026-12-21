"""An HTTP forward proxy that writes down what a client asked of the service: the bash client's transcript.

    python record_proxy.py <transcript.jsonl>     # prints its port, then serves

One JSON line per request: method, path (ids and hashes templated), the
request's header names, the status and the response's top-level keys -- shapes,
never values, so a transcript is the same on every run.
"""

from __future__ import annotations

import json
import re
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

# Header names curl or the transport adds on its own; what is left is what the client chose to send.
TRANSPORT = {"host", "user-agent", "accept", "proxy-connection", "connection", "content-length", "expect"}
TEMPLATES = [
    (re.compile(r"^/saves/env-[a-z0-9_-]+"), "/saves/{attr}"),
    (re.compile(r"/gen/\d+$"), "/gen/{n}"),
    (re.compile(r"^/stream/requests/[0-9a-f]{16}"), "/stream/requests/{id}"),
    (re.compile(r"^/played/[a-z0-9_-]+/[^/]+$"), "/played/{platform}/{id}"),
    (re.compile(r"^/machines/(?!me$)[a-z0-9_-]+"), "/machines/{name}"),
    (re.compile(r"^/stream/hosts/[a-z0-9_-]+"), "/stream/hosts/{name}"),
    (re.compile(r"^/games/[a-z0-9_-]+/[^/]+(/.*)?$"), "/games/{platform}/{id}/{file}"),
    (re.compile(r"^/art/[a-z0-9_-]+/[^/]+$"), "/art/{platform}/{id}"),
    (re.compile(r"^/admin/tokens/[^/]+$"), "/admin/tokens/{name}"),
]


# Straight to the service, whatever proxy the environment names.
DIRECT = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def template(path: str) -> str:
    for pattern, replacement in TEMPLATES:
        path = pattern.sub(replacement, path)
    return path


def entry(method: str, url: str, headers, status: int, content_type: str, body: bytes) -> dict:
    parts = urllib.parse.urlsplit(url)
    keys = None
    if content_type.startswith("application/json"):
        try:
            loaded = json.loads(body)
            keys = sorted(loaded) if isinstance(loaded, dict) else type(loaded).__name__
        except ValueError:
            keys = "unparsable"
    return {
        "method": method,
        "path": template(parts.path),
        "query": sorted(urllib.parse.parse_qs(parts.query)),
        "headers": sorted({h.lower() for h in headers} - TRANSPORT),
        "status": status,
        "keys": keys,
    }


def serve(transcript: str) -> ThreadingHTTPServer:
    lock = threading.Lock()

    class Recorder(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def _forward(self):
            body = self.rfile.read(int(self.headers.get("Content-Length") or 0)) or None
            sent = {k: v for k, v in self.headers.items() if k.lower() not in ("proxy-connection", "connection")}
            request = urllib.request.Request(self.path, data=body, method=self.command, headers=sent)
            try:
                with DIRECT.open(request, timeout=60) as response:
                    status, headers, answer = response.status, response.headers, response.read()
            except urllib.error.HTTPError as error:
                status, headers, answer = error.code, error.headers, error.read()
            with lock, open(transcript, "a") as out:
                line = entry(
                    self.command, self.path, self.headers.keys(), status, headers.get("Content-Type", ""), answer
                )
                out.write(json.dumps(line) + "\n")
            self.send_response(status)
            for name, value in headers.items():
                if name.lower() not in ("transfer-encoding", "connection", "content-length"):
                    self.send_header(name, value)
            self.send_header("Content-Length", str(len(answer)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(answer)

        do_GET = do_POST = do_PUT = do_DELETE = do_HEAD = _forward

    server = ThreadingHTTPServer(("127.0.0.1", 0), Recorder)
    return server


if __name__ == "__main__":
    proxy = serve(sys.argv[1])
    print(proxy.server_port, flush=True)
    proxy.serve_forever()
