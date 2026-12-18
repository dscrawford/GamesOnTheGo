"""The picker's way into a game and back, as a process of its own (test_leaving.py).

What app.py and __main__ do around a game, with the real pieces: the daemon
started fresh and following this pid, the pad rule, the overlay's `seating`
(Listening, as in test_controllers.py), and `launch.play_and_wait`. No grid,
no window. One JSON line on stdout for each thing that happens.

usage: picker_stand_in.py GO STOP -- the game starts once GO exists; back in
the picker, it watches the pads until STOP exists.
"""

from __future__ import annotations

import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import pygame  # noqa: E402
from test_controllers import Listening  # noqa: E402

from gotg_ui import pads  # noqa: E402
from gotg_ui.catalog import Game  # noqa: E402
from gotg_ui.danstick import Danstick, ensure_daemon  # noqa: E402
from gotg_ui.launch import play_and_wait  # noqa: E402

PATIENCE = 20.0


def say(**fields) -> None:
    print(json.dumps(fields), flush=True)


def socket_path() -> str:
    return os.path.join(os.environ["XDG_RUNTIME_DIR"], "danstick", "danstick.sock")


class Grid:
    """The picker's controller half while it is up: danstick, seating, the pads."""

    def __init__(self) -> None:
        pygame.init()
        pygame.display.set_mode((64, 64))
        self.sticks = pads.init()
        self.danstick = Danstick(socket_path())
        end = time.monotonic() + PATIENCE
        while not self.danstick.connect() and time.monotonic() < end:
            time.sleep(0.1)
        self.listening = Listening()
        self.said_players: list[int] | None = None

    def frame(self) -> None:
        for event in self.danstick.poll():
            self.listening.apply(event)
        wanted = self.listening.wanted()
        if wanted is not None:
            self.danstick.send(wanted)
        players = sorted(p.get("player") for p in self.danstick.players)
        if players != self.said_players:
            self.said_players = players
            say(event="players", players=players, following=self.danstick.state.get("following"))
        for event in pygame.event.get():
            if event.type == pygame.JOYDEVICEADDED:
                self.sticks.add(event.device_index)
            elif event.type == pygame.JOYDEVICEREMOVED:
                self.sticks.remove(event.instance_id)
            else:
                name = pads.button(event)
                if name is not None:
                    say(event="pressed", button=name)

    def until(self, path: str) -> None:
        end = time.monotonic() + 120
        while not os.path.exists(path) and time.monotonic() < end:
            self.frame()
            time.sleep(0.02)

    def close(self) -> None:
        # What run() gives back before a game: the socket, the window, SDL.
        self.danstick.close()
        pygame.quit()


def main() -> int:
    go, stop = sys.argv[1], sys.argv[2]
    os.environ.setdefault("DANSTICK_NO_AUTOSETUP", "1")
    os.environ.setdefault("DANSTICK_NO_AUTOATTACH", "1")
    trouble = ensure_daemon(fresh=True, follow=os.getpid())
    say(event="ready", pid=os.getpid(), trouble=trouble)
    grid = Grid()
    grid.until(go)
    grid.close()

    word = play_and_wait(Game(id="usa.e2e", platform="n64", title="E2E", handler="single_file"))
    say(event="left", word=word, at=time.time())
    if word == "exit":
        return 0
    grid = Grid()
    say(event="back")
    grid.until(stop)
    grid.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
