#!/usr/bin/env python3
"""Count art per platform and list every game without it: python3 docs/art-audit.py <service> <token> [library]."""

import collections
import json
import sys
import urllib.request

# Cloudflare in front of gotg.dcraw.net refuses Python's default agent (error 1010).
USER_AGENT = "gotg-art-audit"


def get(url: str, token: str) -> dict:
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}", "User-Agent": USER_AGENT})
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
    print("| platform | games | art | miss | untried | % with art |\n|---|---:|---:|---:|---:|---:|")

    def row(name: str, c: collections.Counter) -> str:
        games = sum(c.values())
        return f"| {name} | {games} | {c['art']} | {c['miss']} | {c['untried']} | {round(100 * c['art'] / games)}% |"

    for platform, c in sorted(per.items(), key=lambda kv: -(kv[1]["miss"] + kv[1]["untried"])):
        print(row(platform, c))
    print(row("**all**", sum(per.values(), collections.Counter())))
    with open("art-lacking.json", "w") as out:
        json.dump(lacking, out, indent=1)


if __name__ == "__main__":
    main(*sys.argv[1:])
