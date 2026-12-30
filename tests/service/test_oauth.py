"""Sign-in against a stub provider: browser flow, device flow, sessions, allowlist."""

import base64
import hashlib
import json
import urllib.error
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler

import pytest
from harness import serve, serve_stub

from gotg.service.app import Config
from gotg.service.cli import config_from_env
from gotg.service.oauth import Identity, allowed, safe_next, user_slug
from gotg.tokens import TokenStore

LEGACY = "legacy-token"
ADMIN = "admin-token"


class NoFollow(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoFollow())


def raw(url, method="GET", headers=None, body=None):
    """(status, headers, body) without following redirects or raising."""
    req = urllib.request.Request(url, data=body, method=method, headers=headers or {})
    try:
        with OPENER.open(req, timeout=10) as r:
            return r.status, r.headers, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.headers, e.read()


def cookies(headers):
    out = {}
    for line in headers.get_all("Set-Cookie") or []:
        name, _, rest = line.partition("=")
        out[name] = rest
    return out


def make_provider(profile, record):
    class Provider(BaseHTTPRequestHandler):
        def log_message(self, *a):
            pass

        def _reply(self, obj, code=200):
            data = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def do_POST(self):
            form = urllib.parse.parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
            record["token_form"] = {k: v[0] for k, v in form.items()}
            if form["code"][0] != "good-code":
                return self._reply({"error": "bad_verification_code"})
            self._reply({"access_token": "provider-access"})

        def do_GET(self):
            if self.path == "/.well-known/openid-configuration":
                base = f"http://127.0.0.1:{self.server.server_port}"
                return self._reply(
                    {
                        "authorization_endpoint": f"{base}/authorize",
                        "token_endpoint": f"{base}/token",
                        "userinfo_endpoint": f"{base}/userinfo",
                    }
                )
            if self.headers.get("Authorization") != "Bearer provider-access":
                return self._reply({}, 401)
            if self.path == "/user/emails":
                return self._reply(profile.get("emails", []))
            self._reply(profile["userinfo"])

    return Provider


def config_for(base, **extra):
    fields = dict(
        token=LEGACY,
        admin_token=ADMIN,
        public_url="https://gotg.example",
        oidc_provider="github",
        oidc_client_id="cid",
        oidc_client_secret="sec",
        oidc_redirect_url="https://gotg.example/auth/callback",
        session_secret="s" * 40,
        oidc_authorize_url=f"{base}/authorize",
        oidc_token_url=f"{base}/token",
        oidc_userinfo_url=f"{base}/user",
        oidc_allowlist=("alice",),
    )
    fields.update(extra)
    return Config(**fields)


@pytest.fixture
def github():
    record = {}
    profile = {"userinfo": {"login": "Alice", "id": 7}, "emails": []}
    with serve_stub(make_provider(profile, record)) as provider:
        yield provider.url, profile, record


@pytest.fixture
def app(tmp_path, github):
    base, _, _ = github
    store = TokenStore(db=tmp_path / "tokens.db")
    with serve(config_for(base), token_store=store) as server:
        yield server.url, store


def sign_in(url, next_="/library"):
    """Run login + callback with a good code; returns the callback's reply."""
    status, headers, _ = raw(f"{url}/auth/login?next={urllib.parse.quote(next_)}")
    assert status == 302
    target = urllib.parse.urlsplit(headers["Location"])
    query = dict(urllib.parse.parse_qsl(target.query))
    state_cookie = "gotg_oauth_state=" + cookies(headers)["gotg_oauth_state"].split(";")[0]
    reply = raw(
        f"{url}/auth/callback?code=good-code&state={query['state']}",
        headers={"Cookie": state_cookie},
    )
    return query, reply


def session_of(headers):
    return "gotg_session=" + cookies(headers)["gotg_session"].split(";")[0]


def test_login_redirects_with_pkce_state_and_a_state_cookie(app, github):
    url, _ = app
    base, _, _ = github
    status, headers, _ = raw(f"{url}/auth/login")
    assert status == 302
    target = urllib.parse.urlsplit(headers["Location"])
    assert f"{target.scheme}://{target.netloc}{target.path}" == f"{base}/authorize"
    q = dict(urllib.parse.parse_qsl(target.query))
    assert q["response_type"] == "code" and q["client_id"] == "cid"
    assert q["code_challenge_method"] == "S256" and q["redirect_uri"] == "https://gotg.example/auth/callback"
    cookie = headers["Set-Cookie"]
    assert q["state"] in cookie and "HttpOnly" in cookie and "SameSite=Lax" in cookie and "Secure" in cookie


