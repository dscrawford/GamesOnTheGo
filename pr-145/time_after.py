import time, statistics
from concurrent.futures import ThreadPoolExecutor
from gotg_ui.catalog import Game
from gotg_ui.menu import Menu
from gotg_ui.saves_list import has_own_saves
from gotg_ui.variants import disabled_for, listed, plain_and_default
from gotg_ui.versions import forget, names as version_names, remembered, versions_for
g = Game(id="world.legend_of_zelda_tears_of_the_kingdom", platform="switch", title="TotK", handler="switch")
pool = ThreadPoolExecutor(max_workers=2)
def menu_for():
    variants, check = listed(g)
    plain_runs, default_variant = plain_and_default(g, variants)
    known = remembered(g)
    jobs = ([pool.submit(disabled_for, g)] if check else []) + ([pool.submit(versions_for, g)] if known is None else [])
    m = Menu(g, 0, False, variants, version_names(known or ()), plain_runs=plain_runs, default_variant=default_variant,
             saves=frozenset(v for v in (None, *variants) if has_own_saves(g, v)), checking_mods=check)
    return m, jobs
for label, reset in (("first open (nothing remembered)", True), ("again (versions remembered)", False)):
    opened, settled = [], []
    for _ in range(5):
        if reset: forget()
        t = time.perf_counter(); m, jobs = menu_for(); opened.append((time.perf_counter() - t) * 1000)
        for j in jobs: j.result()
        settled.append((time.perf_counter() - t) * 1000)
    print(f"{label}: menu built in median {statistics.median(opened):.1f} ms; slow rows filled in at {statistics.median(settled):.0f} ms, drawn meanwhile")
