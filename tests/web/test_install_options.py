"""Install GOTG: what each device is offered first, and the one install line."""

from __future__ import annotations

import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

from gotg.service import install_page

STATIC = Path(__file__).resolve().parents[2] / "src/gotg/service/static"
MODULE = STATIC / "js/installopts.js"

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

PIXEL = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36"
IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 Version/18.2 Mobile Safari/604.1"
IPAD = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.2 Safari/605.1.15"
DECK = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
WINDOWS = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
CHROMEBOOK = "Mozilla/5.0 (X11; CrOS x86_64 15000.0.0) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"


def call(expr: str):
    script = f"import * as m from {json.dumps(str(MODULE))}; console.log(JSON.stringify({expr}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


@pytest.mark.parametrize(
    ("ua", "touch", "kind"),
    [(PIXEL, 5, "phone"), (IPHONE, 5, "phone"), (IPAD, 5, "phone"), (IPAD, 0, "other"),
     (DECK, 10, "linux"), (WINDOWS, 0, "other"), (CHROMEBOOK, 0, "other")],
    ids=["android", "iphone", "ipad", "mac", "deck", "windows", "chromebook"],
)  # fmt: skip
def test_the_device_is_read_from_its_user_agent(ua, touch, kind):
    assert call(f"m.deviceKind({json.dumps(ua)}, {touch})") == kind


def test_a_phone_is_offered_the_app_first_and_linux_the_installer():
    assert call('m.sections("phone")') == ["app", "linux"]
    assert call('m.sections("linux")') == ["linux", "app"]


@pytest.mark.parametrize(
    ("standalone", "prompt", "ua", "way"),
    [(True, True, PIXEL, "installed"), (False, True, PIXEL, "prompt"), (False, False, IPHONE, "ios"),
     (False, False, PIXEL, "menu")],
)  # fmt: skip
def test_the_app_installs_the_way_this_browser_can(standalone, prompt, ua, way):
    args = json.dumps({"standalone": standalone, "canPrompt": prompt, "ua": ua})
    assert call(f"m.appWay({args})") == way


@pytest.mark.parametrize(("claim", "machine"), [("", ""), ("https://s/claim/c", ""), ("https://s/claim/c", "deck")])
def test_the_site_builds_the_install_pages_line(claim, machine):
    got = call(
        f"m.installLine({json.dumps(install_page.GITHUB_INSTALL_SH)}, {json.dumps(claim)}, {json.dumps(machine)})"
    )
    assert got == install_page.install_line(install_page.GITHUB_INSTALL_SH, claim, machine)


def test_the_site_and_the_invite_pages_share_one_function():
    def body(js: str) -> str:
        found = re.search(r"function installLine\([^)]*\) \{.*?\n\s*\}", js, re.S)
        assert found, js
        return re.sub(r"\s+", " ", found.group(0))

    assert body(MODULE.read_text()) == body(install_page.INSTALL_LINE_JS)
    assert call("m.GITHUB_INSTALL_SH") == install_page.GITHUB_INSTALL_SH
