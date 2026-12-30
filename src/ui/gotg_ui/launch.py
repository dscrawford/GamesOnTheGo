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
import sys
import time
from collections.abc import Callable

from . import leaving, starting, stay_window
from .catalog import Game


class LaunchError(Exception):
    """The client could not be started."""


def gotg_bin() -> str:
    """The client. On PATH from the wrapper, overridable for a test.

    An empty override is treated as unset: `GOTG_BIN=` in an environment file
    should fall back rather than try to exec the empty string.
    """
    return os.environ.get("GOTG_BIN") or "gotg"


def note(command: list[str]) -> None:
    """One line on stderr for a client command about to run.

    Steam's launcher sends stderr to gotg-ui.log, the only record a Deck in
    Game Mode keeps: which build a Play asked for has to be readable there
    without anybody having set GOTG_UI_TRACE beforehand.
    """
    words = " ".join(["gotg", *command[1:]])
    print(f"{time.strftime('%Y-%m-%dT%H:%M:%S')}: gotg-ui runs: {words}", file=sys.stderr, flush=True)


# The plain build's label in the chooser, the star and `gotg uninstall`. Never
# a build word for install or play: the client has no variant by that name.
PLAIN_BUILD = "plain"
# Verbs that, given no build, run the game's star instead of the plain game.
FOLLOWS_STAR = ("play", "install")
# Given no build, `steam add` writes the game's own entry, which asks.
NAMES_PLAIN = ("steam add",)


def build_word(verb: str, variant: str | None, game: Game | None = None) -> str | None:
    """The build argument for `gotg <verb>`: the variant; for the plain game none, or --plain past a starred mod."""
    if variant:
        return variant
    from . import stars  # here, not above: stars reads through client, which imports this module

    if verb in NAMES_PLAIN or (verb in FOLLOWS_STAR and game is not None and stars.star_of(game)):
        return "--plain"
    return None


def command_for(game: Game, verb: str = "play", variant: str | None = None, version: str | None = None) -> list[str]:
    """`gotg <verb> <platform>/<id> [variant]`.

    Qualified, always. Ids are unique per platform and not globally — the
    README's own example is snes/usa.bugs_life — and the grid is the one thing
    that knows which of them you were looking at when you pressed A. Passing a
    bare id throws that away and asks the client to guess.

    The variant rides in the same position for every verb, because the client
    takes it there for every verb: play, configure, steam add and uninstall all
    read `<id> [variant]`.
    """
    host = stream_host(verb)
    head = ["stream", "play", host] if host is not None else [verb]
    command = [gotg_bin(), *head, f"{game.platform}/{game.id}"]
    word = variant if host is not None else build_word(verb, variant, game)
    if word:
        command.append(word)
    # A flag rather than a position: the variant is the environment's name and
    # the version is the game's, and only one of them can be guessed from
    # where it sits.
    if version:
        command += ["--version", version]
    return command


STREAM_PREFIX = "stream:"


def stream_host(verb: str) -> str | None:
    """The host a `stream:<host>` verb streams from; None for any other verb."""
    return verb.removeprefix(STREAM_PREFIX) if verb.startswith(STREAM_PREFIX) else None


def play(game: Game, verb: str = "play", variant: str | None = None, version: str | None = None) -> None:
    """Replace this process with the client's verb — the game, or its
    emulator's settings screen. Returns only on failure."""
    command = command_for(game, verb, variant, version)
    note(command)
    try:
        os.execvp(command[0], command)
    except OSError as error:
        # execvp raises before it replaces anything, so this is reachable, and
        # it is the failure somebody will actually hit: the UI installed on a
        # machine where the client is not.
        raise LaunchError(f"could not start {command[0]}: {error}") from error


def play_and_wait(game: Game, verb: str = "play", variant: str | None = None, version: str | None = None) -> str:
    """Run the client's verb and wait for it; say `back` or `exit` (leaving.py)."""
    return run_and_wait(game, verb, variant, version)[0]


def run_and_wait(
    game: Game, verb: str = "play", variant: str | None = None, version: str | None = None
) -> tuple[str, str | None]:
    """Run the client's verb and wait for it: `back` or `exit` (leaving.py),
    and for a stream, the last line `gotg stream play` said (its result)."""
    command = command_for(game, verb, variant, version)
    streams = stream_host(verb) is not None
    where = leaving.leave_dir()
    word_file = os.path.join(where, "leave")
    said_file = os.path.join(where, "said")
    env = {**os.environ, "GOTG_LEAVE": word_file}
    starting_file = None
    if verb == "play":
        starting_file = env["GOTG_STARTING"] = starting.file_in(where)

    def hold(child: subprocess.Popen, going: Callable[[], bool]) -> None:
        # GOTG's window stays up for every launch: in Game Mode it is Steam's session.
        stay_window.stay(game.title, starting_file, child, going)

    try:
        try:
            # A group of its own, as the game led one when it was exec'd: the
            # overlay's last resort is a kill of the game's group, and this
            # process must not be in it.
            said = open(said_file, "w") if streams else None  # noqa: SIM115 - the child holds it
            note(command)
            try:
                child = subprocess.Popen(command, env=env, process_group=0, stdout=said)
            finally:
                if said is not None:
                    said.close()
        except OSError as error:
            raise LaunchError(f"could not start {command[0]}: {error}") from error
        stopped = _wait(child, hold)
        result = last_line(said_file) if streams else None
        if stopped:
            # Asked to go ourselves -- a session ending -- is out, whatever the overlay said.
            return leaving.EXIT, result
        return leaving.after(leaving.read_word(word_file)), result
    finally:
        shutil.rmtree(where, ignore_errors=True)


def last_line(path: str) -> str | None:
    """The last line of a file with something on it, printable; None for none."""
    try:
        with open(path, errors="replace") as text:
            lines = [line.strip() for line in text if line.strip()]
    except OSError:
        return None
    return "".join(c for c in lines[-1] if c.isprintable())[:120] if lines else None


def _wait(child: subprocess.Popen, hold: Callable[[subprocess.Popen, Callable[[], bool]], None] | None = None) -> bool:
    """Wait for the client, passing on a signal meant for the session. True when one came.
    `hold` runs first and is told when one has, so it can let go."""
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
        if hold is not None:
            hold(child, lambda: bool(came))
        child.wait()
    finally:
        for sig, handler in before.items():
            signal.signal(sig, handler)
    return bool(came)
