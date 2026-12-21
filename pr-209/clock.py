"""What the #209 guard finds in a checkout (argv[1]): real sleeps/clock patches in tests, direct clock reads in src/gotg."""
import sys, importlib.util
from pathlib import Path
spec = importlib.util.spec_from_file_location("g", "/workspace/GamesOnTheGo/tests/service/test_no_real_time.py")
g = importlib.util.module_from_spec(spec); spec.loader.exec_module(g)
g.ROOT = Path(sys.argv[1])
tests = g._offenders(["tests/service", "tests/web"], g.TEST_SMELLS, g.SLEEP_ALLOWED | {"tests/service/test_no_real_time.py"})
src = g._offenders(["src/gotg"], g.CLOCK_CALL, g.CLOCK_ALLOWED)
print("$ pytest tests/service/test_no_real_time.py")
print(f"tests that sleep or patch time.time: {len(tests)}")
for t in tests: print("  " + t[:96])
print(f"src/gotg reading the clock directly: {len(src)}")
files = {}
for s in src: files[s.split(":")[0]] = files.get(s.split(":")[0], 0) + 1
for f, n in files.items(): print(f"  {f}: {n}")
