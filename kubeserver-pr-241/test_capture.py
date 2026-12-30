import json, os
from test_oauth import config_for, sign_in, session_of, raw, github  # noqa: F401
from harness import serve
from gotg.tokens import TokenStore

def test_capture(tmp_path, github):
    base, _, _ = github
    config = config_for(base, admin_users=("alice",), public_url="https://api.example",
                        admin_url="http://100.70.210.123:30781")
    with serve(config, token_store=TokenStore(db=tmp_path / "t.db"), listener="public") as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        lines = []
        for path in ("/auth/whoami", "/admin/info", "/admin/tokens"):
            status, _, body = raw(f"{server.url}{path}", headers=cookie)
            text = body.decode() if isinstance(body, bytes) else str(body)
            lines.append(f"$ GET {path}   (signed-in session, user alice in GOTG_ADMIN_USERS)\n{status} {text[:150]}")
        open(os.environ["OUT"], "w").write("\n\n".join(lines))