def test_callback_sets_a_session_that_is_a_principal_and_a_token(app, github):
    url, store = app
    _, profile, record = github
    query, (status, headers, _) = sign_in(url)
    assert status == 302 and headers["Location"] == "/library"
    # PKCE: the verifier sent to the token endpoint hashes to the challenge.
    digest = hashlib.sha256(record["token_form"]["code_verifier"].encode()).digest()
    assert base64.urlsafe_b64encode(digest).rstrip(b"=").decode() == query["code_challenge"]
    assert record["token_form"]["client_secret"] == "sec"

    cookie = cookies(headers)["gotg_session"]
    assert "HttpOnly" in cookie and "SameSite=Lax" in cookie
    session = session_of(headers)
    status, _, body = raw(f"{url}/auth/whoami", headers={"Cookie": session})
    who = json.loads(body)
    assert status == 200 and who["user"] == "alice" and who["name"].startswith("alice-web-")
    # The same token, as a bearer, is the same principal.
    token = session.split("=", 1)[1]
    status, _, body = raw(f"{url}/auth/whoami", headers={"Authorization": f"Bearer {token}"})
    assert json.loads(body) == who
    assert {t["name"] for t in store.tokens()} == {who["name"]}


def test_admin_revoke_ends_the_session(app):
    url, store = app
    _, (_, headers, _) = sign_in(url)
    session = session_of(headers)
    name = json.loads(raw(f"{url}/auth/whoami", headers={"Cookie": session})[2])["name"]
    store.revoke(name)
    assert raw(f"{url}/auth/whoami", headers={"Cookie": session})[0] == 401


def test_two_logins_are_two_sessions(app):
    url, _ = app
    first = session_of(sign_in(url)[1][1])
    second = session_of(sign_in(url)[1][1])
    for session in (first, second):
        assert raw(f"{url}/auth/whoami", headers={"Cookie": session})[0] == 200


def test_logout_revokes_and_clears(app):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    status, headers, _ = raw(f"{url}/auth/logout", method="POST", headers={"Cookie": session})
    assert status == 200 and "Max-Age=0" in headers["Set-Cookie"]
    assert raw(f"{url}/auth/whoami", headers={"Cookie": session})[0] == 401


def test_logout_from_another_origin_is_refused(app):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    status, _, _ = raw(f"{url}/auth/logout", method="POST", headers={"Cookie": session, "Origin": "https://evil.test"})
    assert status == 403
    assert raw(f"{url}/auth/whoami", headers={"Cookie": session})[0] == 200


def test_cookie_writes_from_another_origin_are_refused(app):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    headers = {"Cookie": session, "Origin": "https://evil.test"}
    assert raw(f"{url}/saves/x", method="PUT", headers=headers, body=b"x")[0] == 403


def test_callback_without_the_matching_state_cookie_is_refused(app):
    url, _ = app
    _, headers, _ = raw(f"{url}/auth/login")
    state = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(headers["Location"]).query))["state"]
    assert raw(f"{url}/auth/callback?code=good-code&state={state}")[0] == 400
    assert (
        raw(f"{url}/auth/callback?code=good-code&state={state}", headers={"Cookie": "gotg_oauth_state=nope"})[0] == 400
    )


def test_state_is_single_use(app):
    url, _ = app
    _, headers, _ = raw(f"{url}/auth/login")
    state = dict(parse for parse in urllib.parse.parse_qsl(urllib.parse.urlsplit(headers["Location"]).query))["state"]
    cookie = {"Cookie": f"gotg_oauth_state={state}"}
    assert raw(f"{url}/auth/callback?code=good-code&state={state}", headers=cookie)[0] == 302
    assert raw(f"{url}/auth/callback?code=good-code&state={state}", headers=cookie)[0] == 400


def test_a_bad_code_is_a_502_and_mints_nothing(app):
    url, store = app
    _, headers, _ = raw(f"{url}/auth/login")
    state = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(headers["Location"]).query))["state"]
    status, _, _ = raw(f"{url}/auth/callback?code=bad&state={state}", headers={"Cookie": f"gotg_oauth_state={state}"})
    assert status == 502 and store.tokens() == []


