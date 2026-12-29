"""Select on the grid: a drop-down of what to do with the library as a whole.

Update is what Select did on its own before (refreshing.select_action); Sync
Steam makes Steam's non-Steam games match what is installed (`gotg steam sync`).
"""

from __future__ import annotations

from dataclasses import dataclass, replace

from . import refreshing

UPDATE = "update"
SYNC_STEAM = "sync-steam"

UPDATE_LABELS = {
    refreshing.UPDATE: "Update GOTG",
    refreshing.REFRESH: "Check for updates",
    refreshing.NOTHING: "Checking for updates…",
}
SYNC_LABEL = "Sync Steam with installed games"


@dataclass(frozen=True)
class Row:
    label: str
    # None for a row shown but not pressable: the work it names is running.
    action: str | None


@dataclass(frozen=True)
class SelectMenu:
    rows: tuple[Row, ...]
    selected: int = 0

    @classmethod
    def open(cls, update: str) -> SelectMenu:
        """`update` is refreshing.select_action's answer for this press."""
        rows = (
            Row(UPDATE_LABELS[update], None if update == refreshing.NOTHING else UPDATE),
            Row(SYNC_LABEL, SYNC_STEAM),
        )
        able = [i for i, row in enumerate(rows) if row.action is not None]
        return cls(rows, able[0] if able else 0)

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
