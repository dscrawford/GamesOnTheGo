import os
import sys
from pathlib import Path

_src = Path(__file__).resolve().parent.parent / "src"
# The service and indexer package, then the UI, which is deliberately not part
# of it — src/gotg ships inside the internet-facing image and a UI wants a
# toolkit, so gotg_ui lives beside it rather than under it.
sys.path.insert(0, str(_src))
sys.path.insert(0, str(_src / "ui"))

# The service harness is a module of tests/service (see its docstring); these
# fixtures are here so tests/web and anything later share one clock.
sys.path.insert(0, str(Path(__file__).resolve().parent / "service"))

import harness  # noqa: E402
import pytest  # noqa: E402
from hypothesis import HealthCheck, settings  # noqa: E402
from hypothesis.database import DirectoryBasedExampleDatabase  # noqa: E402

# Failing cases `explore` finds are saved here and committed; the suite replays them (harness.replaying).
EXAMPLES = Path(__file__).resolve().parent / "hypothesis-examples"

# Loaded by name: the Nix sandbox sets no CI, so Hypothesis' own `ci` profile would not load there.
settings.register_profile(
    "gotg",
    derandomize=True,
    deadline=None,
    database=None,
    print_blob=True,
    max_examples=100,
    stateful_step_count=30,
    suppress_health_check=[HealthCheck.too_slow],
)
settings.register_profile(
    "explore",
    parent=settings.get_profile("gotg"),
    derandomize=False,
    database=DirectoryBasedExampleDatabase(EXAMPLES),
    max_examples=5000,
)
settings.load_profile(os.environ.get("HYPOTHESIS_PROFILE", "gotg"))


@pytest.fixture
def clock() -> harness.FakeClock:
    return harness.FakeClock()


@pytest.fixture
def ids() -> harness.SeededIds:
    return harness.SeededIds(0)


@pytest.fixture
def world(tmp_path):
    """`harness.world` under this test's own temp dir: every store, one fake clock, seeded ids, port 0."""
    with harness.world(tmp_path) as w:
        yield w


@pytest.hookimpl(wrapper=True)
def pytest_runtest_makereport(item, call):
    report = yield
    if report.failed:
        funcargs = getattr(item, "funcargs", {})
        seeds = [f.seed for f in (funcargs.get("ids"), getattr(funcargs.get("world"), "ids", None)) if f]
        if seeds:
            report.sections.append(("seeded ids", f"SeededIds seed: {seeds[0]}"))
    return report
