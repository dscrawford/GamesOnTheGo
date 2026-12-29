"""Real responses from a checkout's service on a public listener, signed in as an admin session."""
import json, sys
from test_oauth import ADMIN, config_for, make_provider, raw, session_of, sign_in
from harness import serve, serve_stub
from gotg.tokens import TokenStore
import tempfile, pathlib

profile = {"userinfo": {"login": "Alice", "id": 7}, "emails": []}
rows = []
with serve_stub(make_provider(profile, {})) as provider, tempfile.TemporaryDirectory() as tmp:
    config = config_for(provider.url, admin_users=("alice",), public_url="https://gotg.example")
    with serve(config, token_store=TokenStore(db=pathlib.Path(tmp) / "t.db"), listener="public") as s:
        _, (_, headers, _) = sign_in(s.url)
        cookie = {"Cookie": session_of(headers)}
        site = {"Origin": "https://gotg.example"}
        def show(label, method, path, hdrs, body=None):
            status, h, b = raw(f"{s.url}{path}", method=method, headers=hdrs, body=body)
            extra = h.get("Location") or ""
            try:
                j = json.loads(b or b"null")
                extra = extra or (j.get("error") or ("install_url: " + j["install_url"].split("#")[0] + "#…" if "install_url" in j else ", ".join(j)))
            except Exception:
                pass
            rows.append((label, f"{method} {path}", status, str(extra)[:60]))
        show("open /admin", "GET", "/admin", {})
        show("admin session", "GET", "/admin/tokens", cookie)
        show("admin token", "GET", "/admin/tokens", {"Authorization": f"Bearer {ADMIN}"})
        show("install link", "POST", "/auth/install", {**cookie, **site}, b"")
        show("no session", "POST", "/auth/install", site, b"")
json.dump(rows, sys.stdout)
