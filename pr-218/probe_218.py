"""Replay an admin's play token as the session cookie, with a forged Origin."""
import json
from test_oauth import admin_app, raw, session_of, sign_in, github  # noqa: F401


def test_probe(tmp_path, github, capsys):
    out = []
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        origin = {"Origin": "https://gotg.example"}
        minted = json.loads(raw(f"{server.url}/auth/bearer", method="POST", body=b"",
                                headers={"Cookie": session_of(headers), **origin})[2])
        out.append(f"# an admin's play token ({minted['name']}) replayed as gotg_session=")
        forged = {"Cookie": f"gotg_session={minted['token']}", **origin}
        js = {**forged, "Content-Type": "application/json"}
        form = {**forged, "Content-Type": "application/x-www-form-urlencoded"}
        for label, url, kw in [
            ("GET  /admin/info", "/admin/info", {}),
            ("POST /admin/invites", "/admin/invites", {"method": "POST", "body": b'{"name":"inv1"}', "headers": js}),
            ("POST /auth/bearer", "/auth/bearer", {"method": "POST", "body": b""}),
            ("POST /auth/device/approve", "/auth/device/approve", {"method": "POST", "body": b"user_code=ABCD-EFGH", "headers": form}),
        ]:
            kw.setdefault("headers", forged)
            out.append(f"{label:<28} -> {raw(server.url + url, **kw)[0]}")
        who = json.loads(raw(f"{server.url}/auth/whoami", headers=forged)[2])
        out.append(f"{'GET  /auth/whoami':<28} -> admin={who['admin']}")
    with capsys.disabled():
        print("\n".join(out))
