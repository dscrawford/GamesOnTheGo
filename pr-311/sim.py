"""Run pad.py on a fake clock for N seconds; dump its presses."""
import runpy, sys, time, signal, os, threading
pad, out, secs = sys.argv[1], sys.argv[2], float(sys.argv[3])
os.environ["PADSIM_OUT"] = out
clock = [0.0]
time.monotonic = lambda: clock[0]
def sleep(s):
    clock[0] += s
    if clock[0] >= secs:
        mod = sys.modules.get("__padmain__")
        g["running"] = False
time.sleep = sleep
sys.argv = [pad] + sys.argv[4:]
src = open(pad).read()
g = {"__name__": "__padmain__"}
code = compile(src, pad, "exec")
exec(code, g)
g["main"]()
