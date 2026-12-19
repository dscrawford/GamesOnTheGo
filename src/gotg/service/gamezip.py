"""A whole game as one stored (uncompressed) zip, built while it streams.

Every header is a function of the member names, sizes and mtimes, so the
archive's length is known before the first byte. Only the CRC-32s are not: the
catalog keeps sha256, so each one is computed as its member streams and written
in a data descriptor after it (flag bit 3). ZIP64 records appear only where a
size, an offset or the entry count needs them.
"""

from __future__ import annotations

import struct
import time
import zlib
from collections.abc import Callable, Iterator
from dataclasses import dataclass

# A field at or above its limit is written as the marker and carried in a ZIP64 record.
MARK32, MARK16 = 0xFFFFFFFF, 0xFFFF
ZIP64_AT = MARK32
MAX_ENTRIES = MARK16
CHUNK = 1 << 20

FLAGS = 0x0808  # bit 3: sizes and CRC follow the data; bit 11: names are UTF-8
UNIX_FILE = 0o100644 << 16
MADE_BY = (3 << 8) | 45  # unix, spec 4.5


@dataclass(frozen=True)
class Member:
    name: str  # the path inside the archive
    size: int
    mtime: float

    @property
    def zip64(self) -> bool:
        return self.size >= ZIP64_AT


def dos_time(mtime: float) -> tuple[int, int]:
    t = time.gmtime(max(mtime, 315532800))  # zip's epoch is 1980
    year = min(t.tm_year, 2107)
    return (t.tm_hour << 11) | (t.tm_min << 5) | (t.tm_sec // 2), ((year - 1980) << 9) | (t.tm_mon << 5) | t.tm_mday


def local_header(m: Member) -> bytes:
    name = m.name.encode()
    clock, day = dos_time(m.mtime)
    if m.zip64:
        size, extra = MARK32, struct.pack("<HHQQ", 1, 16, m.size, m.size)
    else:
        size, extra = m.size, b""
    head = struct.pack(
        "<IHHHHHIIIHH", 0x04034B50, 45 if m.zip64 else 20, FLAGS, 0, clock, day, 0, size, size, len(name), len(extra)
    )
    return head + name + extra


def descriptor(m: Member, crc: int) -> bytes:
    if m.zip64:
        return struct.pack("<IIQQ", 0x08074B50, crc, m.size, m.size)
    return struct.pack("<IIII", 0x08074B50, crc, m.size, m.size)


def central_header(m: Member, crc: int, offset: int) -> bytes:
    name = m.name.encode()
    clock, day = dos_time(m.mtime)
    fields = []
    size = m.size
    if m.zip64:
        fields += [m.size, m.size]
        size = MARK32
    if offset >= ZIP64_AT:
        fields.append(offset)
        offset = MARK32
    extra = struct.pack(f"<HH{len(fields)}Q", 1, 8 * len(fields), *fields) if fields else b""
    head = struct.pack(
        "<IHHHHHHIIIHHHHHII",
        0x02014B50,
        MADE_BY,
        45 if extra else 20,
        FLAGS,
        0,
        clock,
        day,
        crc,
        size,
        size,
        len(name),
        len(extra),
        0,
        0,
        0,
        UNIX_FILE,
        offset,
    )
    return head + name + extra


def end_records(count: int, cd_offset: int, cd_size: int) -> bytes:
    """The end of central directory, preceded by its ZIP64 record and locator when a field overflows."""
    out = b""
    if count >= MAX_ENTRIES or cd_offset >= ZIP64_AT or cd_size >= ZIP64_AT:
        out = struct.pack("<IQHHIIQQQQ", 0x06064B50, 44, MADE_BY, 45, 0, 0, count, count, cd_size, cd_offset)
        out += struct.pack("<IIQI", 0x07064B50, 0, cd_offset + cd_size, 1)
    return out + struct.pack(
        "<IHHHHIIH",
        0x06054B50,
        0,
        0,
        MARK16 if count >= MAX_ENTRIES else count,
        MARK16 if count >= MAX_ENTRIES else count,
        MARK32 if cd_size >= ZIP64_AT else cd_size,
        MARK32 if cd_offset >= ZIP64_AT else cd_offset,
        0,
    )


def layout(members: list[Member]) -> tuple[list[int], int]:
    """Each member's local header offset, and the archive's total length."""
    offsets, at = [], 0
    for m in members:
        offsets.append(at)
        at += len(local_header(m)) + m.size + len(descriptor(m, 0))
    cd_size = sum(len(central_header(m, 0, o)) for m, o in zip(members, offsets, strict=True))
    return offsets, at + cd_size + len(end_records(len(members), at, cd_size))


def stream(members: list[Member], read: Callable[[int, int, int], bytes]) -> Iterator[bytes]:
    """The archive's bytes in order. `read(index, offset, length)` returns a
    member's bytes; a short read raises, since the length is already promised."""
    offsets, crcs, at = [], [], 0
    for i, m in enumerate(members):
        header = local_header(m)
        offsets.append(at)
        yield header
        crc, done = 0, 0
        while done < m.size:
            chunk = read(i, done, min(CHUNK, m.size - done))
            if not chunk:
                raise OSError(f"{m.name} ended {m.size - done} bytes early")
            crc = zlib.crc32(chunk, crc)
            done += len(chunk)
            yield chunk
        crcs.append(crc)
        tail = descriptor(m, crc)
        yield tail
        at += len(header) + m.size + len(tail)
    central = b"".join(central_header(m, c, o) for m, c, o in zip(members, crcs, offsets, strict=True))
    yield central
    yield end_records(len(members), at, len(central))
