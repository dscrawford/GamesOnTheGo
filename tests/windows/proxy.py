"""gotg-proxy for gotg.exe's tests on Windows (.github/workflows/windows.yml).

The service opens files with POSIX flags Windows lacks; there, binary and
not inherited is what they mean."""

import os
import sys

if not hasattr(os, "O_NOFOLLOW"):
    os.O_NOFOLLOW = 0
if not hasattr(os, "O_CLOEXEC"):
    os.O_CLOEXEC = os.O_BINARY | os.O_NOINHERIT
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "src"))

import stat  # noqa: E402
from pathlib import Path  # noqa: E402

from gotg import catalog  # noqa: E402
from gotg.service import routes_files  # noqa: E402
from gotg.service.cli import main  # noqa: E402


def _open_if(path, ok):
    """An fd for path when ok(its realpath) holds: the /proc re-check, without /proc."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_BINARY", 0))
    except OSError:
        return None
    if not stat.S_ISREG(os.fstat(fd).st_mode) or not ok(Path(os.path.realpath(path))):
        os.close(fd)
        return None
    return fd


catalog.CatalogStore._open_row = lambda self, path: _open_if(
    path, lambda r: any(r.is_relative_to(x) for x in self.roots)
)
routes_files.open_contained = lambda path, root: _open_if(
    path, lambda r: r.is_relative_to(Path(os.path.realpath(root)))
)

sys.exit(main())