def test_someone_off_the_allowlist_gets_nothing(app, github):
    url, store = app
    _, profile, _ = github
    profile["userinfo"] = {"login": "mallory", "id": 9}
    _, (status, headers, _) = sign_in(url)
    assert status == 403 and "gotg_session" not in cookies(headers) and store.tokens() == []


def test_next_cannot_leave_the_site(app):
    url, _ = app
    for hostile in ("https://evil.test/", "//evil.test", "/\\evil.test"):
        _, (_, headers, _) = sign_in(url, next_=hostile)
        assert headers["Location"] == "/"


def test_a_session_cookie_cannot_be_a_shared_secret(app):
    url, _ = app
    assert raw(f"{url}/auth/whoami", headers={"Cookie": f"gotg_session={LEGACY}"})[0] == 401


def test_a_junk_bearer_does_not_fall_back_to_the_cookie(app):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    headers = {"Cookie": session, "Authorization": "Bearer wrong"}
    assert raw(f"{url}/auth/whoami", headers=headers)[0] == 401


def test_session_cookie_reaches_ordinary_routes(app):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    status, _, _ = raw(f"{url}/saves/anything/meta", headers={"Cookie": session})
    assert status != 401


# --- device flow -------------------------------------------------------------


def start_device(url):
    status, _, body = raw(f"{url}/auth/device", method="POST")
    assert status == 200
    return json.loads(body)


def poll(url, device_code):
    status, _, body = raw(
        f"{url}/auth/device/token",
        method="POST",
        headers={"Content-Type": "application/json"},
        body=json.dumps({"device_code": device_code}).encode(),
    )
    return status, json.loads(body)


def test_device_flow_end_to_end(app):
    url, store = app
    started = start_device(url)
    assert started["verification_uri"] == "https://gotg.example/auth/device/verify"
    assert started["user_code"] in started["verification_uri_complete"].replace("%2D", "-")
    assert poll(url, started["device_code"]) == (400, {"error": "authorization_pending"})
    assert poll(url, started["device_code"]) == (400, {"error": "slow_down"})

    session = session_of(sign_in(url)[1][1])
    # Not signed in: the verify page sends you to log in, then back.
    status, headers, _ = raw(f"{url}/auth/device/verify?user_code={started['user_code']}")
    assert status == 302 and headers["Location"].startswith("/auth/login?next=")
    status, _, page = raw(f"{url}/auth/device/verify?user_code={started['user_code']}", headers={"Cookie": session})
    assert status == 200 and started["user_code"].encode() in page

    form = urllib.parse.urlencode({"user_code": started["user_code"].lower()}).encode()
    assert raw(f"{url}/auth/device/approve", method="POST", body=form)[0] == 401
    assert raw(f"{url}/auth/device/approve", method="POST", body=form, headers={"Cookie": session})[0] == 200

    status, got = poll(url, started["device_code"])
    assert status == 200 and got["user"] == "alice" and got["name"].startswith("alice-cli-")
    status, _, body = raw(f"{url}/auth/whoami", headers={"Authorization": f"Bearer {got['token']}"})
    assert json.loads(body)["name"] == got["name"]
    # Single use; and revoking the CLI leaves the browser alone.
    assert poll(url, started["device_code"])[1] == {"error": "expired_token"}
    store.revoke(got["name"])
    assert raw(f"{url}/auth/whoami", headers={"Authorization": f"Bearer {got['token']}"})[0] == 401
    assert raw(f"{url}/auth/whoami", headers={"Cookie": session})[0] == 200


def test_device_approval_from_another_origin_is_refused(app):
    url, _ = app
    started = start_device(url)
    session = session_of(sign_in(url)[1][1])
    form = urllib.parse.urlencode({"user_code": started["user_code"]}).encode()
    headers = {"Cookie": session, "Origin": "https://evil.test"}
    assert raw(f"{url}/auth/device/approve", method="POST", body=form, headers=headers)[0] == 403


def test_unknown_device_code_is_expired(app):
    url, _ = app
    assert poll(url, "nonsense") == (400, {"error": "expired_token"})


# --- providers & config ------------------------------------------------------


def test_github_verified_primary_email_matches_the_allowlist(tmp_path, github):
    base, profile, _ = github
    profile["userinfo"] = {"login": "someone", "id": 3}
    profile["emails"] = [{"email": "a@corp.test", "primary": True, "verified": True}]
    config = config_for(base, oidc_allowlist=("@corp.test",))
    with serve(config, token_store=TokenStore(db=tmp_path / "t.db")) as server:
        assert sign_in(server.url)[1][0] == 302


