#!/usr/bin/env python3
# nextplace.py FOLDER lay IMAGE MAP | state [N]: FOLDER/nvs.img (12 GiB, sparse) as a disk
# with a files' place big enough for a next image (next.asm), in three pieces that cut the
# image in two. "lay" makes the place, FOLDER/next.map for the boot disk, and puts IMAGE
# there with tools/nextput; "state" prints the image's state, or sets it to N first.
import os
import struct
import subprocess
import sys

NX_AT, ROOM = 0x1010000, 0x40000
t, how = sys.argv[1], sys.argv[2]
d = os.environ.get("D", t)   # where the large disks lie
pieces = [(4096, 8192), (20000000, 2000), (3000000, 16834568), (20100000, 2040000)]
ident = bytes(range(65, 97))


def where(x: int) -> tuple[int, int]:
    """Sector x of the place: where it is on the disk, and the sectors left in its piece."""
    for first, n in pieces:
        if x < n:
            return first + x, n - x
        x -= n
    sys.exit("nextplace: past the place's end")


with open(f"{d}/nvs.img", "r+b") as f:
    if how == "lay":
        m = b"SLOPMAP1" + ident + struct.pack("<Q", len(pieces))
        m += b"".join(struct.pack("<QQ", *p) for p in pieces)
        with open(f"{t}/next.map", "wb") as g:
            g.write(m)
        f.seek(pieces[0][0] * 512)
        f.write(b"SLOPDISK")
        f.seek((sum(pieces[-1]) - 8) * 512)
        f.write(b"SLOPFILE" + ident)
        slot = f"{t}/slot"
        with open(slot, "wb") as g:
            g.write(bytes(512))
        env = dict(os.environ, NEXT_DEV=slot)
        subprocess.run(["tools/nextput", *sys.argv[3:5]], env=env, check=True)
        with open(slot, "rb") as g:
            data = g.read()
        at = 0
        while at < len(data):
            sector, left = where(NX_AT + at // 512)
            f.seek(sector * 512)
            at += f.write(data[at : at + left * 512])
        # a guard on each side of every piece, and around the room
        for first, n in pieces:
            for s in (first - 1, first + n):
                f.seek(s * 512)
                f.write(b"GUARD%09d" % s)
    else:
        at = where(NX_AT)[0] * 512 + 8
        if len(sys.argv) > 3:
            f.seek(at)
            f.write(struct.pack("<I", int(sys.argv[3])))
        f.seek(at)
        print(struct.unpack("<I", f.read(4))[0])
