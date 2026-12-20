#!/usr/bin/env python3
"""Count art per platform and list every game without it: python3 docs/art-audit.py <service> <token> [library]."""

import collections
import json
import sys
import urllib.request


def get(url: str, token: str) -> dict:
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(request, timeout=120) as reply:
        return json.load(reply)


def main(service: str, token: str, library: str | None = None) -> None:
    games = get(f"{library or service}/catalog", token)["games"]
    index = get(f"{service}/art", token)
    art, misses = set(index["art"]), set(index["misses"])
    per = collections.defaultdict(collections.Counter)
    lacking = []
    for game in games:
        key = f"{game['platform']}/{game['id']}"
        state = "art" if key in art else "miss" if key in misses else "untried"
        per[game["platform"]][state] += 1
        if state != "art":
            lacking.append({"key": key, "title": game["title"], "state": state})
    print("| platform | games | art | miss | untried |\n|---|---:|---:|---:|---:|")
    for platform, c in sorted(per.items(), key=lambda kv: -(kv[1]["miss"] + kv[1]["untried"])):
        print(f"| {platform} | {sum(c.values())} | {c['art']} | {c['miss']} | {c['untried']} |")
    total = collections.Counter()
    for c in per.values():
        total.update(c)
    print(f"| **all** | {sum(total.values())} | {total['art']} | {total['miss']} | {total['untried']} |")
    with open("art-lacking.json", "w") as out:
        json.dump(lacking, out, indent=1)


if __name__ == "__main__":
    main(*sys.argv[1:])
