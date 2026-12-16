"""The same /stream requests against the service built from the src dir given; print a transcript."""
import json, sys, tempfile, threading, urllib.error, urllib.request
from pathlib import Path

sys.path.insert(0, sys.argv[1])
from gotg.hosts import HostStore
from gotg.service.app import Config, make_server
from gotg.tokens import TokenStore

tmp = Path(tempfile.mkdtemp())
store = TokenStore(db=tmp / "tokens.db")
tok = {n: store.claim(store.mint_invite(n))[1] for n in ("dscrawford-wolf", "alice-pc")}
granted = hasattr(store, "grant")
srv = make_server("127.0.0.1", 0, Config(token="client", admin_token="admin", stream_token="stream"),
                  token_store=store, hosts=HostStore(db=tmp / "hosts.db"))
threading.Thread(target=srv.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{srv.server_address[1]}"


def call(method, path, token, body=None):
    req = urllib.request.Request(url + path, method=method, data=body, headers={"Authorization": f"Bearer {token}"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null")


def show(label, method, path, token, body=None, keep=None):
    status, reply = call(method, path, token, body)
    if isinstance(reply, dict) and keep:
        reply = {k: reply[k] for k in keep if k in reply}
    print(f"$ curl -X {method} $GOTG{path}   # {label}")
    print(f"{status} {json.dumps(reply)}")
    print()


if granted:
    print("$ gotg admin stream grant dscrawford")
    store.grant("dscrawford", "stream")
    print("dscrawford may stream\n")
host = json.dumps({"name": "desk", "backend": "sunshine", "address": "192.168.0.10", "port": 47989, "gpu": "", "capacity": 1}).encode()
show("alice: a token, no grant", "POST", "/stream/hosts", tok["alice-pc"], host, keep=["owner", "name", "error"])
show("alice", "POST", "/stream/sessions", tok["alice-pc"], keep=["name", "error"])
show("dscrawford's pod", "POST", "/stream/sessions", tok["dscrawford-wolf"], keep=["name", "error"])
show("alice", "GET", "/auth/whoami", tok["alice-pc"], keep=["user", "admin", "stream"])
srv.shutdown()
