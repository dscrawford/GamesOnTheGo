"""The action menu a pick opens: what can be done with one game.

Picking used to mean playing; now it means choosing. The verbs are what the
client can do with a game from here — play it, open its emulator's own
settings, put it in Steam — and the panel sits beside the tile on whichever
side has room.

A game with variants gets one more row, at the top, naming which of them the
verbs below will act on. Opening that row replaces the list with the variants
and choosing one comes back, so the mods are a menu somebody walks into rather
than a mode they have to know about — and "Add to Steam" on a mod is the same
row it always was, which is the point of putting the choice above the verbs
instead of beside them. Builds that are one choice made several ways (split
for two, three or four; 60 or 120 fps; join or host) are one row there too,
which opens them.

The star on a build is "don't ask again": a launch naming no build -- from
Steam, from a terminal -- runs it, where a game with two or more builds would
otherwise ask in the chooser, which is this menu opened `choosing`: Mods:, a
"Don't ask again" row, Play and Cancel. Y stars the build under the cursor, or
takes the star off, which is the way back to being asked.
"""

from __future__ import annotations

import re
from collections.abc import Callable, Sequence
from dataclasses import replace

from .catalog import Game
from .layout import COLUMNS
from .streaming import Choice, Chooser
from .variants import EMULATE, Shown, arrange

# Label and verb. The verb is what reaches the client — `gotg <verb>` — except
# steam-add, which is two words and mapped where the command is built, and
# storage, which is a screen in this program and never leaves it.
ACTIONS: list[tuple[str, str]] = [
    ("Play Game", "play"),
    ("Configure", "configure"),
    ("Storage", "storage"),
    ("Add to Steam", "steam-add"),
]
# Only offered for a game that is here: uninstalling nothing is not a verb,
# and a row that does nothing is a row somebody will press.
UNINSTALL: tuple[str, str] = ("Uninstall", "uninstall")
# And only for one that is not. Play would fetch it too, and then run it;
# from a sofa that is the wrong pair when what is wanted is the download now
# and the game some other evening. Right under Play, where the eye is.
INSTALL: tuple[str, str] = ("Install", "install")
# For a game that is here with an update waiting -- a root the library would
# build differently, a release the catalog attached since -- right under
# Play: the thing the exclamation mark on the tile is about. Play would do
# the same on its way to the game; this does it now, without playing.
UPDATE: tuple[str, str] = ("Update", "update")
# One build of a game with mods, built here: its root goes, the game and its saves stay.
UNINSTALL_BUILD = "uninstall-build"
# The chooser's rows. DONT_ASK is the menu's own; CANCEL leaves without playing.
DONT_ASK = "dont-ask"
CANCEL = "cancel"
CHOOSE_PLAY: tuple[str, str] = ("Play", "play")
CHOOSE_CANCEL: tuple[str, str] = ("Cancel", CANCEL)
# What a starred build carries in a list.
STAR = "★"
# While one is on its way, the same row is the way to stop it.
CANCEL_INSTALL: tuple[str, str] = ("Cancel install", "cancel-install")
# Going back to an earlier save: a screen in this program, like storage. Only
# for a game that is here and keeps its saves to itself -- see saves_list.py
# for why a platform's shared saves are not offered.
SAVES: tuple[str, str] = ("Saves", "saves")

# The rows that open a list, and the one that comes back from them. Their
# verbs never leave this program: the menu handles them itself.
MODS = "mods"
VERSIONS = "versions"
# The game's other regions and revisions: choosing one opens the menu again on it,
# since each is its own install, saves and builds.
RELEASES = "releases"
RELEASE = "release:"
BACK = "back"
# One row for every machine: choosing it opens the machines that could run
# the game, so the machine is chosen in a list that says what each is doing.
STREAM = "stream"
STREAM_ROW: tuple[str, str] = ("Stream", STREAM)
# A machine that installs the game first: asked to, from the picker, which stays.
INSTALL_ON = "install-on:"
ASKING = "asking"

