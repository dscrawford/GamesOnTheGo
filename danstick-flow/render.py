"""Render danstick's connect and press paths as an animated GIF."""
import sys
from PIL import Image, ImageDraw, ImageFont

FONTS = sys.argv[1]
OUT = sys.argv[2]
W, H = 1400, 1010
BG = (22, 24, 30)
PENDING = (48, 52, 62)
PENDING_TX = (130, 136, 150)
DONE = (34, 78, 62)
DONE_TX = (200, 235, 220)
ACTIVE = (250, 196, 64)
ACTIVE_TX = (25, 25, 25)
SIDE = (120, 84, 200)
EDGE = (90, 96, 110)
DOT = (255, 120, 80)


def font(name, size):
    return ImageFont.truetype(f"{FONTS}/{name}", size)


F_TITLE = font("DejaVuSans-Bold.ttf", 30)
F_HEAD = font("DejaVuSans-Bold.ttf", 22)
F_BOX = font("DejaVuSans-Bold.ttf", 16)
F_CODE = font("DejaVuSansMono.ttf", 13)
F_CAP = font("DejaVuSans.ttf", 18)
F_COUNT = font("DejaVuSans-Bold.ttf", 20)
F_NUM = font("DejaVuSans-Bold.ttf", 15)

# (title, code location, caption)
CONNECT = [
    ("Kernel makes /dev/input/eventN", "udev + evdev, not danstick",
     "You plug in a pad. The kernel and udev create an event node; danstick has done nothing yet."),
    ("Daemon tick spots a new node", "tick (20 ms) -> hotplug::event_nodes_since",
     "Every 20 ms the daemon lists /dev/input. It's cheap: it returns the old set if nothing changed."),
    ("Scan the devices (at most every 0.25 s)", "poll_controller_changes -> Scan::present",
     "A changed listing starts a discovery: sysfs capability bits plus one udevadm call, not one open per device."),
    ("Diff by signature: an arrival", "attached.diff -> announce_arrival",
     "Pads are matched by signature. A pad coming back to its old seat (or one seated before it left) takes that seat back."),
    ("Has a stored mapping?", "publish::has_mapping",
     "Known pad: it takes the next free player. A new pad goes through setup first (purple box)."),
    ("Grab the pad, create its clone", "start_republisher -> clone::create_on",
     "danstick takes the real pad with EVIOCGRAB and creates a uinput device named 'danstick Player N'."),
    ("Watch source + clone in epoll", "bring_up_republisher -> reactor.watch",
     "The real pad (input) and the clone (rumble back from games) both go into the daemon's epoll set."),
    ("Write the consumers' files", "rewrite_consumers -> publish::write_all",
     "It writes env.sh (SDL_GAMECONTROLLERCONFIG), the emulator profiles and assignments.json. gotg's danstick.sh reads env.sh."),
    ("Broadcast 'controller added'", "rebuild_for_attach -> broadcast",
     "An event goes out on the unix socket. The GOTG picker (gotg_ui/danstick.py) hears it and shows the player."),
]
SETUP = ("First time: setup", "poll_new_controllers\n(every 1 s) -> 'newpad'\nhold a button 0.25 s\n-> claim -> accept",
         "First time only: a 'newpad' event opens setup. Hold any button 0.25 s to claim a seat; accept then runs the same republisher steps.")

PRESS = [
    ("You press A", "pad hardware, USB / Bluetooth poll",
     "The press waits for the pad's next USB/BT report: about 4 ms at 125 Hz, more on BLE. That isn't danstick's time."),
    ("Kernel queues it on the grabbed node", "evdev, EVIOCGRAB",
     "The kernel queues the events on the real pad's node. Because danstick grabbed it, nobody else gets them."),
    ("epoll wakes the daemon", "Server::run -> on_source_read",
     "The daemon's single loop wakes up on the pad's fd. There are no threads and no polling interval."),
    ("Read the frame", "Republisher::forward -> source.fetch_events",
     "One non-blocking read takes everything queued, up to and including the SYN_REPORT."),
    ("Shape each event", "VirtualPad::shape",
     "Each axis gets calibration and the deadzone/tuning curve. Each button goes through the debouncer."),
    ("Translate to the clone's layout", "VirtualPad::outgoing -> xbox::Translator",
     "Your stored mapping turns the pad's own codes into the 360 layout the clone presents."),
    ("Sort: buttons now, sticks coalesced", "VirtualPad::sort -> positions slot",
     "Buttons go into the frame. Stick positions go into a slot that keeps only the latest value and is sent with the next press or by the flush timer."),
    ("One write() to the clone", "SYN_REPORT -> take_positions -> Output::emit",
     "At the frame's end the whole frame goes to uinput in one write. Then seating notes the press (to spot Steam's mirror pads)."),
    ("Game reads 'danstick Player N'", "kernel -> SDL / emulator",
     "The kernel publishes the frame on the clone's node, and the game reads it like any pad."),
]

