import json, sys
src = json.load(open(sys.argv[1]))
games = list(src["games"])
plats = ["n64","snes","gba","gamecube","switch","psx","ps2","nes","genesis","wii"]
i = 0
while len(json.dumps({"games": games})) < 2_100_000:
    p = plats[i % len(plats)]
    games.append({"id": f"usa.filler_game_{i}", "platform": p, "handler": "single_file", "title": f"Filler Game {i}",
                  "files": [{"name": f"Filler Game {i} (USA).zip", "size_bytes": 12345678, "sha256": "ab"*32}]})
    i += 1
games.append({"id": "world.legend_of_zelda_tears_of_the_kingdom", "platform": "switch", "handler": "switch",
              "title": "The Legend of Zelda: Tears of the Kingdom", "files": [{"name": "totk.nsp", "size_bytes": 1, "sha256": "cd"*32}]})
src["games"] = games
json.dump(src, open(sys.argv[2], "w"))
print(len(games))
