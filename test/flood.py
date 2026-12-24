# flood.py MYPORT QEMUPORT: the network on the other end of Brix OS's card, by QEMU's
# dgram netdev. It answers DHCP (Brix OS gets 10.0.9.15), then sends 20 SYNs to port 9
# from made-up addresses that never answer, as a flood of forged SYNs does, and Brix OS
# must answer every one (it once ran out of buffers out and answered 4 to 7). Then a SYN
# with a wrong checksum from 10.0.9.200, a right one from 10.0.9.201, one with a wrong
# IP header checksum from 10.0.9.202 and one that says IP version 6 from 10.0.9.203,
# and to UDP port 10 "bad!" with a wrong checksum and "good" with a right one. Brix OS
# must send 10.0.9.201 a SYN, ACK (to the gateway's MAC, as no ARP answer comes) and
# the others none. Then an ACK from 10.0.9.204 that belongs to no connection: the reset
# that answers it must say 0 in its ack field, as it has no ACK flag (it said the first
# number of the last SYN plus one, which helps a forger). Brix OS's 4 SYNs to 192.0.2.1
# must start at numbers far apart, as random ones are: the CPU's clock gave numbers
# some 10,000 apart. Then 34 connections to port 11, where nobody accepts, from
# addresses past the gateway: each SYN must get a SYN, ACK, and no ACK a reset; 32
# wait in the queue and the last 2 ACKs are dropped (a full queue of 8 reset 26 of
# them). The first of our 4 SYNs must say "window scale 5"; it gets a SYN, ACK that
# scales too, then 112,000 bytes that no program reads, and Brix OS must take them all
# (with a window of 64 KiB it took 65,536). That connection also gets 100,000 bytes to send,
# to a window of 8 MiB, and none is acked: Brix OS must stop at ten segments (it sent all
# at once, and a real network dropped most of them). Before those bytes it gets three
# segments that each start past a gap: the answer to the third must name all three
# stretches, the newest first (SACK), so the other end sends only what is missing; with
# one stretch kept and none named, a download on wifi took 11 to 60 s, where 1.5 s do.
# It prints "flood: sent 20", then what it saw. With no DHCP ask in 20 s it ends with an error.
import random
import socket
import struct
import sys
import time

GUEST = bytes.fromhex("525400123456")
US = bytes.fromhex("5254000a0901")
GW = socket.inet_aton("10.0.9.1")
ME = socket.inet_aton("10.0.9.15")
ALL = b"\xff" * 4
FAR = socket.inet_aton("192.0.2.1")
STRAY = socket.inet_aton("10.0.9.204")


def csum(b: bytes) -> int:
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack("!%dH" % (len(b) // 2), b))
    while s >> 16:
        s = (s & 0xFFFF) + (s >> 16)
    return ~s & 0xFFFF


def ip4(src: bytes, dst: bytes, proto: int, payload: bytes) -> bytes:
    h = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), 0, 0x4000, 64, proto, 0, src, dst)
    return h[:10] + struct.pack("!H", csum(h)) + h[12:] + payload


def l4(src: bytes, dst: bytes, proto: int, seg: bytes, at: int) -> bytes:
    c = csum(src + dst + struct.pack("!BBH", 0, proto, len(seg)) + seg) or 0xFFFF
    return seg[:at] + struct.pack("!H", c) + seg[at + 2 :]


def eth(dst: bytes, payload: bytes) -> bytes:
    return dst + US + b"\x08\x00" + payload


def dhcp(ask: bytes, kind: int) -> bytes:
    b = bytes([2, 1, 6, 0]) + ask[46:50] + bytes(8) + ME + GW + bytes(4) + ask[70:86] + bytes(192)
    b += bytes([0x63, 0x82, 0x53, 0x63, 53, 1, kind, 54, 4]) + GW + bytes([1, 4, 255, 255, 255, 0, 3, 4]) + GW
    b += bytes([6, 4]) + GW + bytes([51, 4]) + struct.pack("!I", 3600) + bytes([255])
    b += bytes(max(0, 300 - len(b)))
    u = struct.pack("!HHHH", 67, 68, 8 + len(b), 0) + b
    return eth(GUEST, ip4(GW, ALL, 17, l4(GW, ALL, 17, u, 6)))


def kind_of(f: bytes) -> int:
    o = 282
    while o + 2 <= len(f) and f[o] != 255:
        if f[o] == 0:
            o += 1
            continue
        if f[o] == 53:
            return f[o + 2]
        o += 2 + f[o + 1]
    return 0


