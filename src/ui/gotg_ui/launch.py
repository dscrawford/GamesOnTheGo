"""Handing a game to the client.

From the grid the client is spawned and waited on, so the picker can come back
when the game is over (leaving.py): its pid is the danstick session's, and the
game is a child of it, so the seats outlive the game. `--play`, a single game
with no grid behind it, still execs.

Nothing here knows how a game runs. `gotg play` already resolves the
environment, builds it, downloads what is missing and pulls the saves, and all
of that is covered by the client's own suite.
"""

from __future__ import annotations

import os
import shutil
import signal
import subprocess

from . import leaving
from .catalog import Game


class LaunchError(Exception):
    """The client could not be started."""


def gotg_bin() -> str:
    """The client. On PATH from the wrapper, overridable for a test.

    An empty override is treated as unset: `GOTG_BIN=` in an environment file
    should fall back rather than try to exec the empty string.
    """
    return os.environ.get("GOTG_BIN") or "gotg"


def command_for(
    game: Game, verb: str = "play", variant: str | None = None, version: str | None = None
) -> list[str]:
    """`gotg <verb> <platform>/<id> [variant]`.

    Qualified, always. Ids are unique per platform and not globally — the
    README's own example is snes/usa.bugs_life — and the grid is the one thing
    that knows which of them you were looking at when you pressed A. Passing a
    bare id throws that away and asks the client to guess.

    The variant rides in the same position for every verb, because the client
    takes it there for every verb: play, configure, steam add and uninstall all
    read `<id> [variant]`.
    """
    command = [gotg_bin(), verb, f"{game.platform}/{game.id}"]
    if variant:
        command.append(variant)
    # A flag rather than a position: the variant is the environment's name and
    # the version is the game's, and only one of them can be guessed from
    # where it sits.
    if version:
        command += ["--version", version]
    return command


def play(game: Game, verb: str = "play", variant: str | None = None, version: str | None = None) -> None:
    """Replace this process with the client's verb — the game, or its
    emulator's settings screen. Returns only on failure."""
    command = command_for(game, verb, variant, version)
    try:
        os.execvp(command[0], command)
    except OSError as error:
        # execvp raises before it replaces anything, so this is reachable, and
        # it is the failure somebody will actually hit: the UI installed on a
        # machine where the client is not.
        raise LaunchError(f"could not start {command[0]}: {error}") from error


def play_and_wait(
    game: Game, verb: str = "play", variant: str | None = None, version: str | None = None
) -> str:
    """Run the client's verb and wait for it; say `back` or `exit` (leaving.py)."""
    command = command_for(game, verb, variant, version)
    where = leaving.leave_dir()
    word_file = os.path.join(where, "leave")
    try:
        try:
            # A group of its own, as the game led one when it was exec'd: the
            # overlay's last resort is a kill of the game's group, and this
            # process must not be in it.
            child = subprocess.Popen(command, env={**os.environ, "GOTG_LEAVE": word_file}, process_group=0)
        except OSError as error:
            raise LaunchError(f"could not start {command[0]}: {error}") from error
        stopped = _wait(child)
        if stopped:
            # Asked to go ourselves -- a session ending -- is out, whatever the overlay said.
            return leaving.EXIT
        return leaving.after(leaving.read_word(word_file))
    finally:
        shutil.rmtree(where, ignore_errors=True)


def _wait(child: subprocess.Popen) -> bool:
    """Wait for the client, passing on a signal meant for the session. True when one came."""
    came: list[int] = []

    def forward(signum, _frame) -> None:
        came.append(signum)
        try:
            os.killpg(child.pid, signum)
        except OSError:
            pass

    wanted = (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)
    before = {sig: signal.signal(sig, forward) for sig in wanted}
    try:
        child.wait()
    finally:
        for sig, handler in before.items():
            signal.signal(sig, handler)
    return bool(came)
