"""QA's danstick stand-in, joining twice: player 2 at --join-at, player 3 at --again (after the first painter has gone)."""
import argparse, importlib.util, json, os, socket, threading, time
spec = importlib.util.spec_from_file_location("qa", "/workspace/GamesOnTheGo/src/client/qa/danstick.py")
qa = importlib.util.module_from_spec(spec); spec.loader.exec_module(qa)
ap = argparse.ArgumentParser(); ap.add_argument("--socket"); ap.add_argument("--join-at", type=float); ap.add_argument("--again", type=float, default=18)
args = ap.parse_args()
try: os.unlink(args.socket)
except FileNotFoundError: pass
server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); server.bind(args.socket); server.listen(4)
clients, lock, started = [], threading.Lock(), time.monotonic()
def accept():
    while True:
        conn, _ = server.accept()
        with lock: clients.append(conn)
threading.Thread(target=accept, daemon=True).start()
def send(line):
    data = (json.dumps(line) + "\n").encode()
    with lock:
        for conn in list(clients):
            try: conn.sendall(data)
            except OSError: clients.remove(conn)
for at, player in ((args.join_at, 2), (args.again, 3)):
    for offset, line in qa.events(1.5, f"QA Joiner {player}"):
        time.sleep(max(started + at + offset - time.monotonic(), 0.0))
        if line.get("player") == qa.PLAYER: line = dict(line, player=player)
        send(line)
while True: time.sleep(3600)
