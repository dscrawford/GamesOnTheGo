"""The picker's GTA VI menu, and its Mods: list opened, from one checkout's real Menu and env files.

python picker_rows.py <repo>
"""
import os
import sys
from pathlib import Path

repo = Path(sys.argv[1])
sys.path[:0] = [str(repo / "src" / "ui")]
os.environ["GOTG_UI_ENV"] = str(repo / "src" / "client" / "env")
os.environ["GOTG_BIN"] = "/bin/true"  # `gotg complete disabled` rules nothing out
from gotg_ui import variants as v  # noqa: E402
from gotg_ui.catalog import Game  # noqa: E402
from gotg_ui.menu import MODS, Menu  # noqa: E402

game = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="Grand Theft Auto VI", handler="directory")
mods = v.variants_for(game)
kw = {}
if hasattr(v, "plain_and_default"):
    plain, default = v.plain_and_default(game, mods)
    kw = {"plain_runs": plain, "default_variant": default}
menu = Menu(game, 0, installed=True, variants=mods, streamable=True, **kw)
print("$ picker ▸ Grand Theft Auto VI")
for label, _ in menu.actions:
    print(f"  {label}")
menu.open_list(MODS)
print("$ ▸ Mods:")
for i, (label, _) in enumerate(menu.actions):
    print(f"{'>' if i == menu.selected else ' '} {label}")
