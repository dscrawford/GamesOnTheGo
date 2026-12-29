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

from gotg.service.cli import main  # noqa: E402

sys.exit(main())
