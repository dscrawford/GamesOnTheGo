"""Wrap a flat binary loaded at 0x80003100 as a one-section DOL."""
import struct, sys
body = open(sys.argv[1], "rb").read()
body += b"\0" * (-len(body) % 32)
h = bytearray(0x100)
struct.pack_into(">I", h, 0x00, 0x100)
struct.pack_into(">I", h, 0x48, 0x80003100)
struct.pack_into(">I", h, 0x90, len(body))
struct.pack_into(">I", h, 0xE0, 0x80003100)
open(sys.argv[2], "wb").write(bytes(h) + body)
