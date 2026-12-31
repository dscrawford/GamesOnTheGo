"""Property under test: Select's catalog refresh and update check run behind
the grid, each on its own row -- the press returns at once, the grid keeps
moving while the client works, and what landed (new games, no server, an
update) is said."""

from __future__ import annotations

import pathlib
import threading
import time

from gotg_ui import refreshing, updates
from gotg_ui.browser import Browser
from gotg_ui.catalog import Game, Library
from gotg_ui.refreshing import CHECK, UPDATE, Landed, Refresh, select_action


def games(*titles: str, platform: str = "wii") -> list[Game]:
    return [Game(f"usa.{t.lower().replace(' ', '_')}", platform, t, "rom") for t in titles]


def report(**over) -> updates.Report:
    fields = dict(
        available=False, behind=False, unbuilt=False, writable=True, stale=False, pending=False,
        picker=None, picker_current=False, games={},
    )
    fields.update(over)
    return updates.Report(**fields)


class Client:
    """A stand-in for `gotg`: each call recorded, each held until let go."""

    def __init__(self, codes: dict[str, int | None] | None = None) -> None:
        self.calls: list[tuple[list[str], dict[str, str]]] = []
        self.codes = codes or {}
        self.go = {"refresh": threading.Event(), "update": threading.Event()}

    def __call__(self, argv: list[str], timeout: float, env: dict[str, str]) -> int | None:
        self.calls.append((argv, env))
        assert self.go[argv[0]].wait(10)
        return self.codes.get(argv[0], 0)

    def release(self) -> None:
        for event in self.go.values():
            event.set()


def wait_for(predicate, seconds: float = 5.0) -> None:
    end = time.monotonic() + seconds
    while not predicate():
        assert time.monotonic() < end, "timed out"
        time.sleep(0.005)


# --- what Select means ---------------------------------------------------------


def test_the_update_row_takes_the_update_the_chip_offers():
    assert select_action(report(available=True), None) == UPDATE
    assert select_action(report(picker="/new", picker_current=True), "/old") == UPDATE


def test_the_update_row_checks_when_the_chip_offers_nothing():
    assert select_action(None, None) == CHECK
    assert select_action(report(), None) == CHECK
    # A store-copy library has no chip: the row still checks.
    assert select_action(report(available=True, writable=False), None) == CHECK


# --- off the UI thread -----------------------------------------------------------


def test_the_press_returns_at_once_and_the_grid_moves_while_the_client_works():
    old = Library(games("Mario Kart Wii", "Wii Sports", "Zelda"))
    new = Library(games("Mario Kart Wii", "Mario Party Trinity", "Wii Sports", "Zelda"))
    browser = Browser(old)
    client = Client()

    pressed = time.perf_counter()
    job = Refresh(lambda: new, run=client)
    # One frame is 16.7 ms; the press must not cost one.
    assert time.perf_counter() - pressed < 0.0167
    wait_for(lambda: client.calls)
    assert job.landed() is None and not job.done()
    # The loop goes on: input still moves the cursor under a refresh in flight.
    browser.grid.move(1, 0)
    assert browser.grid.game.title == "Wii Sports"

    client.go["refresh"].set()
    wait_for(lambda: job.catalog.done())
    landed = job.landed()
    assert landed == Landed(0, new)
    assert job.landed() is None  # once
    assert refreshing.added(browser.library, landed.library) == ("Mario Party Trinity",)

    wait_for(job.done)
    # Refresh catalog runs no update check: that is its own row.
    assert [argv for argv, _ in client.calls] == [["refresh", "--strict"]]
    assert job.kind == refreshing.CATALOG and job.checked.result() is None


