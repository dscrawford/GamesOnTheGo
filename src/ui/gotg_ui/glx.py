"""Whether an X server can give the picker an accelerated renderer, asked before SDL is."""

from __future__ import annotations

import ctypes
import ctypes.util


def renderer_options(driver: str, glx: bool | None) -> dict[str, int]:
    """What to ask SDL's renderer for: software on an X server known to lack GLX.

    Asking for an accelerated one there segfaulted in a cluster session (cage's
    Xwayland, no GLX), past anything Python could catch. Unknown is not
    missing: a probe that cannot run leaves SDL to choose, as before.
    """
    if driver == "x11" and glx is False:
        return {"accelerated": 0}
    return {}


def has_glx() -> bool | None:
    """Whether $DISPLAY's server offers GLX; None if libX11 or the server cannot be asked."""
    name = ctypes.util.find_library("X11") or "libX11.so.6"
    try:
        x11 = ctypes.CDLL(name)
    except OSError:
        return None
    x11.XOpenDisplay.restype = ctypes.c_void_p
    x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x11.XQueryExtension.argtypes = [ctypes.c_void_p, ctypes.c_char_p] + [ctypes.POINTER(ctypes.c_int)] * 3
    x11.XCloseDisplay.argtypes = [ctypes.c_void_p]
    display = x11.XOpenDisplay(None)
    if not display:
        return None
    try:
        codes = [ctypes.c_int() for _ in range(3)]
        return bool(x11.XQueryExtension(display, b"GLX", *(ctypes.byref(c) for c in codes)))
    finally:
        x11.XCloseDisplay(display)
