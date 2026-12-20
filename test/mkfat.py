#!/usr/bin/env python3
# mkfat.py IMAGE FOLDER [START]: copy FOLDER's files and folders into the empty FAT32 file
# system that mkfs.vfat made in IMAGE (at byte START, 0 if not said), each with a long
# name. For the test of `fat`: no root and no mtools are needed. FAT32 only.
import os
import struct
import sys

img, src = sys.argv[1], sys.argv[2]
start = int(sys.argv[3]) if len(sys.argv) > 3 else 0
f = open(img, "r+b")
f.seek(start)
b = f.read(512)
bps, spc, res, nfats = struct.unpack_from("<HBHB", b, 11)
fatsz, root = struct.unpack_from("<I", b, 36)[0], struct.unpack_from("<I", b, 44)[0]
assert struct.unpack_from("<H", b, 17)[0] == 0 and fatsz, "not FAT32"
cb = bps * spc
data = (res + nfats * fatsz) * bps
free = [3]  # the next free cluster: mkfs gave 2 to the top folder
count = [0]


def setfat(c: int, v: int) -> None:
    for k in range(nfats):
        f.seek(start + (res + k * fatsz) * bps + c * 4)
        f.write(struct.pack("<I", v))


def store(content: bytes) -> int:
    """Write content to new clusters, chained. Returns the first, 0 for nothing."""
    n = (len(content) + cb - 1) // cb
    if n == 0:
        return 0
    first = free[0]
    free[0] += n
    for k in range(n):
        setfat(first + k, first + k + 1 if k < n - 1 else 0x0FFFFFFF)
    f.seek(start + data + (first - 2) * cb)
    f.write(content + bytes(n * cb - len(content)))
    return first


def entries(name: str, attr: int, first: int, size: int) -> bytes:
    count[0] += 1
    short = b"F%07d" % count[0] + b"   "
    s = 0
    for ch in short:
        s = ((s >> 1) | (s << 7 & 0x80)) + ch & 0xFF
    u = name.encode("utf-16-le") + b"\0\0"
    u += b"\xff" * (-len(u) % 26)
    out, n = b"", len(u) // 26
    for k in range(n, 0, -1):
        p = u[(k - 1) * 26 : k * 26]
        out += bytes([k | (0x40 if k == n else 0)]) + p[:10] + b"\x0f\0" + bytes([s]) + p[10:22] + b"\0\0" + p[22:]
    return out + short + bytes([attr]) + bytes(8) + struct.pack("<HHHHI", first >> 16, 0, 0x21, first & 0xFFFF, size)


def folder(path: str, me: int, parent: int) -> bytes:
    out = b""
    if me != root:
        out += b".          \x10" + bytes(8) + struct.pack("<HHHHI", me >> 16, 0, 0x21, me & 0xFFFF, 0)
        up = 0 if parent == root else parent
        out += b"..         \x10" + bytes(8) + struct.pack("<HHHHI", up >> 16, 0, 0x21, up & 0xFFFF, 0)
    for name in sorted(os.listdir(path)):
        p = os.path.join(path, name)
        if os.path.isdir(p):
            c = free[0]  # one cluster for the folder: enough for a test
            free[0] += 1
            setfat(c, 0x0FFFFFFF)
            body = folder(p, c, me)
            assert len(body) <= cb
            f.seek(start + data + (c - 2) * cb)
            f.write(body + bytes(cb - len(body)))
            out += entries(name, 0x10, c, 0)
        else:
            with open(p, "rb") as g:
                content = g.read()
            out += entries(name, 0x20, store(content), len(content))
    return out


body = folder(src, root, root)
assert len(body) <= cb
f.seek(start + data + (root - 2) * cb)
f.write(body + bytes(cb - len(body)))
f.close()
