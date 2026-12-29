"""The real picker, headless, pressed by keys (test_adopted_play.py); prints what it hands the client.

usage: picker_keys.py CATALOG KEYS -- KEYS is a JSON list: a pygame key name, or seconds to wait.
"""

from __future__ import annotations

import json
import os
import sys
import threading
import time

import pygame

from gotg_ui import app
from gotg_ui.catalog import Library, load

PATIENCE = 30.0


def press(keys: list) -> None:
    time.sleep(2.0)
    for key in keys:
        if isinstance(key, (int, float)):
            time.sleep(key)
            continue
        code = getattr(pygame, "K_" + key)
        pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=code, mod=0, unicode=""))
        pygame.event.post(pygame.event.Event(pygame.KEYUP, key=code, mod=0))
        time.sleep(0.3)
    time.sleep(PATIENCE)
    print(json.dumps({"chosen": None, "why": "nothing chosen"}), flush=True)
    os._exit(3)


def main() -> None:
    threading.Thread(target=press, args=(json.loads(sys.argv[2]),), daemon=True).start()
    chosen = app.run(Library(load(sys.argv[1])))
    if chosen is None:
        print(json.dumps({"chosen": None, "why": "quit"}), flush=True)
        os._exit(3)
    game, verb, variant, version = chosen
    print(json.dumps({"chosen": [f"{game.platform}/{game.id}", verb, variant, version]}), flush=True)
    os._exit(0)


if __name__ == "__main__":
    main()
