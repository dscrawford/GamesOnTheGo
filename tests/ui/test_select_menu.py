"""Select's drop-down: Update GOTG and Refresh catalog as rows of their own, and Sync Steam."""

from __future__ import annotations

from gotg_ui import plans, refreshing
from gotg_ui.select_menu import REFRESH_CATALOG, SYNC_STEAM, UPDATE, SelectMenu


def labels(menu: SelectMenu) -> list[str]:
    return [row.label for row in menu.rows]


def test_update_and_refresh_are_rows_of_their_own():
    menu = SelectMenu.open(refreshing.UPDATE)
    assert labels(menu) == ["Update GOTG", "Refresh catalog", "Sync Steam with installed games"]
    assert menu.confirm() == UPDATE
    assert menu.move(1).confirm() == REFRESH_CATALOG
    assert menu.move(1).move(1).confirm() == SYNC_STEAM


def test_no_update_waiting_offers_a_check_beside_the_refresh():
    menu = SelectMenu.open(refreshing.CHECK)
    assert labels(menu)[:2] == ["Check for updates", "Refresh catalog"]
    assert menu.confirm() == UPDATE


def test_a_check_running_greys_both_and_starts_on_sync():
    menu = SelectMenu.open(refreshing.CHECK, refreshing.CHECK)
    assert labels(menu)[:2] == ["Checking for updates…", "Refresh catalog"]
    assert [row.action for row in menu.rows[:2]] == [None, None]
    assert menu.confirm() == SYNC_STEAM
    assert menu.move(-1).confirm() == SYNC_STEAM
    assert menu.at(0).confirm() == SYNC_STEAM
    assert menu.at(1).confirm() == SYNC_STEAM


def test_a_catalog_refresh_running_greys_both_and_says_so():
    # Both move the library's lock, so an update waits for the refresh too.
    menu = SelectMenu.open(refreshing.UPDATE, refreshing.CATALOG)
    assert labels(menu)[:2] == ["Update GOTG", "Refreshing catalog…"]
    assert [row.action for row in menu.rows[:2]] == [None, None]
    assert menu.confirm() == SYNC_STEAM


def test_moves_stop_at_the_ends():
    menu = SelectMenu.open(refreshing.CHECK)
    assert menu.move(-1).selected == 0
    assert menu.move(1).move(1).move(1).selected == 2


def test_a_finished_sync_leaves_its_summary_on_the_chip():
    lines = ["added: Majora's Mask", "", "Steam sync: 1 added, 2 removed.", "Restart Steam to see the change."]
    done = plans.on_prepare_done(
        "steam-sync", True, lines, picker=None, restoring=None, starting=None, game=None, variant=None, version=None
    )
    assert done.clear and done.clear_after
    assert done.tell == "Steam: 1 added, 2 removed"


def test_a_client_that_says_nothing_still_says_synced():
    done = plans.on_prepare_done(
        "steam-sync", True, [], picker=None, restoring=None, starting=None, game=None, variant=None, version=None
    )
    assert done.tell == plans.SYNCED


def test_a_failed_sync_stays_on_the_loader():
    done = plans.on_prepare_done(
        "steam-sync", False, [], picker=None, restoring=None, starting=None, game=None, variant=None, version=None
    )
    assert done.failed and not done.clear


def test_the_update_row_does_what_it_said_when_it_opened():
    # A report landing while the menu is open must not turn a check into a restart.
    assert SelectMenu.open(refreshing.CHECK).update == refreshing.CHECK
    assert SelectMenu.open(refreshing.UPDATE).update == refreshing.UPDATE
    assert SelectMenu.open(refreshing.CHECK).move(1).move(-1).update == refreshing.CHECK
