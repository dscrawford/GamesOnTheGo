"""Write an empty, formatted GameCube memory card (raw image) as the SDK's CARDFormat lays it out."""

import struct
import sys

BLOCK = 0x2000


def checksum(data):
    c = ci = 0
    for (v,) in struct.iter_unpack(">H", data):
        c = (c + v) & 0xFFFF
        ci = (ci + (v ^ 0xFFFF)) & 0xFFFF
    return struct.pack(">HH", 0 if c == 0xFFFF else c, 0 if ci == 0xFFFF else ci)


def lcg(x):
    return ((x * 0x41C64E6D + 0x3039) & 0xFFFFFFFFFFFFFFFF) >> 16


def card(mbit, format_time, encoding=0):
    blocks = mbit * 16
    header = bytearray(b"\xff" * BLOCK)
    # The serial is the console's flash ID (zero here) plus the SDK's generator seeded with the format time.
    rand = format_time
    for i in range(12):
        rand = lcg(rand)
        header[i] = rand & 0xFF
        rand = lcg(rand) & 0x7FFF
    header[0x0C:0x26] = struct.pack(">QIIIHHH", format_time, 0, 0, 0, 0, mbit, encoding)
    header[0x1FC:0x200] = checksum(header[:0x1FC])
    image = bytearray(header)
    for i in range(2):
        d = bytearray(b"\xff" * BLOCK)
        d[0x1FFA:0x1FFC] = struct.pack(">H", i)
        d[0x1FFC:] = checksum(d[:0x1FFC])
        image += d
    for i in range(2):
        b = bytearray(BLOCK)
        b[4:10] = struct.pack(">HHH", i, blocks - 5, 4)
        b[0:4] = checksum(b[4:])
        image += b
    return image + b"\xff" * (blocks * BLOCK - len(image))


if __name__ == "__main__":
    # 2026-01-01 in timebase ticks since 2000: fixed, so the build repeats.
    with open(sys.argv[1], "wb") as f:
        f.write(card(16, 820454400 * 40500000))
