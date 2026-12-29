"""Select's drop-down: Update as Select did before, and Sync Steam."""

from __future__ import annotations

from gotg_ui import plans, refreshing
from gotg_ui.select_menu import SYNC_STEAM, UPDATE, SelectMenu


def test_update_offered_is_the_first_row_and_selected():
    menu = SelectMenu.open(refreshing.UPDATE)
    assert [row.label for row in menu.rows] == ["Update GOTG", "Sync Steam with installed games"]
    assert menu.confirm() == UPDATE


def test_no_update_waiting_offers_a_check():
    menu = SelectMenu.open(refreshing.REFRESH)
    assert menu.rows[0].label == "Check for updates"
    assert menu.move(1).confirm() == SYNC_STEAM


def test_a_check_running_greys_update_and_starts_on_sync():
    menu = SelectMenu.open(refreshing.NOTHING)
    assert menu.rows[0].action is None
    assert menu.confirm() == SYNC_STEAM
    assert menu.move(-1).confirm() == SYNC_STEAM
    assert menu.at(0).confirm() == SYNC_STEAM


def test_moves_stop_at_the_ends():
    menu = SelectMenu.open(refreshing.REFRESH)
    assert menu.move(-1).selected == 0
    assert menu.move(1).move(1).selected == 1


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
