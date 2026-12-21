"""Between ares' N64 save files and mupen64plus-next's one .srm per game.

  n64-srm.py pack   <ares saves dir> <rom stem> <srm>   before a launch
  n64-srm.py unpack <ares saves dir> <rom stem> <srm>   after it

ares' files (<stem>.eeprom, .ram, .flash, .pak, .2.pak ...) are the saves the
store holds; the .srm is built from them and split back into them. The .srm
is the core's save_memory_data (libretro/libretro_memory.h): EEPROM, four
controller paks, SRAM, FlashRAM. ares writes every part in the cartridge's
big-endian order; the core keeps SRAM and FlashRAM as little-endian 32-bit
words, and EEPROM and paks byte for byte.
"""

import os
import struct
import sys

EEPROM, MEMPAK, SRAM, FLASH = 0x800, 0x8000, 0x8000, 0x20000
PAGE = 256
PAKS = (".pak", ".2.pak", ".3.pak", ".4.pak")
OFF_PAK = EEPROM
OFF_SRAM = EEPROM + 4 * MEMPAK
OFF_FLASH = OFF_SRAM + SRAM
SIZE = OFF_FLASH + FLASH


def blank_mempak():
    """format_mempak (mupen64plus-core mempak.c), with a random serial like the core's."""
    mem = bytearray(MEMPAK)
    head = os.urandom(24) + struct.pack(">HBB", 0x0001, 0x01, 0x00)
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
    return bytes(mem)


def blank():
    return b"\xff" * EEPROM + b"".join(blank_mempak() for _ in PAKS) + b"\xff" * (SRAM + FLASH)


def swap32(data):
    return b"".join(data[i : i + 4][::-1] for i in range(0, len(data), 4))


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except FileNotFoundError:
        return None


def write(path, data):
    with open(path + ".tmp", "wb") as f:
        f.write(data)
    os.replace(path + ".tmp", path)


def parts():
    """(ares suffix, offset in the .srm, size, word-swapped) for each save part."""
    yield ".eeprom", 0, EEPROM, False
    for n, suffix in enumerate(PAKS):
        yield suffix, OFF_PAK + n * MEMPAK, MEMPAK, False
    yield ".ram", OFF_SRAM, SRAM, True
    yield ".flash", OFF_FLASH, FLASH, True


def pack(saves, stem, srm):
    """The .srm, from ares' files over whatever the .srm already held."""
    base = os.path.join(saves, stem)
    found = {s: read(base + s) for s, *_ in parts()}
    if all(v is None for v in found.values()):
        return 0
    out = bytearray(read(srm) or blank())
    out[len(out) :] = blank()[len(out) :]
    for suffix, offset, size, swap in parts():
        data = found[suffix]
        if data is None:
            continue
        data = data[:size].ljust(size, b"\0" if "pak" in suffix else b"\xff")
        out[offset : offset + size] = swap32(data) if swap else data
    write(srm, bytes(out[:SIZE]))
    return 0


def unpack(saves, stem, srm):
    """ares' files, from the .srm: those ares had, and any the game has since written."""
    data = read(srm)
    if data is None or len(data) < SIZE:
        return 0
    base = os.path.join(saves, stem)
    os.makedirs(saves, exist_ok=True)
    for suffix, offset, size, swap in parts():
        part = data[offset : offset + size]
        part = swap32(part) if swap else part
        old = read(base + suffix)
        if old is None:
            if "pak" in suffix:
                # A pak the core formatted and no game wrote a note to.
                if not any(part[3 * PAGE :]):
                    continue
            elif part == b"\xff" * size:
                continue
            elif suffix == ".eeprom" and part[0x200:] == b"\xff" * (size - 0x200):
                part = part[:0x200]
        else:
            part = part[: len(old)]
            if part == old:
                continue
        write(base + suffix, part)
    return 0


if __name__ == "__main__":
    mode, *rest = sys.argv[1:]
    sys.exit({"pack": pack, "unpack": unpack}[mode](*rest))
