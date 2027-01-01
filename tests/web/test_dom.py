"""The SPA's behaviour in a real browser against the mock service (skipped without playwright)."""

from __future__ import annotations

import json
import os
from pathlib import Path

import pytest

playwright = pytest.importorskip("playwright.sync_api")
from mock_server import serve  # noqa: E402

GITHUB_INSTALL_SH = "https://raw.githubusercontent.com/dscrawford/GamesOnTheGo/master/install.sh"
GAME = "n64/usa.game_00"
MOD_ONLY = "xboxseries/world.grand_theft_auto_vi"


def _browsers_installed() -> bool:
    where = os.environ.get("PLAYWRIGHT_BROWSERS_PATH")
    return bool(where) and any(Path(where).glob("chromium*"))


pytestmark = pytest.mark.skipif(not _browsers_installed(), reason="no PLAYWRIGHT_BROWSERS_PATH with chromium")


@pytest.fixture(scope="module")
def browser():
    with playwright.sync_playwright() as p:
        b = p.chromium.launch()
        yield b
        b.close()


@pytest.fixture
def base():
    server = serve()
    yield f"http://127.0.0.1:{server.server_port}"
    server.shutdown()


@pytest.fixture
def page(browser, base):
    context = browser.new_context()
    context.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = context.new_page()
    page.set_default_timeout(10_000)
    yield page
    context.close()


class Gate:
    """Holds matching requests until released, so a test sees the page while it waits."""

    def __init__(self, page, pattern, answer=None):
        self.held = []
        self.answer = answer
        page.route(pattern, lambda route: self.held.append(route))

    def release(self):
        for route in self.held:
            route.fulfill(**self.answer()) if self.answer else route.continue_()


def plan(mode, **more):
    return {"status": 200, "content_type": "application/json", "body": json.dumps({"mode": mode, **more})}


def test_play_waits_for_the_service_then_offers_the_browser(page, base):
    gate = Gate(page, "**/play/plan/**", lambda: plan("browser"))
    page.goto(f"{base}/ui/#/game/{GAME}")
    playwright.expect(page.locator("#play-wait")).to_have_text("Checking how this plays…")
    playwright.expect(page.locator("#play")).to_have_count(0)
    gate.release()
    playwright.expect(page.locator("#play")).to_have_text("▶ Play in browser")
    playwright.expect(page.locator("#play-wait")).to_have_count(0)


def test_play_is_not_offered_when_the_service_says_nix(page, base):
    page.route("**/play/plan/**", lambda r: r.fulfill(**plan("nix", nix="nix run .#x", reason="no core")))
    page.goto(f"{base}/ui/#/game/{GAME}")
    playwright.expect(page.locator("#no-play")).to_have_text("no core")
    playwright.expect(page.locator("#play")).to_have_count(0)


def test_play_offers_a_retry_that_asks_again(page, base):
    answers = iter([{"status": 500, "content_type": "application/json", "body": '{"error":"boom"}'}, plan("browser")])
    asked = []
    page.route("**/play/plan/**", lambda r: (asked.append(r.request.url), r.fulfill(**next(answers))))
    page.goto(f"{base}/ui/#/game/{GAME}")
    playwright.expect(page.locator("#play-retry")).to_be_visible()
    playwright.expect(page.locator("#play")).to_have_count(0)
    page.locator("#play-retry").click()
    playwright.expect(page.locator("#play")).to_be_visible()
    assert len(asked) == 2


def test_the_stream_chooser_spins_while_it_asks_the_machines(page, base):
    page.goto(f"{base}/ui/#/game/{GAME}")
    page.locator("#stream").wait_for()
    gate = Gate(page, "**/stream/hosts?*")
    page.locator("#stream").click()
    asking = page.locator("#asking-machines")
    playwright.expect(asking).to_have_text("Asking your machines…")
    playwright.expect(asking.locator(".spinner")).to_be_visible()
    gate.release()
    playwright.expect(page.locator("#chooser li[data-host]")).to_have_count(6)
    playwright.expect(asking).to_have_count(0)


def test_install_posts_the_chosen_build(page, base):
    posted = []
    page.on("request", lambda r: r.method == "POST" and "/stream/requests" in r.url and posted.append(r.post_data_json))
    page.goto(f"{base}/ui/#/game/{MOD_ONLY}")
    button = page.locator(".installs [data-host=desk] button")
    playwright.expect(button).to_have_text("+ Install vodka on desk")
    button.click()
    playwright.expect(page.locator(".installs [data-host=desk] .install-progress")).to_be_visible()
    assert posted == [
        {"host": "desk", "game": MOD_ONLY, "client": "browser", "install": True, "variant": "vodka"},
    ]