def test_unverified_github_email_does_not_count(tmp_path, github):
    base, profile, _ = github
    profile["userinfo"] = {"login": "someone", "id": 3}
    profile["emails"] = [{"email": "a@corp.test", "primary": True, "verified": False}]
    with serve(
        config_for(base, oidc_allowlist=("a@corp.test",)), token_store=TokenStore(db=tmp_path / "t.db")
    ) as server:
        assert sign_in(server.url)[1][0] == 403


def test_oidc_by_issuer_discovery(tmp_path):
    profile = {"userinfo": {"sub": "u1", "preferred_username": "bob", "email": "bob@x.test", "email_verified": True}}
    with serve_stub(make_provider(profile, {})) as provider:
        config = Config(
            token=LEGACY,
            public_url="http://gotg.test",
            cookie_secure=False,
            oidc_provider="oidc",
            oidc_client_id="cid",
            oidc_issuer_url=provider.url,
            oidc_allowlist=("bob@x.test",),
        )
        with serve(config, token_store=TokenStore(db=tmp_path / "t.db")) as server:
            query, (status, headers, _) = sign_in(server.url)
            assert status == 302 and "Secure" not in cookies(headers)["gotg_session"]
            assert query["scope"] == "openid profile email"
            who = json.loads(raw(f"{server.url}/auth/whoami", headers={"Cookie": session_of(headers)})[2])
            assert who["user"] == "bob"


def test_oidc_unverified_email_is_not_identity(tmp_path):
    profile = {"userinfo": {"sub": "u1", "email": "bob@x.test"}}
    with serve_stub(make_provider(profile, {})) as provider:
        config = Config(
            token=LEGACY,
            public_url="http://gotg.test",
            cookie_secure=False,
            oidc_provider="oidc",
            oidc_client_id="cid",
            oidc_issuer_url=provider.url,
            oidc_allowlist=("bob@x.test",),
        )
        with serve(config, token_store=TokenStore(db=tmp_path / "t.db")) as server:
            assert sign_in(server.url)[1][0] == 403


def test_not_configured_answers_503_and_leaves_bearers_alone(tmp_path):
    with serve(Config(token=LEGACY), token_store=TokenStore(db=tmp_path / "t.db")) as server:
        assert raw(f"{server.url}/auth/login")[0] == 503
        assert raw(f"{server.url}/auth/whoami", headers={"Authorization": f"Bearer {LEGACY}"})[0] == 200


def test_empty_allowlist_admits_nobody():
    assert not allowed(Identity("alice", "a@x.test", "1"), ())


def test_slug_is_name_shaped_and_collision_safe():
    assert user_slug(Identity("Alice", "", "1")) == "alice"
    odd = user_slug(Identity("", "a.b@x.test", "1"))
    other = user_slug(Identity("", "a-b@x.test", "2"))
    assert odd != other
    assert user_slug(Identity("admin", "", "1")) != "admin"


def test_safe_next():
    assert safe_next("/a?b=1") == "/a?b=1"
    assert safe_next(None) == "/" and safe_next("http://x") == "/" and safe_next("/a\r\nb") == "/"


SECRET = "x" * 40


def test_config_reads_the_deploy_names():
    config = config_from_env(
        {
            "GOTG_PROXY_TOKEN": "t",
            "GOTG_OIDC_PROVIDER": "github",
            "GOTG_OIDC_CLIENT_ID": "cid",
            "GOTG_OIDC_CLIENT_SECRET": "sec",
            "GOTG_OIDC_REDIRECT_URL": "https://g.test/auth/callback",
            "GOTG_OIDC_ALLOWLIST": "Alice, @corp.test",
            "GOTG_SESSION_SECRET": SECRET,
        }
    )
    assert config.oidc_enabled and config.oidc_allowlist == ("@corp.test", "alice")


def test_oauth_names_are_accepted_aliases():
    env = {
        "GOTG_PROXY_TOKEN": "t",
        "GOTG_PUBLIC_URL": "https://g.test/",
        "GOTG_OAUTH_CLIENT_ID": "cid",
        "GOTG_OAUTH_CLIENT_SECRET": "sec",
        "GOTG_OAUTH_ALLOW": "Alice, @corp.test",
        "GOTG_OAUTH_SESSION_DAYS": "2",
        "GOTG_OAUTH_AUTHORIZE_URL": "https://p.test/a",
        "GOTG_SESSION_SECRET": SECRET,
    }
    config = config_from_env(env)
    assert config.oidc_provider == "github" and config.oidc_client_id == "cid"
    assert config.oidc_client_secret == "sec" and config.oidc_authorize_url == "https://p.test/a"
    assert config.oidc_allowlist == ("@corp.test", "alice")
    assert config.oidc_redirect_url == "https://g.test/auth/callback"
    assert config.session_ttl == 2 * 86400
    # The deploy name wins when both are set.
    both = config_from_env({**env, "GOTG_OIDC_CLIENT_ID": "new", "GOTG_SESSION_TTL": "60"})
    assert both.oidc_client_id == "new" and both.session_ttl == 60


