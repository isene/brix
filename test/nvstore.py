#!/usr/bin/env python3
# nvstore.py make FOLDER: lay FOLDER/store.fs (an ext4 file system of 16 MiB) into
# FOLDER/nvst.img (sparse, there already) as a store in two pieces, with its mark after it and a
# guard sector on each side of every piece. Writes two maps: store.map names the pieces
# and the mark, storebad.map the pieces with a mark that is not there.
# nvstore.py take FOLDER: read the pieces back into FOLDER/store.out, for e2fsck.
# nvstore.py guards FOLDER: print the guard sectors, to compare before and after.
import os
import struct
import sys

what, t = sys.argv[1], sys.argv[2]
d = os.environ.get("D", t)   # where the large disks lie
# (first sector, sectors): 16 MiB and the mark's 8 sectors in all
pieces = [(1000000, 20000), (1500000, 12776)]
guards = (0, 1, 999999, 1020000, 1499999, 1512776)
ident = bytes(range(97, 129))
size = 16 << 20


def mapfile(name: str, i: bytes) -> None:
    m = b"SLOPMAP1" + i + struct.pack("<Q", len(pieces))
    for first, n in pieces:
        m += struct.pack("<QQ", first, n)
    with open(f"{t}/{name}", "wb") as f:
        f.write(m)


if what == "make":
    mapfile("store.map", ident)
    mapfile("storebad.map", bytes(32))
    with open(f"{t}/store.fs", "rb") as f:
        fs = f.read()
    assert len(fs) == size
    with open(f"{d}/nvst.img", "r+b") as f:
        at = 0
        for first, n in pieces:
            f.seek(first * 512)
            part = fs[at : at + n * 512]
            f.write(part)
            at += len(part)
        f.seek((pieces[-1][0] + pieces[-1][1] - 8) * 512)
        f.write(b"SLOPFILE" + ident)
        for s in guards:
            f.seek(s * 512)
            f.write(b"GUARD%09d" % s)
elif what == "take":
    out = b""
    with open(f"{d}/nvst.img", "rb") as f:
        for first, n in pieces:
            f.seek(first * 512)
            out += f.read(n * 512)
    with open(f"{t}/store.out", "wb") as f:
        f.write(out[:size])
elif what == "guards":
    with open(f"{d}/nvst.img", "rb") as f:
        for s in guards:
            f.seek(s * 512)
            sys.stdout.write(f.read(512).hex())
