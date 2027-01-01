"""The card vendor the picker reads, by the rule of the client's env/gpu.sh."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

import pytest

from gotg_ui.gpu import vendor


def drm(tmp_path, *cards):
    for n, pci in enumerate(cards):
        (tmp_path / f"card{n}" / "device").mkdir(parents=True)
        (tmp_path / f"card{n}" / "device" / "vendor").write_text(pci + "\n")
    return {"GOTG_DRM_DIR": str(tmp_path)}


@pytest.mark.parametrize(
    ("cards", "said"),
    [
        (("0x1002",), "amd"),
        # An NVIDIA card wins over a Ryzen's iGPU, an AMD card over Intel's.
        (("0x1002", "0x10de"), "nvidia"),
        (("0x8086", "0x1002"), "amd"),
        (("0x8086",), "intel"),
        ((), "unknown"),
    ],
)
def test_the_card_beats_the_igpu_beside_it(tmp_path, cards, said):
    assert vendor(drm(tmp_path, *cards)) == said


def test_gotg_gpu_vendor_wins(tmp_path):
    assert vendor({**drm(tmp_path, "0x1002"), "GOTG_GPU_VENDOR": "nvidia"}) == "nvidia"


@pytest.mark.parametrize("cards", [("0x1002",), ("0x1002", "0x10de"), ("0x8086", "0x1002"), ("0x8086",), ()])
def test_the_client_reads_the_same_card(tmp_path, cards):
    bash = shutil.which("bash")
    if bash is None:
        pytest.skip("no bash")
    script = Path(__file__).resolve().parents[2] / "src" / "client" / "env" / "gpu.sh"
    env = {"PATH": os.environ.get("PATH", ""), **drm(tmp_path, *cards)}
    said = subprocess.run(
        [bash, "-c", '. "$1"; gotg_gpu_vendor', "_", str(script)], env=env, capture_output=True, text=True, check=True
    )
    assert said.stdout.strip() == vendor(env)