def test_validation_still_applies_through_aliases():
    base = {"GOTG_PROXY_TOKEN": "t", "GOTG_OAUTH_CLIENT_ID": "cid", "GOTG_OAUTH_PROVIDER": "oidc"}
    with pytest.raises(ValueError, match="half configured"):
        config_from_env(base)
    with pytest.raises(ValueError, match="ISSUER"):
        config_from_env(
            {
                **base,
                "GOTG_OAUTH_CLIENT_SECRET": "s",
                "GOTG_OAUTH_ALLOW": "a",
                "GOTG_OAUTH_REDIRECT_URI": "https://g.test/auth/callback",
                "GOTG_SESSION_SECRET": SECRET,
            }
        )


def test_session_cookie_uses_configured_name_and_flags(tmp_path, github):
    base, _, _ = github
    config = config_for(base, cookie_name="my_sess", cookie_samesite="Strict")
    with serve(config, token_store=TokenStore(db=tmp_path / "t.db")) as server:
        _, (status, headers, _) = sign_in(server.url)
        assert status == 302
        cookie = cookies(headers)["my_sess"]
        assert "SameSite=Strict" in cookie and "Secure" in cookie and "Max-Age=604800" in cookie
        who = raw(f"{server.url}/auth/whoami", headers={"Cookie": "my_sess=" + cookie.split(";")[0]})
        assert who[0] == 200


# --- admin by session ---------------------------------------------------------


def admin_app(tmp_path, github, **extra):
    base, _, _ = github
    return serve(config_for(base, admin_users=("alice",), **extra), token_store=TokenStore(db=tmp_path / "t.db"))


def test_whoami_says_whether_the_session_is_admin(tmp_path, github):
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        who = json.loads(raw(f"{server.url}/auth/whoami", headers={"Cookie": session_of(headers)})[2])
        assert who["user"] == "alice" and who["admin"] is True
        bearer = raw(f"{server.url}/auth/whoami", headers={"Authorization": f"Bearer {LEGACY}"})
        assert json.loads(bearer[2])["admin"] is False
        token = raw(f"{server.url}/auth/whoami", headers={"Authorization": f"Bearer {ADMIN}"})
        assert token[0] == 401  # the admin token still opens /admin and nothing else


def test_an_allowlisted_session_reaches_admin(tmp_path, github):
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        assert raw(f"{server.url}/admin/info", headers=cookie)[0] == 200
        assert raw(f"{server.url}/admin/tokens", headers=cookie)[0] == 200


def test_a_session_not_on_the_admin_list_is_refused(tmp_path, github):
    base, profile, _ = github
    with serve(config_for(base, admin_users=("carol",)), token_store=TokenStore(db=tmp_path / "t.db")) as server:
        _, (_, headers, _) = sign_in(server.url)
        assert raw(f"{server.url}/admin/info", headers={"Cookie": session_of(headers)})[0] == 403


def test_no_admin_list_means_no_session_admin(app):
    url, _ = app
    _, (_, headers, _) = sign_in(url)
    assert raw(f"{url}/admin/info", headers={"Cookie": session_of(headers)})[0] == 403


def test_the_admin_users_bearer_token_is_not_admin(tmp_path, github):
    # Only the cookie session counts: a CLI token for the same user must not.
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        token = session_of(headers).split("=", 1)[1]
        assert raw(f"{server.url}/admin/info", headers={"Authorization": f"Bearer {token}"})[0] == 403


