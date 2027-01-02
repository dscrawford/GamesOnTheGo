import json, sys
sys.path[:0] = [sys.argv[1] + "/src/ui", sys.argv[1] + "/src"]
from pathlib import Path
from gotg_ui.catalog import Game
from gotg_ui.variants import listed, describe, plain_and_default
REAL = Path(sys.argv[1]) / "src/client/env"
g = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="GTA VI", handler="directory")
b = listed(g, REAL)[0]
print(json.dumps({"rows": [describe(g, b, REAL)[n].label for n in b],
  "default": {c: plain_and_default(g, b, REAL, card=c)[1] for c in ("nvidia", "amd")}}))