COL_L, COL_R = 40, 740
BOX_W, BOX_H, GAP = 420, 64, 18
TOP = 150
SIDE_X, SIDE_W = COL_L + BOX_W + 30, 220


def box_xy(col, i):
    y = TOP + i * (BOX_H + GAP)
    return col, y, col + BOX_W, y + BOX_H


def rbox(d, xy, fill, outline=None, width=2, dashed=False):
    d.rounded_rectangle(xy, radius=10, fill=fill, outline=outline, width=width)


def draw_box(d, col, i, step, state, n):
    x0, y0, x1, y1 = box_xy(col, i)
    fill, tx = {"pending": (PENDING, PENDING_TX), "done": (DONE, DONE_TX),
                "active": (ACTIVE, ACTIVE_TX)}[state]
    rbox(d, (x0, y0, x1, y1), fill, outline=(255, 255, 255) if state == "active" else None)
    d.ellipse((x0 + 10, y0 + 18, x0 + 38, y0 + 46), fill=(0, 0, 0, 0) if False else (20, 20, 24))
    d.text((x0 + 24, y0 + 32), str(n), font=F_NUM, fill=(255, 255, 255), anchor="mm")
    d.text((x0 + 50, y0 + 12), step[0], font=F_BOX, fill=tx)
    d.text((x0 + 50, y0 + 38), step[1], font=F_CODE, fill=tx)


def arrow(d, col, i, lit):
    x = col + 50
    _, _, _, y1 = box_xy(col, i)
    y2 = y1 + GAP
    c = DONE_TX if lit else EDGE
    d.line((x, y1, x, y2 - 2), fill=c, width=3)
    d.polygon([(x - 6, y2 - 8), (x + 6, y2 - 8), (x, y2)], fill=c)


def draw_setup(d, state):
    _, y4a, _, y4b = box_xy(COL_L, 4)
    _, y5a, _, _ = box_xy(COL_L, 5)
    sx0, sy0 = SIDE_X, y4a - 30
    sx1, sy1 = SIDE_X + SIDE_W, y5a + 30
    fill = {"pending": PENDING, "active": SIDE, "done": (70, 56, 110)}[state]
    tx = PENDING_TX if state == "pending" else (240, 235, 255)
    rbox(d, (sx0, sy0, sx1, sy1), fill, outline=(255, 255, 255) if state == "active" else None)
    d.text((sx0 + 12, sy0 + 10), SETUP[0], font=F_BOX, fill=tx)
    d.multiline_text((sx0 + 12, sy0 + 36), SETUP[1], font=F_CODE, fill=tx, spacing=4)
    c = (200, 180, 255) if state != "pending" else EDGE
    ym = (y4a + y4b) // 2
    d.line((COL_L + BOX_W, ym, sx0, ym), fill=c, width=3)
    d.text((COL_L + BOX_W + 4, ym - 22), "no", font=F_CODE, fill=c)
    d.line((sx0 + 40, sy1, sx0 + 40, y5a + 32), fill=c, width=3)
    d.line((sx0 + 40, y5a + 32, COL_L + BOX_W, y5a + 32), fill=c, width=3)
    d.polygon([(COL_L + BOX_W, y5a + 32), (COL_L + BOX_W + 9, y5a + 26), (COL_L + BOX_W + 9, y5a + 38)], fill=c)
    d.text((COL_L + 58, y4b + 1), "yes", font=F_CODE, fill=DONE_TX if state != "pending" else EDGE)


