"""/source and the install scripts: the private repository, for a GOTG token."""

from __future__ import annotations

import base64
import json
from http.server import BaseHTTPRequestHandler

import pytest
from harness import send, serve, serve_stub

from gotg.service import routes_source
from gotg.service.app import Config
from gotg.service.routes_source import commit_stamp, immutable_url, source_ref

REV = "a" * 40
OLD = "b" * 40
TARBALL = b"\x1f\x8b pretend this is the tree"


class GitHub(BaseHTTPRequestHandler):
    """The few GitHub API calls /source makes, recording who asked."""

    seen: list[dict] = []
    branches = {"master": REV, "development": OLD}

    def log_message(self, format, *args):  # noqa: A002
        pass

    def _reply(self, code: int, body: bytes, kind: str = "application/json") -> None:
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        GitHub.seen.append({"path": self.path, "authorization": self.headers.get("Authorization")})
        prefix = "/repos/owner/gotg/"
        if not self.path.startswith(prefix):
            self._reply(404, b"{}")
            return
        rest = self.path[len(prefix) :]
        if rest.startswith("commits/"):
            ref = rest[len("commits/") :].replace("%2F", "/")
            sha = GitHub.branches.get(ref, ref if ref in (REV, OLD) else None)
            if sha is None:
                self._reply(422, b'{"message":"No commit found"}')
                return
            body = {"sha": sha, "commit": {"committer": {"date": "2026-12-01T00:00:00Z"}}}
            self._reply(200, json.dumps(body).encode())
        elif rest.startswith("tarball/"):
            self._reply(200, TARBALL + rest.encode(), "application/x-gzip")
        elif rest == "contents/install.sh?ref=master":
            self._reply(200, b"#!/usr/bin/env bash\necho hi\n", "application/vnd.github.raw")
        else:
            self._reply(404, b"{}")


@pytest.fixture
def github():
    GitHub.seen = []
    routes_source._scripts.clear()
    with serve_stub(GitHub) as stub:
        yield stub.url


def config(github: str, **kw) -> Config:
    return Config(
        token="client-token",
        source_repo="owner/gotg",
        source_token="server-github-token",
        source_api_url=github,
        public_url="https://gotg.example",
        **kw,
    )


@pytest.fixture
def proxy(github, tmp_path):
    with serve(config(github, source_cache_dir=str(tmp_path / "source"))) as server:
        yield server.url


def basic(token: str) -> dict[str, str]:
    return {"Authorization": "Basic " + base64.b64encode(f"gotg:{token}".encode()).decode()}


def test_a_branch_is_its_commit_tarball_with_a_lockable_link(proxy):
    status, headers, body = send(f"{proxy}/source/master")
    assert status == 200
    assert body == TARBALL + f"tarball/{REV}".encode()
    stamp = commit_stamp({"commit": {"committer": {"date": "2026-12-01T00:00:00Z"}}})
    assert (
        headers["Link"] == f'<https://gotg.example/source/{REV}.tar.gz?rev={REV}&lastModified={stamp}>; rel="immutable"'
    )
    assert headers["ETag"] == f'"{REV}"'
    assert headers["Cache-Control"] == "private, no-cache"


def test_the_locked_url_answers_too_and_never_changes(proxy):
    status, headers, _ = send(f"{proxy}/source/{REV}.tar.gz?rev={REV}&lastModified=1")
    assert status == 200
    assert headers["Cache-Control"] == "private, max-age=31536000, immutable"


@pytest.mark.parametrize("method", ["GET", "HEAD"])
@pytest.mark.parametrize("ref", ["master", f"{REV}.tar.gz", REV])
@pytest.mark.parametrize("etag", [None, f'"{REV}"', f'"{OLD}"'])
def test_no_source_answer_lets_a_shared_cache_keep_it(proxy, method, ref, etag):
    status, headers, _ = send(f"{proxy}/source/{ref}", method=method, headers={"If-None-Match": etag} if etag else None)
    assert status in (200, 304)
    assert "public" not in headers["Cache-Control"]
    assert headers["Cache-Control"].startswith("private")


