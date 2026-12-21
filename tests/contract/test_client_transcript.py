"""Every route the bash client calls (tests/client/contract.bats' transcript) has a contract case."""

from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import record_proxy  # noqa: E402
import runner  # noqa: E402

TRANSCRIPTS = Path(__file__).resolve().parent / "transcripts"


def routes(entries) -> set[tuple[str, str]]:
    return {(e["method"], e["path"]) for e in entries}


def covered() -> set[tuple[str, str]]:
    return {
        (s["request"]["method"], record_proxy.template(s["request"]["path"].split("?")[0]))
        for case in runner.load()
        for s in case["steps"]
    }


def test_every_route_the_client_calls_has_a_case():
    for transcript in sorted(TRANSCRIPTS.glob("client*.json")):
        missing = routes(json.loads(transcript.read_text())) - covered()
        assert not missing, f"{transcript.name}: no contract case for {sorted(missing)}"


def test_the_template_names_ids_and_hashes_not_values():
    assert record_proxy.template("/saves/env-n64/gen/3") == "/saves/{attr}/gen/{n}"
    assert record_proxy.template("/stream/requests/0123456789abcdef") == "/stream/requests/{id}"
    assert record_proxy.template("/played/n64/usa.zelda") == "/played/{platform}/{id}"
    assert record_proxy.template("/machines/me") == "/machines/me"
