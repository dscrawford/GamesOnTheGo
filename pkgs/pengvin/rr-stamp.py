"""Print the stamp `rr::installed` compares (setup/rr.rs `source()`), read off rr.rs itself."""

import hashlib
import re
import sys
from pathlib import Path

rs = Path(sys.argv[1])
text = rs.read_text()


def section(name: str) -> str:
    start = text.index(f"const {name}:")
    return text[start : text.index("];", start)]


sha = hashlib.sha1()
for path in re.findall(r'include_str!\("([^"]+)"\)', section("SOURCES")):
    sha.update((rs.parent / path).read_bytes())
for digest in re.findall(r'"[^"]+",\s*"[0-9a-f]{40}",\s*"([0-9a-f]{64})"', section("ARCHIVES")):
    sha.update(digest.encode())
for digest in re.findall(r'"[^"]+",\s*"([0-9a-f]{64})"', section("HEADERS")):
    sha.update(digest.encode())
print(sha.hexdigest(), end="")