def test_under_a_path_prefix_every_request_stays_under_it(page, base):
    # A reverse proxy serves the UI at /c/abc/gotg/; the page must not ask the bare origin for anything.
    prefix = "/c/abc/gotg"
    strays = []

    def proxy(route):
        url = route.request.url
        if url.startswith(base + prefix + "/"):
            route.continue_(url=base + url[len(base + prefix) :])
        else:
            strays.append(url)
            route.abort()

    page.route(f"{base}/**", proxy)
    page.goto(f"{base}{prefix}/ui/#/game/{GAME}")
    playwright.expect(page.locator(".detail img")).to_be_visible()
    page.locator("#stream").click()
    playwright.expect(page.locator("#chooser li[data-host]")).to_have_count(6)
    page.goto(f"{base}{prefix}/ui/")
    playwright.expect(page.locator(".tile img").first).to_be_visible()
    assert strays == []


def test_a_signed_in_person_copies_a_line_that_signs_the_machine_in(page, base):
    page.goto(f"{base}/ui/#/install")
    playwright.expect(page.locator("#install-gotg")).to_have_class("chip install active")
    line = "curl --proto '=https' --tlsv1.2 -fsSL " + GITHUB_INSTALL_SH + " | bash -s -- --claim "
    # Nothing is minted until Copy: the box shows where the sign-in will go.
    playwright.expect(page.locator("#install-command")).to_have_value(line + f"{base}/claim/… --machine deck")
    playwright.expect(page.locator("#install-here")).to_have_count(0)
    page.locator("#install-machine").fill("bedroom-pc")
    page.locator("#install-copy").click()
    playwright.expect(page.locator("#install-command")).to_have_value(
        line + "http://mock/claim/gotgi_MOCKINSTALL --machine bedroom-pc"
    )
    playwright.expect(page.locator("#install-here")).to_have_attribute("href", "http://mock/install#gotgi_MOCKINSTALL")
    playwright.expect(page.locator("#install-note")).to_contain_text("admin-bedroom-pc")
    page.locator("#install-machine").fill("Not OK")
    playwright.expect(page.locator("#install-copy")).to_be_disabled()


def test_nobody_signed_in_sees_install_gotg_but_not_admin(browser, base):
    context = browser.new_context()
    page = context.new_page()
    page.goto(f"{base}/ui/")
    playwright.expect(page.locator("#login")).to_be_visible()
    playwright.expect(page.locator('nav a[data-nav="admin"]')).to_be_hidden()
    page.locator("#install-gotg").click()
    playwright.expect(page.locator("#install-command")).to_have_value(
        "curl --proto '=https' --tlsv1.2 -fsSL " + GITHUB_INSTALL_SH + " | bash"
    )
    playwright.expect(page.locator("#install-copy")).to_have_count(0)
    playwright.expect(page.locator("#install-signin")).to_be_visible()
    context.close()


@pytest.mark.parametrize("app", [False, True])
def test_the_installed_app_offers_neither_install_nor_a_steam_controller(page, base, app):
    if app:
        # Chromium cannot emulate display-mode, so the page's one question about it is answered here.
        page.add_init_script(
            "const mm = matchMedia.bind(window);"
            "window.matchMedia = (q) => q === '(display-mode: standalone)'"
            " ? Object.assign(new EventTarget(), { matches: true, media: q }) : mm(q);"
        )
    page.goto(f"{base}/ui/")
    playwright.expect(page.locator(".tile").first).to_be_visible()
    assert page.evaluate("matchMedia('(display-mode: standalone)').matches") is app
    # Headless Chromium has WebHID, so the tab offers the Steam Controller as a desktop Chrome does.
    for chip in ("#install-gotg", "#steam-connect"):
        shown = playwright.expect(page.locator(chip))
        shown.to_be_hidden() if app else shown.to_be_visible()


@pytest.mark.parametrize(
    ("agent", "first"),
    [
        (
            "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36",
            "install-app-section",
        ),
        ("Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36", "install-linux"),
    ],
    ids=["phone", "linux"],
)
def test_install_gotg_leads_with_what_this_device_wants(browser, base, agent, first):
    context = browser.new_context(user_agent=agent)
    context.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = context.new_page()
    page.goto(f"{base}/ui/#/install")
    playwright.expect(page.locator("#view section").first).to_have_attribute("id", first)
    playwright.expect(page.locator("#view section")).to_have_count(2)
    context.close()


