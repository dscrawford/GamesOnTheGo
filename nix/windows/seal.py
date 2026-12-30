"""Fill a Windows spec's tool hashes and seed files, and append it to gotg.exe (home.rs)."""

import argparse
import hashlib
import json
import shutil
from pathlib import Path

p = argparse.ArgumentParser()
p.add_argument("--launcher", required=True)
p.add_argument("--spec", required=True)
p.add_argument("--out", required=True)
p.add_argument("--tools", required=True)
p.add_argument("--zip", nargs=2, action="append", default=[], metavar=("NAME", "ZIP"))
p.add_argument("--file", nargs=2, action="append", default=[], metavar=("REL", "SRC"))
a = p.parse_args()

spec = json.loads(Path(a.spec).read_text())
win = spec["windows"]
zips = dict(a.zip)
for tool in win["tools"]:
    if tool["kind"] != "zip":
        continue
    body = Path(zips[tool["name"]]).read_bytes()
    tool["sha256"] = hashlib.sha256(body).hexdigest()
    tool["size"] = len(body)
    shutil.copyfile(zips[tool["name"]], Path(a.tools) / f"{tool['name']}-{tool['version']}-{tool['sha256'][:8]}.zip")
win["config_files"] = {rel: Path(src).read_text() for rel, src in a.file}

raw = json.dumps(spec, sort_keys=True, separators=(",", ":")).encode()
with open(a.out, "wb") as out:
    out.write(Path(a.launcher).read_bytes())
    out.write(raw + len(raw).to_bytes(8, "little") + b"GOTGSPEC")
