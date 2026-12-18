"""The server's archived listing against the git tree: which names differ."""
import json, sys
sys.path.insert(0, sys.argv[1] + "/src/client/steam")
import libretro
apache = set(libretro.parse_index(open(sys.argv[2], encoding="utf-8", errors="replace").read()))
tree = {e["path"][:-4] for e in json.load(open(sys.argv[3]))["tree"] if e["path"].endswith(".png")}
print(len(apache), "listed by the server,", len(tree), "in git;", len(apache & tree), "identical")
for n in sorted(apache - tree)[:8]: print("  server only:", n)
for n in sorted(tree - apache)[:8]: print("  git only:   ", n)
