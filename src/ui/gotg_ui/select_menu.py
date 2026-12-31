"""Select on the grid: a drop-down of what to do with the library as a whole.

Update GOTG (or Check for updates, when none is waiting) and Refresh catalog
are separate rows (refreshing.py); Sync Steam makes Steam's non-Steam games
match what is installed (`gotg steam sync`).
"""

from __future__ import annotations

from dataclasses import dataclass, replace

from . import refreshing

UPDATE = "update"
REFRESH_CATALOG = "refresh-catalog"
SYNC_STEAM = "sync-steam"

UPDATE_LABELS = {
    refreshing.UPDATE: "Update GOTG",
    refreshing.CHECK: "Check for updates",
}
CHECKING_LABEL = "Checking for updates…"
REFRESH_LABEL = "Refresh catalog"
REFRESHING_LABEL = "Refreshing catalog…"
SYNC_LABEL = "Sync Steam with installed games"


@dataclass(frozen=True)
class Row:
    label: str
    # None for a row shown but not pressable: it or the other job is running.
    action: str | None


@dataclass(frozen=True)
class SelectMenu:
    rows: tuple[Row, ...]
    selected: int = 0
    # What the update row said, so a report landing while open cannot turn a check into a restart.
    update: str = refreshing.CHECK

    @classmethod
    def open(cls, update: str, running: str | None = None) -> SelectMenu:
        """`update` is refreshing.select_action's answer for this press;
        `running` the kind of the Refresh in flight, if any."""
        busy = running is not None
        update_label = CHECKING_LABEL if running == refreshing.CHECK else UPDATE_LABELS[update]
        refresh_label = REFRESHING_LABEL if running == refreshing.CATALOG else REFRESH_LABEL
        rows = (
            Row(update_label, None if busy else UPDATE),
            Row(refresh_label, None if busy else REFRESH_CATALOG),
            Row(SYNC_LABEL, SYNC_STEAM),
        )
        able = [i for i, row in enumerate(rows) if row.action is not None]
        return cls(rows, able[0] if able else 0, update)

    def move(self, dy: int) -> SelectMenu:
        """One step up or down, over rows that cannot be pressed; stops at the ends."""
        step = 1 if dy > 0 else -1
        at = self.selected + step
        while 0 <= at < len(self.rows):
            if self.rows[at].action is not None:
                return replace(self, selected=at)
            at += step
        return self

    def at(self, index: int) -> SelectMenu:
        """The pointer over a row: selected if it can be pressed."""
        if 0 <= index < len(self.rows) and self.rows[index].action is not None:
            return replace(self, selected=index)
        return self

    def confirm(self) -> str | None:
        return self.rows[self.selected].action
