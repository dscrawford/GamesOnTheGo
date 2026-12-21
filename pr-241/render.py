"""#241: what Moonlight could open on a docked Deck under Steam, read from the bats test."""
import re, sys
src = open(sys.argv[1]).read()
test = src[src.index('@test "a docked Deck under Steam'):]
test = test[:test.index('\n}\n')]
nodes = []
for m in re.finditer(r'for n in ([\d ]+); do[^\n]*?input_node "event\$\(\((\d+) \+ n\)\)" "([^"]+)" (\w+)', test):
    for n in m.group(1).split():
        nodes.append((f"event{int(m.group(2)) + int(n)}", m.group(3).replace("$n", n), m.group(4)))
for m in re.finditer(r'input_node "event\$\(\((\d+) \+ n\)\)" "danstick Player \$n" (\w+)', test):
    for n in "1 2 3 4".split():
        nodes.append((f"event{int(m.group(1)) + int(n)}", f"danstick Player {n}", m.group(2)))
for m in re.finditer(r'^\s*input_node (event\d+) "([^"]+)" (\w+)$', test, re.M):
    nodes.append(m.groups())
nodes = sorted(set(nodes), key=lambda n: int(n[0][5:]))
seated = re.search(r'"seat\\":1,\\"clone\\":\\"/dev/input/(event\d+)', test).group(1)
link = re.search(r'ls "\$pads/links"\)" = (event\d+)', test).group(1)
# Before (since #162): EXCEPT=045e/028e, Steam's allow set: the clones, plus every Steam pad.
before = [n for n in nodes if n[2] in ("045e", "28de")]
after = [n for n in nodes if n[0] == seated]
H = 110 + 34 * max(len(nodes), 1)
def col(x, title, rows, chosen, colour, foot):
    out = [f'<text x="{x}" y="40" font-size="22" font-weight="bold" fill="white">{title}</text>']
    for i, (node, name, vid) in enumerate(nodes):
        y = 70 + i * 34
        on = (node, name, vid) in chosen
        out.append(f'<rect x="{x}" y="{y}" width="470" height="28" rx="6" fill="{colour if on else "#1d222a"}"/>')
        out.append(f'<text x="{x+10}" y="{y+19}" font-size="15" fill="{"white" if on else "#667"}">{node}  {name}  ({vid})</text>')
    out.append(f'<text x="{x}" y="{H-12}" font-size="16" fill="#ccd">{foot}</text>')
    return "\n".join(out)
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="{H+30}" font-family="DejaVu Sans">'
       f'<rect width="100%" height="100%" fill="#11151a"/>'
       + col(20, f"Before: Moonlight opens {len(before)} pads", nodes, before, "#8a3b3b",
             f"{len(before)} here (11 on the Deck); the host seated 4 nobody held")
       + col(510, f"After (#241): Moonlight opens {len(after)}", nodes, after, "#2f7d4f",
             f"/dev/input: {link} -> {seated}, seat 1 as player 1")
       + f'<text x="20" y="{H+20}" font-size="14" fill="#889">Nodes, the seated clone and the link read from tests/client/stream-client.bats (docked Deck under Steam).</text></svg>')
open("pads.svg", "w").write(svg)
print(len(nodes), len(before), len(after))