# A drop-down row in Mods opens this: the builds of one group (a build's split
# screens, the frame rates), so Mods lists each choice once.
GROUP = "group"
GROUP_ROW = "group:"
# The plain game where nothing says it is a native port: the platform's emulator.
PLAIN = EMULATE

# What "let the client decide" is called in a list of versions — the newest
# installed, or the newest a chosen mod was built for. It is the right answer
# often enough to be the default, and naming it beats an empty row.
AUTOMATIC = "automatic"


class Menu:
    """Open over one tile, holding which verb the cursor is on."""

    def __init__(
        self,
        game: Game,
        tile_index: int,
        installed: bool = False,
        variants: tuple[str, ...] | Sequence[str] = (),
        versions: tuple[str, ...] | Sequence[str] = (),
        columns: int = COLUMNS,
        installing: bool = False,
        saves: frozenset[str | None] = frozenset(),
        outdated: bool = False,
        streamable: bool = False,
        plain_runs: bool = True,
        default_variant: str | None = None,
        last_variant: str | None = None,
        checking_mods: bool = False,
        labels: dict[str | None, str] | None = None,
        shown: dict[str | None, Shown] | None = None,
        releases: Sequence[Game] = (),
        star: str | None = None,
        rooted: frozenset[str | None] = frozenset(),
        download_bytes: int | None = None,
        choosing: bool = False,
    ):
        self.game = game
        self.releases = tuple(releases)
        self.tile_index = tile_index
        # The shape the menu was opened in. The grid's five by default, so
        # every existing caller is unchanged; the shelf passes its one.
        self.columns = max(1, columns)
        self.installed = installed
        self.installing = installing
        self.outdated = outdated
        # Which of the plain game (None) and its mods have saves of their own.
        self.saves = saves
        self.variants = tuple(variants)
        # What each build is shown as, and the drop-down it is in (variants.describe).
        self._shown = dict(shown) if shown is not None else arrange(self.variants)
        for name, label in (labels or {}).items():
            was = self._shown.get(name, Shown(label))
            self._shown[name] = Shown(label, was.group, was.member)
        # Which drop-down is open, under GROUP.
        self.group: str | None = None
        # Newest first, as the client lists them — a version list reads like a
        # changelog, and the one somebody wants is usually at the top.
        self.versions = tuple(versions)
        # Whether the client has yet to say which of `variants` cannot run here.
        self.checking_mods = checking_mods and bool(self.variants)
        # Whether the plain game is offered: GTA VI's plain build exits on its own.
        self._plain_said = plain_runs
        self.plain_runs = plain_runs or not self.variants
        self.default_variant = default_variant
        # The starred build ("" the plain game), None for none: the build a launch naming none runs.
        self.star = star
        # Which builds have a root here (None the plain game), and what one that does not would fetch.
        self.rooted = rooted
        self.download_bytes = download_bytes
        # The chooser a launch naming no build opens, and whether its pick becomes the star.
        self.choosing = choosing
        self.dont_ask = False
        # The build chosen last time ("" the plain game): it wins over the default while it is offered.
        self.last_variant = last_variant
        # Which variant the verbs act on; None is the plain game.
        self.variant: str | None = self._starting_variant()
        # Which version; None leaves the choice to the client, which knows
        # what a mod can take.
        self.version: str | None = None
        # Which list is open, if any.
        self.expanded: str | None = None
        self.selected = 0
        # Whether the account has a machine besides this one to stream from.
        self.streamable = streamable
        self.chooser: Chooser | None = None

    @property
    def actions(self) -> list[tuple[str, str]]:
        """The rows as they stand: the verbs, or whichever list is open."""
        if self.expanded == MODS:
            rows = [("Back", BACK)] + ([(self.listed(None), "variant:")] if self.plain_runs else [])
            for name in self.variants:
                group = self._group(name)
                if group is None:
                    rows.append((self.listed(name), f"variant:{name}"))
                elif group[0] == name:
                    rows.append((f"{self.of(name).group} …", GROUP_ROW + self.of(name).group))
            return rows
        if self.expanded == GROUP:
            rows = [("Back", BACK)]
            return rows + [(self.marked(n, self.of(n).member or ""), f"variant:{n}") for n in self._members(self.group)]
        if self.expanded == RELEASES:
            return [("Back", BACK)] + [(self.release_label(g), f"{RELEASE}{i}") for i, g in enumerate(self.releases)]
        if self.expanded == VERSIONS:
            rows = [("Back", BACK), (AUTOMATIC, "version:")]
            return rows + [(name, f"version:{name}") for name in self.versions]
        if self.expanded == STREAM:
            rows = [("Back", BACK)]
            if self.chooser is None or self.chooser.asking:
                return rows + [("Asking…", ASKING)]
            if not self.chooser.choices:
                return rows + [("No machine can stream this", ASKING)]
            return rows + [
                (c.label, f"{INSTALL_ON if c.install else 'stream:'}{c.machine.name}") for c in self.chooser.choices
            ]

        if self.choosing:
            mods = [(f"Mods: {self.marked(self.variant, self.shown(self.variant))}", MODS)] if self.variants else []
            ask = (f"Don't ask again: {'on' if self.dont_ask else 'off'}", DONT_ASK)
            return [*mods, ask, CHOOSE_PLAY, CHOOSE_CANCEL]
        if self.installed:
            own = [SAVES] if self.variant in self.saves else []
            update = [UPDATE] if self.outdated and not self.installing else []
            build = [(f"Uninstall {self.label(self.variant)} only", UNINSTALL_BUILD)] if self.build_removable else []
            verbs = [ACTIONS[0], *update, *own, *ACTIONS[1:], *build, UNINSTALL]
        else:
            verbs = [ACTIONS[0], CANCEL_INSTALL if self.installing else INSTALL, *ACTIONS[1:]]
        # Above the verbs, because they decide what every row under them means.
        # A game with one version has nothing to choose, so it gets no row.
        if self.streamable:
            verbs.insert(1, STREAM_ROW)
        chooser = []
        if len(self.releases) > 1:
            chooser.append((f"Release: {self.release_label(self.game)}", RELEASES))
        if self.variants:
            chooser.append((f"Mods: {self.marked(self.variant, self.shown(self.variant))}", MODS))
        if len(self.versions) > 1:
            chooser.append((f"Version: {self.version or AUTOMATIC}", VERSIONS))
        return chooser + verbs

    @staticmethod
    def release_label(game: Game) -> str:
        return game.release or game.region

    def picked_release(self, verb: str) -> Game | None:
        """The release a `release:` verb names, carrying the rest for the menu opened on it."""
        if not verb.startswith(RELEASE):
            return None
        index = int(verb[len(RELEASE) :])
        return replace(self.releases[index], releases=self.releases) if index < len(self.releases) else None

    def of(self, name: str | None) -> Shown:
        """How one build is shown (variants.describe)."""
        found = self._shown.get(name)
        return found if found is not None else arrange((name,))[name] if name else Shown(PLAIN)

    def label(self, name: str | None) -> str:
        """One build as a row alone says it: `native`, `emulate`, or its own name."""
        return self.of(name).label

    def _members(self, group: str | None) -> list[str]:
        """The builds of one drop-down: fewest screens or frames first, else by name."""
        found = [n for n in self.variants if group is not None and self.of(n).group == group]

        def order(name: str) -> int:
            digits = re.search(r"\d+", self.of(name).member or "")
            return int(digits[0]) if digits else 0

        return sorted(found, key=order)

    def _group(self, name: str | None) -> list[str] | None:
        """The drop-down `name` is in, when it has two or more builds to choose between."""
        if name is None or self.of(name).group is None:
            return None
        members = self._members(self.of(name).group)
        return members if len(members) > 1 else None

    def starred(self, name: str | None) -> bool:
        return self.star is not None and (self.star or None) == name

    def marked(self, name: str | None, text: str) -> str:
        """A build's words with its star, if it has the star."""
        return f"{text} {STAR}" if self.starred(name) else text

    def listed(self, name: str | None) -> str:
        """A build's row in Mods: its label and star, and in the chooser whether it is here."""
        text = self.marked(name, self.label(name))
        if not self.choosing:
            return text
        if name in self.rooted:
            return f"{text} · installed"
        fetch = f", {size_words(self.download_bytes)} to fetch" if self.download_bytes else ""
        return f"{text} · builds first{fetch}"

    @property
    def build_removable(self) -> bool:
        """Whether the current build can go alone: a mod, or the plain game beside mods, built here."""
        return bool(self.variants) and self.variant in self.rooted

    def toggle_star(self) -> bool:
        """Y: star the build under the cursor in Mods (else the current one), or take its star off;
        whether `star` changed. In the chooser it is the "Don't ask again" row."""
        if self.choosing:
            self.dont_ask = not self.dont_ask
            return False
        name: str | None = self.variant
        if self.expanded in (MODS, GROUP):
            verb = self.action
            if not verb.startswith("variant:"):
                return False
            name = verb[len("variant:") :] or None
        elif self.expanded is not None or not self.variants:
            return False
        if name is None and not self.plain_runs:
            return False
        self.star = None if self.starred(name) else (name or "")
        return True

    def shown(self, name: str | None) -> str:
        """The current build on the Mods: row; one in a drop-down says which it is of."""
        if self._group(name) is None:
            return self.label(name)
        return f"{self.of(name).group} · {self.of(name).member}"

    def open_list(self, which: str) -> None:
        self.expanded = which
        # On whichever is current, so a second visit starts where the first
        # left off rather than at the top.
        if which == GROUP:
            members = self._members(self.group)
            self.selected = members.index(self.variant) + 1 if self.variant in members else 1
            return
        if which == MODS:
            rows = [verb for _, verb in self.actions]
            group = self._group(self.variant)
            current = GROUP_ROW + self.of(self.variant).group if group else f"variant:{self.variant or ''}"
            self.selected = rows.index(current) if current in rows else 1
            return
        names = [None, *self.versions]
        current = self.version
        self.selected = names.index(current) + 1 if current in names else 1

    def _starting_variant(self) -> str | None:
        if self.last_variant == "" and self.plain_runs:
            return None
        if self.last_variant in self.variants:
            return self.last_variant
        if self.star == "" and self.plain_runs:
            return None
        if self.star in self.variants:
            return self.star
        if self.default_variant in self.variants:
            return self.default_variant
        return None if self.plain_runs else self.variants[0]

    def _keeping_row(self, change: Callable[[], None]) -> None:
        """Rows come or go under the cursor; it stays on the row it was on."""
        rows = self.actions
        row = rows[self.selected] if 0 <= self.selected < len(rows) else None
        change()
        rows = self.actions
        if row in rows:
            self.selected = rows.index(row)
        else:
            self.selected = 0 if self.expanded is None else min(self.selected, len(rows) - 1)

    def hosts_heard(self, streamable: bool) -> None:
        """The host list landed while this menu is open: the Stream row comes or goes."""
        if streamable != self.streamable:
            self._keeping_row(lambda: setattr(self, "streamable", streamable))

    def variants_heard(self, key: str, disabled: frozenset[str]) -> None:
        """The client said which mods cannot run here: they leave the menu."""
        if key != self.game.key or not self.checking_mods:
            return

        def drop() -> None:
            self.checking_mods = False
            self.variants = tuple(v for v in self.variants if v not in disabled)
            self.plain_runs = self._plain_said or not self.variants
            if self.variant not in (None, *self.variants) or (self.variant is None and not self.plain_runs):
                self.variant = self._starting_variant()
            if self.expanded == GROUP and len(self._members(self.group)) < 2:
                self.expanded = MODS
            if self.expanded == MODS and not self.variants:
                self.expanded = None

        self._keeping_row(drop)

    def versions_heard(self, key: str, versions: Sequence[str]) -> None:
        """The client listed this game's installed versions: the Version row comes when there is a choice."""
        if key == self.game.key and tuple(versions) != self.versions:
            self._keeping_row(lambda: setattr(self, "versions", tuple(versions)))

    def waiting(self, index: int) -> bool:
        """Whether a row stands for an answer still on its way, drawn with a spinner."""
        rows = self.actions
        if not 0 <= index < len(rows):
            return False
        verb = rows[index][1]
        if verb == MODS:
            return self.checking_mods
        return verb == ASKING and (self.chooser is None or self.chooser.asking)

    @property
    def spinning(self) -> bool:
        return any(self.waiting(i) for i in range(len(self.actions)))

    def heard(self, chooser: Chooser) -> None:
        """The machines for this game arrived; the cursor goes to the first that can be chosen."""
        if self.chooser is None or (chooser.game, chooser.variant) != (self.chooser.game, self.chooser.variant):
            return
        self.chooser = chooser
        if self.expanded == STREAM and chooser.choices:
            self.selected = 1 + chooser.first_able

    def choice(self, index: int) -> Choice | None:
        """The machine on a row of the open chooser, for drawing it greyed."""
        if self.expanded != STREAM or self.chooser is None or not self.chooser.choices:
            return None
        return self.chooser.choices[index - 1] if 1 <= index <= len(self.chooser.choices) else None

    def close_list(self) -> None:
        """Back out of an open list without choosing from it: a drop-down's back to Mods, the rest to the verbs."""
        if self.expanded == GROUP:
            self.expanded = MODS
            rows = [verb for _, verb in self.actions]
            row = GROUP_ROW + (self.group or "")
            self.selected = rows.index(row) if row in rows else 0
            return
        self.expanded = None
        self.selected = 0

    def choose(self, verb: str) -> None:
        """Take a `variant:` or `version:` row. The menu stays open and goes
        back to the verbs, because choosing is not yet doing."""
        if verb.startswith("variant:"):
            self.variant = verb[len("variant:") :] or None
        else:
            self.version = verb[len("version:") :] or None
        self.expanded = None
        self.selected = 0

    @property
    def side(self) -> str:
        """Where the panel goes: beside the tile, on the side with room.

        Decided by column alone so both rows agree — a tile in the right
        columns would push a right-hand panel off screen. By *this menu's*
        columns, not the grid module's: the shelf is one column wide, and
        asking the grid's five about it gives an answer about a shape that is
        not on screen.
        """
        if self.columns == 1:
            # A list lives against the left edge and the whole right-hand side
            # is the art, so there is only one side with room.
            return "right"
        return "right" if (self.tile_index % self.columns) < self.columns - 2 else "left"

    @property
    def action(self) -> str:
        return self.actions[self.selected][1]

    def confirm(self) -> str | None:
        """Take the current row. Returns the verb for the client to run, or
        None when the row was about the menu itself."""
        verb = self.action
        if verb == STREAM:
            self.expanded = STREAM
            # The build Mods: names, so "ready" means that mod is built there.
            self.chooser = Chooser(f"{self.game.platform}/{self.game.id}", self.variant or "")
            self.selected = 1
            return None
        if verb == ASKING:
            return None
        if verb.startswith(("stream:", INSTALL_ON)):
            picked = self.choice(self.selected)
            return verb if picked is not None and picked.able else None
        if verb == RELEASES:
            self.expanded = RELEASES
            keys = [g.key for g in self.releases]
            self.selected = keys.index(self.game.key) + 1 if self.game.key in keys else 1
            return None
        if verb in (MODS, VERSIONS):
            self.open_list(verb)
            return None
        if verb.startswith(GROUP_ROW):
            self.group = verb[len(GROUP_ROW) :]
            self.open_list(GROUP)
            return None
        if verb == BACK:
            self.close_list()
            return None
        if verb.startswith(("variant:", "version:")):
            self.choose(verb)
            return None
        if verb == DONT_ASK:
            self.dont_ask = not self.dont_ask
            return None
        return verb

    def move(self, delta: int) -> None:
        self.selected = max(0, min(len(self.actions) - 1, self.selected + delta))

    def select(self, index: int) -> bool:
        """The pointer's way in. False for a row that is not there."""
        if not 0 <= index < len(self.actions):
            return False
        self.selected = index
        return True


def size_words(size: int) -> str:
    """A download as a person reads it: 2.1 GB, 640 MB."""
    if size >= 1_000_000_000:
        return f"{size / 1_000_000_000:.1f} GB"
    return f"{max(1, round(size / 1_000_000))} MB"
