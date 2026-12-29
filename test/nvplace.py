#!/usr/bin/env python3
# nvplace.py FOLDER: lay out FOLDER/nvs.img (10 GiB, sparse) as a disk with Brix OS's
# files' place in three pieces, and write the two maps the test boots with: good.map
# names the pieces and the mark, bad.map names the pieces with a mark that is not there.
import os
import struct
import sys

t = sys.argv[1]
d = os.environ.get("D", t)   # where the large disks lie
# (first sector, sectors): 8200 MiB and the mark's 8 sectors in all
pieces = [(4096, 8192), (2000000, 2000), (3000000, 16783416)]
ident = bytes(range(65, 97))


def mapfile(name: str, i: bytes) -> None:
    m = b"SLOPMAP1" + i + struct.pack("<Q", len(pieces))
    for first, n in pieces:
        m += struct.pack("<QQ", first, n)
    with open(f"{t}/{name}", "wb") as f:
        f.write(m)


mapfile("good.map", ident)
mapfile("bad.map", bytes(32))
with open(f"{d}/nvs.img", "r+b") as f:
    f.seek(pieces[0][0] * 512)
    f.write(b"SLOPDISK")
    last = pieces[-1][0] + pieces[-1][1]
    f.seek((last - 8) * 512)
    f.write(b"SLOPFILE" + ident)
    # a guard on each side of every piece, and where another system's table would be
    for s in (0, 1, 4095, 12288, 1999999, 2002000, 2999999, last):
        f.seek(s * 512)
        f.write(b"GUARD%09d" % s)