def test_download_follows_the_mods_choice(page, base):
    page.goto(f"{base}/ui/#/game/{MOD_ONLY}")
    download, note = page.locator("#download"), page.locator("#download-note")
    # vodka, the default, has no Windows runtime: the game alone, and the button says so.
    playwright.expect(page.locator("#mod")).to_have_value("vodka")
    playwright.expect(download).to_contain_text("⬇ Download (194.6 GiB, 130 files as .zip, no resume)")
    playwright.expect(note).to_have_text("vodka adds nothing on Windows: this is the game alone")

    page.select_option("#mod", "darner")
    playwright.expect(download).to_contain_text("⬇ Grand Theft Auto VI + Darner for Windows, 194.7 GiB")
    playwright.expect(note).to_have_text("130 game files with Start Darner.cmd and darner.exe, as one .zip")
    with page.expect_download() as zipped:
        download.click()
    assert zipped.value.url == f"{base}/games/{MOD_ONLY}?variant=darner"
    assert zipped.value.suggested_filename == "world.grand_theft_auto_vi.darner.zip"

    page.select_option("#mod", "larp")
    playwright.expect(download).to_contain_text("⬇ Download (194.6 GiB, 130 files as .zip, no resume)")
    with page.expect_download() as zipped:
        download.click()
    assert zipped.value.url == f"{base}/games/{MOD_ONLY}"


def test_a_game_without_mods_keeps_its_plain_download(page, base):
    page.goto(f"{base}/ui/#/game/{GAME}")
    playwright.expect(page.locator("h1")).to_be_visible()
    playwright.expect(page.locator("#download-note")).to_have_count(0)


def test_every_file_is_a_link_and_darner_adds_its_runtime_files(page, base):
    page.goto(f"{base}/ui/#/game/{MOD_ONLY}")
    playwright.expect(page.locator("#mod")).to_have_value("vodka")
    page.locator("details.files summary").click()
    files, extra = page.locator("details.files a.file"), page.locator("details.files a.runtime-file")
    playwright.expect(files).to_have_count(130)
    playwright.expect(extra).to_have_count(0)
    with page.expect_download() as one:
        files.first.click()
    assert one.value.url == f"{base}/games/{MOD_ONLY}/game/levels.rpf"
    assert one.value.suggested_filename == "levels.rpf"

    page.select_option("#mod", "darner")
    playwright.expect(extra).to_have_text(["Start Darner.cmd", "darner.exe"])
    playwright.expect(page.locator("details.files tr.runtime td:nth-child(2)")).to_have_text(["458 B", "39.4 MiB"])
    playwright.expect(page.locator("details.files summary")).to_have_text(
        "Files (130 · 194.6 GiB) + Darner for Windows"
    )
    with page.expect_download() as exe:
        extra.last.click()
    assert exe.value.url == f"{base}/games/{MOD_ONLY}/darner.exe?runtime=darner"
    assert exe.value.suggested_filename == "darner.exe"
    with page.expect_download() as script:
        extra.first.click()
    assert script.value.url == f"{base}/games/{MOD_ONLY}/Start%20Darner.cmd?runtime=darner"

    page.select_option("#mod", "larp")
    playwright.expect(extra).to_have_count(0)
    playwright.expect(files).to_have_count(130)


def test_with_darner_picked_the_download_script_carries_its_runtime(page, base):
    page.goto(f"{base}/ui/#/game/{MOD_ONLY}")
    row = page.locator("#download-script")
    playwright.expect(page.locator("#mod")).to_have_value("vodka")
    playwright.expect(row.locator("span")).to_have_text("⬇ Download with a script: ")
    with page.expect_download() as plain:
        row.locator("button[data-shell=sh]").click()
    assert plain.value.suggested_filename == "gotg-download-world.grand_theft_auto_vi.sh"

    page.select_option("#mod", "darner")
    playwright.expect(row.locator("span")).to_have_text("⬇ Download with a script (+ Darner for Windows): ")
    playwright.expect(row.locator(".script-hint")).to_contain_text("with Start Darner.cmd and darner.exe for Darner")
    with page.expect_download() as modded:
        row.locator("button[data-shell=ps1]").click()
    assert modded.value.suggested_filename == "gotg-download-world.grand_theft_auto_vi.darner.ps1"
    assert open(modded.value.path()).read() == "# xboxseries/world.grand_theft_auto_vi.darner (ps1)\n"
    playwright.expect(row.locator("code")).to_have_text(
        "powershell -ExecutionPolicy Bypass -File gotg-download-world.grand_theft_auto_vi.darner.ps1"
    )

    # larp brings nothing to Windows: the script is the game alone again.
    page.select_option("#mod", "larp")
    with page.expect_download() as plain:
        row.locator("button[data-shell=sh]").click()
    assert plain.value.suggested_filename == "gotg-download-world.grand_theft_auto_vi.sh"
