#!/usr/bin/env python3
"""Turn Steam Input off for gotg's shortcuts in Steam's ``localconfig.vdf``.

Steam Input stays on for a game unless the person or a tool turns it off,
and then its virtual pad (28de:11ff) drives the game beside danstick's clone.
The per-game setting is ``UserLocalConfigStore/apps/<unsigned appid>/
UseSteamControllerConfig``: "0" off, "1" Steam's default, "2" on (Steam's
own write, and Steam ROM Manager's). Text VDF, unlike ``shortcuts.vdf``. Steam rewrites
it on exit, so the caller writes only while Steam is closed.

Only entries gotg marked are ever changed or removed: a setting somebody chose
in Steam stays theirs.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import sys
from pathlib import Path

import vdf

TOP = "UserLocalConfigStore"
KEY = "UseSteamControllerConfig"
OFF = "0"
# Steam keeps keys it does not know (SRM's srmParserId relies on it too).
MARK = "gotg"


def _child(parent: vdf.VDFDict, name: str) -> str | None:
    """The key under which ``name`` lives, whatever its case."""
    for key in parent.keys():
        if key.lower() == name.lower():
            return key
    return None


def load(path: Path) -> vdf.VDFDict:
    if not path.exists():
        return vdf.VDFDict()
    return vdf.loads(path.read_text(encoding="utf-8"), mapper=vdf.VDFDict)


def save(path: Path, config: vdf.VDFDict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        shutil.copy2(path, path.with_suffix(".vdf.gotg-bak"))
    tmp = path.with_suffix(".vdf.gotg-tmp")
    tmp.write_text(vdf.dumps(config, pretty=True), encoding="utf-8")
    os.replace(tmp, path)


def _apps(config: vdf.VDFDict, create: bool) -> vdf.VDFDict | None:
    top = _child(config, TOP)
    if top is None:
        if not create:
            return None
        config[TOP] = vdf.VDFDict()
        top = TOP
    apps = _child(config[top], "apps")
    if apps is None:
        if not create:
            return None
        config[top]["apps"] = vdf.VDFDict()
        apps = "apps"
    return config[top][apps]


def turn_off(config: vdf.VDFDict, appid: str) -> str:
    """'set', 'already' or 'kept' (somebody chose a value there themselves)."""
    apps = _apps(config, create=True)
    if appid not in apps:
        apps[appid] = vdf.VDFDict()
    entry = apps[appid]
    if KEY in entry and MARK not in entry:
        return "kept"
    if entry.get(KEY) == OFF and MARK in entry:
        return "already"
    # VDFDict appends on assignment; replace rather than duplicate.
    for key in (KEY, MARK):
        if key in entry:
            del entry[key]
    entry[KEY] = OFF
    entry[MARK] = "1"
    return "set"


def forget(config: vdf.VDFDict, appid: str) -> str:
    """'forgot' when gotg's setting was taken out, else 'absent'."""
    apps = _apps(config, create=False)
    if apps is None or appid not in apps or MARK not in apps[appid]:
        return "absent"
    entry = apps[appid]
    for key in (KEY, MARK):
        if key in entry:
            del entry[key]
    if not len(entry):
        del apps[appid]
    return "forgot"


def _unsigned(appid: str) -> str:
    value = int(appid)
    return str(value + 2**32 if value < 0 else value)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file", required=True, help="path to localconfig.vdf")
    parser.add_argument("--dry-run", action="store_true", help="say what would change, write nothing")
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("off", "forget"):
        one = sub.add_parser(name)
        one.add_argument("appids", nargs="+", help="shortcut appids, signed or not")
    args = parser.parse_args(argv)

    path = Path(args.file)
    config = load(path)
    act = turn_off if args.command == "off" else forget
    done = {appid: act(config, appid) for appid in map(_unsigned, args.appids)}
    changed = any(what in ("set", "forgot") for what in done.values())
    if changed and not args.dry_run:
        save(path, config)
    print(json.dumps({"changed": changed, "apps": done}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
