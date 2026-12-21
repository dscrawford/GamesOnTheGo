"""The cases the web app depends on, against tests/web/mock_server.py: where it fails, the mock has drifted."""

from __future__ import annotations

import sys
from pathlib import Path

import pytest

sys.path[:0] = [str(Path(__file__).resolve().parent), str(Path(__file__).resolve().parents[1] / "web")]
import mock_server  # noqa: E402
import runner  # noqa: E402

# The mock signs in by cookie, one per user (dave is its ungranted one); a device is its user here.
SESSIONS = {"alice": "alice", "alice-pc": "alice", "bob": "bob", "carol": "dave", "admin": "admin"}
WEB = [c for c in runner.load() if c.get("web")]


def cookie(principal: str | None) -> dict[str, str]:
    return {"Cookie": f"gotg_session={SESSIONS[principal]}"} if principal else {}


@pytest.fixture
def mock():
    server = mock_server.serve()
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()
    server.server_close()


@pytest.mark.parametrize("case", WEB, ids=[f"{c['area']}:{c['name']}" for c in WEB])
def test_the_mock_answers_as_the_service_does(mock, case):
    runner.run_case(case, mock, cookie)


def test_the_web_app_has_cases_in_every_area_it_reads():
    assert {c["area"] for c in WEB} >= {"auth", "catalog", "saves", "hosts", "requests", "machines", "played"}
