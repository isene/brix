#!/usr/bin/env python3
"""Build the bricks test/run.sh swaps in: swapblobs.py MAP DIR ROOM, run in the repo's folder.

MAP is the test image's symbol map, ROOM the SWAP_ROOM it was built with. Writes linux-a
(for the start of the swap room), linux-b (right after it) and sound-c (after both) to DIR;
new bases, one whole (base-a for the start, base-b right after it, base-c after both) and
the others broken on purpose; and a list for tools/mkfiles. Prints the places' addresses in hex, as /dev/brick gives them: the
bricks' three, then those of base-b, base-c and base-late, which is broken too.
"""
import importlib.machinery
import importlib.util
import sys

loader = importlib.machinery.SourceFileLoader("swap", "tools/swap")
swap = importlib.util.module_from_spec(importlib.util.spec_from_loader("swap", loader))
loader.exec_module(swap)

old_map, out, room = sys.argv[1:]
start = at = swap.load_map(old_map)[0]["swap_room"]
places, names = [], []
for brick, tag in (("linux", "a"), ("linux", "b"), ("sound", "c")):
    blob, _ = swap.build(brick, at, old_map, "-dBARE -dTEST")
    names.append(f"{brick}-{tag}")
    with open(f"{out}/{names[-1]}", "wb") as f:
        f.write(blob)
    places.append(f"{at:016x}")
    at += (len(blob) + 4095) & -4096

LOOP = "bus_loop:\n        cli\n"
BROKEN = {  # what the new base does wrong: (the line, what stands there instead)
    "loop": (LOOP, LOOP + "        ud2\n"),
    "hang": (LOOP, LOOP + "        sti\n.hang: jmp .hang\n"),
    "irq": ("\nirq:    push rax\n", "\nirq:    ud2\n        push rax\n"),
    "fault": ("\nfault:  cmp", "\nfault:  ud2\n        cmp"),
    "door": ("\npost:   pushfq\n", "\npost:   ud2\n        pushfq\n"),
}
source = open("slopos.asm").read()


def base(tag: str, at: int, text: str) -> int:
    """Build a base from text for the place at; its size in whole pages."""
    with open(f"{out}/base.asm", "w") as f:
        f.write(text)
    blob, _ = swap.build_base(at, old_map, f"-dBARE -dTEST -dSWAP_ROOM={room}", f"{out}/base.asm")
    names.append(f"base-{tag}")
    with open(f"{out}/{names[-1]}", "wb") as f:
        f.write(blob)
    return (len(blob) + 4095) & -4096


for tag, (old, new) in BROKEN.items():
    assert source.count(old) == 1, tag
    base(tag, start, source.replace(old, new))
at = start
for tag in "abc":
    if tag != "a":
        places.append(f"{at:016x}")
    at += base(tag, at, source)
places.append(f"{at:016x}")
base("late", at, source.replace(*BROKEN["loop"]))
with open(f"{out}/swap.list", "w") as f:
    f.write(open("files.list").read() + open("test/files.list").read())
    f.writelines(f"{out}/{n} => /swap/{n}\n" for n in names)
print(*places)
