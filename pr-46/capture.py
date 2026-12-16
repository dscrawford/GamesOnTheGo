"""Ask a real GOTG service, built from the src dir given, for stream session tokens; print a transcript."""
import json, secrets, sys, tempfile, threading, urllib.error, urllib.request
from pathlib import Path

sys.path.insert(0, sys.argv[1])
from gotg.service.app import Config, make_server
from gotg.tokens import TokenStore
from gotg.hosts import HostStore

tmp = Path(tempfile.mkdtemp())
store = TokenStore(db=tmp / "tokens.db")
people = {
    "alice": store.claim(store.mint_invite("alice-wolf"))[1],
    "a-twenty-char-person": store.issue("a-twenty-char-person-h", "a-twenty-char-person"),
}
srv = make_server("127.0.0.1", 0, Config(token="client", admin_token="admin"), token_store=store, hosts=HostStore(db=tmp / "hosts.db"))
threading.Thread(target=srv.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{srv.server_port}"


def call(method, path, token):
    req = urllib.request.Request(url + path, method=method, data=b"" if method == "POST" else None)
    req.add_header("Authorization", f"Bearer {token}")
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"{}")


def short(body):
    if "token" in body:
        body = {**body, "token": body["token"][:9] + "…"}
    return json.dumps(body, ensure_ascii=False)


for user, token in people.items():
    print(f"$ curl -X POST {'$GOTG'}/stream/sessions   # host token of {user} ({len(user)} chars)")
    status, body = call("POST", "/stream/sessions", token)
    print(f"{status} {short(body)}")
    print()
user = "a-twenty-char-person"
name = f"{user}-stream-{secrets.token_hex(3)}"
import gotg.tokens as tokens
if hasattr(tokens, "stream_session_name"):
    fitted = tokens.stream_session_name(user, name[-6:])
    print(f">>> stream_session_name({user!r}, {name[-6:]!r})")
    print(f"{fitted!r}   # {len(fitted)} chars, fits NAME_RE")
else:
    print(f">>> tokens.issue({name!r}, {user!r})   # the plan's naming, {len(name)} chars")
    try:
        store.issue(name, user)
        print("ok")
    except ValueError as e:
        print(f"ValueError: {e}")
status, body = call("GET", "/stream/sessions", people["alice"])
print()
print("$ curl $GOTG/stream/sessions   # alice's host")
print(f"{status} {json.dumps(body, ensure_ascii=False)}")
srv.shutdown()