def main() -> None:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.bind(("127.0.0.1", int(sys.argv[1])))
    s.settimeout(20)
    to = ("127.0.0.1", int(sys.argv[2]))
    while True:
        f = s.recv(2048)
        if len(f) < 282 or f[12:14] != b"\x08\x00" or f[23] != 17 or f[36:38] != b"\x00\x43":
            continue
        k = kind_of(f)
        if k == 1:
            s.sendto(dhcp(f, 2), to)
        elif k == 3:
            s.sendto(dhcp(f, 5), to)
            break
    # a real connection to port 12, then its second half before its first; neither is sent twice
    t = struct.pack("!HHIIBBHHH", 4012, 12, 7000, 0, 0x50, 2, 65535, 0, 0)
    s.sendto(eth(GUEST, ip4(GW, ME, 6, l4(GW, ME, 6, t, 16))), to)
    while True:
        f = s.recv(2048)
        if f[12:14] == b"\x08\x00" and f[23] == 6 and f[34:38] == b"\x00\x0c\x0f\xac" and (f[47] & 0x12) == 0x12:
            break
    ack = (struct.unpack("!I", f[38:42])[0] + 1) % 2**32
    for seq, flags, data in ((7001, 0x10, b""), (7006, 0x18, b"world"), (7001, 0x18, b"hello")):
        t = struct.pack("!HHIIBBHHH", 4012, 12, seq, ack, 0x50, flags, 65535, 0, 0) + data
        s.sendto(eth(GUEST, ip4(GW, ME, 6, l4(GW, ME, 6, t, 16))), to)
    for i in range(20):
        src = socket.inet_aton("10.0.9.%d" % (100 + i))
        t = struct.pack("!HHIIBBHHH", random.randint(1024, 65535), 9, random.getrandbits(32), 0, 0x50, 2, 65535, 0, 0)
        s.sendto(eth(GUEST, ip4(src, ME, 6, l4(src, ME, 6, t, 16))), to)
    print("flood: sent 20")
    time.sleep(1.5)  # its answers to those go out first
    for n in (200, 201, 202, 203):
        src = socket.inet_aton("10.0.9.%d" % n)
        t = l4(src, ME, 6, struct.pack("!HHIIBBHHH", 4000 + n, 9, 1000, 0, 0x50, 2, 65535, 0, 0), 16)
        t = t[:16] + bytes([t[16] ^ 0x5A]) + t[17:] if n == 200 else t
        p = ip4(src, ME, 6, t)
        if n == 202:  # a wrong IP header checksum
            p = p[:10] + bytes([p[10] ^ 0x5A]) + p[11:]
        if n == 203:  # version 6, with a header checksum that is right for that
            h = b"\x65" + p[1:10] + b"\0\0" + p[12:20]
            p = h[:10] + struct.pack("!H", csum(h)) + h[12:] + p[20:]
        s.sendto(eth(GUEST, p), to)
    t = l4(STRAY, ME, 6, struct.pack("!HHIIBBHHH", 4204, 7, 5000, 7777, 0x50, 0x10, 65535, 0, 0), 16)
    s.sendto(eth(GUEST, ip4(STRAY, ME, 6, t)), to)
    for i in range(34):
        src = socket.inet_aton("198.51.100.%d" % (1 + i))
        t = l4(src, ME, 6, struct.pack("!HHIIBBHHH", 5000 + i, 11, 2000, 0, 0x50, 2, 65535, 0, 0), 16)
        s.sendto(eth(GUEST, ip4(src, ME, 6, t)), to)
    for data, right in ((b"bad!", False), (b"good", True)):
        u = l4(GW, ME, 17, struct.pack("!HHHH", 4000, 10, 8 + len(data), 0) + data, 6)
        u = u if right else u[:6] + bytes([u[6] ^ 0x5A]) + u[7:]
        s.sendto(eth(GUEST, ip4(GW, ME, 17, u)), to)
    asked = set()
    rstack = None
    firsts: dict[bytes, int] = {}  # a SYN's first number, by its port
    qsyn: set[bytes] = set()  # who got a SYN, ACK from port 11
    qrst = 0
    big = None  # the port of the connection of ours that gets an answer
    bigseq = took = sent = out = 0
    scale = "none"
    named: list[str] = []  # the stretches past a gap the longest answer named
    BIG = 112000
    s.settimeout(0.2)
    end = time.time() + 2
    while time.time() < end or (big and took < BIG and time.time() < end + 4):
        try:
            f = s.recv(2048)
        except socket.timeout:
            f = b"\0" * 60
        far = f[12:14] == b"\x08\x00" and f[23] == 6 and f[26:34] == ME + FAR
        if far and (f[47] & 0x12) == 2 and big is None:
            big = f[34:36]
            bigseq = (struct.unpack("!I", f[38:42])[0] + 1) % 2**32
            if f[46] == 0x80 and f[58:61] == b"\x01\x03\x03" and f[62:66] == b"\x01\x01\x04\x02":
                scale = str(f[61])
            t = struct.pack("!H", 7) + big + struct.pack("!IIBBHHH", 9000, bigseq, 0x80, 0x12, 65535, 0, 0)
            t += bytes.fromhex("020405b40103030701010402")
            s.sendto(eth(GUEST, ip4(FAR, ME, 6, l4(FAR, ME, 6, t, 16))), to)
            for at in (8400, 2800, 5600):  # three segments, each past a gap
                t = struct.pack("!H", 7) + big + struct.pack("!IIBBHHH", 9001 + at, bigseq, 0x50, 0x10, 65535, 0, 0)
                t += bytes([at // 1400]) * 1400
                s.sendto(eth(GUEST, ip4(FAR, ME, 6, l4(FAR, ME, 6, t, 16))), to)
        if far and big == f[34:36] and (f[47] & 0x17) == 0x10:
            n = struct.unpack("!H", f[16:18])[0] - 20 - (f[46] >> 4) * 4
            if n > 0:
                out = max(out, (struct.unpack("!I", f[38:42])[0] + n - bigseq) % 2**32)
            took = max(took, (struct.unpack("!I", f[42:46])[0] - 9001) % 2**32)
            o = f[54 : 34 + (f[46] >> 4) * 4]
            if o[:3] == b"\x01\x01\x05" and len(o) >= 4 + (o[3] - 2) and len(o) > len(named) * 8 + 4:
                b = struct.unpack("!%dI" % ((o[3] - 2) // 4), o[4 : 2 + o[3]])
                named = ["%d-%d" % ((x - 9001) % 2**32, (y - 9001) % 2**32) for x, y in zip(b[::2], b[1::2])]
            sent = max(sent, took)
        if big and len(f) == 60 and f[12:14] == b"\0\0":
            sent = took  # nothing came for 0.2 s: again from its last answer
        if big and sent < BIG:  # 10 segments at a time
            for at in range(sent, min(sent + 14000, BIG), 1400):
                t = struct.pack("!H", 7) + big + struct.pack("!IIBBHHH", 9001 + at, bigseq, 0x50, 0x10, 65535, 0, 0)
                t += bytes([at // 1400]) * 1400
                s.sendto(eth(GUEST, ip4(FAR, ME, 6, l4(FAR, ME, 6, t, 16))), to)
            sent = min(sent + 14000, BIG)
        if f[12:14] == b"\x08\x00" and f[23] == 6 and (f[47] & 0x12) == 0x12:
            asked.add(socket.inet_ntoa(f[30:34]))
        if f[12:14] == b"\x08\x00" and f[23] == 6 and f[34:36] == b"\x00\x0b":
            src = f[30:34]
            if (f[47] & 0x12) == 0x12 and src not in qsyn:
                qsyn.add(src)
                ack = (struct.unpack("!I", f[38:42])[0] + 1) % 2**32
                t = struct.pack("!HHIIBBHHH", struct.unpack("!H", f[36:38])[0], 11, 2001, ack, 0x50, 0x10, 65535, 0, 0)
                s.sendto(eth(GUEST, ip4(src, ME, 6, l4(src, ME, 6, t, 16))), to)
            if f[47] & 4:
                qrst += 1
        if f[12:14] == b"\x08\x00" and f[23] == 6 and f[47] & 4 and f[30:34] == STRAY:
            rstack = struct.unpack("!I", f[42:46])[0]
        if f[12:14] == b"\x08\x00" and f[23] == 6 and (f[47] & 0x12) == 2 and f[26:34] == ME + FAR:
            firsts.setdefault(f[34:36], struct.unpack("!I", f[38:42])[0])
    got = len(asked & {"10.0.9.%d" % (100 + i) for i in range(20)})
    print("flood: %s of the 20 forged SYNs got a SYN, ACK" % ("all" if got == 20 else got))
    n = list(firsts.values())
    near = [min((b - a) % 2**32, (a - b) % 2**32) < 2**24 for a, b in zip(n, n[1:])]
    if len(n) < 4:
        print("flood: saw %d of our 4 SYNs" % len(n))
    elif all(near):
        print("flood: our 4 SYNs start at numbers close together")
    else:
        print("flood: our 4 SYNs start at numbers far apart")
    print("flood: our SYN says window scale %s, and %d bytes nobody read were taken" % (scale, took))
    print("flood: with nothing acked, Brix OS sent %d bytes" % out)
    print("flood: past three gaps, the answer names %s" % (" ".join(named) or "none"))
    four = {"10.0.9.%d" % n for n in (200, 201, 202, 203)}
    if asked & four == {"10.0.9.201"}:
        print("flood: only the SYN with right checksums and IP version got an answer")
    else:
        print("flood: SYN, ACK went to %s" % (" ".join(sorted(asked & four)) or "none"))
    print("flood: a full queue: %d SYN, ACKs and %d resets" % (len(qsyn), qrst))
    if rstack is None:
        print("flood: no reset came to the stray ACK")
    else:
        print("flood: the reset to a stray ACK has %d in its ack field" % rstack)


main()
