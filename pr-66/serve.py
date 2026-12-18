"""One checkout's real service, a host registered with no bridge, behind a Cloudflare stand-in.

usage: serve.py <checkout>   prints "<url> <token>" and serves until killed
"""

import json
import sys
import threading
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

root = Path(sys.argv[1]).resolve()
sys.path[:0] = [str(root / "src"), str(root / "tests" / "service")]
from harness import free_port, send, serve  # noqa: E402

from gotg.hosts import HostStore  # noqa: E402
from gotg.service.app import Config  # noqa: E402
from gotg.tokens import TokenStore  # noqa: E402

# Cloudflare's page for an origin 502/504, shortened: what the owner saw in the status line.
CLOUDFLARE = (
    '<!DOCTYPE html><!--[if lt IE 7]> <html class="no-js ie6 oldie" lang="en-US"> <![endif]--><head>'
    "<title>dcraw.net | 502: Bad gateway</title><meta charset=\"UTF-8\" /><meta name=\"robots\" "
    'content="noindex, nofollow" /><link rel="stylesheet" id="cf_styles-css" href="/cdn-cgi/styles/main.css" />'
    '</head><body><div id="cf-wrapper"><div id="cf-error-details" class="p-0"><header class="mx-auto pt-10 '
    'lg:pt-6 lg:px-8 w-240 lg:w-full mb-8"><h1 class="inline-block sm:block sm:mb-2 font-light text-60 '
    'lg:text-4xl text-black-dark leading-tight mr-2"><span class="inline-block">Bad gateway</span>'
    '<span class="code-label">Error code 502</span></h1><div>Visit <a href="https://www.cloudflare.com/5xx-error'
    '-landing">cloudflare.com</a> for more information.</div><div class="mt-3">2026-12-17 23:41:07 UTC</div>'
    "</header></div></div></body></html>"
)

tmp = Path(sys.argv[2])
tokens = TokenStore(db=tmp / "tokens.db")
token = tokens.claim(tokens.mint_invite("dscrawford-pc"))[1]
tokens.grant("dscrawford", "stream")
hosts = HostStore(db=tmp / "hosts.db")
ctx = serve(Config(token="client-token"), hosts=hosts, token_store=tokens)
svc = ctx.__enter__()
host = {"name": "cluster", "backend": "wolf", "address": "127.0.0.1", "port": 47989, "gpu": "GTX 1080 Ti",
        "capacity": 2, "gate": free_port()}
assert send(f"{svc.url}/stream/hosts", "POST", token, json.dumps(host).encode())[0] == 200


class Edge(BaseHTTPRequestHandler):
    """Passes everything on, and swaps an origin 502 or 504 for its own page, as Cloudflare does."""

    def log_message(self, *a):
        pass

    def _pass(self):
        n = int(self.headers.get("Content-Length") or 0)
        req = urllib.request.Request(svc.url + self.path, data=self.rfile.read(n) if n else None, method=self.command)
        for k in ("Authorization", "Content-Type"):
            if self.headers.get(k):
                req.add_header(k, self.headers[k])
        try:
            with urllib.request.urlopen(req, timeout=40) as r:
                status, body, kind = r.status, r.read(), r.headers.get("Content-Type", "")
        except urllib.error.HTTPError as e:
            status, body, kind = e.code, e.read(), e.headers.get("Content-Type", "")
        if status in (502, 504):
            body, kind = CLOUDFLARE.encode(), "text/html; charset=UTF-8"
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_DELETE = _pass


edge = ThreadingHTTPServer(("127.0.0.1", free_port()), Edge)
print(f"READY http://127.0.0.1:{edge.server_port} {token}", flush=True)
threading.Thread(target=edge.serve_forever, daemon=True).start()
threading.Event().wait()
