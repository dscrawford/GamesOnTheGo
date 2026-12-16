"""Run a tree's service on a port with alice's desk registered; print nothing but errors."""
import json, sys, time, urllib.request
from pathlib import Path
tree, port, db = Path(sys.argv[1]), int(sys.argv[2]), Path(sys.argv[3])
sys.path.insert(0, str(tree / "src"))
from gotg.hosts import HostStore
from gotg.service.app import Config, make_server
from gotg.tokens import TokenStore
db.mkdir(parents=True, exist_ok=True)
tokens = TokenStore(db=db / "tokens.db")
token = tokens.claim(tokens.mint_invite("alice-pc"))[1]
server = make_server("127.0.0.1", port, Config(token="client-token"), hosts=HostStore(db=db / "hosts.db"), token_store=tokens)
import threading; threading.Thread(target=server.serve_forever, daemon=True).start()
desk = {"name": "desk", "backend": "sunshine", "address": "192.168.0.59", "port": 47989, "gpu": "", "capacity": 1}
r = urllib.request.Request(f"http://127.0.0.1:{port}/stream/hosts", json.dumps(desk).encode(), method="POST")
r.add_header("Authorization", f"Bearer {token}"); urllib.request.urlopen(r).read()
(db / "token").write_text(token)
time.sleep(600)
