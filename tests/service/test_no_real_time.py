"""A guard: tests decide nothing on the real clock, and the service reads time only through what it was given."""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# `eventually` and the bridge test wait on something outside the process.
SLEEP_ALLOWED = {"tests/service/harness.py", "tests/web/test_stream_play.py"}
# The long-poll deadline is a real wait on a Condition; tests synchronize on it instead.
CLOCK_ALLOWED = {"src/gotg/stream_requests.py"}

TEST_SMELLS = re.compile(r"\btime\.sleep\(|monkeypatch\.setattr\(\s*(time\b|[\"'][\w.]*\btime\.time)")
# A call, not a default argument (`clock=time.time`) or the staticmethod that binds one.
CLOCK_CALL = re.compile(r"\btime\.(time|monotonic)\(\)")


def _offenders(roots: list[str], pattern: re.Pattern[str], allowed: set[str]) -> list[str]:
    found = []
    for root in roots:
        for path in sorted((ROOT / root).rglob("*.py")):
            name = path.relative_to(ROOT).as_posix()
            if name in allowed or "/indexer/" in name:
                continue
            for number, line in enumerate(path.read_text().splitlines(), 1):
                if pattern.search(line):
                    found.append(f"{name}:{number}: {line.strip()}")
    return found


def test_no_test_sleeps_or_patches_the_clock():
    assert (
        _offenders(["tests/service", "tests/web"], TEST_SMELLS, SLEEP_ALLOWED | {__file__[len(str(ROOT)) + 1 :]}) == []
    )


def test_the_service_reads_time_only_through_an_injected_clock():
    assert _offenders(["src/gotg"], CLOCK_CALL, CLOCK_ALLOWED) == []
