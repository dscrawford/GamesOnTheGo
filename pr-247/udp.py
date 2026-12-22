"""Stand-in for RetroArch's command port: prints each datagram it receives."""
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 55355)); s.settimeout(float(sys.argv[1]))
try:
    while True:
        d, _ = s.recvfrom(4096); print("udp 55355 <- " + d.decode().strip(), flush=True)
except socket.timeout:
    pass
