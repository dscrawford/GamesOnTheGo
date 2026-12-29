"""Between ares' cartridge save files and a libretro core's one .srm per game.

  ares-srm.py pack   <format> <ares saves dir> <rom> <srm> <kept dir>   before a launch
  ares-srm.py unpack <format> <ares saves dir> <rom> <srm> <kept dir>   after it
  ares-srm.py sync   <format> <ares saves dir> <rom> <srm> <kept dir>   during it

  ares-srm.py web-in     <format> <ares saves dir> <rom> <kept dir> <web dir> <attr>
  ares-srm.py web-out    <web dir> <attr> <out srm>
  ares-srm.py web-pushed <web dir> <attr> <srm sha256> <bundle hash>

ares' file (<stem>.ram, .eeprom, .flash or .card) is the save the store holds;
the .srm is built from it and split back into it. Every format but md is the
same bytes on both sides. md is Genesis Plus GX's: SRAM at its offset in a 64
KiB window, while ares packs byte-wide SRAM to the bytes it uses
(md/cartridge/board/board.cpp), with the mode read off the ROM header as
mia/medium/mega-drive.cpp reads it.

Unpack changes nothing unless the game wrote since the pack, and keeps every
ares file it replaces in the kept directory first. Pack never loses a .srm
the game wrote that no unpack carried out: the newer side wins.
"""

import calendar
import hashlib
import json
import os
import re
import shutil
import sys
import time

# Suffixes ares may write for a format, the default first.
SUFFIXES = {
    "raw": (".ram",),
    "gba": (".ram", ".flash", ".eeprom"),
    "card": (".card",),
    "md": (".ram", ".eeprom"),
}
MD_WINDOW = 0x10000


