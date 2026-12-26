"""Before/after for PR 425: which pointer motions after a pad step may move the selection."""
import importlib.util, sys

def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec); sys.modules[name] = mod; spec.loader.exec_module(mod); return mod

old, new = load("old", sys.argv[1]), load("new", sys.argv[2])
# One pad step, 40 one-pixel drift events, then one 80x40 swipe, then a click and 1 px.
script = [("step", None)] + [("drift", (1, 0))] * 40 + [("swipe", (80, 40)), ("click", None), ("move", (1, 0))]

def run_old():
    p, _ = old.Pointer().moved((640, 400), (5, 0)); x, y = 640, 400; out = []
    for kind, rel in script:
        if kind == "step": p = p.stepped(); out.append(None); continue
        if kind == "click": out.append(None); continue
        x, y = x + rel[0], y + rel[1]; p, h = p.moved((x, y), rel); out.append(h)
    return out

def run_new():
    p = new.Pointer(); out = []
    for kind, rel in script:
        if kind == "step": p = p.stepped(); out.append(None); continue
        if kind == "click": p = p.clicked(); out.append(None); continue
        p, h = p.moved(rel); out.append(h)
    return out

W, cell, x0 = 1180, 22, 40
def row(y, title, legend, res):
    s = [f'<text x="{x0}" y="{y}" font-size="20" font-weight="bold">{title}</text>',
         f'<text x="{x0}" y="{y+22}" font-size="14" fill="#444">{legend}</text>']
    for i, ((kind, _), h) in enumerate(zip(script, res)):
        cx = x0 + i * (cell + 2); cy = y + 36
        fill = "#888" if h is None else ("#d33" if h else "#2a2")
        s.append(f'<rect x="{cx}" y="{cy}" width="{cell}" height="{cell}" fill="{fill}"/>')
        if kind in ("step", "swipe", "click"):
            dy = 30 if kind == "click" else 16
            s.append(f'<text x="{cx+cell/2}" y="{cy+cell+dy}" font-size="12" text-anchor="middle">{kind}</text>')
    n = sum(1 for h in res if h)
    s.append(f'<text x="{x0}" y="{y+112}" font-size="14">{n} of {sum(1 for h in res if h is not None)} motions let hover move the selection</text>')
    return s

o, n = run_old(), run_new()
first = o.index(True)
body = [f'<rect width="{W}" height="330" fill="white"/>']
body += row(40, "Before (development): hover wakes after a step",
            f"red = hover may move the selection; first at drift pixel {first} (WAKE = {old.WAKE} px); green = ignored; grey = step/click", o)
body += row(190, "After (this PR): only a click hands the selection back",
            "same events through the new pointer.py; red after the click is the desktop mouse working again", n)
open("pointer-drift.svg", "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="330" font-family="DejaVu Sans">{"".join(body)}</svg>')
