"""What a heartbeat may register as a host's address."""
from gotg.hosts import parse_host

DESK = {"name": "desk", "backend": "wolf", "port": 47989, "gpu": "", "capacity": 1}
for a in ["127.0.0.1", "::1", "169.254.169.254", "10.0.0.72", "172.16.0.1", "0.0.0.0",
          "192.168.0.59", "100.122.87.62", "fd7a:115c:a1e0::1"]:
    try:
        parse_host({**DESK, "address": a})
        print(f"register {a:<20} -> accepted")
    except ValueError as e:
        print(f"register {a:<20} -> refused: internal address")