def wrap(text, f, width, d):
    words, lines, cur = text.split(), [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if d.textlength(t, font=f) > width:
            lines.append(cur)
            cur = w
        else:
            cur = t
    lines.append(cur)
    return lines


def frame(phase, k, sub, setup_state):
    """phase 0 connect at step k, phase 1 press at step k, phase 2 summary."""
    im = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(im)
    d.text((W // 2, 30), "danstick: plugging in a controller, then pressing a button", font=F_TITLE,
           fill=(240, 240, 245), anchor="mt")
    d.text((W // 2, 72), "danstick @ 2a314c3 (GOTG's pin). Each box is one hop, named by the function that does it.",
           font=F_CODE, fill=PENDING_TX, anchor="mt")
    d.text((COL_L, 108), "1. Connect: plug in a pad", font=F_HEAD, fill=(240, 240, 245))
    d.text((COL_R, 108), "2. Press: a button reaches the game", font=F_HEAD, fill=(240, 240, 245))

    def st(p, i):
        if phase > p:
            return "done"
        if phase < p:
            return "pending"
        return "done" if i < k else ("active" if i == k else "pending")

    for i, s in enumerate(CONNECT):
        draw_box(d, COL_L, i, s, st(0, i), i + 1)
        if i < len(CONNECT) - 1:
            arrow(d, COL_L, i, st(0, i + 1) != "pending")
    draw_setup(d, setup_state)
    for i, s in enumerate(PRESS):
        draw_box(d, COL_R, i, s, st(1, i), i + 1)
        if i < len(PRESS) - 1:
            arrow(d, COL_R, i, st(1, i + 1) != "pending")
    # brace marking what danstick itself does on a press
    bx = COL_R + BOX_W + 14
    _, ya, _, _ = box_xy(COL_R, 2)
    _, _, _, yb = box_xy(COL_R, 7)
    c = (255, 150, 110)
    d.line((bx, ya, bx + 10, ya), fill=c, width=3)
    d.line((bx + 10, ya, bx + 10, yb), fill=c, width=3)
    d.line((bx, yb, bx + 10, yb), fill=c, width=3)
    d.multiline_text((bx + 20, (ya + yb) // 2 - 50),
                     "inside\ndanstick:\n6 hops,\n1 read,\n1 write,\n~0.013 ms", font=F_CODE, fill=c, spacing=4)

    # moving dot between boxes
    if phase in (0, 1) and sub > 0 and k > 0:
        col = COL_L if phase == 0 else COL_R
        _, _, _, y1 = box_xy(col, k - 1)
        y = y1 - 10 + (GAP + 20) * sub
        d.ellipse((col + 42, y - 8, col + 58, y + 8), fill=DOT)

    # footer: counter + caption
    fy = H - 110
    d.rounded_rectangle((40, fy, W - 40, H - 20), radius=10, fill=(32, 35, 44))
    if phase == 0 and k < 0:
        count, cap = "Ready", "A pad is about to be plugged in. Watch each hop light up, then a button press travel to the game."
    elif phase == 0:
        if setup_state == "active":
            count, cap = "Connect: step 5b (first-time pads only)", SETUP[2]
        else:
            count, cap = f"Connect: step {k + 1} of {len(CONNECT)}", CONNECT[k][2]
    elif phase == 1:
        count, cap = f"Press: step {k + 1} of {len(PRESS)}", PRESS[k][2]
    else:
        count = (f"Total: {len(CONNECT)} steps to connect (+1 setup the first time), "
                 f"{len(PRESS)} hops per press")
        cap = ("Connect takes 20 ms to 0.25 s to notice the pad. Per press, danstick adds about 0.013 ms "
               "(docs/LATENCY.md: 0.030 ms at p50 against a 0.017 ms floor).")
    d.text((60, fy + 12), count, font=F_COUNT, fill=ACTIVE)
    for j, line in enumerate(wrap(cap, F_CAP, W - 140, d)[:2]):
        d.text((60, fy + 44 + j * 24), line, font=F_CAP, fill=(225, 225, 230))
    return im


frames, durs = [], []


def add(im, ms):
    frames.append(im.convert("P", palette=Image.Palette.ADAPTIVE, colors=64))
    durs.append(ms)


add(frame(0, -1, 0, "pending"), 1200)
for k in range(len(CONNECT)):
    if k > 0:
        for s in (0.33, 0.66):
            add(frame(0, k, s, "done" if k > 4 else "pending"), 120)
    add(frame(0, k, 0, "done" if k > 4 else "pending"), 2600)
    if k == 4:
        add(frame(0, k, 0, "active"), 3200)
for k in range(len(PRESS)):
    if k > 0:
        for s in (0.33, 0.66):
            add(frame(1, k, s, "done"), 120)
    add(frame(1, k, 0, "done"), 2600)
add(frame(2, 0, 0, "done"), 6000)
frames[0].save(OUT, save_all=True, append_images=frames[1:], duration=durs, loop=0, optimize=True)
print(len(frames), "frames", sum(durs) / 1000, "s")
