#!/usr/bin/env python3
"""Build the bricks test/run.sh swaps in: swapblobs.py MAP DIR, run in the repo's folder.

MAP is the test image's symbol map. Writes linux-a (for the start of the swap room),
linux-b (right after it) and sound-c (after both) to DIR, and a list for tools/mkfiles.
Prints the addresses of the three places, in hex, as /dev/brick gives them.
"""
import importlib.machinery
import importlib.util
import sys

loader = importlib.machinery.SourceFileLoader("swap", "tools/swap")
swap = importlib.util.module_from_spec(importlib.util.spec_from_loader("swap", loader))
loader.exec_module(swap)

old_map, out = sys.argv[1:]
at = swap.load_map(old_map)[0]["swap_room"]
places, names = [], []
for brick, tag in (("linux", "a"), ("linux", "b"), ("sound", "c")):
    blob, _ = swap.build(brick, at, old_map, "-dBARE -dTEST")
    names.append(f"{brick}-{tag}")
    with open(f"{out}/{names[-1]}", "wb") as f:
        f.write(blob)
    places.append(f"{at:016x}")
    at += (len(blob) + 4095) & -4096
with open(f"{out}/swap.list", "w") as f:
    f.write(open("files.list").read() + open("test/files.list").read())
    f.writelines(f"{out}/{n} => /swap/{n}\n" for n in names)
print(*places)
