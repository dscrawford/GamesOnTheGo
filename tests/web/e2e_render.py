"""Headless-browser check of the SPA against the mock server (not collected by pytest: needs playwright).

PLAYWRIGHT_BROWSERS_PATH=<browsers> PYTHONPATH=src:tests/web python tests/web/e2e_render.py [outdir]
"""

from __future__ import annotations

import sys
from pathlib import Path

from mock_server import serve
from playwright.sync_api import expect, sync_playwright

out = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/webui-shots")

# One standard-mapping pad the page sees only once it is "revealed", as Chrome
# shows a page a pad only after a button on it is pressed.
FAKE_PAD = """(() => {
  const pad = { index: 0, id: "fake pad", mapping: "standard", connected: true, axes: [0, 0, 0, 0],
    buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0, touched: false })) };
  let on = false;
  navigator.getGamepads = () => [on ? pad : null, null, null, null];
  window.padButton = (i, down) => { pad.buttons[i] = { pressed: down, value: down ? 1 : 0, touched: down }; };
  window.padReveal = () => {
    pad.buttons[0] = { pressed: true, value: 1, touched: true };
    on = true;
    dispatchEvent(Object.assign(new Event("gamepadconnected"), { gamepad: pad }));
  };
})();"""
A, B, LB, RB, LT, RT, UP, DOWN, LEFT, RIGHT = 0, 1, 4, 5, 6, 7, 12, 13, 14, 15


def tap(page, button):
    page.evaluate(f"padButton({button}, true)")
    page.wait_for_timeout(60)
    page.evaluate(f"padButton({button}, false)")
    page.wait_for_timeout(60)


def reveal(page):
    page.evaluate("padReveal()")
    page.wait_for_timeout(60)
    page.evaluate(f"padButton({A}, false)")
    page.wait_for_timeout(60)


def walk_to(page, button, selector, limit=12):
    """Taps `button` until `selector` has the focus."""
    for _ in range(limit):
        if page.evaluate(f"document.activeElement.matches({selector!r})"):
            return
        tap(page, button)
    raise AssertionError(f"never reached {selector}")