def test_a_check_runs_the_check_alone_and_reads_no_catalog():
    client = Client()
    job = Refresh(None, run=client)
    wait_for(lambda: client.calls)
    assert job.kind == CHECK and not job.done()
    assert job.landed() is None
    client.go["update"].set()
    wait_for(job.done)
    assert [argv for argv, _ in client.calls] == [["update", "--check"]]
    # Every press asks GitHub for gotg's head, as the opening's check does.
    assert client.calls[0][1] == {"GOTG_UPDATE_REV_TTL": "0"}
    assert job.checked.result() == 0 and job.catalog.result() is None


def test_the_reload_runs_on_the_worker_not_the_loop():
    seen: list[str] = []
    client = Client()
    client.release()

    def reload() -> Library:
        seen.append(threading.current_thread().name)
        return Library(games("Zelda"))

    job = Refresh(reload, run=client)
    wait_for(job.done)
    assert seen == ["refresh"]
    assert threading.current_thread().name not in seen


def test_a_check_already_running_is_waited_for_before_the_lock_moves_again():
    order: list[str] = []
    let_go = threading.Event()
    client = Client()
    client.release()

    def wait() -> None:
        let_go.wait(10)
        order.append("check ended")

    def run(argv, timeout, env):
        order.append(argv[0])
        return client(argv, timeout, env)

    job = Refresh(lambda: Library(games("Zelda")), wait=wait, run=run)
    time.sleep(0.05)
    assert order == []
    let_go.set()
    wait_for(job.done)
    assert order == ["check ended", "refresh"]


# --- what is said ------------------------------------------------------------------


def test_a_server_that_does_not_answer_is_said_and_the_grid_keeps_what_it_had():
    client = Client({"refresh": refreshing.UNREACHABLE})
    client.release()
    job = Refresh(lambda: Library(games("Zelda")), run=client)
    wait_for(job.done)
    landed = job.landed()
    assert not landed.reached
    assert refreshing.done_words(landed, (), report(available=True)) == refreshing.UNREACHED


def test_a_cache_that_will_not_read_keeps_the_grid_and_says_it_failed():
    client = Client()
    client.release()

    def reload() -> Library:
        raise ValueError("truncated")

    job = Refresh(reload, run=client)
    wait_for(job.done)
    landed = job.landed()
    assert landed.library is None and landed.failed
    assert refreshing.done_words(landed, (), None) == refreshing.FAILED


def test_a_client_that_hung_is_a_failure_not_nothing_new():
    landed = Landed(None, Library(games("Zelda")))
    assert landed.reached and landed.failed


def test_the_words_name_one_new_game_and_count_more():
    ok = Landed(0, Library(games("Zelda")))
    assert refreshing.done_words(ok, ("Mario Party Trinity",), report()) == "New: Mario Party Trinity"
    assert refreshing.done_words(ok, ("A", "B"), report()) == "2 new games"
    assert refreshing.done_words(ok, (), report()) == refreshing.NOTHING_NEW


def test_an_update_found_lets_the_update_chip_speak():
    ok = Landed(0, Library(games("Zelda")))
    assert refreshing.done_words(ok, ("Mario Party Trinity",), report(available=True)) is None
    # Not for a library nothing here could move.
    assert refreshing.done_words(ok, (), report(available=True, writable=False)) == refreshing.NOTHING_NEW


def test_a_check_says_up_to_date_failed_or_lets_the_update_chip_speak():
    assert refreshing.checked_words(0, report()) == refreshing.UP_TO_DATE
    assert refreshing.checked_words(0, report(available=True)) is None
    assert refreshing.checked_words(0, report(available=True, writable=False)) == refreshing.UP_TO_DATE
    # Non-zero, or killed for taking too long.
    assert refreshing.checked_words(1, report()) == refreshing.CHECK_FAILED
    assert refreshing.checked_words(None, report(available=True)) == refreshing.CHECK_FAILED


# --- the real client, as a process --------------------------------------------------


