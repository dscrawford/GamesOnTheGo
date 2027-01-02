#!/usr/bin/env python3
"""A Switch game as the extracted files the static recomps read.

Savage Wind decrypts nothing: it wants `exefs/`, `romfs/` with the update
merged in, and each DLC's RomFS as `aoc<N>/`. This finds the base program, the
update asked for and the DLC among an install's containers (content.py), gives
hactool the tickets' title keys, and lets it merge the update's BKTR section
over the base.

    extract.py --keys prod.keys --hactool <bin> --version <title version> --out <dir> <install dir>
"""

from __future__ import annotations

import argparse
import os
import struct
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import content  # noqa: E402

# A common ticket: the RSA-2048 signature block, then the title key block and
# the rights id at these offsets.
TICKET_TITLE_KEY = 0x180
TICKET_RIGHTS_ID = 0x2A0
DLC_BASE = 0x1000


@dataclass(frozen=True)
class Nca:
    container: Path
    entry: content.Entry
    header: content.NcaHeader


def _entries(fh, path: Path) -> list[content.Entry]:
    if path.suffix.lower() == ".nsp":
        return content._partition(fh, 0, hfs=False)
    return content._nca_entries(fh, path)


def scan(containers: list[Path], keys: dict[str, bytes]) -> tuple[list[Nca], dict[bytes, bytes]]:
    """Every program and public-data NCA, and every ticket's (rights id, title key)."""
    ncas: list[Nca] = []
    tickets: dict[bytes, bytes] = {}
    for path in containers:
        with path.open("rb") as fh:
            for entry in _entries(fh, path):
                name = entry.name.lower()
                if name.endswith(".tik") and entry.size >= TICKET_RIGHTS_ID + 0x10:
                    tik = content._read(fh, entry.offset, TICKET_RIGHTS_ID + 0x10)
                    tickets[tik[TICKET_RIGHTS_ID:]] = tik[TICKET_TITLE_KEY : TICKET_TITLE_KEY + 0x10]
                elif name.endswith(".nca"):
                    header = content._nca_header(fh, entry, keys)
                    if header and header.content_type in (content.CONTENT_PROGRAM, content.CONTENT_PUBLIC_DATA):
                        ncas.append(Nca(path, entry, header))
    return ncas, tickets


def version_of(containers: list[Path], keys: dict[str, bytes], patch_id: int) -> dict[Path, int]:
    found = {}
    for path in containers:
        version = content.inspect(path, keys).patches.get(patch_id)
        if version is not None:
            found[path] = version
    return found


def copy_out(nca: Nca, target: Path) -> None:
    """The NCA's bytes on their own; copy_file_range shares extents where the disk can."""
    with nca.container.open("rb") as src, target.open("wb") as dst:
        offset, left = nca.entry.offset, nca.entry.size
        while left:
            done = os.copy_file_range(src.fileno(), dst.fileno(), left, offset)
            if done == 0:
                raise content.ContentError(f"{nca.container.name} ends inside {nca.entry.name}")
            offset += done
            left -= done


def hactool(binary: str, keys: Path, titlekeys: Path, *args: str) -> None:
    env = dict(os.environ, MNG_TITLE_KEYS=str(titlekeys))
    cmd = [binary, "-x", "-y", "--disablekeywarns", "-k", str(keys), *args]
    proc = subprocess.run(cmd, env=env, capture_output=True, text=True, errors="replace")
    # hactool exits 0 on most failures; the port's setup checks every file it wrote.
    if proc.returncode or "Invalid BKTR" in proc.stderr or "Error:" in proc.stderr:
        sys.stderr.write(proc.stdout[-2000:] + proc.stderr[-2000:])
        raise content.ContentError(f"hactool failed on {args[-1]}")


def extract(install: Path, keys_path: Path, binary: str, version: int, out: Path) -> None:
    keys = content.load_keys(keys_path)
    containers = content._containers(install)
    ncas, tickets = scan(containers, keys)
    # Program index 0 only: a multi-program game's others are not the game.
    programs = [n for n in ncas if n.header.content_type == content.CONTENT_PROGRAM and not n.header.title_id & 0xF]
    base = next((n for n in programs if not n.header.title_id & 0x800), None)
    if base is None:
        raise content.ContentError(f"no base program in {install}")
    app = base.header.title_id
    updates = version_of(containers, keys, app | 0x800)
    wanted = [p for p, v in updates.items() if v == version]
    if not wanted:
        have = ", ".join(f"v{v}" for v in sorted(updates.values())) or "none"
        raise content.ContentError(f"no update v{version} for {app:016x} (have {have})")
    update = next(n for n in programs if n.container == wanted[0] and n.header.title_id == app | 0x800)
    dlc = {
        n.header.title_id - app - DLC_BASE: n
        for n in ncas
        if n.header.content_type == content.CONTENT_PUBLIC_DATA and 0 < n.header.title_id - app - DLC_BASE < 0x1000
    }

    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix=".extract-", dir=out) as tmp:
        work = Path(tmp)
        titlekeys = work / "title.keys"
        titlekeys.write_text("".join(f"{r.hex()} = {k.hex()}\n" for r, k in tickets.items()))
        base_nca, update_nca = work / "base.nca", work / "update.nca"
        print("  copying the base and update programs", file=sys.stderr, flush=True)
        copy_out(base, base_nca)
        copy_out(update, update_nca)
        print(f"  merging update v{version} into the RomFS", file=sys.stderr, flush=True)
        hactool(
            binary,
            keys_path,
            titlekeys,
            f"--basenca={base_nca}",
            f"--exefsdir={out / 'exefs'}",
            f"--romfsdir={out / 'romfs'}",
            str(update_nca),
        )
        base_nca.unlink()
        update_nca.unlink()
        for index, nca in sorted(dlc.items()):
            print(f"  extracting DLC {index}", file=sys.stderr, flush=True)
            target = work / f"aoc{index}.nca"
            copy_out(nca, target)
            hactool(binary, keys_path, titlekeys, f"--romfsdir={out / f'aoc{index}'}", str(target))
            target.unlink()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--keys", type=Path, required=True)
    parser.add_argument("--hactool", required=True)
    parser.add_argument("--version", type=int, required=True, help="the update's title version (1114112 is 1.9.0)")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("install", type=Path)
    args = parser.parse_args(argv)
    try:
        extract(args.install, args.keys, args.hactool, args.version, args.out)
    except (content.ContentError, OSError, struct.error, ValueError) as error:
        print(f"switch-extract: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