def test_an_admin_users_other_tokens_sent_as_the_cookie_are_not_a_session(tmp_path, github):
    # The 6 h play token travels as ?token= to the byte host; replayed as the
    # cookie with a forged Origin it must not administer, nor mint more tokens.
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        origin = {"Origin": "https://gotg.example"}
        minted = raw(
            f"{server.url}/auth/bearer", method="POST", body=b"", headers={"Cookie": session_of(headers), **origin}
        )
        assert minted[0] == 200
        reply = json.loads(minted[2])
        assert reply["name"].startswith("alice-play-")
        forged = {"Cookie": f"gotg_session={reply['token']}", **origin}
        assert raw(f"{server.url}/admin/info", headers=forged)[0] == 403
        invite = raw(
            f"{server.url}/admin/invites",
            method="POST",
            body=json.dumps({"name": "inv1"}).encode(),
            headers={**forged, "Content-Type": "application/json"},
        )
        assert invite[0] == 403
        assert json.loads(raw(f"{server.url}/auth/whoami", headers=forged)[2])["admin"] is False
        assert raw(f"{server.url}/auth/bearer", method="POST", body=b"", headers=forged)[0] == 401
        approve = raw(
            f"{server.url}/auth/device/approve",
            method="POST",
            body=b"user_code=ABCD-EFGH",
            headers={**forged, "Content-Type": "application/x-www-form-urlencoded"},
        )
        assert approve[0] == 401


def test_session_admin_writes_need_this_sites_origin(tmp_path, github):
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = session_of(headers)
        body = json.dumps({"name": "inv1"}).encode()

        def mint(extra):
            return raw(
                f"{server.url}/admin/invites",
                method="POST",
                body=body,
                headers={"Cookie": cookie, "Content-Type": "application/json", **extra},
            )[0]

        assert mint({}) == 403
        assert mint({"Origin": "https://evil.example"}) == 403
        assert mint({"Origin": "https://gotg.example"}) == 200


def test_a_revoked_admin_session_stops_being_admin(tmp_path, github):
    with admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        name = json.loads(raw(f"{server.url}/auth/whoami", headers=cookie)[2])["name"]
        assert raw(f"{server.url}/admin/info", headers=cookie)[0] == 200
        revoke = raw(
            f"{server.url}/admin/tokens/{name}",
            method="DELETE",
            headers={"Authorization": f"Bearer {ADMIN}"},
        )
        assert revoke[0] == 200
        assert raw(f"{server.url}/admin/info", headers=cookie)[0] == 401


def test_admin_users_validation():
    env = {"GOTG_PROXY_TOKEN": "t", "GOTG_ADMIN_USERS": "Alice"}
    with pytest.raises(ValueError, match="needs web sign-in"):
        config_from_env(env)
    signin = {
        "GOTG_OIDC_PROVIDER": "github",
        "GOTG_OIDC_CLIENT_ID": "c",
        "GOTG_OIDC_CLIENT_SECRET": "s",
        "GOTG_OIDC_REDIRECT_URL": "https://g.test/auth/callback",
        "GOTG_OIDC_ALLOWLIST": "alice",
        "GOTG_SESSION_SECRET": SECRET,
    }
    assert config_from_env({**env, **signin}).admin_users == ("alice",)
    with pytest.raises(ValueError, match="no user can have"):
        config_from_env({**env, **signin, "GOTG_ADMIN_USERS": "bad name!"})


def test_a_session_mints_a_short_lived_bearer_for_byte_hosts(app):
    url, store = app
    session = session_of(sign_in(url)[1][1])
    status, headers, body = raw(
        f"{url}/auth/bearer", method="POST", headers={"Cookie": session, "Origin": "https://gotg.example"}
    )
    assert status == 200 and headers["Cache-Control"] == "no-store"
    minted = json.loads(body)
    assert minted["name"].startswith("alice-play-") and minted["expires_in"] == 6 * 3600
    # An ordinary personal token: it authenticates as a bearer and is revocable.
    assert raw(f"{url}/auth/whoami", headers={"Authorization": "Bearer " + minted["token"]})[0] == 200
    assert store.revoke(minted["name"])
    assert raw(f"{url}/auth/whoami", headers={"Authorization": "Bearer " + minted["token"]})[0] == 401


@pytest.mark.parametrize("origin", [None, "https://evil.test"])
def test_bearer_minting_needs_this_sites_origin(app, origin):
    url, _ = app
    session = session_of(sign_in(url)[1][1])
    headers = {"Cookie": session} | ({"Origin": origin} if origin else {})
    assert raw(f"{url}/auth/bearer", method="POST", headers=headers)[0] == 403