def test_stop_kills_the_client_so_a_game_does_not_share_its_cpu(fake_client, tmp_path):
    started = tmp_path / "started"
    script = pathlib.Path(fake_client.path)
    script.write_text(f"#!/bin/sh\necho \"$@\" >>{started}\nexec sleep 30\n")
    job = Refresh(lambda: Library(games("Zelda")))
    wait_for(started.exists)
    began = time.monotonic()
    job.stop()
    wait_for(job.done)
    assert time.monotonic() - began < 5
    # Killed in the refresh, the only thing it runs.
    assert started.read_text().split("\n")[0] == "refresh --strict"
    assert job.checked.result() is None


def test_the_client_is_asked_for_a_strict_refresh_alone(fake_client, tmp_path):
    seen = tmp_path / "seen"
    script = pathlib.Path(fake_client.path)
    script.write_text(f"#!/bin/sh\necho \"$* ttl=$GOTG_UPDATE_REV_TTL\" >>{seen}\nexit 0\n")
    job = Refresh(lambda: Library(games("Zelda")))
    wait_for(job.done)
    assert seen.read_text().splitlines() == ["refresh --strict ttl="]
    landed = job.landed()
    assert landed.code == 0 and [g.title for g in landed.library.games] == ["Zelda"]


# --- the grid takes the new catalog ---------------------------------------------------


def test_a_new_game_appears_and_the_cursor_stays_on_its_game():
    old = Library(games("Mario Kart Wii", "Wii Sports", "Zelda"))
    browser = Browser(old)
    browser.grid.move(1, 0)
    assert browser.grid.game.title == "Wii Sports"
    browser.set_library(Library(games("Mario Kart Wii", "Mario Party Trinity", "Wii Sports", "Zelda")))
    assert [g.title for g in browser.visible.games] == ["Mario Kart Wii", "Mario Party Trinity", "Wii Sports", "Zelda"]
    assert browser.grid.game.title == "Wii Sports"


def test_the_filters_survive_a_refresh():
    browser = Browser(Library(games("Zelda") + games("Mario 64", platform="n64")))
    browser.set_platform("wii")
    browser.set_search("mario")
    browser.set_library(Library(games("Zelda", "Mario Party Trinity") + games("Mario 64", platform="n64")))
    assert browser.platform == "wii" and browser.search == "mario"
    assert [g.title for g in browser.visible.games] == ["Mario Party Trinity"]


def test_a_platform_that_left_the_catalog_falls_back_to_all():
    browser = Browser(Library(games("Zelda") + games("Mario 64", platform="n64")))
    browser.set_platform("n64")
    browser.set_library(Library(games("Zelda")))
    assert browser.platform == "all"
    assert [g.title for g in browser.visible.games] == ["Zelda"]


def test_a_client_killed_for_taking_too_long_is_reaped(tmp_path, monkeypatch):
    # It ignores SIGTERM, so only the SIGKILL that follows ends it.
    script = tmp_path / "gotg"
    script.write_text("#!/bin/sh\ntrap '' TERM\nwhile :; do sleep 0.05; done\n")
    script.chmod(0o755)
    monkeypatch.setenv("GOTG_BIN", str(script))
    monkeypatch.setattr(refreshing, "REAP_SECONDS", 0.2)
    client = Client()
    client.release()
    job = Refresh(lambda: Library([]), run=client)
    wait_for(job.done)
    assert job._spawn(["refresh", "--strict"], 0.2, {}) is None
    assert job._child is not None and job._child.returncode is not None


def test_a_check_leaves_restart_to_update_on_the_chip_rather_than_saying_up_to_date():
    rep = report(picker="/nix/store/new-ui", picker_current=True)
    assert refreshing.checked_words(0, rep, "/nix/store/old-ui") is None
    assert refreshing.checked_words(0, rep, "/nix/store/new-ui") == refreshing.UP_TO_DATE
    ok = refreshing.Landed(0, None)
    assert refreshing.done_words(ok, (), rep, "/nix/store/old-ui") == refreshing.FAILED
