"""GOTG's window while the client runs a game: the runner, and B to stop it.

Drawn only while it has the focus, or while the game is still starting,
when the window is what is on screen. Under the game's window a
vsynced present can block for as long as the window is hidden, and a loop
blocked there would not see the game end. So it only pumps events then.
Pads are open only while it listens too: the game is the one reading them
otherwise, and a Deck's controls are hidraw that two SDLs would share.
"""

from __future__ import annotations

import os
import signal
import subprocess
import sys
import time
from collections.abc import Callable

from . import starting
from .staying import STARTING, STOPPING, Stay

FPS = 30
IDLE_SECONDS = 0.1


def stay(title: str, path: str | None, child: subprocess.Popen, going: Callable[[], bool]) -> None:
    """Keep the window up until `child` ends or `going` (the session is ending)."""
    try:
        import pygame
    except ImportError:
        pygame = None
    shown = _window() if pygame is not None else None
    if shown is None:
        while child.poll() is None and not going():
            time.sleep(IDLE_SECONDS)
        return

    from . import danstick as danstick_mod
    from . import draw_staying, intents, keys, pads, trace

    sticks = None
    # Read-only: who is seated, for the keyboard rule. The overlay keeps seating.
    seats = danstick_mod.Danstick()
    seats.connect()
    state = Stay(title, time.monotonic())
    began = state.began
    signalled = killed = aside = False
    try:
        while child.poll() is None and not going():
            now = time.monotonic()
            state = state.heard(starting.said(path) if path else None)
            focused = bool(pygame.key.get_focused())
            state = state.focus(focused, now)
            if state.stuck(focused, now) and not aside:
                trace.say("stay-aside")
                shown.fullscreen(False)
                aside = True
            listens = state.listens(focused, now)
            if listens and sticks is None:
                sticks = pads.init()
            elif not listens and sticks is not None:
                sticks.close_all()
                sticks = None
            for _ in seats.poll():
                pass
            for event in pygame.event.get():
                shown.mouse(event)
                if event.type == pygame.JOYDEVICEADDED:
                    if sticks is not None:
                        sticks.add(event.device_index)
                    continue
                if event.type == pygame.JOYDEVICEREMOVED:
                    if sticks is not None:
                        sticks.remove(event.instance_id)
                    continue
                if event.type == pygame.QUIT:
                    state = state.press("back", now)
                    continue
                # A press in the game must never reach this window.
                if not listens:
                    continue
                kind = _kind(pygame, event, keys.drives(seats.players, seats.connected), intents, pads)
                if kind is not None:
                    before = state.phase(now)
                    state = state.press(kind, now)
                    trace.say("stay-press", press=kind, was=before, phase=state.phase(now))

            if state.phase(now) == STOPPING and not signalled:
                signalled = _signal(child, signal.SIGTERM)
            if state.kill_due(now) and not killed:
                killed = _signal(child, signal.SIGKILL)

            if focused or state.phase(now) == STARTING:
                draw_staying.draw(shown.surface, state.words(now), now - began)
                shown.present()
                time.sleep(max(0.0, 1 / FPS - (time.monotonic() - now)))
            else:
                time.sleep(IDLE_SECONDS)
    finally:
        if aside:
            shown.fullscreen(True)
        seats.close()
        pads.drop_repeats()


def _kind(pygame, event, keyboard: bool, intents, pads) -> str | None:
    """ "back" or "ok" from a seated pad, or a seated keyboard; None for anything else."""
    if event.type == pygame.KEYDOWN:
        return intents.intent(key=event.key).kind if keyboard else None
    if event.type in (pygame.CONTROLLERBUTTONDOWN, pygame.JOYBUTTONDOWN):
        return intents.intent(button=pads.button(event)).kind
    return None


def _signal(child: subprocess.Popen, signum: int) -> bool:
    try:
        os.killpg(child.pid, signum)
    except OSError as error:
        print(f"gotg-ui: could not stop the game: {error}", file=sys.stderr)
    return True


def _window():
    """The session's window, or None where none can be had."""
    import pygame

    from . import config, display, theme

    pygame.init()
    try:
        return display.session(theme.WINDOW, fullscreen=config.fullscreen())
    except (pygame.error, RuntimeError) as error:
        print(f"gotg-ui: no window while the game runs: {error}", file=sys.stderr)
        return None
