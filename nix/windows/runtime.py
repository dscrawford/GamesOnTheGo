"""A variant's Windows runtime for the website's zip: its emulator's files, a start script and runtime.json."""

import argparse
import hashlib
import json
import re
import shutil
from pathlib import Path

# The zip puts these in the game's folder, so {target} and {install} are that folder.
HERE = "%~dp0."
PLACEHOLDER = re.compile(r"\{[a-z_]+\}")
# cmd.exe expands % and ! and ends a quote at ": refuse a value it would rewrite.
SAFE = re.compile(r"^[A-Za-z0-9 ._:/=,+-]*$")
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$")


def render(text: str, what: str) -> str:
    text = text.replace("{target}", HERE).replace("{install}", HERE)
    if PLACEHOLDER.search(text):
        raise SystemExit(f"runtime: {what} uses {PLACEHOLDER.search(text)[0]}, which a plain zip has no value for")
    return text


def script(facet: dict, exe: str) -> str:
    lines = ["@echo off", f"rem {facet['title']} for Windows, from GOTG: run from the game's folder.", "setlocal"]
    for key, value in sorted(facet["env"].items()):
        if not re.match(r"^[A-Z_][A-Z0-9_]*$", key) or not SAFE.match(value.replace("{", "").replace("}", "")):
            raise SystemExit(f"runtime: env {key}={value!r} cannot be written to a .cmd")
        lines.append(f'set "{key}={render(value, key)}"')
    args = []
    for arg in facet["args"]:
        if not SAFE.match(arg.replace("{", "").replace("}", "")):
            raise SystemExit(f"runtime: argument {arg!r} cannot be written to a .cmd")
        args.append(f'"{render(arg, "an argument")}"')
    lines.append(" ".join([f'"%~dp0{exe}"', *args, "%*"]))
    return "\r\n".join(lines) + "\r\n"


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--facet", required=True, help="JSON: title, exe, args, env, download")
    p.add_argument("--emulator", required=True)
    p.add_argument("--out", required=True)
    a = p.parse_args()

    facet = json.loads(Path(a.facet).read_text())
    exe = facet["exe"].removeprefix("{emulator}/")
    out = Path(a.out)
    files = out / "files"
    files.mkdir(parents=True)
    # Flat: the zip has one folder, the game's, and the exe goes beside its files.
    for src in sorted(Path(a.emulator).iterdir()):
        if not src.is_file() or not NAME.match(src.name):
            raise SystemExit(f"runtime: {src.name} is not one plain file a zip can hold beside the game")
        shutil.copyfile(src, files / src.name)
    if not (files / exe).is_file():
        raise SystemExit(f"runtime: {exe} is not in the emulator's Windows build")
    name = facet["download"]["script"]
    if not NAME.match(name) or not name.endswith(".cmd") or (files / name).exists():
        raise SystemExit(f"runtime: {name!r} is not a start script name")
    (files / name).write_text(script(facet, exe), newline="")

    listed = [
        {"name": f.name, "size": f.stat().st_size, "sha256": hashlib.sha256(f.read_bytes()).hexdigest()}
        for f in sorted(files.iterdir())
    ]
    said = {"version": 1, "name": facet["download"]["name"], "script": name, "files": listed}
    (out / "runtime.json").write_text(json.dumps(said, indent=1, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
