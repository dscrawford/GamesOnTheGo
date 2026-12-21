"""danstick#22: seats on a stream host, before/after, as GOTG's e2e sets them up."""
import re, sys
test = open(sys.argv[1]).read()  # tests/e2e/test_controllers.py on fix/stream-host-seating
seats = int(re.search(r'"players": (\d+), "arrive": \["Sunshine "\]', test).group(1))
pads = [f"Sunshine pad {n}" for n in range(1, seats + 2)]
W, H = 1100, 400
def row(y, title, seated, refused, note, colour):
    out = [f'<text x="20" y="{y}" font-size="22" font-weight="bold" fill="white">{title}</text>']
    for i, name in enumerate(seated):
        x = 20 + i * 212
        pressed = name == pads[-1]
        out.append(f'<rect x="{x}" y="{y+15}" width="204" height="70" rx="10" fill="{"#2f7d4f" if pressed else "#3a4250"}"/>')
        out.append(f'<text x="{x+102}" y="{y+42}" font-size="16" fill="white" text-anchor="middle">player {i+1}</text>')
        out.append(f'<text x="{x+102}" y="{y+66}" font-size="14" fill="#dde" text-anchor="middle">{name}{" (pressed)" if pressed else " (silent)"}</text>')
    x = 20 + seats * 212 + 16
    out.append(f'<rect x="{x}" y="{y+15}" width="204" height="70" rx="10" fill="none" stroke="{colour}" stroke-width="3" stroke-dasharray="6 4"/>')
    out.append(f'<text x="{x+102}" y="{y+42}" font-size="16" fill="{colour}" text-anchor="middle">no seat</text>')
    out.append(f'<text x="{x+102}" y="{y+66}" font-size="14" fill="{colour}" text-anchor="middle">{refused}</text>')
    out.append(f'<text x="20" y="{y+115}" font-size="16" fill="#aab">{note}</text>')
    return "\n".join(out)
before = row(40, "Before: the first four arrivals keep every seat", pads[:seats], f"{pads[-1]} (pressed)",
             "The pad somebody presses never plays; nothing says why (info: held a button but every seat is taken).", "#e06c6c")
after = row(250, "After (danstick#22): the pressed arrival takes the lowest silent seat", [pads[-1]] + pads[1:seats],
            f"{pads[0]} (silent)", "ERROR: ... arrived, but all 4 seats are taken: more pads arrived than there are seats", "#e0b46c")
open("seats.svg", "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">'
    f'<rect width="100%" height="100%" fill="#11151a"/>{before}{after}</svg>')
