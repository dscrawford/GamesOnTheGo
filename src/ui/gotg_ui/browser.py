"""What is currently being looked at: a platform, a search, and a cursor.

The grid is ten tiles and the library is 568 pages of them, so this is the
part that makes it a picker rather than something to scroll past. It holds no
pygame, because the case worth testing is not what it looks like — it is what
happens to the cursor when the ground moves under it.
"""

from __future__ import annotations

from collections.abc import Iterable

from .catalog import Game, Library, grouped
from .grid import Grid
from .layout import COLUMNS, ROWS, SHELF_COLUMNS, SHELF_ROWS

# The two views, and the shape each one draws the library in.
GRID = "grid"
SHELF = "rows"
SHAPES = {GRID: (COLUMNS, ROWS), SHELF: (SHELF_COLUMNS, SHELF_ROWS)}

# Pinned to the front of the list rather than sorted into it, so one press
# from the starting position widens to everything rather than narrowing to
# whichever platform happens to sort first.
ALL = "all"

# The three answers to "is it here". `MISSING` is the one that was not
# reachable at all: a yes/no toggle can ask for what is downloaded and cannot
# ask for what is not, which is the question somebody browsing for something
# new is actually asking.
INSTALLED = "installed"
MISSING = "not installed"
PRESENCE = (ALL, INSTALLED, MISSING)

# The two orders. Recent is the user's own history from the service (played.py),
# then everything else in the catalog's order; A-Z is by title.
RECENT = "recently played"
TITLE = "A-Z"
SORTS = (RECENT, TITLE)


