import json, sys
plats = ["nes", "snes", "gb", "gba", "genesis"]
games = []
for i in range(5000):
    p = plats[i % len(plats)]
    games.append({"id": f"usa.bench_game_{i:04d}", "platform": p, "handler": "single_file",
                  "title": f"Bench Game {i}", "files": [{"name": f"Bench Game {i} (USA).zip", "size_bytes": 1,
                  "sha256": "1" * 64}]})
json.dump({"version": 2, "files_url": "https://files.example", "games": games}, open(sys.argv[1], "w"))
