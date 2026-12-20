import time, statistics
from gotg_ui.catalog import Game
from gotg_ui.menu import Menu
from gotg_ui.saves_list import has_own_saves
from gotg_ui.variants import plain_and_default, variants_for
from gotg_ui.versions import names as version_names, versions_for, forget
g = Game(id="world.legend_of_zelda_tears_of_the_kingdom", platform="switch", title="TotK", handler="switch")
def menu_for():
    variants = variants_for(g)
    plain_runs, default_variant = plain_and_default(g, variants)
    return Menu(g, 0, False, variants, version_names(versions_for(g)),
                saves=frozenset(v for v in (None, *variants) if has_own_saves(g, v)),
                plain_runs=plain_runs, default_variant=default_variant)
def timed():
    t = time.perf_counter(); m = menu_for(); return (time.perf_counter() - t) * 1000, m
for label, reset in (("first open (nothing remembered)", True), ("again (versions remembered)", False)):
    runs = []
    for _ in range(5):
        if reset: forget()
        runs.append(timed()[0])
    print(f"{label}: median {statistics.median(runs):.0f} ms  (runs: {', '.join(f'{r:.0f}' for r in runs)})")
print("rows:", [l for l, _ in timed()[1].actions])
