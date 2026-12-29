"""Under the loopback shim, binds go to loopback and only the first HELLO is dropped."""
import socket
import struct

for fam, any_addr, loopback in ((socket.AF_INET, "0.0.0.0", "127.0.0.1"), (socket.AF_INET6, "::", "::1")):
    sock = socket.socket(fam, socket.SOCK_DGRAM)
    sock.bind((any_addr, 0))
    assert sock.getsockname()[0] == loopback, sock.getsockname()

rx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
rx.bind(("127.0.0.1", 0))
rx.settimeout(2)
tx = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def packet(kind, nonce):
    return struct.pack("<IBBHI", 0x41434E50, kind, 0, 4, nonce)


tx.sendmsg([packet(0, 1)], [], 0, rx.getsockname())
tx.sendto(packet(1, 2), rx.getsockname())
tx.sendto(packet(0, 3), rx.getsockname())
got = [struct.unpack("<IBBHI", rx.recv(64))[4] for _ in range(2)]
assert got == [2, 3], got
