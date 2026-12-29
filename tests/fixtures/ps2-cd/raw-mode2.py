"""An ISO's sectors as a MODE2/2352 bin, the way a PS2 CD's data track sits: raw-mode2.py <iso> <bin>.

Sync and header are zeros: chdman stores a raw sector as it is, and only the
2048 bytes at offset 24 (form 1 user data) are read back.
"""

import sys

with open(sys.argv[1], "rb") as src, open(sys.argv[2], "wb") as dst:
    while sector := src.read(2048):
        dst.write(bytes(24) + sector.ljust(2048, b"\0") + bytes(280))