def test_bearer_minting_needs_a_session_and_no_bearer(app):
    url, _ = app
    assert raw(f"{url}/auth/bearer", method="POST", headers={"Origin": "https://gotg.example"})[0] == 401
    session = session_of(sign_in(url)[1][1])
    headers = {"Cookie": session, "Origin": "https://gotg.example", "Authorization": "Bearer " + LEGACY}
    assert raw(f"{url}/auth/bearer", method="POST", headers=headers)[0] == 400


# --- mounted under a path prefix (GOTG_WEB_URL) --------------------------------
# The proxy in front strips "/games", so requests arrive at the root as usual;
# what changes is everything the service tells the browser.

WEB = "https://site.example/games"


@pytest.fixture
def prefixed(tmp_path, github):
    base, _, _ = github
    config = config_for(base, web_url=WEB, oidc_redirect_url="")
    store = TokenStore(db=tmp_path / "tokens.db")
    with serve(config, token_store=store) as server:
        yield server.url, store


def test_prefix_scopes_cookies_and_defaults_next_to_the_ui(prefixed, github):
    url, _ = prefixed
    _, _, record = github
    status, headers, _ = raw(f"{url}/auth/login")
    assert status == 302
    query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(headers["Location"]).query))
    assert query["redirect_uri"] == WEB + "/auth/callback"
    assert "Path=/games;" in cookies(headers)["gotg_oauth_state"]
    state_cookie = "gotg_oauth_state=" + cookies(headers)["gotg_oauth_state"].split(";")[0]
    status, headers, _ = raw(
        f"{url}/auth/callback?code=good-code&state={query['state']}", headers={"Cookie": state_cookie}
    )
    assert status == 302 and headers["Location"] == "/games/ui/"
    assert all("Path=/games;" in c for c in cookies(headers).values())
    # A next the UI sent (its own pathname, so already prefixed) is kept.
    _, (_, headers, _) = sign_in(url, "/games/ui/#/saves")
    assert headers["Location"] == "/games/ui/#/saves"


def test_prefix_origin_is_the_web_hosts(prefixed):
    url, _ = prefixed
    session = session_of(sign_in(url)[1][1])
    ok = raw(f"{url}/auth/bearer", method="POST", headers={"Cookie": session, "Origin": "https://site.example"})
    assert ok[0] == 200
    # public_url's host is not where the pages are any more.
    old = raw(f"{url}/auth/bearer", method="POST", headers={"Cookie": session, "Origin": "https://gotg.example"})
    assert old[0] == 403


def test_prefix_device_flow_points_under_the_prefix(prefixed):
    url, _ = prefixed
    started = start_device(url)
    assert started["verification_uri"] == WEB + "/auth/device/verify"
    assert raw(f"{url}/auth/device")[1]["Location"] == "/games/auth/device/verify"
    status, headers, _ = raw(f"{url}/auth/device/verify?user_code={started['user_code']}")
    assert status == 302 and headers["Location"].startswith("/games/auth/login?next=%2Fgames%2Fauth%2Fdevice%2Fverify")
    session = session_of(sign_in(url)[1][1])
    _, _, page = raw(f"{url}/auth/device/verify?user_code={started['user_code']}", headers={"Cookie": session})
    assert b"action=/games/auth/device/approve" in page


def test_web_url_config():
    env = {"GOTG_PROXY_TOKEN": "t", "GOTG_PUBLIC_URL": "https://g.test", "GOTG_WEB_URL": "https://s.test/games/"}
    signin = {
        "GOTG_OIDC_CLIENT_ID": "cid",
        "GOTG_OIDC_CLIENT_SECRET": "sec",
        "GOTG_OIDC_ALLOWLIST": "alice",
        "GOTG_SESSION_SECRET": SECRET,
    }
    config = config_from_env({**env, **signin})
    assert config.web_origin == "https://s.test" and config.base_path == "/games"
    assert config.oidc_redirect_url == "https://s.test/games/auth/callback"
    assert config.public_url == "https://g.test"  # claim links still name the API host
    root = config_from_env({**env, "GOTG_WEB_URL": "https://s.test"})
    assert root.base_path == "" and root.web_origin == "https://s.test"
    unset = config_from_env({"GOTG_PROXY_TOKEN": "t", "GOTG_PUBLIC_URL": "https://g.test"})
    assert unset.base_path == "" and unset.web_origin == "https://g.test"
    for bad in (
        "s.test/games",
        "https://s.test/ga;mes",
        "https://s.test/a/../b",
        "https://s.test/g?x=1",
        "https://s.test/a//b",
    ):
        with pytest.raises(ValueError, match="GOTG_WEB_URL"):
            config_from_env({**env, "GOTG_WEB_URL": bad})


