"""Before/after: what SDL3 reads for a walked trigger under danstick's mapping line."""
import re, sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

lines = dict(l.split(" ", 1) for l in open(sys.argv[1]).read().split("\n") if l)
def target(line, field):
    return re.search(rf",{field}:([^,]+),", line).group(1)

def sdl_trigger(spelled, raw):
    """SDL3 HandleJoystickAxis for a trigger output (0..32767), evdev 0..255 scaled by SDL's Linux joystick."""
    v = int(-32768 + raw * 65535 / 255)
    m = re.fullmatch(r"([+-]?)a\d+(~?)", spelled)
    half, inv = m.group(1), m.group(2)
    lo, hi = {"+": (0, 32767), "-": (0, -32768), "": (-32768, 32767)}[half]
    if inv: lo, hi = hi, lo
    if not (min(lo, hi) <= v <= max(lo, hi)):
        return 0.0
    n = (v - lo) / (hi - lo)
    return 100 * int(n * 32767) / 32767

pulls = list(range(256))
fig, axes = plt.subplots(1, 2, figsize=(11, 4.6), sharey=True)
for ax, key, title, col in [(axes[0], "BEFORE", "Before: danstick 7a9e478", "#c0392b"),
                            (axes[1], "AFTER", "After: danstick 084e509 (#55)", "#1e8449")]:
    t = target(lines[key], "lefttrigger")
    ys = [sdl_trigger(t, p) for p in pulls]
    ax.plot([100 * p / 255 for p in pulls], ys, color=col, lw=2.5)
    ax.plot([0, 100], [0, 100], color="#999", ls=":", lw=1)
    half = sdl_trigger(t, 128)
    ax.scatter([100 * 128 / 255], [half], color=col, zorder=3, s=50)
    ax.annotate(f"half pull → {half:.0f}%", (50, half), xytext=(8, -18 if half > 20 else 12),
                textcoords="offset points", fontsize=10)
    ax.set_title(f"{title}\nlefttrigger:{t}  (sticks: -leftx:{target(lines[key], '-leftx')} +leftx:{target(lines[key], r'\+leftx')})",
                 fontsize=10.5)
    ax.set_xlabel("trigger pull on the clone (evdev 0..255), %")
    ax.grid(alpha=.3); ax.set_xlim(0, 100); ax.set_ylim(-3, 103)
axes[0].set_ylabel("SDL_GetGamepadAxis(LEFT_TRIGGER), %")
fig.suptitle("A walked trigger on a streamed Xbox Series pad (045e:0b13), as SDL3 reads it", fontsize=12)
fig.text(0.5, 0.005, "Lines are danstick-core's mapping_line output at each pin; curve is SDL3's HandleJoystickAxis from SDL_gamepad.c. Dotted: ideal.",
         ha="center", fontsize=8.5, color="#444")
fig.tight_layout(rect=(0, 0.03, 1, 1))
fig.savefig(sys.argv[2], dpi=110)
