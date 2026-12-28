#!/usr/bin/env python3
"""Check that the bricks reach the base's code only through its doors.

A base swapped in while Brix OS runs can only move what the doors point at. So a brick may
name the doors, what stands between base_keep and base_keep_end, and the base's memory;
never another label of the base's code. Run in the repo's folder; prints "doors right".
"""
import glob
import re
import sys

LABEL = re.compile(r"^([A-Za-z_]\w*):", re.M)

base = open("brix.asm").read()
head, rest = base.split("\nbase_keep:", 1)
keep, rest = rest.split("\nbase_keep_end:", 1)
doors = re.findall(r"^\s+DOOR (\w+), ", base, re.M)
text = "".join(re.split(r"^section \.bss.*?(?=^section \.text|\Z)", head + rest,
                        flags=re.M | re.S))
# image is where Brix OS lies in memory, which no base moves
shut = set(LABEL.findall(text)) - set(LABEL.findall(keep)) - {"image"}
wrong = []
for path in sorted(glob.glob("bricks/*.asm")):
    code = open(path).read()
    own = set(LABEL.findall(code))
    for n, line in enumerate(code.split("\n"), 1):
        line = re.sub(r"\"[^\"]*\"|'[^']*'", "", line).split(";")[0]
        for word in re.findall(r"(?<![.\w%])[A-Za-z_]\w*", line):
            if word in shut and word not in own:
                wrong.append(f"{path}:{n}: {word} is inside the base; give it a door")
# a bare number was free once and is a brick's message now: 31 woke a sleeping core (CORE)
for n, line in enumerate(base.split("\n"), 1):
    if re.search(r"\bmov\s+(edi|dword \[msg\]), \d+\s*;.*no brick hears", line):
        wrong.append(f"brix.asm:{n}: a message by its bare number; use BUS_SHOWN")
if len(doors) < 19 or "b_send" not in shut:
    wrong.append("the doors or the base's labels were not found")
print("\n".join(wrong) or "doors right")
sys.exit(bool(wrong))