def test_safe_next_default():
    assert safe_next(None, "/games/ui/") == "/games/ui/" and safe_next("//evil", "/games/ui/") == "/games/ui/"


ORIGIN = {"Origin": "https://gotg.example"}


def public_admin_app(tmp_path, github, admin_users=("alice",)):
    base, _, _ = github
    config = config_for(base, admin_users=admin_users, public_url="https://api.example")
    return serve(config, token_store=TokenStore(db=tmp_path / "t.db"), listener="public")


def test_an_admin_session_administers_on_the_public_listener(tmp_path, github):
    with public_admin_app(tmp_path, github) as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        assert raw(f"{server.url}/admin/tokens", headers=cookie)[0] == 200
        body = json.dumps({"name": "bob-deck"}).encode()
        site = {"Origin": "https://api.example"}
        assert raw(f"{server.url}/admin/invites", method="POST", body=body, headers={**cookie, **site})[0] == 200
        assert raw(f"{server.url}/admin/invites", method="POST", body=body, headers=cookie)[0] == 403


def test_the_public_listener_still_refuses_the_admin_token_and_strangers(tmp_path, github):
    with public_admin_app(tmp_path, github) as server:
        assert raw(f"{server.url}/admin/tokens", headers={"Authorization": f"Bearer {ADMIN}"})[0] == 404
        assert raw(f"{server.url}/admin/tokens")[0] == 404
        assert raw(f"{server.url}/admin/tokens", headers={"Cookie": "gotg_session=junk"})[0] == 401
        _, (_, headers, _) = sign_in(server.url)
        both = {"Cookie": session_of(headers), "Authorization": f"Bearer {ADMIN}"}
        assert raw(f"{server.url}/admin/tokens", headers=both)[0] == 404
    with public_admin_app(tmp_path / "x", github, admin_users=("carol",)) as server:
        _, (_, headers, _) = sign_in(server.url)
        assert raw(f"{server.url}/admin/tokens", headers={"Cookie": session_of(headers)})[0] == 403


def test_web_admin_opens_the_admin_tab(tmp_path, github):
    with public_admin_app(tmp_path, github) as server:
        status, headers, _ = raw(f"{server.url}/admin")
        assert status == 302 and headers["Location"] == "ui/#/admin"
        status, headers, _ = raw(f"{server.url}/admin/")
        assert status == 302 and headers["Location"] == "../ui/#/admin"


def test_a_signed_in_person_makes_an_install_link_for_their_own_devices(tmp_path, github):
    store = TokenStore(db=tmp_path / "t.db")
    base, _, _ = github
    with serve(config_for(base, public_url="https://api.example"), token_store=store, listener="public") as server:
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        site = {"Origin": "https://api.example"}
        status, _, body = raw(f"{server.url}/auth/install", method="POST", body=b"", headers={**cookie, **site})
        assert status == 200
        reply = json.loads(body)
        assert reply["user"] == "alice" and reply["install_url"] == f"https://api.example/install#{reply['code']}"
        name, _ = store.claim(reply["code"], "deck")
        assert name == "alice-deck" and store.user_for("alice-deck") == "alice"


def test_install_links_need_a_session_from_this_site_and_are_capped(tmp_path, github):
    store = TokenStore(db=tmp_path / "t.db")
    base, _, _ = github
    with serve(config_for(base), token_store=store) as server:
        assert raw(f"{server.url}/auth/install", method="POST", body=b"", headers=ORIGIN)[0] == 401
        _, (_, headers, _) = sign_in(server.url)
        cookie = {"Cookie": session_of(headers)}
        assert raw(f"{server.url}/auth/install", method="POST", body=b"", headers=cookie)[0] == 403
        bearer = {"Authorization": f"Bearer {session_of(headers).split('=', 1)[1]}", **ORIGIN}
        assert raw(f"{server.url}/auth/install", method="POST", body=b"", headers=bearer)[0] == 400
        assert raw(f"{server.url}/auth/install", method="GET", headers={**cookie, **ORIGIN})[0] == 405
        for _ in range(3):
            assert raw(f"{server.url}/auth/install", method="POST", body=b"", headers={**cookie, **ORIGIN})[0] == 200
        assert raw(f"{server.url}/auth/install", method="POST", body=b"", headers={**cookie, **ORIGIN})[0] == 429
        assert store.open_machine_invites("alice") == 3
