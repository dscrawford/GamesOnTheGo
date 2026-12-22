"""Titled before/after text panels for #267 and #268, from files made from real builds and logs."""
import sys
from PIL import Image, ImageDraw, ImageFont

mono, bold, which = sys.argv[1], sys.argv[2], sys.argv[3]
M, B, S = ImageFont.truetype(mono, 16), ImageFont.truetype(bold, 22), ImageFont.truetype(mono, 14)
RED, GREEN, GREY, BLUE = "#b30", "#0a5", "#555", "#06c"

def panel(title, legend, sections, out):
    lines = [("t", title), ("l", legend)]
    for head, colour, body in sections:
        lines.append(("h", head, colour))
        lines += [("c", l, c) for l, c in body]
    h = 40 + sum(36 if k[0] in "th" else 22 for k in lines) + 20
    img = Image.new("RGB", (1500, h), "white"); d = ImageDraw.Draw(img); y = 15
    for k in lines:
        if k[0] == "t": d.text((20, y), k[1], fill="black", font=B); y += 36
        elif k[0] == "l": d.text((20, y), k[1], fill=GREY, font=S); y += 30
        elif k[0] == "h": y += 8; d.text((20, y), k[1], fill=k[2], font=B); y += 34
        else: d.text((30, y), k[1], fill=k[2], font=M); y += 22
    img.save(out)

if which == "267":
    d = "pr-267/"
    code = lambda f: [(l, BLUE if "seq" in l or "fail" in l or "tail" in l or "grep" in l else "black") for l in open(d + f).read().splitlines() if l.strip()]
    panel("settings-stream: Moonlight's pairing wait",
          "From nix/checks/settings-stream.nix on development (before) and this PR (after); the outputs are real: CI run 50952074745 on #264, and this branch's check here.",
          [("Before: 60 x 0.5 s = 30 s, and a failure says only that", RED, code("before.txt")[-12:] + [("", "black"), ("CI on #264, a runner still compiling moonlight-qt:", GREY)] + [(l, RED) for l in open(d + "ci-fail.txt").read().splitlines()]),
           ("After: up to 2 minutes on the paired mark, with both programs' logs on a failure", GREEN, code("after.txt")[-19:] + [("", "black"), ("checks.settings-stream on this branch:", GREY)] + [(l, GREEN) for l in open(d + "run.txt").read().splitlines()])],
          d + "before-after.png")
else:
    d = "pr-268/"
    rows = [l.split("|") for l in open(d + "rows.txt").read().splitlines()]
    w = max(len(r[0]) for r in rows) + 2
    fmt = lambda r, i: (r[0].ljust(w) + r[i], RED if i == 1 and r[1] != r[2] else (GREEN if r[1] != r[2] else "black"))
    panel("Settings rows of games that run on a port",
          "jq -r '.rows[].id' <env>/share/gotg/settings.json, from real builds of development (b543d1d3) and this PR; gamecube and n64 are the emulator envs, unchanged.",
          [("Before: a port game offered its platform emulator's rows (Dolphin, RetroArch)", RED, [fmt(r, 1) for r in rows]),
           ("After: a game with its own emulator keeps gamescope's rows only", GREEN, [fmt(r, 2) for r in rows])],
          d + "before-after.png")
