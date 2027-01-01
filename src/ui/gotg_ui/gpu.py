"""This machine's graphics card vendor, by the client's rule (src/client/env/gpu.sh)."""

from __future__ import annotations

import os
from collections.abc import Mapping
from pathlib import Path

# PCI vendor ids, in the order one card wins over another beside it.
VENDORS = (("0x10de", "nvidia"), ("0x1002", "amd"), ("0x8086", "intel"))


def vendor(environ: Mapping[str, str] = os.environ) -> str:
    """nvidia | amd | intel | unknown; GOTG_GPU_VENDOR wins, GOTG_DRM_DIR stands in for /sys/class/drm."""
    if environ.get("GOTG_GPU_VENDOR"):
        return environ["GOTG_GPU_VENDOR"]
    drm = Path(environ.get("GOTG_DRM_DIR") or "/sys/class/drm")
    seen = set()
    for card in drm.glob("card*/device/vendor"):
        try:
            seen.add(card.read_text().split()[0])
        except (OSError, IndexError):
            continue
    return next((name for pci, name in VENDORS if pci in seen), "unknown")
