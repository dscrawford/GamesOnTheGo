"""Fake evdev: records presses against a fake clock."""
import json, os, time as _t
class _E: pass
e = _E()
for i, n in enumerate("EV_KEY EV_ABS BTN_SOUTH BTN_EAST BTN_NORTH BTN_WEST BTN_TL BTN_TR BTN_SELECT BTN_START BTN_MODE BTN_THUMBL BTN_THUMBR ABS_X ABS_Y ABS_RX ABS_RY ABS_Z ABS_RZ ABS_HAT0X ABS_HAT0Y".split()):
    setattr(e, n, n)
ecodes = e
def AbsInfo(*a): return a
LOG = []
class UInput:
    def __init__(self, *a, **k): self.device = None; self.devnode = "/dev/input/fake"
    def write(self, t, code, v):
        if t == "EV_KEY" and v == 1: LOG.append((round(_t.monotonic(), 2), code))
    def syn(self): pass
    def close(self):
        json.dump(LOG, open(os.environ["PADSIM_OUT"], "w"))