def test_nix_netrc_basic_auth_is_taken(proxy):
    status, _, _ = send(f"{proxy}/source/master", token=None, headers=basic("client-token"))
    assert status == 200


def test_no_token_reads_no_source(proxy):
    status, _, _ = send(f"{proxy}/source/master", token=None)
    assert status == 401
    assert not GitHub.seen


def test_the_wrong_basic_password_is_refused(proxy):
    status, _, _ = send(f"{proxy}/source/master", token=None, headers=basic("nope"))
    assert status == 401


def test_github_gets_the_servers_credential_never_the_clients(proxy):
    send(f"{proxy}/source/master")
    assert GitHub.seen
    assert {s["authorization"] for s in GitHub.seen} == {"Bearer server-github-token"}


def test_a_rev_is_fetched_from_github_once(proxy):
    send(f"{proxy}/source/master")
    send(f"{proxy}/source/master")
    assert [s["path"] for s in GitHub.seen].count(f"/repos/owner/gotg/tarball/{REV}") == 1


def test_an_unchanged_branch_is_a_304(proxy):
    status, headers, body = send(f"{proxy}/source/master", headers={"If-None-Match": f'"{REV}"'})
    assert (status, body) == (304, b"")
    assert 'rel="immutable"' in headers["Link"]


def test_head_names_the_commit_without_the_tarball(proxy):
    status, headers, _ = send(f"{proxy}/source/development", method="HEAD")
    assert status == 200
    assert OLD in headers["Link"]
    assert not any("tarball" in s["path"] for s in GitHub.seen)


def test_an_unknown_branch_is_a_404(proxy):
    status, _, _ = send(f"{proxy}/source/nope")
    assert status == 404


def test_a_write_is_refused(proxy):
    status, _, _ = send(f"{proxy}/source/master", method="PUT", body=b"x")
    assert status == 405


def test_without_a_repo_it_says_so(github):
    with serve(Config(token="client-token")) as server:
        status, _, _ = send(f"{server.url}/source/master")
    assert status == 503


def test_without_a_cache_the_scratch_tarball_is_removed(github, tmp_path, monkeypatch):
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    import tempfile

    monkeypatch.setattr(tempfile, "tempdir", str(tmp_path))
    with serve(config(github)) as server:
        status, _, body = send(f"{server.url}/source/master")
    assert status == 200 and body.startswith(TARBALL)
    assert not list(tmp_path.iterdir())


def test_install_sh_is_asked_of_github_once_a_minute(github, tmp_path):
    clock = [1000.0]
    with serve(config(github), monotonic=lambda: clock[0]) as server:
        for _ in range(5):
            assert send(f"{server.url}/install.sh", token=None)[0] == 200
        clock[0] += 61
        assert send(f"{server.url}/install.sh", token=None)[0] == 200
    asked = [s for s in GitHub.seen if "contents/install.sh" in s["path"]]
    assert len(asked) == 2


def test_install_sh_needs_no_token(proxy):
    status, headers, body = send(f"{proxy}/install.sh", token=None)
    assert status == 200
    assert body.startswith(b"#!/usr/bin/env bash")
    assert headers["Content-Type"].startswith("text/x-shellscript")


@pytest.mark.parametrize(
    ("rest", "ref"),
    [
        ("master", "master"),
        ("master.tar.gz", "master"),
        (f"{REV}.tar.gz?rev={REV}", REV),
        ("feat/x", "feat/x"),
        ("-x", None),
        ("a..b", None),
        ("", None),
        ("x/", "x"),
    ],
)
def test_source_ref(rest, ref):
    assert source_ref(rest) == ref


def test_immutable_url():
    assert immutable_url("https://h", REV, 5) == f"https://h/source/{REV}.tar.gz?rev={REV}&lastModified=5"
