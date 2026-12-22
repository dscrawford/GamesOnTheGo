"""Wrap an ARM9 binary into an NDS ROM melonDS direct-boots; the ARM7 idles."""

import struct
import sys

ARM9_AT, ARM9_RAM = 0x200, 0x02000000
ARM7_RAM = 0x02380000
IDLE = struct.pack("<I", 0xEAFFFFFE)  # b .


def crc16(data):
    crc = 0xFFFF
    for byte in data:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ 0xA001 if crc & 1 else crc >> 1
    return crc


def main(arm9_path, out):
    arm9 = open(arm9_path, "rb").read()
    arm7_at = (ARM9_AT + len(arm9) + 0x1FF) & ~0x1FF
    size = arm7_at + len(IDLE)
    header = bytearray(0x200)
    header[0:12] = b"GOTG HALVES\0"
    header[12:16] = b"GOTG"
    struct.pack_into("<4I", header, 0x20, ARM9_AT, ARM9_RAM, ARM9_RAM, len(arm9))
    struct.pack_into("<4I", header, 0x30, arm7_at, ARM7_RAM, ARM7_RAM, len(IDLE))
    struct.pack_into("<2I", header, 0x80, size, 0x200)
    struct.pack_into("<H", header, 0x15E, crc16(header[:0x15E]))
    rom = bytearray(0x20000)
    rom[: len(header)] = header
    rom[ARM9_AT : ARM9_AT + len(arm9)] = arm9
    rom[arm7_at:size] = IDLE
    open(out, "wb").write(rom)


if __name__ == "__main__":
    main(*sys.argv[1:])