def read(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except (FileNotFoundError, IsADirectoryError):
        return None


def write(path, data):
    with open(path + ".tmp", "wb") as f:
        f.write(data)
    os.replace(path + ".tmp", path)


def _digest(data):
    return hashlib.sha256(data or b"").hexdigest()


def _keep(path, kept, name):
    os.makedirs(kept, exist_ok=True)
    when = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    dest, n = os.path.join(kept, f"{name}.{when}"), 1
    while os.path.exists(dest):
        dest, n = os.path.join(kept, f"{name}.{when}.{n}"), n + 1
    shutil.copy2(path, dest)


def md_layout(rom):
    """(mode, window offset, ares size) for a Mega Drive ROM's SRAM; lower when the header says none."""
    head = read(rom) or b""
    start, end = 0x200001, 0x203FFF
    if len(head) >= 0x1BC and head[0x1B0:0x1B2] == b"RA":
        start = int.from_bytes(head[0x1B4:0x1B8], "big") & 0xFFFFFF
        end = int.from_bytes(head[0x1B8:0x1BC], "big") & 0xFFFFFF
    if start & 1 and end & 1:
        mode, size = "lower", (end - start + 2) >> 1
    elif not start & 1 and not end & 1:
        mode, size = "upper", (end - start + 2) >> 1
    else:
        mode, size = "word", end - start + 1
    if not 0 < size <= MD_WINDOW:
        mode, size = "lower", 0x2000
    return mode, (start & ~1) & 0xFFFF, size


def to_srm(fmt, suffix, data, rom):
    if fmt != "md" or suffix != ".ram":
        return data
    mode, base, _ = md_layout(rom)
    out = bytearray(b"\xff" * MD_WINDOW)
    if mode == "word":
        n = min(len(data), MD_WINDOW - base)
        out[base : base + n] = data[:n]
    else:
        lane = 1 if mode == "lower" else 0
        for i, b in enumerate(data):
            at = base + 2 * i + lane
            if at >= MD_WINDOW:
                break
            out[at] = b
    return bytes(out)


def from_srm(fmt, suffix, srm, rom, old):
    """ares' bytes from a .srm, as long as ares' own file was (or its natural size)."""
    if fmt == "md" and suffix == ".ram":
        mode, base, size = md_layout(rom)
        srm = srm.ljust(MD_WINDOW, b"\xff")
        if mode == "word":
            data = srm[base : base + size]
        else:
            lane = 1 if mode == "lower" else 0
            data = bytes(srm[base + 2 * i + lane] for i in range(min(size, (MD_WINDOW - base) // 2)))
    else:
        data = srm
    if old is not None:
        return data[: len(old)].ljust(len(old), b"\xff")
    return data


def _suffix_for_new(fmt, srm):
    """Which file ares would read a save the core made from nothing."""
    if fmt == "gba":
        if len(srm) <= 0x2000:
            return ".eeprom"
        if len(srm) > 0x8000:
            return ".flash"
    return SUFFIXES[fmt][0]


def _found(fmt, base):
    for s in SUFFIXES[fmt]:
        data = read(base + s)
        if data is not None:
            return s, data
    return None, None


def _stem(rom):
    return os.path.splitext(os.path.basename(rom))[0]


def pack(fmt, saves, rom, srm, kept):
    """The .srm, from ares' file."""
    base = os.path.join(saves, _stem(rom))
    suffix, data = _found(fmt, base)
    old = read(srm)
    if old is not None and (read(srm + ".packed") or b"").decode() != _digest(old):
        # The game wrote and no unpack ran. Unless ares' file moved too (a
        # pull) and is the newer, the .srm is the save.
        ares_moved = (read(srm + ".ares") or b"").decode() != _digest(data)
        newer = data is None or os.path.getmtime(srm) >= os.path.getmtime(base + suffix)
        if not ares_moved or newer:
            unpack(fmt, saves, rom, srm, kept)
            suffix, data = _found(fmt, base)
    if data is None:
        return 0
    out = to_srm(fmt, suffix, data, rom)
    if old is not None and old != out:
        _keep(srm, kept, os.path.basename(srm))
    os.makedirs(os.path.dirname(srm) or ".", exist_ok=True)
    write(srm, out)
    write(srm + ".packed", _digest(out).encode())
    write(srm + ".ares", _digest(data).encode())
    return 0


def unpack(fmt, saves, rom, srm, kept):
    """ares' file, from the .srm, when the game has written since the pack."""
    data = read(srm)
    if data is None or (read(srm + ".packed") or b"").decode() == _digest(data):
        return 0
    stem = _stem(rom)
    base = os.path.join(saves, stem)
    suffix, old = _found(fmt, base)
    if suffix is None:
        if data == b"\xff" * len(data) or not data.strip(b"\0"):
            return 0
        suffix = _suffix_for_new(fmt, data)
    part = from_srm(fmt, suffix, data, rom, old)
    if part != old:
        if old is not None:
            _keep(base + suffix, kept, stem + suffix)
        os.makedirs(saves, exist_ok=True)
        write(base + suffix, part)
    write(srm + ".packed", _digest(data).encode())
    write(srm + ".ares", _digest(part).encode())
    return 0


def sync(fmt, saves, rom, srm, kept):
    """Unpack while the game runs, from a .srm that held still across a moment."""
    first = read(srm)
    time.sleep(0.5)
    if first is None or read(srm) != first:
        return 0
    return unpack(fmt, saves, rom, srm, kept)


# The browser runs the same core, so its save.srm is this .srm. <attr>.json
# links this game to it: the ROM, the head last seen, the save last agreed on.
ATTR = re.compile(r"^env-web-[a-z0-9_-]+$")


def _web(webdir, attr, ext):
    if not ATTR.match(attr):
        raise SystemExit(f"ares-srm: not a browser save: {attr}")
    return os.path.join(webdir, attr + ext)


def _load(path):
    try:
        with open(path) as f:
            return json.load(f)
    except (FileNotFoundError, ValueError):
        return {}


def _store(path, value):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    write(path, json.dumps(value, sort_keys=True).encode())


def _epoch(stamp):
    try:
        return calendar.timegm(time.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ"))
    except (TypeError, ValueError):
        return 0


def _blank(data):
    return data == b"\xff" * len(data) or not data.strip(b"\0")


def web_in(fmt, saves, rom, kept, webdir, attr):
    """Take the browser's save into ares' file when it is the one played last."""
    path = _web(webdir, attr, ".json")
    link = {**_load(path), "format": fmt, "dir": saves, "rom": rom}
    head, web = _load(_web(webdir, attr, ".head.json")), read(_web(webdir, attr, ".srm"))
    if head.get("hash") and web is not None and head["hash"] != link.get("web_hash"):
        stem = _stem(rom)
        base = os.path.join(saves, stem)
        suffix, old = _found(fmt, base)
        here = to_srm(fmt, suffix, old, rom) if old is not None else None
        if here == web:
            link["bridged"] = _digest(web)
        elif not _blank(web):
            # Both moved since they last agreed: the newer wins and the other is
            # kept, here in the kept dir, the browser's in the store's history.
            take = (
                here is None
                or _digest(here) == link.get("bridged")
                or _epoch(head.get("written_at")) > os.path.getmtime(base + suffix)
            )
            if take:
                suffix = suffix or _suffix_for_new(fmt, web)
                if old is not None:
                    _keep(base + suffix, kept, stem + suffix)
                os.makedirs(saves, exist_ok=True)
                write(base + suffix, from_srm(fmt, suffix, web, rom, old))
                link["bridged"] = _digest(web)
                print(f"gotg: {stem}: took the browser's save of {head.get('written_at', '?')}", file=sys.stderr)
            else:
                print(f"gotg: {stem}: this machine's save is newer than the browser's; keeping it", file=sys.stderr)
        link["web_hash"] = head["hash"]
    _store(path, link)
    return 0


def web_out(webdir, attr, out):
    """The .srm to push to the browser: 0 written, 3 unchanged since they agreed, 1 none."""
    link = _load(_web(webdir, attr, ".json"))
    if not link.get("dir"):
        return 1
    fmt, rom = link["format"], link["rom"]
    suffix, data = _found(fmt, os.path.join(link["dir"], _stem(rom)))
    if data is None:
        return 1
    srm = to_srm(fmt, suffix, data, rom)
    if _blank(srm):
        return 1
    if _digest(srm) == link.get("bridged"):
        return 3
    write(out, srm)
    return 0


def web_pushed(webdir, attr, digest, bundle_hash):
    path = _web(webdir, attr, ".json")
    _store(path, {**_load(path), "bridged": digest, "web_hash": bundle_hash})
    return 0


WEB = {"web-in": web_in, "web-out": web_out, "web-pushed": web_pushed}


if __name__ == "__main__":
    mode, *rest = sys.argv[1:]
    if mode in WEB:
        sys.exit(WEB[mode](*rest))
    fmt, *rest = rest
    if fmt not in SUFFIXES:
        sys.exit(f"ares-srm: no format {fmt}")
    sys.exit({"pack": pack, "unpack": unpack, "sync": sync}[mode](fmt, *rest))
