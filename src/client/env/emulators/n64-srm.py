"""Build mupen64plus-next's .srm for one game from the save files ares kept for it.

Usage: n64-srm.py <ares saves dir> <rom stem> <out.srm>

The .srm is the core's save_memory_data (libretro/libretro_memory.h): EEPROM,
four controller paks, SRAM, then FlashRAM. ares writes every one of them in
the cartridge's big-endian order; the core keeps SRAM and FlashRAM as host
(little-endian) 32-bit words, and EEPROM and paks byte for byte.
"""

import os
import struct
import sys

EEPROM, MEMPAK, SRAM, FLASH = 0x800, 0x8000, 0x8000, 0x20000
PAGE = 256


def blank_mempak():
    """format_mempak (mupen64plus-core mempak.c), with a random serial like the core's."""
    mem = bytearray(MEMPAK)
    serial = os.urandom(24)
    head = serial + struct.pack(">HBB", 0x0001, 0x01, 0x00)
    accu = sum(struct.unpack(">14H", head)) & 0xFFFF
    block = head + struct.pack(">HH", accu, (0xFFF2 - accu) & 0xFFFF)
    for i in (1, 3, 4, 6):
        mem[i * 32 : i * 32 + 32] = block
    index = bytearray(PAGE)
    for i in range(5, 128):
        struct.pack_into(">H", index, 2 * i, 0x0003)
    index[1] = sum(index[10:256]) & 0xFF
    mem[PAGE : 2 * PAGE] = index
    mem[2 * PAGE : 3 * PAGE] = index
    return mem


def read(path, size, fill):
    try:
        with open(path, "rb") as f:
            data = f.read(size)
    except FileNotFoundError:
        return None
    return data + bytes([fill]) * (size - len(data))


def swap32(data):
    return b"".join(data[i : i + 4][::-1] for i in range(0, len(data), 4))


def main(saves, stem, out):
    base = os.path.join(saves, stem)
    eeprom = read(base + ".eeprom", EEPROM, 0xFF)
    sram = read(base + ".ram", SRAM, 0xFF)
    flash = read(base + ".flash", FLASH, 0xFF)
    paks = [read(base + (".pak" if n == 1 else f".{n}.pak"), MEMPAK, 0) for n in (1, 2, 3, 4)]
    if eeprom is None and sram is None and flash is None and all(p is None for p in paks):
        return 1
    srm = (
        (eeprom or b"\xff" * EEPROM)
        + b"".join(p or blank_mempak() for p in paks)
        + swap32(sram or b"\xff" * SRAM)
        + swap32(flash or b"\xff" * FLASH)
    )
    with open(out + ".tmp", "wb") as f:
        f.write(srm)
    os.replace(out + ".tmp", out)
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
