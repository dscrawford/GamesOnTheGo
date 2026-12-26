"""A CD's first data track as a 2048-byte-sector ISO: cd-iso.py <cue> <out.iso>.

For a port that reads only an .iso, from what `chdman extractcd` writes (one
cue, one bin). A raw sector keeps its 2048 bytes of user data after a 16-byte
(MODE1) or 24-byte (MODE2 form 1) header; track 1 ends where track 2 begins.
"""

import os
import re
import sys

# Bytes per sector in the bin, and where the 2048 data bytes start in each.
LAYOUT = {"MODE1/2048": (2048, 0), "MODE1/2352": (2352, 16), "MODE2/2352": (2352, 24)}


def main(cue, out):
    with open(cue) as f:
        text = f.read()
    files = re.findall(r'^\s*FILE\s+"([^"]+)"', text, re.M)
    tracks = re.findall(r"^\s*TRACK\s+(\d+)\s+(\S+)", text, re.M)
    if len(files) != 1 or not tracks or int(tracks[0][0]) != 1:
        sys.exit(f"cd-iso: {cue} is not one bin starting with track 1")
    mode = tracks[0][1]
    if mode not in LAYOUT:
        sys.exit(f"cd-iso: track 1 of {cue} is {mode}, not a data track")
    size, offset = LAYOUT[mode]
    # The first INDEX after TRACK 02, in frames (75 a second): track 1's length.
    end = None
    later = re.search(r"^\s*TRACK\s+02\b(.*)", text, re.M | re.S)
    if later:
        m, s, fr = map(int, re.search(r"INDEX\s+\d+\s+(\d+):(\d+):(\d+)", later.group(1)).groups())
        end = (m * 60 + s) * 75 + fr
    binary = os.path.join(os.path.dirname(cue), files[0])
    with open(binary, "rb") as src, open(out, "wb") as dst:
        n = 0
        while end is None or n < end:
            sector = src.read(size)
            if len(sector) < size:
                break
            dst.write(sector[offset : offset + 2048])
            n += 1


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: cd-iso.py <cue> <out.iso>")
    main(*sys.argv[1:])
