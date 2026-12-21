"""#245: host seats vs the client's, from ordering.rs's own out-of-turn test case."""
import re, sys
src = open(sys.argv[1]).read()
case = src[src.index("fn a_pad_that_arrived_out_of_turn"):]
before = re.findall(r'seat\((\d+), "(event\d+)", "([^"]+)"\)', case[:case.index("assert_eq!(next_move(&seated)")])
move = re.search(r"Some\(\((\d+), (\d+)\)\)", case).groups()
after = re.findall(r'seat\((\d+), "(event\d+)", "([^"]+)"\)', case[case.index("let swapped"):case.index("in order")])
def col(x, title, seats, colour):
    out = [f'<text x="{x}" y="40" font-size="21" font-weight="bold" fill="white">{title}</text>']
    for i, (player, node, name) in enumerate(seats):
        wanted = re.match(r"Sunshine P(\d+)", name).group(1)
        ok = wanted == player
        y = 65 + i * 60
        out.append(f'<rect x="{x}" y="{y}" width="480" height="48" rx="8" fill="{"#2f7d4f" if ok else colour}"/>')
        out.append(f'<text x="{x+12}" y="{y+30}" font-size="15" fill="white">host player {player}: {name} ({node}), client seat {wanted}</text>')
    return "\n".join(out)
svg = ('<svg xmlns="http://www.w3.org/2000/svg" width="1020" height="250" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#11151a"/>'
       + col(20, "Before: seated in arrival order", before, "#8a3b3b")
       + col(520, f"After (#245): relay sends move {move[0]} -> {move[1]}", after, "#8a3b3b")
       + '<text x="20" y="215" font-size="15" fill="#ccd">Sunshine names each pad by the client\'s seat (sunshine-client-seat.patch); the relay swaps it there (ordering.rs).</text>'
       + '<text x="20" y="238" font-size="13" fill="#889">Seats, names and the move read from ordering.rs\'s test a_pad_that_arrived_out_of_turn_is_moved_to_its_clients_seat.</text></svg>')
open("order.svg", "w").write(svg)