class Browser:
    """One library, narrowed three ways, with a cursor that survives all of them."""

    def __init__(
        self,
        library: Library,
        per_page: int | None = None,
        installed: set[tuple[str, str]] | None = None,
    ):
        self.library = library
        self.per_page = per_page or library.per_page
        self.platforms = [ALL, *library.platforms]
        self._platform_index = 0
        self.regions = [ALL, *library.regions]
        self._region_index = 0
        self.search = ""
        # On-disk keys from the client, kept off Game: this changes under the
        # grid (an uninstall), the catalog does not.
        self.installed: set[tuple[str, str]] = set(installed or ())
        # Which of those have an update waiting, as the client says (updates.py).
        self.outdated: frozenset[tuple[str, str]] = frozenset()
        self.presence = ALL
        self.sort = RECENT
        # (platform, id) -> when this user last played it, anywhere.
        self.played: dict[tuple[str, str], int] = {}
        # The shape the cursor steps in, and how many fit on a page. Two views
        # draw the same library differently -- ten big tiles, or twenty-four
        # small ones -- and both numbers change together or the cursor walks
        # off the end of a page that is not that size.
        self.columns = COLUMNS
        self.rows = ROWS
        # Which of the two shapes is on screen. The browser owns it because
        # the shape and the page size are the same decision.
        self.view = GRID
        # The grouping, kept until the catalog, the history or what is here changes:
        # grouping 60 000 releases on every letter typed was half a second.
        self._grouped: list[Game] | None = None
        self.grid = Grid(Library(self._games(), self.per_page), self.columns, self.rows)

    @property
    def platform(self) -> str:
        return self.platforms[self._platform_index]

    @property
    def region(self) -> str:
        return self.regions[self._region_index]

    @property
    def visible(self) -> Library:
        return self.grid.library

    def cycle_platform(self, delta: int) -> None:
        self._platform_index = (self._platform_index + delta) % len(self.platforms)
        self._reframe()

    def set_platform(self, platform: str) -> None:
        if platform in self.platforms:
            self._platform_index = self.platforms.index(platform)
            self._reframe()

    def cycle_region(self, delta: int) -> None:
        self._region_index = (self._region_index + delta) % len(self.regions)
        self._reframe()

    def set_region(self, region: str) -> None:
        if region in self.regions:
            self._region_index = self.regions.index(region)
            self._reframe()

    def set_search(self, text: str) -> None:
        self.search = text
        self._reframe()

    def is_installed(self, game: Game) -> bool:
        return game.key in self.installed

    @property
    def installed_only(self) -> bool:
        """Kept as a name because the rest of the picker asks in these words,
        and because "only what is here" is still the common case."""
        return self.presence == INSTALLED

    def toggle_installed(self) -> None:
        """On, off. The third answer is reached by naming it, not by pressing
        a toggle a third time -- which would be a toggle with a hidden state."""
        self.set_presence(ALL if self.presence == INSTALLED else INSTALLED)

    def set_presence(self, presence: str) -> None:
        if presence in PRESENCE:
            self.presence = presence
            self._reframe()

    def set_installed(self, keys: set[tuple[str, str]]) -> None:
        """Refresh after an uninstall: badges always update; the cursor only
        moves when the filter is on, since with it off nothing changed shape."""
        self.installed = set(keys)
        self._grouped = None
        if self.presence != ALL:
            self._reframe()

    def set_outdated(self, keys: Iterable[tuple[str, str]]) -> None:
        """Which of the installed games have an update waiting (updates.py):
        the exclamation mark in place of the arrow. Nothing changes shape."""
        self.outdated = frozenset(keys)

    def set_sort(self, sort: str) -> None:
        if sort in SORTS:
            self.sort = sort
            self._reframe()

    def set_played(self, played: dict[tuple[str, str], int]) -> None:
        """The history landed, after the first frame: a cursor still at the
        start stays there, on the newest game; one moved keeps its game."""
        if played == self.played:
            return
        self.played = dict(played)
        self._grouped = None
        if self.sort != RECENT:
            return
        was = None if self.grid.page_index == 0 and self.grid.selected == 0 else self.grid.game
        self._reframe()
        if was is not None:
            self.show(was)

    def set_library(self, library: Library) -> None:
        """A refreshed catalog (refreshing.py): the filters and the game in
        hand survive it, so a new game appears without the grid jumping."""
        was = self.grid.game
        platform, region = self.platform, self.region
        self.library = library
        self._grouped = None
        self.platforms = [ALL, *library.platforms]
        self.regions = [ALL, *library.regions]
        self._platform_index = self.platforms.index(platform) if platform in self.platforms else 0
        self._region_index = self.regions.index(region) if region in self.regions else 0
        page, selected = self.grid.page_index, self.grid.selected
        self._reframe()
        if was is not None and self.show(was):
            return
        # The game in hand went away: stay about where the cursor was.
        self.grid.page_index = min(page, max(0, self.grid.library.pages - 1))
        self.grid.selected = min(selected, max(0, len(self.grid.library.page(self.grid.page_index)) - 1))

    def set_view(self, view: str) -> None:
        """Switch between the grid and the shelf, and re-page for it."""
        if view not in SHAPES or view == self.view:
            return
        self.view = view
        self.set_shape(*SHAPES[view])

    def set_shape(self, columns: int, rows: int) -> None:
        """Re-page for a view of a different shape, keeping the game in hand.

        The cursor survives the switch: somebody looking at a game and changing
        how it is drawn is still looking at that game, and putting them back on
        page one is the kind of thing that makes a view worth avoiding.
        """
        was = self.grid.game
        self.columns, self.rows = max(1, columns), max(1, rows)
        self.per_page = self.columns * self.rows
        self._reframe()
        if was is not None:
            self.show(was)

    def _games(self) -> list[Game]:
        """One per game: the release last played, else one that is here, else the catalog's first choice."""
        if self._grouped is None:
            self._grouped = grouped(self.library.games, lambda g: (self.played.get(g.key, -1), g.key in self.installed))
        return self._grouped

    def show(self, game: Game) -> bool:
        """Put the cursor on one game wherever it is, if it is still visible."""
        for index, found in enumerate(self.visible.games):
            if found.key == game.key or found.group_key == game.group_key:
                self.grid.page_index = index // self.per_page
                self.grid.selected = index % self.per_page
                return True
        return False

    def _reframe(self) -> None:
        """Rebuild the view, and put the cursor back at the start.

        Back to the start rather than clamped: a filter is a new question, and
        keeping page 300 across one that has four pages is how a grid ends up
        blank with nothing on screen explaining why. Grid's own clamping would
        stop it being *out of range*; it would not stop it being wrong.
        """
        found = Library(self._games(), self.per_page).filter(
            platform=None if self.platform == ALL else self.platform,
            region=None if self.region == ALL else self.region,
            search=self.search or None,
        )
        games = found.games
        here = {g.key for g in games for r in g.all_releases if r.key in self.installed}
        if self.presence == INSTALLED:
            games = [g for g in games if g.key in here]
        elif self.presence == MISSING:
            games = [g for g in games if g.key not in here]
        if self.sort == TITLE:
            games = sorted(games, key=lambda g: (g.title.casefold(), g.key))
        elif self.played:
            # Stable, so the unplayed keep the catalog's order behind them.
            games = sorted(games, key=lambda g: -max(self.played.get(r.key, -1) for r in g.all_releases))
        self.grid = Grid(Library(games, self.per_page), self.columns, self.rows)

    @property
    def status(self) -> str:
        """The line under the grid — what is being looked at, and how much."""
        total = len(self.visible)
        if not total:
            bits = ["no games"]
        else:
            bits = [f"page {self.grid.page_index + 1} of {self.grid.library.pages}", f"{total} games"]
        if self.platform != ALL:
            bits.append(self.platform)
        if self.region != ALL:
            bits.append(f"region {self.region}+world" if self.region != "world" else "region world")
        if self.search:
            bits.append(f'"{self.search}"')
        if self.presence != ALL:
            bits.append(self.presence)
        if self.sort != RECENT:
            bits.append(self.sort)
        return "  ·  ".join(bits)
