"""What a finished loader does for a play whose launch still has work, and what a second picker does."""
import inspect, os, sys, tempfile
from types import SimpleNamespace
from gotg_ui import plans
G = SimpleNamespace(key=("n64", "usa.mario_party_3"))
kw = dict(picker=None, restoring=None, starting=None, game=G, variant=None, version=None)
if "ready" in inspect.signature(plans.on_prepare_done).parameters:
    kw["ready"] = lambda: False
d = plans.on_prepare_done("play", True, [], **kw)
print("$ loader done: install of n64/usa.mario_party_3, `gotg complete ready` says: not ready")
if getattr(d, "prepare_again", False):
    print("  -> prepare_again: the loader runs `gotg install` again, on screen")
else:
    print(f"  -> begin={d.begin[1]!r}: the picker closes its window, `gotg play` builds out of sight")
print()
print("$ GOTG pressed again while the first picker waits on that game")
try:
    from gotg_ui import alone
    os.environ["XDG_RUNTIME_DIR"] = tempfile.mkdtemp()
    first = alone.claim()
    print(f"  first picker holds {alone.lock_path().name}: {first is not None}")
    print(f"  second picker claims it: {alone.claim() is not None}")
    print("  -> 'GOTG is already open' for 4 s, then exits; danstick is never asked")
except ImportError:
    print("  second picker: ensure_daemon(fresh=True, follow=<its own pid>)")
    print("  -> danstick: a new session, the daemon is replaced; the game loses every controller")
