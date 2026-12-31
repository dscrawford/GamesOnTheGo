"""Write one member of a remote zip to a file, fetching only the ranges it needs.

Unverified TLS, as nixpkgs' fetchurl with a known hash: the output hash is the check.
"""

import io
import ssl
import sys
import urllib.request
import zipfile

OPEN = urllib.request.build_opener(urllib.request.HTTPSHandler(context=ssl._create_unverified_context())).open


class Remote(io.RawIOBase):
    def __init__(self, url):
        with OPEN(urllib.request.Request(url, method="HEAD")) as r:
            self.url, self.size = r.url, int(r.headers["Content-Length"])
        self.pos = 0

    def readable(self):
        return True

    def seekable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, offset, whence=0):
        self.pos = {0: 0, 1: self.pos, 2: self.size}[whence] + offset
        return self.pos

    def readinto(self, buf):
        n = min(len(buf), self.size - self.pos)
        if n <= 0:
            return 0
        ranged = urllib.request.Request(self.url, headers={"Range": f"bytes={self.pos}-{self.pos + n - 1}"})
        with OPEN(ranged) as r:
            data = r.read()
        buf[: len(data)] = data
        self.pos += len(data)
        return len(data)


url, member, out = sys.argv[1:]
with zipfile.ZipFile(io.BufferedReader(Remote(url), buffer_size=1 << 20)) as z, open(out, "wb") as f:
    f.write(z.read(member))
