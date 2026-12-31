"""What GOTG's window says while a game runs, and the stop it can ask for.

The window never closes for a game: in Game Mode, Steam's session is GOTG's
window, and a gap in it sent Steam back to its library (#294). So it says
"Starting" while the client gets the game ready, then that the game is
running, under the game's own window. Anybody who comes back to it can stop
the game: B, then "Are you sure?", then A.
"""

from __future__ import annotations

from dataclasses import dataclass, replace

from . import starting
from .starting import ACK_SECONDS, STARTED

# The overlay's own grace for a stop (gotg-killswitch DEFAULT_GRACE_MS): time
# for an emulator to write its save on SIGTERM before it is killed.
GRACE_SECONDS = 5.0

# How long the game may be up with the focus still here before this window
# stands aside: sway keeps a fullscreen window over a new one that is not.
STUCK_SECONDS = 1.5

STARTING = "starting"
RUNNING = "running"
ASKING = "asking"
STOPPING = "stopping"


@dataclass(frozen=True)
class Stay:
    title: str
    began: float
    word: str | None = None
    asking: bool = False
    stopping_since: float | None = None
    # Whether the window has had the focus, and lost it since: the game took it.
    had: bool = False
    left: bool = False
    up_since: float | None = None

    def phase(self, now: float) -> str:
        if self.stopping_since is not None:
            return STOPPING
        if self.asking:
            return ASKING
        # A client older than GOTG_STARTING never says; past the wait, it is running.
        if self.word == STARTED or (self.word is None and now - self.began >= ACK_SECONDS):
            return RUNNING
        return STARTING

    def heard(self, word: str | None) -> Stay:
        return self if word == self.word or word is None else replace(self, word=word)

    def focus(self, focused: bool, now: float) -> Stay:
        state = self
        if state.up_since is None and state.phase(now) == RUNNING:
            state = replace(state, up_since=now)
        if focused:
            return state if state.had else replace(state, had=True)
        return replace(state, left=True) if state.had and not state.left else state

    def stuck(self, focused: bool, now: float) -> bool:
        """Whether the game has been up a while and the focus never went to it."""
        return focused and not self.left and self.up_since is not None and now - self.up_since >= STUCK_SECONDS

    def listens(self, focused: bool, now: float) -> bool:
        """Whether presses on this window count.

        Once the game is up, only after the focus has left and come back: a
        compositor that left it here would otherwise hear the game's B and A.
        """
        return focused and (self.left or self.phase(now) == STARTING)

    def press(self, kind: str, now: float) -> Stay:
        """`kind` is an intent's: B asks, and only A on the question stops."""
        if self.stopping_since is not None:
            return self
        if self.asking:
            if kind == "ok":
                return replace(self, asking=False, stopping_since=now)
            if kind == "back":
                return replace(self, asking=False)
            return self
        return replace(self, asking=True) if kind == "back" else self

    def kill_due(self, now: float) -> bool:
        return self.stopping_since is not None and now - self.stopping_since >= GRACE_SECONDS

    def words(self, now: float) -> tuple[str, str]:
        phase = self.phase(now)
        step = starting.step(self.word)
        if phase == STOPPING:
            if step is not None:
                return f"Stopping {self.title}", "Its setup starts over next time."
            return f"Stopping {self.title}", "Giving it a moment to save."
        if phase == ASKING and step is not None:
            return f"Stop {self.title}?", "Are you sure?   A  Stop the setup     B  Keep going"
        if phase == ASKING:
            return f"Stop {self.title}?", "Are you sure?   A  Stop the game     B  Keep playing"
        if phase == RUNNING:
            return f"{self.title} is running", "B  Stop the game"
        if step is not None:
            # Minutes of it on a first launch: say the way out too.
            return f"Starting {self.title}", f"{step}     B  Stop"
        return f"Starting {self.title}", "Getting it ready. The game opens next."
