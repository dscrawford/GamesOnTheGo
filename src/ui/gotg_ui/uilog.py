"""gotg-ui.log, for what a picker started outside Steam would otherwise say to nobody.

Steam's launcher sends stderr there already (cmd-steam.sh); dmenu sends it nowhere.
"""

from __future__ import annotations

import os
import sys
import time
from pathlib import Path

from .variants import state_dir


def path() -> Path:
    return state_dir() / "logs" / "gotg-ui.log"


def _stderr_is(where: Path) -> bool:
    try:
        err, log = os.fstat(2), os.stat(where)
    except OSError:
        return False
    return (err.st_dev, err.st_ino) == (log.st_dev, log.st_ino)


def say(line: str, where: Path | None = None) -> None:
    """One line on stderr and in the log: once, when stderr already is the log. Never raises."""
    where = where or path()
    stamped = f"{time.strftime('%Y-%m-%dT%H:%M:%S')}: {line}"
    try:
        print(stamped, file=sys.stderr, flush=True)
    except (OSError, ValueError, AttributeError):
        pass
    if _stderr_is(where):
        return
    try:
        where.parent.mkdir(parents=True, exist_ok=True)
        with open(where, "a", encoding="utf-8") as log:
            log.write(stamped + "\n")
    except OSError:
        pass