out.mkdir(parents=True, exist_ok=True)
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
errors: list[str] = []

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1100, "height": 800})
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.on(
        "console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(m.text)
    )

    page.goto(f"{base}/ui/")
    expect(page.locator("#login")).to_be_visible()  # 401 -> sign-in prompt
    page.screenshot(path=out / "0-signin.png")

    covers = []
    page.on("request", lambda r: "/art/" in r.url and covers.append(r.url))
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    expect(page.locator("#count")).to_have_text("64 games")
    expect(page.locator(".tile")).to_have_count(48)  # one page
    expect(page.locator('nav a[data-nav="admin"]')).to_be_visible()
    expect(page.locator(".tile img").first).to_be_visible()  # art loaded
    # Covers only for tiles on (or near) the screen, not the whole page of 48.
    assert 0 < len(covers) < 48, len(covers)
    page.screenshot(path=out / "1-browse.png")

    page.select_option("select[name=region]", "eur")  # eur + world
    expect(page.locator("#count")).to_have_text("3 games")
    page.select_option("select[name=region]", "")
    page.select_option("select[name=platform]", "snes")
    expect(page.locator("#count")).to_have_text("1 game")
    page.select_option("select[name=platform]", "")
    page.fill("input[aria-label=search]", "tetris")
    expect(page.locator("#count")).to_have_text("1 game")

    page.locator(".tile").first.click()
    expect(page.locator("h1")).to_have_text("Tetris")
    # No Windows zip pushed: how to push one.
    expect(page.locator("#no-windows")).to_contain_text("gotg port push --windows world.tetris")
    page.screenshot(path=out / "2-detail.png")

    # One tile for a game in three releases, found by any of their titles; its page offers the others.
    page.goto(f"{base}/ui/")
    page.fill("input[aria-label=search]", "densetsu")
    expect(page.locator("#count")).to_have_text("1 game")
    page.locator(".tile").first.click()
    expect(page.locator("h1")).to_have_text("Zelda")
    expect(page.locator("#release option")).to_have_text(
        ["USA · native", "Europe (En,Fr,De) — Zelda (EUR)", "Japan — Zelda No Densetsu"]
    )
    page.screenshot(path=out / "2-release.png")
    page.select_option("#release", "jpn.zelda_no_densetsu")
    expect(page.locator("h1")).to_have_text("Zelda No Densetsu")
    expect(page.locator("#release")).to_have_value("jpn.zelda_no_densetsu")

    # A game of many files: one Download for all of it, the files folded away.
    page.goto(f"{base}/ui/#/game/xboxseries/world.grand_theft_auto_vi")
    expect(page.locator("#download")).to_have_count(1)
    expect(page.locator("#download")).to_contain_text("130 files as .zip")
    expect(page.locator("details.files table")).not_to_be_visible()
    page.locator("details.files summary").click()
    expect(page.locator("details.files tr")).to_have_count(131)
    expect(page.locator("details.files button")).to_have_count(0)
    with page.expect_download() as zipped:
        page.locator("#download").click()
    assert zipped.value.url == f"{base}/games/xboxseries/world.grand_theft_auto_vi"
    assert zipped.value.suggested_filename == "world.grand_theft_auto_vi.zip"
    # And a script that fetches it file by file, resuming: one per shell, made on click.
    expect(page.locator("#download-script button")).to_have_text(["Linux / macOS / Deck", "Windows"])
    with page.expect_download() as script:
        page.locator("#download-script button[data-shell=sh]").click()
    assert script.value.suggested_filename == "gotg-download-world.grand_theft_auto_vi.sh"
    assert open(script.value.path()).read() == "# xboxseries/world.grand_theft_auto_vi (sh)\n"
    expect(page.locator("#download-script code")).to_have_text("sh gotg-download-world.grand_theft_auto_vi.sh")
    page.locator("#download-script").screenshot(path=out / "2b-download-script.png")
    page.screenshot(path=out / "2a-many-files.png")
    # Its plain build does not run: it starts on its declared default, and desk, with only the plain build, installs it.
    expect(page.locator("#mod option")).to_have_text(["darner", "larp", "vodka"])
    expect(page.locator("#mod")).to_have_value("vodka")
    expect(page.locator(".installs [data-host=desk] button")).to_have_text("+ Install vodka on desk")
    page.locator("#stream").click()
    expect(page.locator("#chooser strong")).to_have_text("Stream Grand Theft Auto VI (vodka) from…")
    expect(page.locator("#chooser li[data-host=desk]")).to_have_attribute("data-state", "install")
    page.screenshot(path=out / "2c-mod-only.png")

    page.goto(f"{base}/ui/#/game/n64/usa.game_00")
    expect(page.locator(".detail img")).to_be_visible()
    # One file downloads as itself.
    expect(page.locator("#download")).to_have_text("⬇ Download (8.0 MiB)")
    expect(page.locator("#download-script")).to_have_count(0)  # one small file: the link resumes on its own
    # The flake's builds of it: a Download for the pushed one, the push command for the other.
    expect(page.locator("tr.port")).to_have_count(2)
    expect(page.locator("tr[data-output='n64.usa.game_00'] a.button")).to_have_attribute(
        "href", "/ports/n64.usa.game_00/file"
    )
    expect(page.locator("tr[data-output='n64.usa.game_00.emulate']")).to_contain_text(
        "gotg port push usa.game_00 emulate"
    )
    # Its pushed Windows zip: a Download with its size and date.
    windows = page.locator(".windows-build[data-output='n64.usa.game_00'] a.button")
    expect(windows).to_have_attribute("href", "/ports/n64.usa.game_00/win/file")
    expect(windows).to_contain_text("Download for Windows · 65 MiB")
    page.screenshot(path=out / "2b-ports.png")
    page.get_by_text("Saves for this game").click()
    expect(page.locator("[data-attr=env-n64-usa_game_00] tr[data-gen]")).to_have_count(2)
    page.screenshot(path=out / "3-saves.png")

    # Conflict: the page holds the head it listed; move the mock's head from under it first.
    page.set_input_files(
        "[data-attr=env-n64-usa_game_00] input[type=file]",
        {"name": "b.tar.zst", "mimeType": "application/zstd", "buffer": b"zz"},
    )
    page.evaluate(
        """fetch('/saves/env-n64-usa_game_00/meta').then((r) => r.json()).then((head) =>
             fetch('/saves/env-n64-usa_game_00',
                   {method: 'PUT', body: 'other', headers: {'X-Gotg-Parent': head.hash}}))"""
    )
    page.get_by_text("Upload as new head").first.click()
    expect(page.get_by_role("alert")).to_contain_text("Conflict")
    page.screenshot(path=out / "4-conflict.png")
    page.get_by_text("Overwrite with mine").click()
    expect(page.locator("[data-attr=env-n64-usa_game_00] tr[data-gen]")).to_have_count(4)

    page.goto(f"{base}/ui/#/admin")
    expect(page.locator("#tokens tr")).to_have_count(3)
    expect(page.locator("#users tr")).to_have_count(3)
    page.fill("input[name=name]", "newbie")
    page.get_by_text("Mint invite").click()
    expect(page.locator("#code")).to_have_text("gotgi_MOCKCODE")
    expect(page.locator("#install-link")).to_have_text("http://mock/install#gotgi_MOCKCODE")
    page.once("dialog", lambda d: d.accept())
    page.get_by_role("button", name="Revoke").click()
    expect(page.locator("#tokens .bad")).to_have_count(2)
    page.screenshot(path=out / "5-admin.png")

    # Stream: admin's own hosts, then the cluster's; bob's laptop is nobody else's.
    page.goto(f"{base}/ui/#/stream")
    expect(page.locator("#mine tr[data-host]")).to_have_count(6)
    expect(page.locator("#shared tr[data-host]")).to_have_count(1)
    expect(page.locator("[data-host=bobs-laptop]")).to_have_count(0)
    expect(page.locator("[data-host=desk] a.moonlight")).to_have_attribute("href", "moonlight://192.168.0.20")
    expect(page.locator("[data-host=htpc] a.moonlight")).to_have_attribute("href", "moonlight://[fd00::20]:48010")
    expect(page.locator("[data-host=node2] a.browser")).to_have_attribute("href", "/stream/play/node2")
    page.screenshot(path=out / "6-stream.png")

    # One Stream action on a game; the chooser lists every machine, greyed with its reason.
    page.goto(f"{base}/ui/#/game/n64/usa.game_00")
    page.locator("#stream").click()
    expect(page.locator("#chooser li[data-host]")).to_have_count(6)
    expect(page.locator("#chooser li[data-host=desk] a.machine")).to_have_attribute(
        "href", "/stream/play/desk?game=n64%2Fusa.game_00"
    )
    expect(page.locator("#chooser li[data-state=busy] button.machine")).to_be_disabled()
    expect(page.locator("#chooser li[data-host=cluster] a.machine")).to_have_attribute(
        "href", "/stream/play/cluster?game=n64%2Fusa.game_00&builds=1"
    )
    expect(page.locator("#chooser li[data-host=htpc] a")).to_have_attribute("href", "/stream/play/htpc")
    page.screenshot(path=out / "7-stream-chooser.png")

    # A machine without the game: choosing it asks it to install (#118), then the row turns ready.
    page.goto(f"{base}/ui/#/game/n64/usa.game_04")
    page.locator("#stream").click()
    desk = page.locator("#chooser li[data-host=desk]")
    expect(desk).to_have_attribute("data-state", "install")
    expect(desk.locator("button.machine")).to_be_enabled()
    expect(page.locator("#chooser li[data-host=cluster]")).to_have_attribute("data-state", "install")
    page.screenshot(path=out / "12-chooser-installs-first.png")
    desk.locator("button.machine").click()
    said = "desk: installing USA Game 04 · downloading 45%"
    expect(desk.locator(".install-progress")).to_contain_text(said, timeout=15000)
    expect(desk.locator(".install-progress")).to_have_attribute("data-state", "installing")
    # One run: the menu's row for the same host follows it and is not offered twice.
    expect(page.locator(".installs [data-host=desk] button")).to_be_disabled()
    page.screenshot(path=out / "13-chooser-installing.png")
    expect(desk).to_have_attribute("data-state", "ready", timeout=15000)
    expect(desk.locator("a.machine")).to_have_attribute("href", "/stream/play/desk?game=n64%2Fusa.game_04")
    expect(desk.locator(".install-progress")).to_have_text("USA Game 04 is ready on desk")
    page.screenshot(path=out / "14-chooser-ready.png")

    # Install on <host> from the game's menu, for later play at the desk.
    page.goto(f"{base}/ui/#/game/n64/usa.game_02")
    rows = page.locator(".installs > div")
    expect(rows).to_have_count(4)
    expect(page.locator(".installs [data-host=desk] button")).to_have_text("+ Install on desk")
    expect(page.locator(".installs [data-host=cluster]")).to_have_count(0)
    page.screenshot(path=out / "15-detail-install-on.png")
    page.locator(".installs [data-host=desk] button").click()
    expect(page.locator(".installs [data-host=desk] .install-progress")).to_contain_text("desk: asking to install")
    expect(page.locator(".installs [data-host=desk] button")).to_be_disabled()
    installing = page.locator(".installs [data-host=desk] .install-progress")
    expect(installing).to_contain_text("building the emulator", timeout=15000)
    page.screenshot(path=out / "16-detail-installing.png")
    expect(page.locator(".installs [data-host=desk] .install-progress")).to_have_text(
        "USA Game 02 is ready on desk", timeout=15000
    )
    expect(page.locator(".installs [data-host=desk] button")).to_have_count(0)
    page.locator("#stream").click()
    expect(page.locator("#chooser li[data-host=desk]")).to_have_attribute("data-state", "ready")
    page.screenshot(path=out / "17-detail-ready-then-stream.png")

    # The host refuses: the installer's last line is the reason, and Install on stays to try again.
    page.goto(f"{base}/ui/#/game/n64/usa.game_03")
    page.locator(".installs [data-host=desk] button").click()
    expect(page.locator(".installs [data-host=desk] .install-progress")).to_have_text(
        "desk did not install USA Game 03: error: no space left on device", timeout=15000
    )
    expect(page.locator(".installs [data-host=desk] button")).to_be_enabled()
    page.screenshot(path=out / "18-detail-refused.png")

    # Mods: in the game's menu names one build for Stream and Install on alike.
    page.goto(f"{base}/ui/#/game/n64/usa.game_00")
    expect(page.locator(".installs > div")).to_have_count(0)
    page.locator("#mod").select_option("emulate")
    expect(page.locator(".installs [data-host=attic] button")).to_have_text("+ Install emulate on attic")
    expect(page.locator(".installs [data-host=desk]")).to_have_count(0)
    page.locator("#stream").click()
    expect(page.locator("#chooser strong")).to_have_text("Stream USA Game 00 (emulate) from…")
    expect(page.locator("#chooser li[data-host=desk] a.machine")).to_have_attribute(
        "href", "/stream/play/desk?game=n64%2Fusa.game_00&variant=emulate"
    )
    page.screenshot(path=out / "19-detail-mods.png")
    # attic's bridge is unreachable, so it cannot stream, but its inbox still takes the install.
    page.locator(".installs [data-host=attic] button").click()
    attic = page.locator(".installs [data-host=attic] .install-progress")
    expect(attic).to_contain_text("attic: asking to install USA Game 00")
    expect(attic).to_have_text("USA Game 00 is ready on attic", timeout=15000)
    expect(page.locator(".installs [data-host=attic] button")).to_have_count(0)
    page.locator("#mod").select_option("")
    expect(page.locator("#chooser strong")).to_have_text("Stream USA Game 00 from…")
    expect(page.locator(".installs > div")).to_have_count(0)
    page.screenshot(path=out / "20-detail-mods-installed.png")

    # A pad all the way from the library to a stream: game -> Stream -> machine -> Play.
    pad = browser.new_page(viewport={"width": 1100, "height": 800})
    pad.add_init_script(FAKE_PAD)
    pad.on("pageerror", lambda e: errors.append(str(e)))
    pad.goto(f"{base}/auth/login?as=admin&next=/ui/")
    expect(pad.locator(".tile").first).to_be_visible()
    expect(pad.locator("#pad-chip")).to_be_hidden()
    reveal(pad)
    expect(pad.locator("#pad-chip")).to_be_visible()
    # The press that revealed the pad focused the library and opened nothing.
    expect(pad.locator(".tile").first).to_be_focused()
    expect(pad.locator("h1")).to_have_text("Games")
    tap(pad, RIGHT)
    expect(pad.locator(".tile").nth(1)).to_be_focused()
    row = "(t, _, all) => t.offsetTop === all[0].offsetTop"
    cols = pad.evaluate(f"[...document.querySelectorAll('.tile')].filter({row}).length")
    tap(pad, DOWN)
    expect(pad.locator(".tile").nth(1 + cols)).to_be_focused()
    pad.screenshot(path=out / "9-pad-browse.png")
    tap(pad, RT)
    expect(pad.locator(".pager")).to_contain_text("Page 2 of 2")
    tap(pad, LT)
    expect(pad.locator(".pager")).to_contain_text("Page 1 of 2")
    tap(pad, RB)
    expect(pad.locator("h1")).to_have_text("Saves")
    tap(pad, LB)
    expect(pad.locator("h1")).to_have_text("Games")
    expect(pad.locator(".tile").first).to_be_focused()
    tap(pad, A)
    expect(pad.locator(".detail h1")).to_be_visible()
    tap(pad, B)
    expect(pad.locator("h1")).to_have_text("Games")

    pad.goto(f"{base}/ui/#/game/n64/usa.game_00")
    expect(pad.locator("#stream")).to_be_visible()
    walk_to(pad, DOWN, "#stream")
    tap(pad, A)
    expect(pad.locator("#chooser li[data-host]")).to_have_count(6)
    tap(pad, B)
    expect(pad.locator("#chooser")).to_have_count(0)
    expect(pad.locator("#stream")).to_be_focused()
    tap(pad, A)
    expect(pad.locator("#chooser li[data-host]")).to_have_count(6)
    walk_to(pad, DOWN, "#chooser [data-host=desk] a.machine")
    pad.screenshot(path=out / "10-pad-chooser.png")
    tap(pad, A)
    pad.wait_for_url("**/stream/play/desk?game=*")
    reveal(pad)
    expect(pad.locator("#go")).to_be_focused()
    pad.screenshot(path=out / "11-pad-play.png")
    tap(pad, B)
    pad.wait_for_url("**/ui/#/game/n64/usa.game_00")
    expect(pad.locator(".detail h1")).to_be_visible()
    pad.go_back()
    reveal(pad)
    expect(pad.locator("#go")).to_be_focused()
    tap(pad, A)
    # The mock has no bridge: Play asked the host for the game, and the refusal came back.
    expect(pad.locator("#status")).to_contain_text("the mock")
    pad.close()

    # A phone with a pad: mid-stream the bar takes no key, hides, and a tap brings it back.
    phone = browser.new_page(viewport={"width": 844, "height": 390}, has_touch=True, is_mobile=True)
    phone.add_init_script(FAKE_PAD)
    phone.on("pageerror", lambda e: errors.append(str(e)))
    phone.goto(f"{base}/auth/login?as=admin&next=/ui/")
    # The bridge's answer never comes, so the stream stays started ("Connecting…").
    phone.route("**/stream/play/laptop/webrtc", lambda route: None)
    phone.goto(f"{base}/stream/play/laptop")
    expect(phone.locator("#go")).to_be_enabled()
    reveal(phone)
    expect(phone.locator("#go")).to_be_focused()
    phone.screenshot(path=out / "21-phone-play.png")
    phone.locator("#go").tap()
    expect(phone.locator("#status")).to_have_text("Connecting…")
    expect(phone.locator("#full")).to_have_text("Exit fullscreen")
    expect(phone.locator("#bar")).not_to_have_class("away")
    assert phone.evaluate("document.activeElement === document.body")
    expect(phone.locator("#full")).to_have_attribute("tabindex", "-1")
    phone.screenshot(path=out / "22-phone-streaming.png")
    phone.evaluate(
        "() => { window.fullClicks = 0; document.getElementById('full').onclick = () => window.fullClicks++; }"
    )
    phone.locator("#full").focus()
    for key in ["ArrowLeft", "Enter", " "]:
        phone.keyboard.press(key)
    tap(phone, A)
    tap(phone, RIGHT)
    assert phone.evaluate("window.fullClicks") == 0
    expect(phone.locator("#status")).to_have_text("Connecting…")
    expect(phone.locator("#bar")).to_have_class("away", timeout=5000)
    phone.screenshot(path=out / "23-phone-bar-away.png")
    phone.locator("#screen").tap()
    expect(phone.locator("#bar")).not_to_have_class("away")
    phone.evaluate("document.getElementById('full').onclick = null")
    phone.locator("#full").tap()
    expect(phone.locator("#full")).to_have_text("Fullscreen")
    phone.close()

    # A phone with no pad: mid-stream the on-screen controller is the player's pad.
    touch = browser.new_page(viewport={"width": 844, "height": 390}, has_touch=True, is_mobile=True)
    touch.add_init_script(FAKE_PAD)
    touch.on("pageerror", lambda e: errors.append(str(e)))
    touch.goto(f"{base}/auth/login?as=admin&next=/ui/")
    touch.route("**/stream/play/laptop/webrtc", lambda route: None)
    touch.goto(f"{base}/stream/play/laptop")
    expect(touch.locator("#go")).to_be_enabled()
    expect(touch.locator("#touchpad")).to_be_hidden()
    touch.locator("#go").tap()
    expect(touch.locator("#status")).to_have_text("Connecting…")
    expect(touch.locator("#touchpad")).to_be_visible()
    expect(touch.locator("#pads")).to_have_text("Touch controls")
    for control in ["stick", "dpad", "a", "b", "x", "y", "lb", "rb", "lt", "rt", "back", "start"]:
        expect(touch.locator(f"#touchpad [data-control={control}]")).to_be_visible()

    def centre(selector):
        box = touch.locator(selector).bounding_box()
        return box["x"] + box["width"] / 2, box["y"] + box["height"] / 2, box["width"] / 2

    # Two thumbs at once: the stick pushed up and right, A held; then the D-pad's down-left.
    cdp = touch.context.new_cdp_session(touch)
    sx, sy, sr = centre("#touchpad .stick")
    ax, ay, _ = centre("#touchpad .a")
    points = [{"x": sx, "y": sy, "id": 1}, {"x": ax, "y": ay, "id": 2}]
    cdp.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": points})
    points[0] = {"x": sx + sr * 2, "y": sy - sr * 2, "id": 1}
    cdp.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": points})
    expect(touch.locator("#touchpad .a")).to_have_class("button a on")
    knob = touch.locator("#touchpad .knob").evaluate("k => k.style.transform")
    assert knob.startswith("translate(35.3") and ", -35.3" in knob, knob
    expect(touch.locator("#bar")).to_have_class("away", timeout=5000)
    touch.wait_for_timeout(400)
    touch.screenshot(path=out / "24-touch-controls.png")
    cdp.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []})
    expect(touch.locator("#touchpad .a")).to_have_class("button a")
    assert touch.locator("#touchpad .knob").evaluate("k => k.style.transform") == "translate(0%, 0%)"
    dx, dy, dr = centre("#touchpad .dpad")
    cdp.send(
        "Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": [{"x": dx - dr * 0.6, "y": dy + dr * 0.6}]}
    )
    expect(touch.locator("#touchpad .dpad .on")).to_have_count(2)
    cdp.send("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []})
    expect(touch.locator("#touchpad .dpad .on")).to_have_count(0)
    # A pad picked up takes the controller's place; the bar's toggle brings it back.
    touch.evaluate("window.padReveal()")
    expect(touch.locator("#touchpad")).to_be_hidden()
    expect(touch.locator("#pads")).to_have_text("1 controller")
    touch.locator("#screen").tap()
    expect(touch.locator("#touch")).to_have_text("Touch controls")
    touch.locator("#touch").tap()
    expect(touch.locator("#touchpad")).to_be_visible()
    expect(touch.locator("#touch")).to_have_text("Hide controls")
    touch.locator("#touch").tap()
    expect(touch.locator("#touchpad")).to_be_hidden()
    touch.close()

    # A non-admin session sees no Admin tab and is refused the screen.
    page.goto(f"{base}/auth/login?as=bob&next=/ui/")
    expect(page.locator("#who")).to_have_text("bob")
    expect(page.locator('nav a[data-nav="admin"]')).to_be_hidden()
    page.goto(f"{base}/ui/#/admin")
    expect(page.locator(".banner")).to_contain_text("needs an admin")
    page.goto(f"{base}/ui/#/stream")
    expect(page.locator("#mine tr[data-host]")).to_have_count(1)
    expect(page.locator("[data-host=bobs-laptop]")).to_be_visible()
    expect(page.locator("[data-host=desk]")).to_have_count(0)
    page.goto(f"{base}/auth/login?as=carol&next=/ui/%23/stream")
    expect(page.locator("#no-mine")).to_contain_text("gotg stream host")
    page.screenshot(path=out / "7-stream-empty.png")
    page.goto(f"{base}/auth/login?as=dave&next=/ui/%23/stream")
    expect(page.locator(".banner")).to_contain_text("not open to your account")
    page.screenshot(path=out / "8-stream-ungranted.png")
    browser.close()

server.shutdown()
assert not errors, errors
print("ok; screenshots in", out)
