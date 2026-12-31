"""`gotg-ui` — the grid, from the catalog the client already cached."""

from __future__ import annotations

import argparse
import sys

from .catalog import CatalogError, Library, default_cache_path, load


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="gotg-ui",
        description="Pick a game from a grid, and play it.",
    )
    parser.add_argument(
        "--catalog",
        metavar="FILE",
        default=None,
        help=f"the cached catalog (default: {default_cache_path()})",
    )
    parser.add_argument("--platform", metavar="P", default=None, help="only this platform")
    parser.add_argument("--search", metavar="TEXT", default=None, help="only games matching this, in id or title")
    parser.add_argument(
        "--region",
        metavar="R",
        default=None,
        choices=["usa", "eur", "jpn", "world"],
        help="only this region — world releases are region-free and always included",
    )
    parser.add_argument(
        "--installed",
        action="store_true",
        help="only games that are downloaded here",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="print the first page and exit, without opening a window",
    )
    parser.add_argument(
        "--refresh",
        action="store_true",
        help="forget the cached art for these games, misses included, and look again",
    )
    parser.add_argument(
        "--play",
        metavar="ID",
        default=None,
        help="skip the grid and hand this id straight to the client, as picking it would",
    )
    parser.add_argument(
        "--choose",
        metavar="ID",
        default=None,
        help="ask which build of this game to play, then play it: what `gotg play <id>` opens for a game with mods",
    )
    args = parser.parse_args(argv)

    import os

    from .restart import RESTARTED_ENV

    if os.environ.pop(RESTARTED_ENV, "") == "1":
        from . import uilog

        uilog.say(f"gotg-ui: restarted as {os.environ.get('GOTG_UI_SELF') or 'a checkout'}")

    try:
        games = load(args.catalog)
    except CatalogError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    library = _view(games, args)

    if args.refresh:
        # Nothing here expires on its own — a game with no art is remembered
        # as having none for good — so this is the only way back to the
        # network, and it is deliberately scoped by the same filters.
        from .art import ArtStore

        store = ArtStore()
        for game in library.games:
            store.forget(game)
        print(f"forgot cached art for {len(library)} game(s)", file=sys.stderr)

    # A way to see what the grid would show from a terminal — over ssh, in a
    # test, or on a machine with no display at all, which is every CI runner.
    if args.list:
        for game in library.page(0):
            print(f"{game.platform:<9} {game.id:<40} {game.title}")
        print(f"page 1 of {library.pages} · {len(library)} games", file=sys.stderr)
        return 0

    if args.play or args.choose:
        # The same handoff picking a game makes, reachable without a screen.
        want = args.play or args.choose
        found = [g for g in library.games if want in (g.id, f"{g.platform}/{g.id}")]
        if not found:
            print(f"error: no game in the catalog is {want!r}", file=sys.stderr)
            return 2
        if len({g.platform for g in found}) > 1:
            names = ", ".join(sorted(f"{g.platform}/{g.id}" for g in found))
            print(f"error: {want!r} is on more than one platform — say which: {names}", file=sys.stderr)
            return 2
        if args.choose:
            return _choose(found[0])
        return _play(found[0])

    from . import alone

    if alone.claim() is None:
        print(f"gotg-ui: already open (pid {alone.holder()}); leaving its session alone", file=sys.stderr)
        alone.tell()
        return 0

    from .app import run  # imported here so --list and --play need no display
    from .leaving import EXIT
    from .restart import Restart

    # A game played from the grid comes back to it, unless the overlay's Exit
    # GOTG (or the session ending) said otherwise.
    told = None
    def reload() -> Library:
        return _view(load(args.catalog), args)

    while True:
        chosen = run(library, installed_only=args.installed, told=told, reload=reload)
        if chosen is None:
            return 0
        if isinstance(chosen, Restart):
            # Back only when it could not happen: the grid again, saying so.
            told = _restart(chosen)
            continue
        word, told = _play_and_wait(*chosen)
        if word == EXIT:
            return 0
        # A refresh before the game, or the update check's own, moved the cache.
        try:
            library = reload()
        except CatalogError as error:
            print(f"gotg-ui: keeping the catalog it had: {error}", file=sys.stderr)


def _choose(game) -> int:
    """The chooser: the game's menu alone, then the build picked, played as this pid."""
    from . import alone

    if alone.claim() is None:
        # A picker is open and holds the session: the launch takes the game's default rather than wait.
        print(f"gotg-ui: already open (pid {alone.holder()}); playing the default build", file=sys.stderr)
        return _play_default(game)

    from .app import run
    from .restart import Restart

    told = None
    while True:
        chosen = run(Library([game]), choose=game, told=told)
        if chosen is None:
            return 0
        if not isinstance(chosen, Restart):
            return _play(*chosen)
        told = _restart(chosen)


def _play_default(game) -> int:
    """`gotg play <id>` with nothing asked: the star, else the game's default."""
    import os

    from .launch import gotg_bin

    command = [gotg_bin(), "play", f"{game.platform}/{game.id}"]
    try:
        os.execvp(command[0], command)
    except OSError as error:
        print(f"error: could not start {command[0]}: {error}", file=sys.stderr)
    return 2


def _view(games, args) -> Library:
    """The catalog as the command line narrowed it."""
    library = Library(games).filter(platform=args.platform, search=args.search, region=args.region)
    if args.installed:
        from .installed import installed_games

        here = installed_games()
        library = Library([g for g in library.games if g.key in here], library.per_page)
    return library


def _restart(restart) -> str:
    """Become the newer picker `gotg update self` left at the root Steam
    starts. Comes back only when that cannot happen, with the chip's sentence:
    from dmenu a picker that exits says nothing to anybody."""
    import os

    from . import display, plans, uilog
    from .launch import LaunchError
    from .restart import RESTARTED_ENV, exec_restart, preflight

    why = preflight(restart.root)
    if why is None:
        uilog.say(f"gotg-ui: restarting into {restart.root}")
        # The new picker opens its own window; this one must not outlive the exec.
        display.close()
        os.environ[RESTARTED_ENV] = "1"
        try:
            exec_restart(restart)
        except LaunchError as error:
            why = str(error)
        os.environ.pop(RESTARTED_ENV, None)
    failed = plans.plan_restart_failed(restart.root, why)
    uilog.say(failed.log)
    return failed.told


def _play_and_wait(
    game, verb: str = "play", variant: str | None = None, version: str | None = None
) -> tuple[str, str | None]:
    """Play from the grid and wait; back to the grid when the client could not
    start. Also what a stream said last, for the chip."""
    from .launch import LaunchError, run_and_wait
    from .leaving import BACK

    try:
        return run_and_wait(game, verb, variant, version)
    except LaunchError as error:
        print(f"error: {error}", file=sys.stderr)
        return BACK, str(error) if verb.startswith("stream:") else None


def _play(game, verb: str = "play", variant: str | None = None, version: str | None = None) -> int:
    """Hand off, and only come back if the client could not be started."""
    from .launch import LaunchError, play

    try:
        play(game, verb, variant, version)
    except LaunchError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    return 0  # unreachable: play() replaced this process


if __name__ == "__main__":  # pragma: no cover
    sys.exit(main())
