#!/usr/bin/env python3
# nvmove.py FOLDER lay|gather: FOLDER/place.img is the files' place as Linux sees the
# file, FOLDER/nvs.img the disk that nvplace.py laid out. "lay" copies the file's written
# parts into the disk's pieces and leaves the mark alone; "gather" copies the pieces back.
import errno
import os
import sys

t, how = sys.argv[1], sys.argv[2]
d = os.environ.get("D", t)   # where the large disks lie
pieces = [(4096, 8192), (2000000, 2000), (3000000, 16783416)]
src, dst = ("place.img", "nvs.img") if how == "lay" else ("nvs.img", "place.img")
with open(f"{d}/{src}", "rb") as a, open(f"{d}/{dst}", "r+b") as b:
    at = 0  # sectors into the file
    for i, (first, n) in enumerate(pieces):
        so, to = (at * 512, first * 512) if how == "lay" else (first * 512, at * 512)
        at += n
        if how == "lay" and i == len(pieces) - 1:
            n -= 8  # the mark's sectors stay as nvplace.py wrote them
        pos, end = so, so + n * 512
        while pos < end:
            try:
                pos = os.lseek(a.fileno(), pos, os.SEEK_DATA)
                hole = min(os.lseek(a.fileno(), pos, os.SEEK_HOLE), end)
            except OSError as e:
                if e.errno != errno.EINVAL:
                    break  # only a hole is left
                hole = end  # Brix OS cannot tell where the holes are: read it all
            while pos < hole:
                k = min(hole - pos, 1 << 22)
                a.seek(pos)
                b.seek(to + pos - so)
                b.write(a.read(k))
                pos += k
