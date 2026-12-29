"""holes.py FOLDER: serve FOLDER through FUSE, for files with holes.

Brix OS's own files have none, so the suite's 8 GiB disks, nearly empty, do not fit there.
Here a file is a table of 64 KiB pieces, and a piece never written costs nothing. One flat
folder, in memory. It ends when FOLDER is unmounted or the program is killed.
"""
import ctypes
import os
import struct
import sys
import time

PIECE = 1 << 16
ZERO = bytes(PIECE)
ENOENT, EEXIST, EINVAL, ENOSYS = 2, 17, 22, 38


class File:
    def __init__(self, ino: int, mode: int) -> None:
        self.ino, self.mode, self.size = ino, mode, 0
        self.time = int(time.time())
        self.pieces: dict[int, bytearray] = {}
        self.opens = 0
        self.named = True

    def read(self, at: int, n: int) -> bytes:
        n = max(0, min(n, self.size - at))
        out = bytearray()
        while n:
            i, o = divmod(at, PIECE)
            k = min(n, PIECE - o)
            out += memoryview(self.pieces.get(i, ZERO))[o:o + k]
            at, n = at + k, n - k
        return bytes(out)

    def write(self, at: int, data: memoryview) -> None:
        self.size = max(self.size, at + len(data))
        self.time = int(time.time())
        while len(data):
            i, o = divmod(at, PIECE)
            k = min(len(data), PIECE - o)
            if i in self.pieces or any(data[:k]):       # zeros into a hole leave the hole
                self.pieces.setdefault(i, bytearray(PIECE))[o:o + k] = data[:k]
            at, data = at + k, data[k:]

    def cut(self, size: int) -> None:
        if size < self.size:
            last, o = divmod(size, PIECE)
            for i in [i for i in self.pieces if i > last or (i == last and not o)]:
                del self.pieces[i]
            if last in self.pieces:
                self.pieces[last][o:] = bytes(PIECE - o)
        self.size, self.time = size, int(time.time())

    def attr(self) -> bytes:
        t = self.time
        return struct.pack("<QQQQQQIIIIIIIIII", self.ino, self.size, len(self.pieces) * 128,
                           t, t, t, 0, 0, 0, self.mode, 1, os.getuid(), os.getgid(), 0, 4096, 0)


def serve(fuse: int) -> None:
    root = File(1, 0o40755)
    names: dict[str, File] = {}
    nodes: dict[int, File] = {1: root}
    free = 2

    def drop(f: File) -> None:
        if not f.named and not f.opens:
            nodes.pop(f.ino, None)

    def entry(f: File) -> bytes:
        return struct.pack("<QQQQII", f.ino, 0, 0, 0, 0, 0) + f.attr()

    def make(name: str, mode: int) -> File:
        nonlocal free
        f = names[name] = nodes[free] = File(free, 0o100000 | mode & 0o777)
        free += 1
        return f

    def unlink(name: str) -> None:
        f = names.pop(name)
        f.named = False
        drop(f)

    def answer(op: int, ino: int, b: memoryview) -> bytes | int | None:
        text = lambda at: bytes(b[at:]).split(b"\0")[0].decode()
        if op == 26:                                    # INIT
            return struct.pack("<IIIIHHI", 7, 18, 0x20000, 0x20, 0, 0, PIECE)
        if op in (2, 42):                               # FORGET: no answer
            return None
        if op == 17:                                    # STATFS
            return struct.pack("<QQQQQIIII", *[1 << 28] * 5, 4096, 255, 4096, 0) + bytes(24)
        f = nodes.get(ino)
        if f is None:
            return -ENOENT
        if op == 1:                                     # LOOKUP
            g = names.get(text(0))
            return entry(g) if g else -ENOENT
        if op in (3, 4):                                # GETATTR, SETATTR
            if op == 4:
                valid, _, _, size = struct.unpack_from("<IIQQ", b)
                if valid & 1:
                    f.mode = f.mode & ~0o777 | struct.unpack_from("<I", b, 68)[0] & 0o777
                if valid & 8:
                    f.cut(size)
            return struct.pack("<QII", 0, 0, 0) + f.attr()
        if op == 8:                                     # MKNOD
            return -EEXIST if text(16) in names else entry(make(text(16), struct.unpack_from("<I", b)[0]))
        if op == 35:                                    # CREATE
            g = names.get(text(16)) or make(text(16), struct.unpack_from("<I", b, 4)[0])
            if struct.unpack_from("<I", b)[0] & 0x200:
                g.cut(0)
            g.opens += 1
            return entry(g) + struct.pack("<QII", g.ino, 0, 0)
        if op == 10:                                    # UNLINK
            return unlink(text(0)) or b"" if text(0) in names else -ENOENT
        if op in (12, 45):                              # RENAME
            old, new = (x.decode() for x in bytes(b[8 if op == 12 else 16:]).split(b"\0")[:2])
            if old not in names:
                return -ENOENT
            if new != old:
                if new in names:
                    unlink(new)
                names[new] = names.pop(old)
            return b""
        if op in (14, 27):                              # OPEN, OPENDIR
            f.opens += 1
            if op == 14 and struct.unpack_from("<I", b)[0] & 0x200:
                f.cut(0)
            return struct.pack("<QII", ino, 0, 0)
        if op in (18, 29):                              # RELEASE, RELEASEDIR
            f.opens -= 1
            drop(f)
            return b""
        if op == 15:                                    # READ
            _, at, n = struct.unpack_from("<QQI", b)
            return f.read(at, n)
        if op == 16:                                    # WRITE
            _, at, n = struct.unpack_from("<QQI", b)
            f.write(at, b[40:40 + n])
            return struct.pack("<II", n, 0)
        if op == 28:                                    # READDIR
            _, at, n = struct.unpack_from("<QQI", b)
            out = b""
            every = [(".", root), ("..", root), *names.items()]
            for i, (name, g) in enumerate(every[at:], at + 1):
                raw = name.encode()
                e = struct.pack("<QQII", g.ino, i, len(raw), g.mode >> 12) + raw
                e += bytes(-len(e) % 8)
                if len(out) + len(e) > n:
                    break
                out += e
            return out
        if op in (20, 25, 30, 34, 38):                  # FSYNC, FLUSH, FSYNCDIR, ACCESS, DESTROY
            return b""
        return -ENOSYS

    while True:
        try:
            q = memoryview(os.read(fuse, 1 << 18))
        except OSError:                                 # unmounted
            return
        n, op, uniq, ino = struct.unpack_from("<IIQQ", q)
        try:
            a = answer(op, ino, q[40:n])
        except Exception as e:                          # say it, and go on serving
            print("holes:", op, repr(e), file=sys.stderr, flush=True)
            a = -EINVAL
        if a is None:
            continue
        err, a = (a, b"") if isinstance(a, int) else (0, a)
        os.write(fuse, struct.pack("<IiQ", 16 + len(a), err, uniq) + a)


def main() -> None:
    fuse = os.open("/dev/fuse", os.O_RDWR)
    libc = ctypes.CDLL(None, use_errno=True)
    how = f"fd={fuse},rootmode=40000,user_id=0,group_id=0".encode()
    if libc.mount(b"holes", sys.argv[1].encode(), b"fuse", 0, how) < 0:
        sys.exit(f"holes: mount: {os.strerror(ctypes.get_errno())}")
    serve(fuse)


main()
