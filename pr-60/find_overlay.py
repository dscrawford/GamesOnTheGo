"""Frames whose top-centre strip differs from a baseline frame (before any join): index and changed-pixel count."""
import sys, zlib, struct
def top(path, rows_wanted=90):
    data = open(path, "rb").read()
    pos, chunks = 8, b""
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8]); body = data[pos + 8:pos + 8 + n]; pos += 12 + n
        if kind == b"IHDR": w, h, depth, ctype = struct.unpack(">IIBB", body[:10])
        if kind == b"IDAT": chunks += body
    raw, bpp = zlib.decompress(chunks), 4 if ctype == 6 else 3
    stride, out, prev = w * bpp, [], bytearray(w * bpp)
    for y in range(rows_wanted):
        f, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0; b = prev[i]; c = prev[i - bpp] if i >= bpp else 0
            p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            line[i] = (line[i] + [0, a, b, (a + b) // 2, a if pa <= pb and pa <= pc else b if pb <= pc else c][f]) & 255
        out.append(bytes(line[560 * bpp:720 * bpp])); prev = line
    return out
if __name__ != "lib":
  base = top(sys.argv[1])
if __name__ != "lib":
 for path in sys.argv[2:]:
    rows = top(path)
    changed = sum(1 for y in range(len(rows)) for x in range(0, len(rows[y]), 3) if abs(rows[y][x] - base[y][x]) + abs(rows[y][x+1] - base[y][x+1]) + abs(rows[y][x+2] - base[y][x+2]) > 60)
    if changed > 30: print(path, changed)
