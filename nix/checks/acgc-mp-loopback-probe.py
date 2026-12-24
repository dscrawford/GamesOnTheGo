"""Under the loopback shim, a bind to the any-address binds loopback."""
import socket

for fam, any_addr, loopback in ((socket.AF_INET, "0.0.0.0", "127.0.0.1"), (socket.AF_INET6, "::", "::1")):
    sock = socket.socket(fam, socket.SOCK_DGRAM)
    sock.bind((any_addr, 0))
    assert sock.getsockname()[0] == loopback, sock.getsockname()
