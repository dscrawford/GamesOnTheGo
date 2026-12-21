"""GET /version and X-Gotg-Revision: which build a client is talking to."""

from __future__ import annotations

import json

from harness import serve

from gotg.contract import HANDLERS
from gotg.service.app import Config

REV = "0123456789abcdef0123456789abcdef01234567"


def test_version_is_answered_before_authentication_with_the_revision_and_handlers():
    with serve(Config(token="client-token"), revision=REV) as svc:
        status, headers, body = svc.call("GET", "/version", token=None)
    assert status == 200
    said = json.loads(body)
    assert said["revision"] == REV
    assert said["handlers"] == sorted(HANDLERS)
    assert said["version"]
    assert headers["X-Gotg-Revision"] == REV


def test_every_answer_names_the_revision_even_a_refusal():
    with serve(Config(token="client-token"), revision=REV) as svc:
        status, headers, _ = svc.call("GET", "/catalog", token=None)
    assert status == 401
    assert headers["X-Gotg-Revision"] == REV


def test_a_build_without_a_revision_says_unknown():
    with serve(Config(token="client-token")) as svc:
        assert json.loads(svc.call("GET", "/version", token=None)[2])["revision"] == "unknown"


def test_the_admin_listener_answers_version_too():
    with serve(Config(token="client-token", admin_token="admin-token"), listener="admin", revision=REV) as svc:
        assert svc.call("GET", "/version", token=None)[0] == 200


def test_the_cli_reads_the_revision_from_the_image(tmp_path, monkeypatch):
    from gotg.service import cli

    seen = {}

    def fake_make_server(host, port, config, **kwargs):
        seen.update(kwargs)
        raise SystemExit(0)

    monkeypatch.setattr(cli, "make_server", fake_make_server)
    monkeypatch.setenv("GOTG_PROXY_TOKEN", "t")
    monkeypatch.setenv("GOTG_REVISION", REV)
    monkeypatch.delenv("GOTG_ADMIN_PORT", raising=False)
    try:
        cli.main([])
    except SystemExit:
        pass
    assert seen["revision"] == REV
