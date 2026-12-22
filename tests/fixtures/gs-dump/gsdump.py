"""Writes a PCSX2 GS dump of our own: a 640x448 NTSC frame, orange left half, blue right.

PCSX2 replays a GS dump with no BIOS (VMManager.cpp, "Playing GS dumps don't need
a BIOS"), so the PS2 checks need nothing copyrighted. Format: GSDump.h and
GSDumpFile::ReadFile (GSLzma.cpp) in PCSX2 2.8.2.
"""

import struct
import sys

STATE_VERSION = 9
# More than GSState::GetSaveStateSize(9), which is the 4 MiB of VRAM and a few
# hundred bytes of registers; all zero but the version.
STATE_SIZE = 4 * 1024 * 1024 + 64 * 1024

W, H = 640, 448


def priv_regs():
    """The 8 KiB of privileged registers at 0x12000000, each in a 16-byte slot."""
    regs = bytearray(8192)

    def put(offset, value):
        regs[offset : offset + 8] = struct.pack("<Q", value)

    put(0x00, 0x1 | 1 << 2 | 1 << 5 | 0xFF << 8)  # PMODE: circuit 1, ALP from PMODE
    put(0x10, 32 << 3 | 2 << 13)  # SMODE1: CMOD 2, NTSC (GSState::GetVideoMode)
    put(0x20, 1)  # SMODE2: interlaced, field
    put(0x70, (W // 64) << 9)  # DISPFB1: FBP 0, FBW 10, PSMCT32
    # DISPLAY1: DX 652, DY 50, MAGH 3 (x4), DW 2559, DH 447: gsKit's NTSC frame.
    put(0x80, 652 | 50 << 12 | 3 << 23 | (W * 4 - 1) << 32 | (H - 1) << 44)
    return bytes(regs)


def ad(reg, value):
    return struct.pack("<QQ", value, reg)


def frame():
    """One path 3 packet: a GIFtag of A+D writes drawing the two halves."""
    xy = lambda x, y: (x << 4) | (y << 4) << 16  # noqa: E731
    body = [
        ad(0x1A, 1),  # PRMODECONT: attributes from PRIM
        ad(0x4C, (W // 64) << 16),  # FRAME_1: FBP 0, FBW 10, PSMCT32
        ad(0x4E, 0x100 | 1 << 32),  # ZBUF_1 past the frame, never written
        ad(0x18, 0),  # XYOFFSET_1
        ad(0x40, (W - 1) << 16 | (H - 1) << 48),  # SCISSOR_1
        ad(0x47, 1 << 16 | 1 << 17),  # TEST_1: depth test, always
    ]
    for x0, x1, rgb in ((0, W // 2, (240, 144, 32)), (W // 2, W, (32, 96, 208))):
        r, g, b = rgb
        body += [
            ad(0x00, 6),  # PRIM: sprite
            ad(0x01, r | g << 8 | b << 16 | 0x80 << 24),  # RGBAQ
            ad(0x05, xy(x0, 0)),  # XYZ2
            ad(0x05, xy(x1, H)),
        ]
    nloop = len(body)
    tag = struct.pack("<QQ", nloop | 1 << 15 | 1 << 60, 0xE)  # EOP, PACKED, one reg: A+D
    return tag + b"".join(body)


def main(out):
    state = struct.pack("<I", STATE_VERSION) + bytes(STATE_SIZE - 4)
    packet = frame()
    with open(out, "wb") as f:
        f.write(struct.pack("<II", 0, len(state)))  # crc 0: the old header, no serial
        f.write(state)
        f.write(priv_regs())
        for field in (0, 1):
            f.write(struct.pack("<BBI", 0, 2, len(packet)) + packet)  # transfer, Path3 (GSLzma.h: 2)
            f.write(struct.pack("<BB", 1, field))  # vsync


if __name__ == "__main__":
    main(sys.argv[1])
