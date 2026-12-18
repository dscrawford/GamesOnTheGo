"""Run the real service from a checkout and capture what a few calls answer."""
import json, sys, tempfile
from pathlib import Path
sys.path[:0] = [sys.argv[1] + "/src", sys.argv[1] + "/tests/service"]
from harness import send, serve
from gotg.hosts import HostStore
from gotg.service.app import Config
from gotg.tokens import TokenStore

tmp = Path(tempfile.mkdtemp())
tokens = TokenStore(db=tmp / "t.db")
pc = tokens.claim(tokens.mint_invite("daniel-desktop"))[1]
deck = tokens.claim(tokens.mint_invite("daniel-deck"))[1]
tokens.grant("daniel", "stream")
desk = {"name": "desktop", "backend": "sunshine", "address": "192.168.0.10", "port": 47989, "gpu": "RTX 4080",
        "capacity": 1, "platforms": ["n64", "gamecube"], "protocol": 1, "busy": "", "games_hash": ""}
ZELDA = "n64/usa.the_legend_of_zelda"
out = []
def call(who, method, path, body=None, token=None, show=None):
    raw = None if body is None else json.dumps(body).encode()
    status, _, got = send(f"{url}{path}", method=method, body=raw, token=token)
    data = json.loads(got) if got else None
    if show and isinstance(data, dict):
        data = show(data)
    label = "{…v1 fields, \"platforms\": [\"n64\", \"gamecube\"], \"protocol\": 1, \"busy\": \"\"}" if path == "/stream/hosts" and body else (json.dumps(body) if body else "")
    out.append(f"$ {who}: {method} {path}  {label}".rstrip())
    out.append(f"  {status} {json.dumps(data)}")
    return data
with serve(Config(token="x"), hosts=HostStore(db=tmp / "h.db"), token_store=tokens) as s:
    url = s.url
    call("desktop", "POST", "/stream/hosts", desk, pc, lambda d: {k: d[k] for k in d if k in ("name", "protocol", "platforms", "games")})
    call("desktop", "PUT", "/stream/hosts/desktop/games", {"games": [ZELDA]}, pc)
    call("deck", "GET", "/stream/hosts", None, deck, lambda d: {"version": d["version"], "fields": len(d["hosts"][0])})
    call("deck", "GET", f"/stream/hosts?game={ZELDA}", None, deck,
         lambda d: d.get("error") or {"version": d["version"], "game": d["hosts"][0].get("game")})
    r = call("deck", "POST", "/stream/requests", {"host": "desktop", "game": ZELDA, "client": "deck"}, deck,
             lambda d: d.get("error") or {k: d[k] for k in ("app", "state")})
    call("desktop", "POST", "/stream/requests/claim", {"host": "desktop"}, pc,
         lambda d: d.get("error") or {k: d[k] for k in ("game", "client", "state")})
    call("deck", "POST", "/stream/hosts/desktop/pair", {"pin": "1234", "client": "deck"}, deck,
         lambda d: d.get("error") or {"host": d["host"]})
    call("desktop", "GET", "/stream/hosts/desktop/inbox?wait=0", None, pc,
         lambda d: d.get("error") or {"pair": [p["pin"] for p in d["pair"]], "install": d["install"]})
print("\n".join(out))
