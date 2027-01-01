#!/bin/bash
# Boot Brix OS in QEMU with no window, type at it over the serial port and the
# PS/2 keyboard, and check what comes back. Needs qemu-system-x86_64, OVMF, nasm.
set -u
cd "$(dirname "$0")/.."
# test/run.sh PART... runs those parts alone, with the parts they need: base walls linux cores
# disk crypt map net usb desk files swap kvm. No PART runs them all
PARTS=" base walls linux cores disk crypt map net usb desk files swap kvm " ONLY="$*" SKIP=
for p in "$@"; do [[ $PARTS == *" $p "* ]] || { echo "no part $p; the parts are:$PARTS"; exit 2; }; done
# want NAME...: true if one of those parts was asked for, or no part was
want() { [ -z "$ONLY" ] && return; local p; for p; do [[ " $ONLY " == *" $p "* ]] && return; done; return 1; }
# part NAME...: the lines below belong to part NAME, and the parts named after it need them.
# In a part nobody asked for, boots, typing, waits and PASS/FAIL lines do nothing (SKIP=1)
part() {
    SKIP=
    want "$@" || SKIP=1
}
sleep() { [ -n "$SKIP" ] || command sleep "$@"; }
V=$(grep -o '"[0-9.]*"' types.inc | head -1 | tr -d '"')     # Brix OS's version, as uname -r says it
nasm -f bin brix.asm -o brix.efi || exit 1
make -s asmtools build/testfiles build/bigmem build/share build/net build/tone build/wall build/churn build/remap build/sig build/orphan build/slots build/poll build/excl build/inot build/holes build/utime build/alarm build/atcalls build/segv build/edge build/naps build/still build/first build/twin build/modes build/creds build/chld build/ptyname build/aslr build/secc build/lo build/many build/flood build/probe build/unix build/nlink build/herd build/crange build/mremap build/elfs build/fifo build/clock build/kvm build/memfds build/aplay build/greet-session build/greet-auth || exit 1
OVMF=/usr/share/OVMF
T=$(mktemp -d /tmp/slopos-test.XXXX)
# The large disks lie in $D. A file on Brix OS has no holes, so there test/holes.py serves them
export D=$T/holes H=
mkdir "$D"
if ! truncate -s 12G "$D/x" 2>/dev/null; then python3 test/holes.py "$D" & H=$!; sleep 1; fi
rm -f "$D/x"
want base walls disk && { nasm -f bin -dTEST brix.asm -o "$T/test.efi" || exit 1; }
# SOAK=1 make test: every program in the four-core boot may go to the second core
nasm -f bin -dBARE -dTEST ${SOAK:+-dCORES_ON} brix.asm -o "$T/bare.efi" || exit 1
want usb desk && { nasm -f bin -dBARE -dTEST -dNOLINE brix.asm -o "$T/noline.efi" || exit 1; }
GLUON=; [ -s build/gluon ] && GLUON=-dGLUON  # make gluon puts it in the desk
want desk linux disk && { nasm -f bin -dDESK $GLUON brix.asm -o "$T/desk.efi" || exit 1; }
# how long a check waits, in tenths of a second: a CPU made in software is slow
W=200; soft=
{ [ -w /dev/kvm ] && [ -z "${ACCEL:-}" ]; } || { W=600; soft=1; }  # it also loses timer ticks
Q=
trap 'kill $Q 2>/dev/null; kill $H 2>/dev/null; rm -rf "$T"' EXIT
# On Brix OS itself (it has /dev/vmx): its /dev/kvm keeps only the CPU's own interrupt chip
[ -z "${ACCEL:-}" ] && [ -e /dev/vmx ] && ACCEL="-accel kvm -machine pc,kernel-irqchip=split"
# and a guest there starts slower than the checks' waits were made for (run 19: keys went
# out before the prompt in the disk, USB and desk boots)
[ -e /dev/vmx ] && W=600
export TMPDIR=$T                         # QEMU's own; Brix OS has no /var/tmp
# boot IMAGE [MiB]: start QEMU on it, with its serial port on fd 3 and its monitor on fd 4
boot() {
    kill $Q 2>/dev/null
    [ -z "$Q" ] || wait $Q 2>/dev/null   # until it ends it keeps the old files' room
    [ -z "$SKIP" ] || { Q=; exec 3>/dev/null 4>/dev/null; return 1; }
    # the files' image is large, so one copy serves every boot while its bytes are right;
    # a boot without it, or with another image, leaves it in $T/kept. The other images are
    # made in $T for a boot or two: they move in and back out
    local want=${FILES:-build/testfiles}
    if [ -n "${lent:-}" ]; then mv "$T/esp/files" "$lent"; lent=
    else cmp -s build/testfiles "$T/esp/files" && mv "$T/esp/files" "$T/kept"; fi
    rm -rf "$T/esp" "$T"/s.* "$T"/m.* "$T/serial"
    mkdir -p "$T/esp/EFI/BOOT"
    cp "$1" "$T/esp/EFI/BOOT/BOOTX64.EFI"
    if [ -n "${NOFILES:-}" ]; then :
    elif [ "$want" = build/testfiles ] && [ -e "$T/kept" ]; then
        mv "$T/kept" "$T/esp/files"
    elif [ "$want" != build/testfiles ]; then
        mv "$want" "$T/esp/files" && lent=$want
    else
        cp "$want" "$T/esp/files"
        cmp -s "$want" "$T/esp/files" || echo "NOTE no room for this boot's files"
    fi
    [ -z "${MAP:-}" ] || cp "$MAP" "$T/esp/${MAPNAME:-brixmap}"
    [ -z "${STORE:-}" ] || cp "$STORE" "$T/esp/brixstore"
    cp $OVMF/OVMF_VARS_4M.fd "$T/vars.fd"
    mkfifo "$T/s.in" "$T/s.out" "$T/m.in" "$T/m.out"
    # An IDE disk made one boot in three stall in the firmware; virtio does not.
    qemu-system-x86_64 ${ACCEL:--accel kvm -accel tcg} -cpu max -m "${2:-296}" ${NET:--net none} ${SND:-} ${USB:-} ${CARDS:-} -display none \
        -drive if=pflash,format=raw,readonly=on,file=$OVMF/OVMF_CODE_4M.fd \
        -drive if=pflash,format=raw,file="$T/vars.fd" \
        -drive if=virtio,format=raw,file=fat:rw:"$T/esp" ${DISK:+-drive if=virtio,format=raw,file=$DISK} \
        -serial pipe:"$T/s" -monitor pipe:"$T/m" 2>/dev/null &
    Q=$!
    tee "$T/serial" < "$T/s.out" > /dev/null &
    tee "$T/monitor" < "$T/m.out" > /dev/null &
    # <>, not >: with > this waits for ever when QEMU has ended at once
    exec 3<>"$T/s.in" 4<>"$T/m.in"
}
part base
boot "$T/test.efi"

fails=0
ok()   { [ -n "$SKIP" ] || echo "PASS $1"; }
bad()  { [ -n "$SKIP" ] && return; echo "FAIL $1"; fails=$((fails + 1)); command cp "$T/serial" "/tmp/slopos-fail-$fails.log"; }
lines() { tr -d '\r' < "$T/serial"; }
# the bricks call the base only through its doors, so a new base can take over one day
python3 test/doors.py | grep -qx "doors right" \
    && ok "the bricks reach the base's code only through its doors" \
    || bad "the bricks reach the base's code only through its doors"
# WPA2's four key messages, on this machine: test/wifikeys.py plays the network against
# the wifi brick's own code (no card needed)
nasm -f elf64 -I. test/wifikeys.asm -o "$T/wk.o" && ld "$T/wk.o" -o "$T/wk" \
    && python3 test/wifikeys.py "$T/wk" | grep -qx "60 of 60 runs right" \
    && ok "the wifi brick does WPA2's four key messages with a network Python plays" \
    || bad "the wifi brick does WPA2's four key messages with a network Python plays"
# frames out and in, and /etc/wifi: test/wififrames.py lends the brick frames, plays the card
# and checks each frame it puts on the ring or passes on, the names it knows and the PMK
nasm -f elf64 -I. test/wififrames.asm -o "$T/wf.o" && ld "$T/wf.o" -o "$T/wf" \
    && python3 test/wififrames.py "$T/wf" 2> /dev/null | grep -qx "frames right" \
    && ok "the wifi brick turns frames from a cable's shape to the air's and back, and reads /etc/wifi" \
    || bad "the wifi brick turns frames from a cable's shape to the air's and back, and reads /etc/wifi"
# the sensor hub: test/ishplay.py plays Intel's ISH against the ish brick's own code
nasm -f elf64 -I. test/ishplay.asm -o "$T/ip.o" && ld "$T/ip.o" -o "$T/ip" \
    && python3 test/ishplay.py "$T/ip" 2> /dev/null | grep -qx "hub right" \
    && ok "the ish brick greets the sensor hub, answers that the system is awake, and gives up on a silent one" \
    || bad "the ish brick greets the sensor hub, answers that the system is awake, and gives up on a silent one"
# funkeys in a kitty terminal with no ImageMagick, as in glass on Brix OS: real pictures
python3 test/funkpix.py programs/funkeys 2> /dev/null | grep -qx "pictures right" \
    && ok "funkeys shows its games' pictures as kitty pictures, with no ImageMagick" \
    || bad "funkeys shows its games' pictures as kitty pictures, with no ImageMagick"
# the wifi command, run here with its two files in the test folder: a network named with no
# password keeps its saved one, and "password=..." is read as the password after the "="
sed "s|/etc/wifi|$T/wfl|g; s|/dev/wifi|$T/wd|g; s|sleep 1|:|" programs/wifi > "$T/wificmd"
printf 'name=cafe\nname=home\npassword=fakepass1\nname=phone\npassword=fakepass2\n' > "$T/wfl"
echo x > "$T/wd"
dash "$T/wificmd" home > /dev/null
echo x > "$T/wd"
dash "$T/wificmd" phone password=newfake9 > /dev/null
[ "$(tr '\n' ' ' < "$T/wfl")" = "name=phone password=newfake9 name=home password=fakepass1 name=cafe " ] \
    && ok "the wifi command keeps a network's saved password, lists each network once, and takes password=..." \
    || bad "the wifi command keeps a network's saved password, lists each network once, and takes password=..."
# seen TEXT: wait up to W tenths of a second for a whole serial line that reads TEXT
# a wait ends by the clock: W tenths of a second, however long one look at the log takes
seen() {
    [ -z "$SKIP" ] || return 1
    local end=$((SECONDS + W / 10))
    while [ $SECONDS -le $end ]; do
        lines | grep -qxF -- "$1" && return 0
        sleep 0.1
    done
    return 1
}
# has TEXT: wait up to W tenths of a second for TEXT anywhere in the serial output
has() {
    [ -z "$SKIP" ] || return 1
    local end=$((SECONDS + W / 10))
    while [ $SECONDS -le $end ]; do
        lines | grep -qF -- "$1" && return 0
        sleep 0.1
    done
    return 1
}
# count TEXT N: wait up to W tenths of a second for TEXT to show N times in the serial output
count() {
    [ -z "$SKIP" ] || return 1
    local end=$((SECONDS + W / 10))
    while [ $SECONDS -le $end ]; do
        [ "$(lines | grep -cF -- "$1")" -ge "$2" ] && return 0
        sleep 0.1
    done
    return 1
}
seen_re() {
    [ -z "$SKIP" ] || return 1
    for _ in $(seq $W); do
        lines | grep -qxE -- "$1" && return 0
        sleep 0.1
    done
    return 1
}
type_line() { [ -n "$SKIP" ] || printf '%s\r' "$1" >&3; }
keys() { [ -n "$SKIP" ] && return; for k in "$@"; do echo "sendkey $k" >&4; sleep 0.05; done; }
# mouse NAME: send QEMU's mouse moves to the mouse whose name has NAME in it
mouse() {
    [ -z "$SKIP" ] || return
    echo "info mice" >&4
    sleep 0.5
    echo "mouse_set $(tr -d '\r' < "$T/monitor" | grep -a "$1" | tail -1 | grep -oE '#[0-9]+' | tr -d '#')" >&4
}
# ink FILE [RRGGBB [ROWS]]: how many pixels on a screen dump have that colour (the text
# colour if none), in the top ROWS pixel rows if given (the bottom ones if ROWS < 0)
ink() {
    [ -z "$SKIP" ] || { echo 0; return; }
    rm -f "$1"
    echo "screendump $1" >&4
    for _ in $(seq 50); do [ -s "$1" ] && break; sleep 0.1; done
    sleep 0.5
    python3 -c '
import sys
d = open(sys.argv[1], "rb").read()
h = d.index(b"255\n") + 4
w = int(d[:h].split()[1])
rows = int(sys.argv[3])
part = d[h:h + rows * w * 3] if rows > 0 else d[len(d) + rows * w * 3:] if rows < 0 else d[h:]
print(part.count(bytes.fromhex(sys.argv[2])))' "$1" "${2:-f2e8cf}" "${3:-0}"
}
# spot FILE RRGGBB: the left and top edges of the pixels of that colour on a screen dump
spot() {
    [ -z "$SKIP" ] || { echo none; return; }
    rm -f "$1"
    echo "screendump $1" >&4
    for _ in $(seq 50); do [ -s "$1" ] && break; sleep 0.1; done
    sleep 0.5
    python3 -c '
import sys
d = open(sys.argv[1], "rb").read()
h = d.index(b"255\n") + 4
w = int(d[:h].split()[1])
c = bytes.fromhex(sys.argv[2])
p = d[h:]
at = [i // 3 for i in range(0, len(p) - 2, 3) if p[i:i + 3] == c]
print(min(a % w for a in at), min(a // w for a in at)) if at else print("none")' "$1" "$2"
}

v=$(grep -m1 -oE '^## [0-9.]+' CHANGELOG.md); v=${v#\#\# }
has "brix> " && seen "Brix OS $v" && ok "boots to a prompt and says its version, the CHANGELOG's latest" \
    || bad "boots to a prompt and says its version, the CHANGELOG's latest"
type_line help
seen "help bricks mem echo clear reboot off" && ok "help lists the commands" || bad "help lists the commands"
type_line "echo hello slop"
seen "hello slop" && ok "echo answers over the serial port" || bad "echo answers over the serial port"
printf 'echp\x7fo fixed\r' >&3
seen "fixed" && ok "backspace takes back a character" || bad "backspace takes back a character"
type_line bricks
seen "keyboard" && seen "screen" && ok "bricks lists the bricks" || bad "bricks lists the bricks"
type_line frob
seen "unknown command: frob" && ok "an unknown command says so" || bad "an unknown command says so"
type_line mem
[ -n "$SKIP" ] || for _ in $(seq 50); do mib=$(lines | grep -oE '^[0-9]+ MiB of memory$' | grep -oE '^[0-9]+'); [ -n "$mib" ] && break; sleep 0.1; done
[ "${mib:-0}" -gt 200 ] && ok "mem counts the memory (${mib} MiB)" || bad "mem counts the memory (${mib:-none})"
keys e c h o spc shift-k b d ret
seen "Kbd" && ok "the PS/2 keyboard types, Shift too" || bad "the PS/2 keyboard types, Shift too"
# at boot the base shows each brick's lines as it starts, and draws one toy brick per
# started brick along the screen's bottom: the first is red
row=$(ink "$T/r.ppm" d01012 -40)
[ "$row" -gt 500 ] && ok "the start draws a row of toy bricks, one per brick ($row red pixels)" \
    || bad "the start draws a row of toy bricks, one per brick ($row red pixels)"
# the screen's first line: Brix OS in the toy bricks' colours (its B is red), the version,
# the CPU and the memory
top=$(ink "$T/r.ppm" d01012 13)
[ "$top" -gt 10 ] && ok "the screen's first line names Brix OS in the toy bricks' colours ($top red pixels)" \
    || bad "the screen's first line names Brix OS in the toy bricks' colours ($top red pixels)"
before=$(ink "$T/a.ppm")
type_line clear
sleep 0.5
after=$(ink "$T/b.ppm")
[ "$before" -gt 2000 ] && [ "$after" -gt 0 ] && [ "$after" -lt 1000 ] \
    && ok "the screen shows text, and clear wipes it ($before -> $after ink pixels)" \
    || bad "the screen shows text, and clear wipes it ($before -> $after ink pixels)"
type_line '?#'
has "refused: crash may not send a message of type 1" && has "refused: crash may not open interrupt line 3" \
    && ok "the base refuses a message type and an interrupt line a brick did not declare" \
    || bad "the base refuses a message type and an interrupt line a brick did not declare"
printf '!' >&3
seen_re "brick crash broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" \
    && ok "a brick that breaks is reported" || bad "a brick that breaks is reported"
seen "spin: heard the key crash broke on" \
    && ok "the message a brick broke on still reaches the bricks after it" \
    || bad "the message a brick broke on still reaches the bricks after it"
type_line bricks
seen "crash (unplugged)" && seen "keyboard" \
    && ok "it is unplugged, and the rest runs on" || bad "it is unplugged, and the rest runs on"
t0=$SECONDS
printf '~' >&3
seen_re "brick spin hung at 0xffffffff8[0-9a-f]+"; hung=$?; secs=$((SECONDS - t0))
type_line bricks
[ $hung = 0 ] && [ $secs -ge 9 ] && seen "spin (unplugged)" && type_line "echo alive" && seen "alive" \
    && ok "a brick that hangs is unplugged after 10 s, and the rest runs on (${secs} s)" \
    || bad "a brick that hangs is unplugged after 10 s, and the rest runs on (${secs} s)"
keys f11                        # and writes into the screen brick's memory on F11
seen_re "brick keyboard broke: CPU fault 14 at 0xffffffff8[0-9a-f]+, started again" \
    && keys e c h o spc k b 1 ret && seen "kb1" \
    && ok "a brick that writes into another brick's memory breaks there, and is started again" \
    || bad "a brick that writes into another brick's memory breaks there, and is started again"
keys f10                        # and writes into the base's code on F10
[ -n "$SKIP" ] || for _ in $(seq $W); do
    [ "$(lines | grep -c 'brick keyboard broke: CPU fault 14 ')" -ge 2 ] && break
    sleep 0.1
done
[ "$(lines | grep -c 'brick keyboard broke: CPU fault 14 ')" -ge 2 ] \
    && keys e c h o spc k b 3 ret && seen "kb3" \
    && ok "a brick that writes into the code breaks there, and is started again" \
    || bad "a brick that writes into the code breaks there, and is started again"
keys f12                        # the test image's keyboard brick breaks on F12
seen_re "brick keyboard broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" \
    && keys e c h o spc k b 2 ret && seen "kb2" \
    && ok "a keyboard brick that breaks is started again, and the keyboard types" \
    || bad "a keyboard brick that breaks is started again, and the keyboard types"
# hostile runs in ring 3: a door and back, then attacks; each one breaks it, and the base
# starts it again three times
# hostile KEY N RE: press KEY, wait for the base's Nth line about hostile, which RE matches
hostile() {
    [ -z "$SKIP" ] || return 1
    printf '%s' "$1" >&3
    for _ in $(seq $W); do
        [ "$(lines | grep -c '^brick hostile ')" -ge "$2" ] && break
        sleep 0.1
    done
    lines | grep '^brick hostile ' | sed -n "$2p" | grep -qxE "$3"
}
A='at 0xffffffff8[0-9a-f]+'
printf 'H\x7f' >&3
has "hostile: hello from ring 3" && seen "hostile: back from the door" \
    && ok "a brick in ring 3 calls the base through a door and goes on after it" \
    || bad "a brick in ring 3 calls the base through a door and goes on after it"
printf 'O\x7f' >&3
has "hostile: no card for a brick that owns none" && ! lines | grep -q "the wall let it through" \
    && ok "a brick in ring 3 that took no card at START is refused one later, and gets no window" \
    || bad "a brick in ring 3 that took no card at START is refused one later, and gets no window"
hostile R 1 "brick hostile broke: CPU fault 14 $A, started again" \
    && hostile W 2 "brick hostile broke: CPU fault 14 $A, started again" \
    && hostile P 3 "brick hostile broke: CPU fault 13 $A, started again" \
    && hostile C 4 "brick hostile broke: CPU fault 13 $A" \
    && type_line bricks && seen "hostile (unplugged)" && type_line "echo alive3" && seen "alive3" \
    && ! lines | grep -q "the wall let it through" \
    && ok "a brick in ring 3 that reads another brick, writes the base, reads a port or stops interrupts breaks there" \
    || bad "a brick in ring 3 that reads another brick, writes the base, reads a port or stops interrupts breaks there"
type_line off
for _ in $(seq $((W / 2))); do kill -0 $Q 2>/dev/null || break; sleep 0.1; done
kill -0 $Q 2>/dev/null && bad "off switches the machine off" || ok "off switches the machine off"
part walls disk
boot "$T/test.efi"
has "brix> " && hostile M 1 "brick hostile broke: CPU fault 14 $A, started again" \
    && hostile J 2 "brick hostile broke: CPU fault 14 $A, started again" \
    && hostile S 3 "brick hostile hung $A, started again" \
    && printf 'H\x7f' >&3 && seen "hostile: back from the door" \
    && ! lines | grep -q "the wall let it through" \
    && ok "a brick in ring 3 may not print the base's memory, use a door it lacks, or hang; started again, it works" \
    || bad "a brick in ring 3 may not print the base's memory, use a door it lacks, or hang; started again, it works"
kill $Q 2>/dev/null
{ [ -z "$Q" ] || wait $Q; } 2>/dev/null

exec 3>&- 4>&-
# A network card whose 10.0.2.100 port 80 is cat, for the TCP test, and an echo of UDP
# on this machine's port 47123, which Brix OS reaches as 10.0.2.2
python3 -c '
import socket
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 47123))
while True:
    d, a = s.recvfrom(2048)
    s.sendto(d, a)' &
E=$!
trap 'kill $Q $E 2>/dev/null; kill $H 2>/dev/null; rm -rf "$T"' EXIT
printf SLOPDISK > "$D/disk.img"        # a disk for the files programs make
truncate -s 8200M "$D/disk.img"        # room for two copies: saves a power cut cannot tear
# the NVMe disk: a GPT disk whose one partition is an ext4 with two files, as a Linux disk has
mkdir -p "$T/x4/etc/deep" && echo "hello from ext4" > "$T/x4/etc/deep/hello" && seq 1 40000 > "$T/x4/nums"
truncate -s 6M "$T/x4.img" && PATH=$PATH:/usr/sbin mke2fs -q -t ext4 -d "$T/x4" "$T/x4.img"
truncate -s 8M "$T/nv.img"
python3 - "$T/nv.img" <<'EOP'                                                       # its GPT
import struct, sys, uuid, zlib
n = 8 << 11                                                       # sectors on the disk
u = lambda t: uuid.UUID(t).bytes_le
part = (u("0fc63daf-8483-4772-8e79-3d69d8477de4") + uuid.uuid4().bytes_le
        + struct.pack("<QQQ", 2048, 2048 + 12288 - 1, 0)).ljust(128 * 128, b"\0")
disk = uuid.uuid4().bytes_le
def head(me, other, at):
    h = lambda crc: struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, crc, 0, me,
                                other, 34, n - 34, disk, at, 128, 128, zlib.crc32(part))
    return h(zlib.crc32(h(0)))
mbr = bytes(446) + struct.pack("<B3sB3sII", 0, b"\0\2\0", 0xEE, b"\xff" * 3, 1, n - 1) + bytes(48) + b"\x55\xaa"
with open(sys.argv[1], "r+b") as f:
    f.write(mbr + head(1, n - 1, 2).ljust(512, b"\0") + part)
    f.seek((n - 33) * 512)
    f.write(part + head(n - 1, 1, n - 33))
EOP
dd if="$T/x4.img" of="$T/nv.img" bs=1M seek=1 conv=notrunc status=none
printf SLOPNVME | dd of="$T/nv.img" bs=1 seek=51200 conv=notrunc status=none      # sector 100,
printf TAILMARK | dd of="$T/nv.img" bs=1 seek=131064 conv=notrunc status=none     # and the end of the second 64 KiB
nap=; has "idle: the CPU sleeps by HLT, a light one" && nap=1   # QEMU hides MWAIT
part linux disk
PM=${PM:-}
[ -z "${PM:-}" ] && [ -w /dev/kvm ] && PM="-overcommit cpu-pm=on"  # unless KVM passes it on
HP=$((20000 + RANDOM % 20000))        # this machine's port for port 7 in Brix OS
HP8=$((HP + 1))                         # and for port 8, where 127.0.0.1 must not answer
# a sound card whose sound QEMU writes to tone.wav, and cards no brick drives
CARDS="${SOAK:+$PM }-smp 4 -device e1000e -device bochs-display -drive if=none,id=nv,format=raw,file=$T/nv.img -device nvme,serial=slop,drive=nv -device ES1370,audiodev=snd" \
SND="-audiodev wav,id=snd,path=$T/tone.wav -device AC97,audiodev=snd" \
NET="-nic user,model=virtio-net-pci,guestfwd=tcp:10.0.2.100:80-cmd:tee,hostfwd=tcp:127.0.0.1:$HP-:7,hostfwd=tcp:127.0.0.1:$HP8-:8,hostfwd=udp:127.0.0.1:$HP8-:8" DISK="$D/disk.img" boot "$T/bare.efi"
has "brix@" && ok "bare, the CHasm shell, starts unchanged" || bad "bare, the CHasm shell, starts unchanged"
has "quiet: 3 other cores put to sleep" && ok "quiet starts the other cores of four and puts them to sleep" \
    || bad "quiet starts the other cores of four and puts them to sleep"
has "quiet: 00:02.0 1234:1111 shows the screen: awake" && has " 1234:1111 has no power switch" \
    && has " 8086:10d3 asleep (D3hot)" && has " 1b36:0010 asleep (D3hot)" \
    && ok "quiet puts the cards no brick drives to sleep (a network card, an NVMe disk) and keeps the screen's" \
    || bad "quiet puts the cards no brick drives to sleep (a network card, an NVMe disk) and keeps the screen's"
has "tcpip: the network input checks are right" \
    && ok "the network drops bad IPv4 headers and pieces, believes an RST only with the right number, and a DHCP lease is at least a minute" \
    || bad "the network drops bad IPv4 headers and pieces, believes an RST only with the right number, and a DHCP lease is at least a minute"
has "wifi: the WPA2 sums are right" \
    && ok "the wifi brick's WPA2 sums match known answers (PMK, PTK, HMAC, AES key unwrap)" \
    || bad "the wifi brick's WPA2 sums match known answers (PMK, PTK, HMAC, AES key unwrap)"
has "quiet: firmware BOCHS  is not the laptop quiet knows" \
    && ok "the NVIDIA power-off reads the firmware's DSDT and leaves other machines alone" \
    || bad "the NVIDIA power-off reads the firmware's DSDT and leaves other machines alone"
type_line pwd
seen "/" && ok "bare runs pwd" || bad "bare runs pwd"
red=$(ink "$T/c.ppm" ff0000)
[ "$red" -gt 100 ] && ok "the screen draws bare's red prompt ($red red pixels)" \
    || bad "the screen draws bare's red prompt ($red red pixels)"
type_line "show README.md"
has "# Brix OS - one brick, several bricks, all the Brix" && has "README.md  L1-" \
    && ok "bare starts show, which reads a built-in file" || bad "bare starts show, which reads a built-in file"
top=$(ink "$T/d.ppm" f2e8cf 13)
[ "$top" -gt 50 ] && ok "a full last line does not scroll the page ($top text pixels on top)" \
    || bad "a full last line does not scroll the page ($top text pixels on top)"
grey=$(ink "$T/d.ppm" 585858)
printf q >&3
for _ in 1 2 3 4 5; do
    sleep 1
    grey2=$(ink "$T/e.ppm" 585858)
    [ "$grey2" = 0 ] && break
done
[ "$grey" -gt 500 ] && [ "$grey2" = 0 ] && ok "q quits show and bare's screen comes back ($grey -> $grey2 grey pixels)" \
    || bad "q quits show and bare's screen comes back ($grey -> $grey2 grey pixels)"
type_line "show /nope"
has "show: cannot open file: /nope" && ok "a program that fails hands back to bare" \
    || bad "a program that fails hands back to bare"
type_line "scribe /README.md"
has "NORMAL" && ok "scribe, the Fe2O3 editor, opens a file" || bad "scribe, the Fe2O3 editor, opens a file"
printf 'jjjjjihello slop\033' >&3
has "hello slop!" && ok "scribe takes keys and inserts text" || bad "scribe takes keys and inserts text"
n=$(lines | grep -oF '[?1049l' | wc -l)
printf ':q!\r' >&3
[ -n "$SKIP" ] || for _ in $(seq $((W / 2))); do [ "$(lines | grep -oF '[?1049l' | wc -l)" -gt "$n" ] && break; sleep 0.1; done
type_line "show /nope2"
has "show: cannot open file: /nope2" && ok ":q! quits scribe and bare runs on" || bad ":q! quits scribe and bare runs on"
type_line pointer
has "pointer v0." && ok "pointer, the Fe2O3 file manager, starts its threads and draws" \
    || bad "pointer, the Fe2O3 file manager, starts its threads and draws"
for _ in 1 2 3 4 5; do
    top=$(ink "$T/i.ppm" 000000 13)
    [ "$top" -gt 200 ] && break
    sleep 1
done
[ "$top" -gt 200 ] && ok "a UTF-8 character takes one cell, so pointer's top line stays ($top pixels)" \
    || bad "a UTF-8 character takes one cell, so pointer's top line stays ($top pixels)"
n=$(lines | grep -oF '[?1049l' | wc -l)
printf q >&3
[ -n "$SKIP" ] || for _ in $(seq $((W / 2))); do [ "$(lines | grep -oF '[?1049l' | wc -l)" -gt "$n" ] && break; sleep 0.1; done
type_line bareconf
has "W:save" && ok "bareconf opens" || bad "bareconf opens"
n=$(lines | grep -oF '[?1049l' | wc -l)
printf q >&3                    # keys typed before it quits would reach it
[ -n "$SKIP" ] || for _ in $(seq $((W / 2))); do [ "$(lines | grep -oF '[?1049l' | wc -l)" -gt "$n" ] && break; sleep 0.1; done
type_line "show /nope3"
has "show: cannot open file: /nope3" && ok "q quits pointer and bareconf" || bad "q quits pointer and bareconf"
type_line "pwd > /note"
type_line "pwd >> /note"
type_line "show /note"
has "/note  L1-3/3" && ok "a redirect makes a file, >> adds to it, and show reads both lines" \
    || bad "a redirect makes a file, >> adds to it, and show reads both lines"
printf q >&3
n=$(lines | grep -oF '[?1049h' | wc -l)
type_line "scribe /new.txt"
[ -n "$SKIP" ] || for _ in $(seq $((W / 2))); do [ "$(lines | grep -oF '[?1049h' | wc -l)" -gt "$n" ] && break; sleep 0.1; done
sleep 1
printf 'isaved by scribe\033' >&3
sleep 0.5
printf ':w\r' >&3
sleep 1
n=$(lines | grep -oF '[?1049l' | wc -l)
printf ':q\r' >&3
[ -n "$SKIP" ] || for _ in $(seq $((W / 2))); do [ "$(lines | grep -oF '[?1049l' | wc -l)" -gt "$n" ] && break; sleep 0.1; done
type_line "show /new.txt"
has "/new.txt  L1-1/1" && ok "scribe saves a new file" || bad "scribe saves a new file"
printf q >&3
type_line "dash -c 'echo dash says \$((6*7))'"
has "dash says 42" && ok "dash, a Debian program, runs through ld.so and libc" \
    || bad "dash, a Debian program, runs through ld.so and libc"
type_line "dash -c 'for f in stat uptime loadavg meminfo; do read l < /proc/\$f; echo \"P \$l\"; done'"
seen_re "P cpu  [0-9]+ 0 [0-9]+ [1-9][0-9]* 0 0 0 0 0 0" \
    && seen_re "P [1-9][0-9]*\.[0-9]{2} [1-9][0-9]*\.[0-9]{2}" \
    && seen_re "P [0-9]+\.[0-9]{2} [0-9]+\.[0-9]{2} [0-9]+\.[0-9]{2} [1-9][0-9]*/[1-9][0-9]* [1-9][0-9]*" \
    && seen_re "P MemTotal: [1-9][0-9]* kB" \
    && ok "Brix OS writes /proc/stat, uptime, loadavg and meminfo" \
    || bad "Brix OS writes /proc/stat, uptime, loadavg and meminfo"
type_line "dash -c 'echo x > /tmp/mt; n=\$(date +%s); m=\$(stat -c %Y /tmp/mt); echo MT \$((m > n - 5 && m <= n + 5)) \$(stat -c %Y /bin/bare)'"
has "MT 1 0" && ok "a file a program makes has a time of change, a built-in file has none" \
    || bad "a file a program makes has a time of change, a built-in file has none"
type_line "dash -c 'echo PCI\$(dd if=/dev/pci bs=4 count=1 status=none | od -An -tx4); dd if=/dev/msr bs=8 skip=2 count=1 status=none | od -An -tx8 | sed s/^/TSC/; dd if=/dev/msr bs=8 skip=99999 count=1 status=none; echo MSR \$?'"
# a CPU made in software has neither register, and reads 0 for each
has "PCI 12378086" && has "TSC " && if [ -n "$soft" ]; then has "MSR "; else
    ! lines | grep -qF "TSC 0000000000000000" && has "MSR 1"; fi \
    && ok "/dev/pci and /dev/msr read hardware settings; a register the CPU lacks is an error, not a crash" \
    || bad "/dev/pci and /dev/msr read hardware settings; a register the CPU lacks is an error, not a crash"
type_line "dash -c 'a=\$(dd if=/dev/mem bs=8 skip=536870910 count=1 status=none | od -An -tx4); b=\$(dd if=/dev/mem bs=4 skip=1073741820 count=2 status=none | od -An -tx4); echo M8 \${#a} \$([ \"\$a\" = \"\$b\" ] && echo same)'"
has "M8 18 same" && ok "8 bytes read from /dev/mem are the same as two reads of 4" \
    || bad "8 bytes read from /dev/mem are the same as two reads of 4"
type_line "dash -c 'echo N1 \$(dd if=/dev/nvme bs=512 skip=100 count=1 status=none | head -c 8) \$(dd if=/dev/nvme bs=65536 skip=1 count=1 status=none | strings) \$(dd if=/dev/nvme iflag=skip_bytes skip=51201 bs=7 count=1 status=none) \$(dd if=/dev/nvme bs=200000 count=1 status=none | wc -c); echo hi > /dev/nvme || echo NVRO'"
has "nvme: the laptop's own disk is awake, for reading only" && has "N1 SLOPNVME TAILMARK LOPNVME 200000" && has "NVRO" \
    && ok "the nvme brick wakes a sleeping NVMe disk and reads it (a sector, 64 KiB, bytes at an odd place, 200000 at once), and never writes" \
    || bad "the nvme brick wakes a sleeping NVMe disk and reads it (a sector, 64 KiB, bytes at an odd place, 200000 at once), and never writes"
type_line "dash -c 'ext4 cat /etc/deep/hello; ext4 ls /; ext4 cat /nums | cksum'"
has "hello from ext4" && has "nums" && has "$(cksum < "$T/x4/nums")" \
    && ok "ext4 reads a Linux disk's files through /dev/nvme: a folder's names and two files" \
    || bad "ext4 reads a Linux disk's files through /dev/nvme: a folder's names and two files"
type_line "dash -c 'echo abcdefgh > /tmp/sb; echo SB \$(dd if=/tmp/sb bs=4 iflag=skip_bytes skip=3 count=1 status=none)'"
has "SB defg" && ok "dd iflag=skip_bytes skips bytes, not blocks" \
    || bad "dd iflag=skip_bytes skips bytes, not blocks"
type_line "dash -c 'echo TZ \$(dd if=/etc/localtime bs=4 count=1 status=none)'"
has "TZ TZif" && ok "the machine's time zone file is there, so clocks show local time" \
    || bad "the machine's time zone file is there, so clocks show local time"
type_line "brightnessctl s 50%"
has "brightnessctl: no Intel screen backlight here" \
    && ok "brightnessctl changes nothing on a machine with another screen chip, and says so" \
    || bad "brightnessctl changes nothing on a machine with another screen chip, and says so"
type_line "sh -c 'echo sh is \$0; cat /proc/self/stat'"
has "sh is sh" && seen_re "[1-9][0-9]* \(cat\) R [1-9][0-9]* .*" \
    && ok "/bin/sh is dash, and /proc/self/stat names the program that reads it" \
    || bad "/bin/sh is dash, and /proc/self/stat names the program that reads it"
type_line "bigmem"
has "bigmem: 8 GiB set aside, 2 GiB used and given back, madvise emptied memory and kept the program's file, getrusage answered, and a program that ate memory stopped at half" \
    && ok "a program linked at 0x200000 sets aside 8 GiB on a 256 MiB machine, hands memory back and empties it with madvise, and one that eats memory ends at half" \
    || bad "a program linked at 0x200000 sets aside 8 GiB on a 256 MiB machine, hands memory back and empties it with madvise, and one that eats memory ends at half"
type_line "wall"
has "wall: the base's memory, the ports, the interrupt flag and a thread's saved registers are out of reach, also through system calls" \
    && ok "programs run in ring 3 (reading the base's memory, a port or cli ends them), and system calls on kernel stacks, with each address checked" \
    || bad "programs run in ring 3 (reading the base's memory, a port or cli ends them), and system calls on kernel stacks, with each address checked"
type_line "dash -c 'echo P\"\"N \$(echo x | readlink /dev/fd/0) \$(readlink /dev/fd/0 < /etc/passwd) \$(readlink /dev/fd/nope || echo no) \$(echo x | stat -c %F /dev/fd/0) \$(echo y | cat /proc/self/fd/0)'"
has "PN pipe:[1] /etc/passwd no fifo y" \
    && ok "/dev/fd/N and /proc/self/fd/N name the file open there; a pipe's name leads nowhere, so GNU tail reads the pipe" \
    || bad "/dev/fd/N and /proc/self/fd/N name the file open there; a pipe's name leads nowhere, so GNU tail reads the pipe"
type_line "fifo"
has "fifo right" \
    && ok "a named pipe joins two programs in either order, and stays a pipe under a new name" \
    || bad "a named pipe joins two programs in either order, and stays a pipe under a new name"
type_line "clock"
has "clock right" \
    && ok "the clock goes on in steps far under a millisecond, never back, and a short sleep takes its time" \
    || bad "the clock goes on in steps far under a millisecond, never back, and a short sleep takes its time"
type_line "elfs"
has "elfs: a program file that lies about its pieces is refused, and so are numbers too large, places before a file, and a picture of no size" \
    && ok "execve refuses a program file whose pieces lie outside the file or a program's room, and too-large numbers to fcntl, mmap and getrandom are held" \
    || bad "execve refuses a program file whose pieces lie outside the file or a program's room, and too-large numbers to fcntl, mmap and getrandom are held"
type_line "dash -c 'echo r120 > /dev/backlight && echo V\"\"B \$(readlink /sys/dev/char/226:0/device/subsystem); echo r500 > /dev/backlight || echo V\"\"C no; elfs | cut -c1-5'"
seen "VB ../../../bus/pci" && seen "VC no" && seen "elfs:" \
    && ok "the screen's card is under /sys as 226:0, r120 sets its pictures a second, and WAIT_VBLANK waits for the next ones" \
    || bad "the screen's card is under /sys as 226:0, r120 sets its pictures a second, and WAIT_VBLANK waits for the next ones"
type_line "dash -c 'echo DM \$(dmesg | grep -c \"idle: the CPU sleeps\") \$(dmesg | grep -c brix@)'"
seen "DM 1 0" && ok "dmesg shows what the base and the bricks said, and no program's output" \
    || bad "dmesg shows what the base and the bricks said, and no program's output"
type_line "ps"
seen_re " +[0-9]+ +[0-9]+ R +[1-9][0-9]* +[0-9]+:[0-9][0-9] ps" \
    && ok "ps, a tool in Simpler, lists the programs from /proc/ps, with the memory each holds" \
    || bad "ps, a tool in Simpler, lists the programs from /proc/ps, with the memory each holds"
type_line "dash -c 'echo a > /t1; echo b >> /t1; echo TC \$(tac /t1); xxd /t1; sha256sum /t1; yes > /dev/null & sleep 1; pgrep yes > /dev/null && echo PG yes; pkill -x ye || pkill -TERM -x yes; sleep 1; pgrep yes > /dev/null || echo PK gone; rm /t1'"
seen "TC b a" && seen "00000000: 610a 620a                                a.b." \
    && seen "911169ddaaf146aff539f58c26c489af3b892dff0fe283c1c264c65ae5aa59a2  /t1" \
    && seen "PG yes" && seen "PK gone" \
    && ok "tac, xxd and sha256sum agree with Linux's, pgrep finds yes and pkill ends it" \
    || bad "tac, xxd and sha256sum agree with Linux's, pgrep finds yes and pkill ends it"
type_line "dash -c 'echo S0 one two | sed s/o/0/g; echo SR \$(seq 5 | sed -n 2,3p); echo SE foo bar | sed -E \"s/(f..) (b..)/\\2 \\1/\"; echo SY abc | sed y/abc/xyz/; echo SI hi > /t2; sed -i s/hi/ho/ /t2; cat /t2; rm /t2'"
seen "S0 0ne tw0" && seen "SR 2 3" && seen "SE bar foo" && seen "SY xyz" && seen "SI ho" \
    && ok "sed changes text as Linux's does: s with g, -n with a range, -E groups, y, and -i on a file" \
    || bad "sed changes text as Linux's does: s with g, -n with a range, -E groups, y, and -i on a file"
type_line "dash -c 'echo PA \$(seq 4 | paste -d, - -); echo FO \$(echo abcdef | fold -w 3); seq 3 > /t3; seq 2 4 > /t4; echo CM \$(comm -12 /t3 /t4) / \$(comm -3 /t3 /t4); rm /t3 /t4'"
seen "PA 1,2 3,4" && seen "FO abc def" && seen "CM 2 3 / 1 4" \
    && ok "paste, fold and comm agree with Linux's" \
    || bad "paste, fold and comm agree with Linux's"
type_line "dash -c 'printf \"a 1\\nb 2\\na 3\\n\" | awk \"{s[\\\$1] += \\\$2} END {for (k in s) print k, s[k]}\" | sed s/^/AW/; echo 3 4 | awk \"{printf \\\"AF %05.2f\\n\\\", \\\$1 / \\\$2}\"'"
seen "AWa 4" && seen "AWb 2" && seen "AF 00.75" \
    && ok "awk sums by key in an array and printf formats a number" \
    || bad "awk sums by key in an array and printf formats a number"
type_line "dash -c 'mkdir -p /tmp/tt/d && echo hi > /tmp/tt/d/f && cd /tmp && tar cf t.tar tt && mkdir /tmp/tu && cd /tmp/tu && tar xf /tmp/t.tar && sed s/^/TA/ tt/d/f && tar tf /tmp/t.tar | sed s/^/TL/'"
seen "TAhi" && seen "TLtt/" && seen "TLtt/d/" && seen "TLtt/d/f" \
    && ok "tar packs a folder, lists it and unpacks it somewhere else" \
    || bad "tar packs a folder, lists it and unpacks it somewhere else"
type_line "dash -c 'echo SO\"\"UT > /dev/stdout; echo SE\"\"RR > /dev/stderr; echo IN | sed s/^/ST/ /dev/stdin'"
seen "SOUT" && seen "SERR" && seen "STIN" \
    && ok "/dev/stdout, /dev/stderr and /dev/stdin reach the program's own fds" \
    || bad "/dev/stdout, /dev/stderr and /dev/stdin reach the program's own fds"
type_line "poll"
seen "POLL 1" && seen "SEL yyyyyy" \
    && ok "poll on a /proc file says it can be read; select and pselect6 tell a pipe's two ends apart" \
    || bad "poll on a /proc file says it can be read; select and pselect6 tell a pipe's two ends apart"
type_line "dash -c 'echo hello | base64 | sed s/^/BE/; echo aGk= | base64 -d | sed s/^/BD/'"
seen "BEaGVsbG8K" && seen "BDhi" \
    && ok "base64 turns text into base64 and back" \
    || bad "base64 turns text into base64 and back"
type_line "dash -c 'echo hello | md5sum | sed s/^/MD/; echo hello > /tmp/m; md5sum /tmp/m > /tmp/m.sum; md5sum -c /tmp/m.sum | sed s/^/MC/'"
seen "MDb1946ac92492d2347c6235b4d2611184  -" && seen "MC/tmp/m: OK" \
    && ok "md5sum sums what comes in, and -c checks a file against its sum" \
    || bad "md5sum sums what comes in, and -c checks a file against its sum"
type_line "dash -c 'cal 2 2024 | sed -n 3p | sed s/^/CA/; nproc | sed s/^/NP/; printf \"a\\tb\\n\" | expand -t 4 | sed s/^/EX/'"
seen "CA             1  2  3" && seen "NP1" && seen "EXa   b" \
    && ok "cal lays out a month, nproc counts one CPU, and expand turns a tab into spaces" \
    || bad "cal lays out a month, nproc counts one CPU, and expand turns a tab into spaces"
type_line "dash -c 'id -u | sed s/^/ID/; PE=OK printenv PE | sed s/^/PE/; factor 360 | sed s/^/FA/; echo hello | sha1sum | sed s/^/S1/'"
seen "ID0" && seen "PEOK" && seen "FA360: 2 2 2 3 3 5" && seen "S1f572d396fae9206628714fb2ce00f72e94f2258f  -" \
    && ok "id says user 0, printenv gives a variable, factor splits a number, sha1sum sums" \
    || bad "id says user 0, printenv gives a variable, factor splits a number, sha1sum sums"
type_line "dash -c 'printenv XCURSOR_PATH | sed s/^/XC/'"
seen "XC/usr/share/chasm/xcursors" && grep -aq 'XCURSOR_PATH=/usr/share/chasm/xcursors' build/greet-session \
    && grep -aq '/usr/share/chasm/xcursors/default/cursors/hand' "$T/desk.efi" \
    && ok "GTK finds frame's hand pointer for a link: XCURSOR_PATH at boot and in the desk, and the file" \
    || bad "GTK finds frame's hand pointer for a link: XCURSOR_PATH at boot and in the desk, and the file"
type_line "dash -c 'sed -n -E \"s/.*<family>sans-serif<.*<prefer><family>([^<]*)<.*/FC \\1/p\" /etc/fonts/fonts.conf'"
seen "FC DejaVu Sans" && ok "a page's sans-serif text gets DejaVu Sans, so a text link has a box the pointer finds" \
    || bad "a page's sans-serif text gets DejaVu Sans, so a text link has a box the pointer finds"
grep -aq 'PATH=/bin:/usr/bin:/home/brix/bin' build/greet-session && grep -aq 'PATH=/bin:/usr/bin:/home/brix/bin' "$T/desk.efi" \
    && ok "the desk's PATH has ~/bin, so gaze typed in a glass starts, as on Linux" \
    || bad "the desk's PATH has ~/bin, so gaze typed in a glass starts, as on Linux"
grep -aq 'WEBKIT_DISABLE_COMPOSITING_MODE=1' build/greet-session && grep -aq 'WEBKIT_DISABLE_COMPOSITING_MODE=1' "$T/desk.efi" \
    && ok "WebKit paints a page straight to its window, with no GL on one core, so it draws fast" \
    || bad "WebKit paints a page straight to its window, with no GL on one core, so it draws fast"
grep -aq 'EDITOR=scribe' build/greet-session && grep -aq 'EDITOR=scribe' "$T/desk.efi" \
    && ok "a text opens in scribe: EDITOR is set at the login" \
    || bad "a text opens in scribe: EDITOR is set at the login"
grep -aq 'GAZE_FULL_RATE=1' build/greet-session && grep -aq 'GAZE_FULL_RATE=1' "$T/desk.efi" \
    && ok "with the chip, gaze is told to draw pages at the screen's rate" \
    || bad "with the chip, gaze is told to draw pages at the screen's rate"
grep -aq 'INTEL_DEBUG=noccs,nofc' build/greet-session && grep -aq 'INTEL_DEBUG=noccs,nofc' "$T/desk.efi" \
    && ok "Mesa uses no packed colour pictures and no quick clears, on which the chip stands still" \
    || bad "Mesa uses no packed colour pictures and no quick clears, on which the chip stands still"
grep -aq '/lib/gpu/q0' build/greet-session && grep -aq 'GSK_RENDERER=gl' build/greet-session && grep -aq '/home/brix/.cpudraw' build/greet-session \
    && ok "the desktop draws with the graphics chip where the chip's facts are, and ~/.cpudraw is the way back" \
    || bad "the desktop draws with the graphics chip where the chip's facts are, and ~/.cpudraw is the way back"
# A frame put in ~/.next is tried once: the launcher renames it, then starts it. Run here
# on a copy of the launcher that looks in the test's own folder. Only the rename is read:
# with no tile here the launcher ends the session before the script can say it ran.
mkdir -p "$T/next"
sed "s#/home/brix/.next#$T/next#" userland/greet-session.asm > "$T/gs.asm"
nasm -f elf64 "$T/gs.asm" -o "$T/gs.o" && ld "$T/gs.o" -o "$T/gs"
printf '#!/bin/sh\n' > "$T/next/frame"; chmod +x "$T/next/frame"
"$T/gs" 1 > /dev/null 2>&1
[ ! -e "$T/next/frame" ] && [ -x "$T/next/frame.tried" ] \
    && ok "a frame in ~/.next is started once at login, under a new name, so the next login is the shipped frame" \
    || bad "a frame in ~/.next is started once at login, under a new name, so the next login is the shipped frame"
type_line "slots"
seen_re "fds: 12[0-5]" && has "slots has all the open files one program may have, 128" \
    && seen_re "slots: (9[6-9][0-9]|10[0-2][0-9])" && has "slots found every slot for programs and threads taken, all 1024" \
    && ok "a program gets 128 fds and about 1000 threads that wait in pause; then EMFILE and EAGAIN, and the log says each once" \
    || bad "a program gets 128 fds and about 1000 threads that wait in pause; then EMFILE and EAGAIN, and the log says each once"
type_line "dash -c 'printf \"ab\\000hello\\000xy\" > /tmp/sg; strings /tmp/sg | sed s/^/SG/; chmod +x /tmp/sg && echo CH\"\"OK; chmod 755 /nope || echo CN\"\"O; chmod go=,u-x /tmp/sg; ls -l /tmp/sg | sed s/^/LS/'"
seen "SGhello" && seen "CHOK" && seen "CNO" && has "LS-rw------- " \
    && ok "strings finds the text in a file, chmod sets a file's mode and says no for none" \
    || bad "strings finds the text in a file, chmod sets a file's mode and says no for none"
type_line "dash -c 'echo hello > /tmp/d1; dd if=/tmp/d1 of=/tmp/d2 bs=2 skip=1 count=2; sed s/^/DD/ /tmp/d2; printf \"abc\\n\" | dd bs=1 skip=1 status=none | sed s/^/DS/'"
seen "2+0 records in" && seen "4 bytes copied" && seen "DDllo" && seen "DSbc" \
    && ok "dd copies blocks from a file and from a pipe, skipping some first" \
    || bad "dd copies blocks from a file and from a pipe, skipping some first"
type_line "dash -c 'dd if=/dev/zero of=/tmp/z bs=4 count=1 status=none; xxd /tmp/z | cut -c1-19 | sed s/^/ZE/'"
seen "linux: random bytes come from the CPU (RDRAND)" && seen "ZE00000000: 0000 0000" \
    && ok "random bytes come from the CPU's RDRAND, and /dev/zero gives zeros" \
    || bad "random bytes come from the CPU's RDRAND, and /dev/zero gives zeros"
type_line "dash -c 'timeout 1 sleep 9; echo TO\$?; timeout 5 false; echo TF\$?; timeout 5 nothere; echo TN\$?'"
seen "TO124" && seen "TF1" && seen "TN127" \
    && ok "timeout stops a command that runs too long, and passes on the status of one that ends" \
    || bad "timeout stops a command that runs too long, and passes on the status of one that ends"
type_line "atcalls"
seen "atcalls: yyyyyyyyyyy" && ok "the *at calls work from a folder's fd (mkdirat, openat, renameat, faccessat, newfstatat, unlinkat), and no path is an error, not the end" \
    || bad "the *at calls work from a folder's fd (mkdirat, openat, renameat, faccessat, newfstatat, unlinkat), and no path is an error, not the end"
type_line "dash -c 'echo FD\"\"7 | { exec 7<&0; read l < /dev/fd/7; echo got \$l; }; echo GO\$(echo a=0x1f b=0x2 | grep -oE \"0x[0-9a-f]+\" | head -1)'"
seen "got FD7" && seen "GO0x1f" && ok "/dev/fd/N opens a copy of fd N, and grep -o prints only what matches" \
    || bad "/dev/fd/N opens a copy of fd N, and grep -o prints only what matches"
type_line "segv"
seen "segv: yyyyyy" && ok "a CPU fault reaches the program's own SIGSEGV handler, on its sigaltstack" \
    || bad "a CPU fault reaches the program's own SIGSEGV handler, on its sigaltstack"
type_line "modes"
seen "modes: yyyyyyyy" && ok "umask, open's mode, chmod and fchmod keep a private file private, a child gets its parent's umask, and lseek on /dev/null says 0" \
    || bad "umask, open's mode, chmod and fchmod keep a private file private, a child gets its parent's umask, and lseek on /dev/null says 0"
type_line "chld"
seen "chld: yyyyyyy" && ok "a child's end runs its parent's SIGCHLD handler, let in by ppoll's mask (sshd) or in a thread that does not block it (Claude Code), and a signalfd (script) and waitid name the child and how it ended" \
    || bad "a child's end runs its parent's SIGCHLD handler, let in by ppoll's mask (sshd) or in a thread that does not block it (Claude Code), and a signalfd (script) and waitid name the child and how it ended"
type_line "cat /tmp/rc.txt"
seen "rc ran at boot" && ! lines | grep -qF "[dash has ended]" \
    && ok "Brix OS runs /etc/rc from the boot disk at boot, and it ends quietly" \
    || bad "Brix OS runs /etc/rc from the boot disk at boot, and it ends quietly"
type_line "ptyname"
seen "ptyname: yyyyyyyy" && ok "openpty gets a terminal's slave side, ttyname finds its name, and /dev/tty follows setsid" \
    || bad "openpty gets a terminal's slave side, ttyname finds its name, and /dev/tty follows setsid"
type_line "aslr"
seen "aslr: yyyy" && ok "execve puts a PIE, its stack and its mmap memory at random addresses, and the stack runs no code" \
    || bad "execve puts a PIE, its stack and its mmap memory at random addresses, and the stack runs no code"
type_line "secc"
seen "secc: yyyyyyyyyyyyyyy" \
    && ok "a seccomp filter refuses calls, two filters stack, children and execve keep them, a bad one is refused" \
    || bad "a seccomp filter refuses calls, two filters stack, children and execve keep them, a bad one is refused"
type_line "lo"
seen "lo: yyyyyyyyyy" \
    && ok "with no network card, TCP and UDP work inside the machine by 127.0.0.1, a port with no listener refuses, MSG_DONTWAIT waits for nothing, ports are random, a new connection never gets a closing one's buffer, shutdown ends one way only" \
    || bad "with no network card, TCP and UDP work inside the machine by 127.0.0.1, a port with no listener refuses, MSG_DONTWAIT waits for nothing, ports are random, a new connection never gets a closing one's buffer, shutdown ends one way only"
type_line "dash -c 'ping -c 2 127.0.0.1 | tail -2; ping -c 1 10.0.2.2 | tail -1; ping -c 1 10.0.2.77; echo PG\$?; ping nix; ping -c2 -W1 127.0.0.1 | sed -n /rtt/s/[0-9][0-9.]*/N/gp; echo BP\$(bits-ping --updown 127.0.0.1)'"
seen "2 sent, 2 answered" && seen "1 sent, 1 answered" && seen "no answer from 10.0.2.77: seq=1" && seen "PG1" && has "ping: give an address in numbers" \
    && has "rtt min/avg/max/mdev = N/N/N/N ms" && seen_re "BP *[0-9]+.*" \
    && ok "ping gets an answer from this machine and from the gateway, says so when none comes, and wants an address in numbers; the bar's bits-ping reads it" \
    || bad "ping gets an answer from this machine and from the gateway, says so when none comes, and wants an address in numbers"
type_line "dash -c 'sleep 5 & read a b < /proc/\$\$/task/\$\$/children; echo \"KD \$a \$! \$b.\"; echo x > /proc/\$\$/task/1/children; echo KW\$?'"
seen_re "KD ([0-9]+) \\1 \\." && seen "KW1" \
    && ok "/proc/N/task/N/children lists the programs N started, as deck asks before it stops an idle Claude, and takes no write" \
    || bad "/proc/N/task/N/children lists the programs N started, as deck asks before it stops an idle Claude, and takes no write"
type_line "dash -c 'sleep 5 & cat /proc/calls; echo x > /proc/calls; echo CL\$?'"
seen_re "[0-9]+ [0-9]+ S 230 [0-9]+ [0-9]+ sleep" && seen_re "[0-9]+ [0-9]+ [RS] [0-9]+ [0-9]+ 0 dash" && seen "CL1" \
    && ok "/proc/calls names the system call each thread sleeps in, with its first argument, and takes no write" \
    || bad "/proc/calls names the system call each thread sleeps in, with its first argument, and takes no write"
type_line "dash -c 'grep -c tsc /proc/power; watts 1; echo WT\$?'"
has "watts: this CPU counts no power" && seen "WT0" && seen "this core slept, by depth:" \
    && ok "/proc/power lists the CPU's counters and leaves out those it does not have, and watts reads it" \
    || bad "/proc/power lists the CPU's counters and leaves out those it does not have, and watts reads it"
type_line roam
has "Enter join" && ok "roam, the Fe2O3 wifi picker, draws its list with no NetworkManager" \
    || bad "roam, the Fe2O3 wifi picker, draws its list with no NetworkManager"
printf 'q' >&3
sleep 1     # roam must be gone, or it eats the first key of the next line
type_line "dash -c 'set -- /bin/* /bin/*; [ \$# -gt 200 ] && [ \$(stat -c \"%n\\t%n\\t%n\\t%n\" /bin/* /bin/* | wc -l) = \$# ] && echo SL\"\"1 whole; stat -c %F /proc/\$\$; stat -c %F /proc/9999 || echo SL\"\"2 gone; grep -c btime /proc/stat'"
seen "SL1 whole" \
    && ok "stat with more than 4096 bytes of output prints every line and ends (ls -la of a big folder never ended)" \
    || bad "stat with more than 4096 bytes of output prints every line and ends (ls -la of a big folder never ended)"
seen "directory" && seen "SL2 gone" && seen "1" \
    && ok "/proc/PID is a folder while that program runs and is not there after, and /proc/stat has the boot time" \
    || bad "/proc/PID is a folder while that program runs and is not there after, and /proc/stat has the boot time"
type_line "dash -c 'sleep 3 & echo CM\"\"D \$(wc -c < /proc/\$!/cmdline)'"
seen "CMD 8" \
    && ok "/proc/PID/cmdline has the words a program was started with, not its name alone" \
    || bad "/proc/PID/cmdline has the words a program was started with, not its name alone"
type_line "dash -c 'read a < /proc/\$\$/stat; set -- \$a; shift 21; [ \$# = 1 ] && [ \$1 -gt 0 ] && echo ST\"\"22 ok'"
seen "ST22 ok" \
    && ok "/proc/PID/stat ends with the time the program was made, as its 22nd field" \
    || bad "/proc/PID/stat ends with the time the program was made, as its 22nd field"
type_line "dash -c 'ferry --version; echo FY\"\"A \$?; HOME=/tmp ferry status; echo FY\"\"B \$?'"
has "ferry 0.3" && seen "FYA 0" && seen "FYB 1" \
    && ok "ferry, the Fe2O3 file sync, starts: it says its version, and status with no settings ends with an error" \
    || bad "ferry, the Fe2O3 file sync, starts: it says its version, and status with no settings ends with an error"
type_line "dash -c 'wifi; echo WF\$?; cat /dev/wifi; echo WG\$?'"
has "on no network" && seen "WF0" && seen "WG0" \
    && ok "with no wifi card, wifi says it is on no network and /dev/wifi reads empty" \
    || bad "with no wifi card, wifi says it is on no network and /dev/wifi reads empty"
type_line "dash -c 'echo off > /dev/wifi; { read a; read b; } < /dev/wifi; echo \"WO[\$a][\$b]\"; echo on > /dev/wifi; read c < /dev/wifi; echo \"WP[\$c]\"'"
seen "WO[][off]" && seen "WP[]" \
    && ok "a write of off to /dev/wifi switches wifi off: it reads an empty line and off, until another write" \
    || bad "a write of off to /dev/wifi switches wifi off: it reads an empty line and off, until another write"
# GTK 4's library, 12 MB: sha256sum once needed 17 times a file's size, more than half
# of this machine's 256 MB, and was ended
G4=/usr/lib/x86_64-linux-gnu/libgtk-4.so.1
type_line "sha256sum $G4"
seen "$(sha256sum < $G4 | cut -c1-64)  $G4" \
    && ok "sha256sum gives a 12 MB file's right sum on a 256 MB machine: it reads the file where it lies" \
    || bad "sha256sum gives a 12 MB file's right sum on a 256 MB machine: it reads the file where it lies"
# a .barerc from Linux often makes ls "ls --color -F"
type_line "mkdir -p /tmp/lsf/zq-dir; ls --color -F /tmp/lsf"
has "zq-dir/" && ok "ls takes -F and --color, as a .barerc from Linux asks" \
    || bad "ls takes -F and --color, as a .barerc from Linux asks"
type_line "unix"
seen "unix: yyyy" && ok "a Unix socket name is a path from the program's folder, and a program in a chroot jail reaches only names inside it" \
    || bad "a Unix socket name is a path from the program's folder, and a program in a chroot jail reaches only names inside it"
type_line "herd 0"
has "herd 0:"
type_line "herd 8"
has "herd 8:"
h0=$(lines | sed -n 's/^herd 0: \([0-9]*\) ns$/\1/p' | tail -n 1)
h8=$(lines | sed -n 's/^herd 8: \([0-9]*\) ns$/\1/p' | tail -n 1)
[ -n "$h0" ] && [ -n "$h8" ] && [ $((h8 * 4)) -lt $((h0 * 5)) ] \
    && ok "a byte through a pipe wakes only who waits on it: 8 programs asleep beside it cost no time ($h0 ns, $h8 ns)" \
    || bad "a byte through a pipe wakes only who waits on it: 8 programs asleep beside it cost no time ($h0 ns, $h8 ns)"
type_line "nlink"
seen "nlink: yyyyyyyy" && ok "netlink lists the links, their addresses and the way out, says who answers, and never gives an end of file, as Go, glibc and GLib ask" \
    || bad "netlink lists the links, their addresses and the way out, says who answers, and never gives an end of file, as Go, glibc and GLib ask"
type_line "crange"
seen "crange: yyy" && ok "close_range closes a range of fds or marks them close-on-exec, as glibc's posix_spawn asks" \
    || bad "close_range closes a range of fds or marks them close-on-exec, as glibc's posix_spawn asks"
type_line "mremap"
seen "mremap: yyy" && ok "mremap moves memory with what is in it, to a named place too, as Bun asks for its compiled code" \
    || bad "mremap moves memory with what is in it, to a named place too, as Bun asks for its compiled code"
type_line "dash -c 'echo MMA \$(cat /proc/sys/vm/mmap_min_addr)'"
has "MMA 65536" && ok "/proc/sys/vm/mmap_min_addr says the lowest pages stay empty" \
    || bad "/proc/sys/vm/mmap_min_addr says the lowest pages stay empty"
type_line "many"
seen "many: yy" && ok "50 pipes and 12 TCP connections stay open at once, and each carries its own bytes" \
    || bad "50 pipes and 12 TCP connections stay open at once, and each carries its own bytes"
type_line "creds"
seen "creds: yyyyyyyyyyyy" \
    && ok "chroot shuts a program in a folder, openat finds files there, and one that gave root up cannot take it back or signal root" \
    || bad "chroot shuts a program in a folder, openat finds files there, and one that gave root up cannot take it back or signal root"
type_line "ssh-keygen -t ed25519 -N '' -f /tmp/sk -q; ls -l /tmp/sk; ssh -V"
has "-rw------- 1 brix brix " && has "OpenSSH_" \
    && ok "ssh-keygen makes a key only its owner can read, and ssh starts" \
    || bad "ssh-keygen makes a key only its owner can read, and ssh starts"
type_line "edge"
seen "edge: yyyyyyyyyyyyyy" && ok "epoll says each change once with EPOLLET or EPOLLONESHOT, each write to an eventfd is one, and a set takes more than five fds" \
    || bad "epoll says each change once with EPOLLET or EPOLLONESHOT, and a set takes more than five fds"
type_line "excl"
seen "EXCL 0 E L U"; e=$?           # before the next line, whose keys the terminal would echo
                                # into excl's line while excl starts
type_line "dash -c 'f=\$(mktemp); [ -f \$f ] && echo MT\"\"OK; d=\$(mktemp -d); [ -d \$d ] && echo MD\"\"OK; mktemp /tmp/a.XXX | cut -c1-7 | sed s/^/MA/'"
[ $e = 0 ] && seen "MTOK" && seen "MDOK" && seen "MA/tmp/a." \
    && ok "open with O_EXCL refuses a file that is there, readlink names an open file, utimensat finds it, and mktemp makes new files and folders" \
    || bad "open with O_EXCL refuses a file that is there, readlink names an open file, utimensat finds it, and mktemp makes new files and folders"
type_line "inot"
seen "INOT A C W M P D K R S" \
    && ok "inotify tells a watcher of a new file, a write's close, a rename, a delete, a folder made and removed, and the watched folder's own end" \
    || bad "inotify tells a watcher of a new file, a write's close, a rename, a delete, a folder made and removed, and the watched folder's own end"
type_line "dash -c 'cd /tmp; echo sun > s.md; echo moon > m.md; tfs new ti; tfs put ti /notes/sun.md s.md; tfs put ti /notes/moon.md m.md; tfs put ti /bin/bare.bin /bin/bare; tfs kin ti astronomy science; tfs kin ti sun astronomy; tfs tag ti /notes/sun.md sun; tfs snap ti before; tfs rm ti /notes/moon.md; mkdir /mnt; mkdir /mnt/a; mkdir /mnt/b; tfsd ti /mnt/a & p=\$!; tfsd ti /mnt/b @before & q=\$!; sleep 1; echo TF\"\"1 \$(ls /mnt/a) \$(ls /mnt/a/files/notes) \$(ls /mnt/a/tag) \$(ls /mnt/a/tag/science/notes) \$(cat /mnt/a/tag/science/notes/sun.md) \$(ls /mnt/a/type); echo TF\"\"2 \$(ls /mnt/b/files/notes); cmp /bin/bare /mnt/a/files/bin/bare.bin && echo TF\"\"3 same; echo x > /mnt/a/type/md/new || echo TF\"\"4 refused; tfsd ti /mnt/a @none; echo TF\"\"5 \$?; kill \$p \$q; rm ti s.md m.md'"
seen "TF1 files/ tag/ type/ sun.md astronomy/ science/ sun/ sun.md sun bin/ md/" \
    && ok "tfs keeps files with tags in an image, and tfsd shows it as a folder: every file, by tag (narrower tags too), by type" \
    || bad "tfs keeps files with tags in an image, and tfsd shows it as a folder: every file, by tag (narrower tags too), by type"
seen "TF2 moon.md sun.md" && seen "TF3 same" && seen "TF4 refused" && seen "TF5 1" \
    && ok "tfsd shows a snapshot as the image was then, gives a 100 KB file back byte for byte, and refuses a write in a type view and an unknown snapshot" \
    || bad "tfsd shows a snapshot as the image was then, gives a 100 KB file back byte for byte, and refuses a write in a type view and an unknown snapshot"
type_line "dash -c 'cd /tmp; echo sun > s.md; tfs new ti; tfs put ti /notes/sun.md s.md; tfs kin ti sun; tfs tag ti /notes/sun.md sun; mkdir /mnt/a; tfsd ti /mnt/a & p=\$!; sleep 1; cd /mnt/a/files; echo hi > new.txt; echo W\"\"1 \$(cat new.txt) \$(ls); echo more >> new.txt; echo W\"\"2 \$(cat new.txt); cp /bin/bare b.bin; cmp /bin/bare b.bin && echo W\"\"3 same; mkdir d; cp new.txt d/c.txt; mv notes/sun.md d/sol.md; echo W\"\"4 \$(ls) : \$(ls d) : \$(ls /mnt/a/tag/sun/d); rm new.txt; echo W\"\"5 \$(ls); echo x > /mnt/a/tag/sun/no || echo W\"\"6 refused; cd /tmp; kill \$p; sleep 1; echo W\"\"7 \$(tfs ls ti) : \$(tfs ls ti tag/sun); tfs get ti /b.bin o.bin; cmp /bin/bare o.bin && echo W\"\"8 same; tfs get ti /d/c.txt o.txt; echo W\"\"9 \$(cat o.txt) \$(tfs check ti | cut -d, -f4); rm ti s.md o.bin o.txt'"
seen "W1 hi new.txt notes/" && seen "W2 hi more" && seen "W3 same" && seen "W4 b.bin d/ new.txt : c.txt sol.md : sol.md" && seen "W5 b.bin d/" && seen "W6 refused" \
    && ok "under tfsd's files/ a file is made, added to, copied in byte for byte, renamed with its tag and removed, and a tag view refuses a write" \
    || bad "under tfsd's files/ a file is made, added to, copied in byte for byte, renamed with its tag and removed, and a tag view refuses a write"
seen "W7 /b.bin /d/c.txt /d/sol.md : /d/sol.md" && seen "W8 same" && seen "W9 hi more 0 bytes that count for nothing" \
    && ok "what was saved through tfsd's folder is in the image for tfs: the paths, the tag, the bytes, and every record whole" \
    || bad "what was saved through tfsd's folder is in the image for tfs: the paths, the tag, the bytes, and every record whole"
type_line "dash -c 'cd /tmp; echo sun > s.md; tfs new ti; tfs put ti /n/sun.md s.md; tfs put ti /n/moon.md s.md; tfs kin ti star astronomy; tfs tag ti /n/sun.md star; tfsd ti /mnt/a & p=\$!; sleep 1; T=/mnt/a/tag; F=/mnt/a/files/n; mkdir \$T/food; mv \$F/moon.md \$T/food/; mv \$F/moon.md \$T/star/; echo G\"\"1 \$(ls \$F) : \$(ls \$T/food/n) : \$(ls \$T/astronomy/n); rm \$T/food/n/moon.md; echo G\"\"2 \$(ls \$F) : \$(ls \$T/food); rm \$T/astronomy/n/sun.md || echo G\"\"3 refused; mv \$F/sun.md \$T/food/x.md || echo G\"\"4 refused; mv \$T/star/n/sun.md \$T/food/; echo G\"\"5 \$(ls \$T/star/n) : \$(ls \$T/food/n); mkdir q; echo z > q/f; i=\$(stat -c %i q/f); mv q r; [ \$i = \$(stat -c %i r/f) ] && echo G\"\"6 same; kill \$p; sleep 1; echo G\"\"7 \$(tfs ls ti tag/star) : \$(tfs ls ti tag/food) : \$(tfs check ti | cut -d, -f4); rm -r r; rm ti s.md'"
seen "G1 moon.md sun.md : moon.md : moon.md sun.md" && seen "G2 moon.md sun.md :" && seen "G3 refused" && seen "G4 refused" && seen "G5 moon.md : sun.md" && seen "G7 /n/moon.md : /n/sun.md : 0 bytes that count for nothing" \
    && ok "tfsd's tag folders change tags: a file moved in gets the tag, one removed or moved on loses it, and the file itself stays" \
    || bad "tfsd's tag folders change tags: a file moved in gets the tag, one removed or moved on loses it, and the file itself stays"
seen "G6 same" && ok "a folder outside a FUSE program's folder is renamed in place while that program runs" \
    || bad "a folder outside a FUSE program's folder is renamed in place while that program runs"
type_line "dash -c 'holes; share'"
W=$((W * 4)) seen "HOLES ok" \
    && ok "mmap hands out again the room munmap gave back, zeroed: 40000 rounds of 4 MiB fit in a program's 64 GiB" \
    || bad "mmap hands out again the room munmap gave back, zeroed: 40000 rounds of 4 MiB fit in a program's 64 GiB"
type_line "dash -c 'cd /tmp; mkdir -p rp/a; realpath rp/a/../a/./ | sed s/^/RP/; realpath -e /tmp/nope || echo RE\"\"OK; readlink -f rp//a/../a | sed s/^/RL/'"
seen "RP/tmp/rp/a" && seen "REOK" && seen "RL/tmp/rp/a" \
    && ok "realpath and readlink -f give a whole path without . and .." \
    || bad "realpath and readlink -f give a whole path without . and .."
type_line "dash -c 'cd /tmp; mkdir fdp; exec 9<fdp; echo FD\"\"one > /proc/self/fd/9/x; cat fdp/x; mv /proc/self/fd/9/x /proc/self/fd/9/y; ls fdp | sed s/^/FDL/; sed s/one/two/ /proc/self/fd/9/y'"
seen "FDone" && seen "FDLy" && seen "FDtwo" \
    && ok "a path through /proc/self/fd/N names a file in the folder open on fd N" \
    || bad "a path through /proc/self/fd/N names a file in the folder open on fd N"
type_line "dash -c 'nohup dash -c \"kill -HUP \\\$\\\$; echo SURV\" | sed s/^/NH/; nice -n 5 echo NI\"\"CE; setsid echo SES\"\"SION'"
seen "NHSURV" && seen "NICE" && seen "SESSION" \
    && ok "a command under nohup lives through SIGHUP, and nice and setsid run a command" \
    || bad "a command under nohup lives through SIGHUP, and nice and setsid run a command"
type_line "dash -c 'a=\$(printf %0100000d 0); /bin/echo \$a | wc -c | sed s/^/ARG/'"
seen "ARG100001" \
    && ok "a program gets 100 KB of words; it got at most 8 KiB" \
    || bad "a program gets 100 KB of words; it got at most 8 KiB"
type_line "dash -c 'cd /tmp; seq 1 5 > sp; split -l 2 sp sq; echo SP\$(cat sqab sqac); truncate -s 3K tr1; echo TS\$(stat -c %s tr1) ST\$(stat -c %F /tmp); echo SH\$(shuf -i 1-5 | sort -n); echo WC\$(seq 1 7 | wc -l)'"
seen "SP3 4 5" && seen "TS3072 STdirectory" && seen "SH1 2 3 4 5" && seen "WC7" \
    && ok "split cuts a file in pieces, truncate sets a size, stat reads it, shuf mixes numbers, wc -l counts lines" \
    || bad "split cuts a file in pieces, truncate sets a size, stat reads it, shuf mixes numbers, wc -l counts lines"
# test/alias gives /home/brix the other name /home/other
type_line "dash -c 'mkdir -p /home/brix/al; echo AL1 > /home/other/al/a; cd /home/other/al; echo AL2\$(cat /home/brix/al/a) \$(pwd -P); cd /tmp; echo AL3\$(pwd -P) AL4\$(cat /home/slop/al/a)'"
seen "AL2AL1 /home/other/al" && seen "AL3/tmp AL4AL1" \
    && ok "a folder /etc/alias gives another name is reached by both, and getcwd says the other name" \
    || bad "a folder /etc/alias gives another name is reached by both, and getcwd says the other name"
type_line "dash -c 'printf \"#!/bin/cat\\nS%s\\n\" BX > /tmp/sb1; printf \"#! /bin/echo  S%s \\n\" C > /tmp/sb2; printf \"#!/no/such\\n\" > /tmp/sb3; chmod +x /tmp/sb1 /tmp/sb2 /tmp/sb3; /tmp/sb1; /tmp/sb2 more; /tmp/sb3; echo SD\$?'"
seen "SBX" && seen "SC /tmp/sb2 more" && seen "SD127" \
    && ok "a file that starts with #! is run by the program its first line names, with the one word the line gives" \
    || bad "a file that starts with #! is run by the program its first line names, with the one word the line gives"
type_line "dash -c 'env SV=1 dash -c \"echo EV\\\$SV\"; printf \"#!/usr/bin/env dash\\necho EW%s \\\$1\\n\" X > /tmp/sb4; chmod +x /tmp/sb4; /tmp/sb4 arg; env no-such-tool; echo EN\$?; echo EU\$(env -i UA=1 UB=2 -u UA)'"
seen "EV1" && seen "EWX arg" && seen "EN127" && seen "EUUB=2" \
    && ok "env runs a program with a setting added or dropped, a script may start with #!/usr/bin/env, and a program not there gives 127" \
    || bad "env runs a program with a setting added or dropped, a script may start with #!/usr/bin/env, and a program not there gives 127"
type_line "dash -c 'echo EX\$(expr 6 + 7) \$(expr abc : a.); echo OD\$(printf AB | od -An -tx1); echo CK\$(echo hello | cksum); echo TY\$(tty) \$(echo | tty); o=\$(stty -g); stty -echo; [ \"\$o\" != \"\$(stty -g)\" ] && echo ST\"\"Y1; stty \"\$o\"; [ \"\$o\" = \"\$(stty -g)\" ] && echo ST\"\"Y2'"
seen "EX13 2" && seen "OD 41 42" && seen "CK3015617425 6" && seen "TY/dev/tty not a tty" && seen "STY1" && seen "STY2" \
    && ok "expr works out sums, od shows bytes, cksum sums a file, tty names the terminal, stty saves and restores it" \
    || bad "expr works out sums, od shows bytes, cksum sums a file, tty names the terminal, stty saves and restores it"
type_line "dash -c 'alarm; echo AL\$?'"
seen "ALARM OK" && seen "AL142" \
    && ok "alarm and setitimer send SIGALRM: a handler runs and cuts sleeps short, and with none the program ends" \
    || bad "alarm and setitimer send SIGALRM: a handler runs and cuts sleeps short, and with none the program ends"
type_line "dash -c 'lspci | sed -n 1p | sed s/^/PC/'"
seen "PC00:00.0 host bridge [0600]: Intel 8086:1237" \
    && ok "lspci lists the cards from /proc/pci: QEMU's host bridge comes first" \
    || bad "lspci lists the cards from /proc/pci: QEMU's host bridge comes first"
type_line "dash -c 'cd /tmp; mkdir -p od/s; echo a > od/s/f; cp -r od oe; rm -r od; echo RM\$(ls -1 oe/s)\$(ls od 2>/dev/null | wc -l); ls -l oe/s | sed s/^/LL/; mv oe/s/f oe/; echo MV\$(ls oe/f); rm -rf oe nothere; echo RF\$?'"
seen "RMf0" && seen_re "LL-.* 2 .* f" && seen "MVoe/f" && seen "RF0" \
    && ok "cp -r copies a folder, rm -r deletes one, ls -l shows a file's size, mv moves into a folder" \
    || bad "cp -r copies a folder, rm -r deletes one, ls -l shows a file's size, mv moves into a folder"
type_line "dash -c 'mkdir -p /tmp/up/in; cd /tmp/up/in; echo above > ../a; cp ../a here; mv ../a ../b; echo UP\$(cat here)\$(cat ../b)\$(ls ../a 2>/dev/null | wc -l)'"
seen "UPaboveabove0" && ok "cp and mv take a path with .. in it" || bad "cp and mv take a path with .. in it"
type_line "dash -c 'cd /tmp; echo x > tx; chmod 755 tx; cp tx ty; test -x ty && echo CX\"\"OK; sleep 1; touch tx tz; test tx -nt ty && test -f tz && echo TN\"\"OK'"
seen "CXOK" && seen "TNOK" && ok "cp keeps a program's right to run, touch moves an old file's time and makes a new file" \
    || bad "cp keeps a program's right to run, touch moves an old file's time and makes a new file"
type_line "dash -c 'printf \"b 2\\na 10\\nc 1\\n\" | sort -k2n | sed -n 1p | sed s/^/SK/; printf \"x\\nx\\ny\\n\" | uniq -d | sed s/^/UQ/; echo GW\$(printf \"cat\\ncatalog\\n\" | grep -cw cat) HC\$(echo hello | head -c 3) DT\$(date -d @0 +%Y) SQ\$(seq -s , 3) TR\$(echo aabbcc | tr -s ab) TL\$(seq 3 | tail -n +2)'"
seen "SKc 1" && seen "UQx" && seen "GW1 HChel DT1970 SQ1,2,3 TRabcc TL2 3" \
    && ok "sort -k, uniq -d, grep -w, head -c, date +FORMAT, seq -s, tr -s and tail -n +N" \
    || bad "sort -k, uniq -d, grep -w, head -c, date +FORMAT, seq -s, tr -s and tail -n +N"
type_line "dash -c 'read x; echo LL\${#x}'"; sleep 1
type_line "$(printf 'a%.0s' $(seq 600))"
seen "LL600" && ok "a typed line of 600 bytes reaches a program whole in line mode" \
    || bad "a typed line of 600 bytes reaches a program whole in line mode"
type_line "dash -c 'yes > /dev/null & top; read a b c d e f g h i j k l m u s r < /proc/\$!/stat; echo TICKS \$((u + s)); kill \$!'"
seen_re " +[0-9]+ +([4-9][0-9]|100) +[0-9]+ +[0-9]+:[0-9][0-9] yes" && seen_re "TICKS ([5-9][0-9]|[1-9][0-9][0-9]+)" \
    && ok "top finds yes taking most of the CPU, and /proc/N/stat counts its ticks" \
    || bad "top finds yes taking most of the CPU, and /proc/N/stat counts its ticks"
type_line "dash -c 'yes > /dev/null & p=\$!; t() { read a b c d e f g h i j k l m u s r < /proc/\$p/stat; echo \$((u + s)); }; sleep 1; kill -STOP \$p; x=\$(t); sleep 1; [ \$(t) = \$x ] && echo ST\"\" held; kill -CONT \$p; sleep 1; [ \$(t) -gt \$x ] && echo ST\"\" went; kill -STOP \$p; kill \$p; sleep 1; pgrep yes > /dev/null || echo ST\"\" gone'"
has "ST held" && has "ST went" && has "ST gone" \
    && ok "SIGSTOP stops a program, SIGCONT lets it go on, and kill ends a stopped one" \
    || bad "SIGSTOP stops a program, SIGCONT lets it go on, and kill ends a stopped one"
type_line "echo slop tools > /tmp/t"
type_line "cp /tmp/t /tmp/u"
type_line "wc /tmp/u"
has "      1       2      11 /tmp/u" \
    && ok "the Simpler tools echo, cp and wc pass a file along" \
    || bad "the Simpler tools echo, cp and wc pass a file along"
type_line "mkdir -p /tmp/k/l"     # the lines below are typed ahead; 0.0.46 lost keys here
type_line "seq 5 -2 1 | sort -n | tee /tmp/k/l/n | tr 135 aab | uniq -c | sort -r > /tmp/k/t"
type_line "dash -c 'echo T \$(cat /tmp/k/t) \$(find /tmp/k -type f) \$(which seq)'"
type_line "dash -c 'echo B \$(basename /a/b.c .c) \$(dirname /a/b.c) \$(echo a:b:c | cut -d: -f2)'"
has "T 2 a 1 b /tmp/k/l/n /tmp/k/t /bin/seq" && has "B b /a b" \
    && ok "seq, sort, tee, tr, uniq, find, which, basename, dirname and cut work in pipes" \
    || bad "seq, sort, tee, tr, uniq, find, which, basename, dirname and cut work in pipes"
type_line "rm /tmp/k/l/n"
type_line "rmdir /tmp/k/l"
type_line "dash -c 'echo R \$(find /tmp/k); sleep 100 & kill \$!; wait \$!; echo K \$?'"
has "R /tmp/k /tmp/k/t" && has "K 143" \
    && ok "mkdir -p makes folders, rmdir takes an empty one away, and kill ends a program" \
    || bad "mkdir -p makes folders, rmdir takes an empty one away, and kill ends a program"
type_line "seq 4 > /tmp/k/a"
type_line welcome
has "Welcome to Brix OS $(grep -o '"[0-9.]*"' types.inc | head -1 | tr -d '"')" && type_line exit \
    && ok "welcome says the version, then becomes bare" || bad "welcome says the version, then becomes bare"
type_line "seq 4 | tr 3 x > /tmp/k/b"
type_line "dash -c 'echo D \$(diff /tmp/k/a /tmp/k/b) \$(cmp /tmp/k/a /tmp/k/b) \$(nl /tmp/k/a | head -1) \$(echo abc | rev)'"
type_line "dash -c 'echo X \$(seq 3 | xargs echo n) \$(yes | head -2) \$(whoami) \$(hostname) \$(uname -smr) \$(du -s /tmp/k) \$(env | grep USER=)'"
has "D 3c3 < 3 --- > x /tmp/k/a /tmp/k/b differ: byte 5, line 3 1 1 cba" \
    && has "X n 1 2 3 y y brix brix Brix OS $V x86_64 1 /tmp/k USER=brix" \
    && ok "diff, cmp, nl, rev, xargs, yes, whoami, hostname, uname, du and env work, and yes stops when head has enough" \
    || bad "diff, cmp, nl, rev, xargs, yes, whoami, hostname, uname, du and env work, and yes stops when head has enough"
type_line "share"
has "share: vfork, threads, spinning, packets, sysinfo, maps, timers, pwrite, fd passing, memfd, eventfd, line mode, unlink and rename work" \
    && ok "vfork waits, threads share fds, a spinning thread lets others run, packets stay apart, timers fire, pwrite writes in place, a shared file map may not run code, a memfd and an eventfd pass a socket" \
    || bad "vfork waits, threads share fds, a spinning thread lets others run, packets stay apart, timers fire, pwrite writes in place, a shared file map may not run code, a memfd and an eventfd pass a socket"
type_line "churn"
has "churn: 300 files of 4 MiB came and went, a write past the end left zeros, ftruncate cut and grew a file, and F_GETLK found no lock" \
    && ok "a deleted file gives its room to the next one (2.4 GiB of files through 1 GiB), a write past the end leaves zeros, ftruncate sizes a file, F_GETLK finds no lock" \
    || bad "a deleted file gives its room to the next one (2.4 GiB of files through 1 GiB), a write past the end leaves zeros, ftruncate sizes a file, F_GETLK finds no lock"
type_line "remap"
has "remap: a piece mapped again over a whole file shows the file's bytes, also after the file or the room changed" \
    && ok "a piece of a file mapped again over the whole file costs no copy and shows the right bytes, also after a write to the file or the room" \
    || bad "a piece of a file mapped again over the whole file costs no copy and shows the right bytes, also after a write to the file or the room"
# files fill the memory: the write gets ENOSPC, and yes and seq end with 1; 32 MiB stays for
# programs, and rm gives it back
# (the test machine has 110 MiB, so the file is small: about 20 MiB comes back, 2 MiB less
# when wc, ended for want of memory, has not yet given its own back)
type_line "dash -c ': > /more; yes 0123456789012345678901234567890123456789012345678901234567890123456789 > /full; echo FULL \$?; seq 300000 >> /more; echo MORE \$?; rm /more; df; wc -c /full; head -2 /proc/meminfo; rm /full; head -2 /proc/meminfo; echo FREED'"
seen "FREED"; read -r m1 m2 <<< "$(lines | grep -a '^MemFree:' | tail -2 | grep -oE '[0-9]+' | tr '\n' ' ')"
seen "FULL 1" && seen "MORE 1" && has "linux: wc found no free memory and was ended" && [ $((${m2:-0} - ${m1:-0})) -gt 16000 ] \
    && ok "files that fill the memory get ENOSPC, yes and seq say so with 1, programs still start, and rm gives the memory back (${m1:-?} -> ${m2:-?} kB free)" \
    || bad "files that fill the memory get ENOSPC, yes and seq say so with 1, programs still start, and rm gives the memory back (${m1:-?} -> ${m2:-?} kB free)"
type_line "dash -c 'cd /tmp && seq 300000 > big && cp big big2 && tar cf b.tar big && mkdir bx && cd bx && tar xf ../b.tar && cmp ../big ../big2 && cmp ../big big && cd .. && rm -r big big2 b.tar bx && echo BIG\"\"OK'"
has "BIGOK" && ok "cp and tar copy and pack a 2 MB file, byte for byte" \
    || bad "cp and tar copy and pack a 2 MB file, byte for byte"
# rm is a Simpler program and keeps what its last run deleted, for `simpler undo`. Files live
# in memory here, so SIMPLER_KEEP_MAX stops it at 1 MB: the four 2 MB files leave no copy
type_line "dash -c 'echo KE\"\"PT \$(cat /.local/state/simpler/undo/*/[0-9]* | wc -c)'"
has "KEPT"
lines | grep -Eq 'KEPT +[0-9]{1,6}$' && ok "rm keeps no undo copy of a file over 1 MB" \
    || bad "rm keeps no undo copy of a file over 1 MB"
type_line "dash -c 'echo TRcar | tr -cd \"A-Z\\\\12\"; echo TR\"\"END'"
seen "TREND"
lines | grep -qx 'TR' && ok "tr -c takes the characters not in the set, and reads an octal code" \
    || bad "tr -c takes the characters not in the set, and reads an octal code"
type_line "dash -c 'echo HC \$(head -c 3000 /dev/urandom | wc -c) \$(printf \"a\\\\300\\\\200b\" | cat | od -An -t x1 | tr -d \" \") HC\"\"END'"
has "HCEND"
has "HC 3000 61c08062 HCEND" && ok "head -c reads only the bytes asked for, and cat passes bytes that are no text" \
    || bad "head -c reads only the bytes asked for, and cat passes bytes that are no text"
has "      0 100% /" && ok "df says no room is left for files when the memory is full" \
    || bad "df says no room is left for files when the memory is full"
type_line "dash -c 'orphan; sleep 1'"
has "orphan: the vfork child ran on after its parent was killed" \
    && ok "a vfork child whose parent is killed runs on, and new programs leave its memory alone" \
    || bad "a vfork child whose parent is killed runs on, and new programs leave its memory alone"
type_line "sig"
has "sig: a handler ran and kept every register, a blocked signal waited, poll ended with EINTR, /proc lists this program, kill reached a group, a closed terminal hung up its program, and tgkill woke a thread from a futex wait and from rt_sigsuspend" \
    && ok "a signal handler keeps every register, a blocked signal waits, a signal ends poll, kill reaches a group, a closed terminal hangs up, and tgkill wakes one thread" \
    || bad "a signal handler keeps every register, a blocked signal waits, a signal ends poll, kill reaches a group, a closed terminal hangs up, and tgkill wakes one thread"
has "tcpip: the network gave us 10.0.2.15, gateway 10.0.2.2, name server 10.0.2.3" \
    && type_line "dash -c 'echo RC \$(cat /etc/resolv.conf)'" && has "RC nameserver 10.0.2.3" \
    && ok "the tcpip brick asks the network for its address, gateway and name server (DHCP)" \
    || bad "the tcpip brick asks the network for its address, gateway and name server (DHCP)"
type_line "net"
has "net: 256 KiB went to cat and came back in order" \
    && ok "a TCP connection carries 256 KiB to a program outside and back" \
    || bad "a TCP connection carries 256 KiB to a program outside and back"
has "net: two UDP datagrams went out at once and came back" \
    && ok "UDP: two datagrams sent at once come back, with the address they came from" \
    || bad "UDP: two datagrams sent at once come back, with the address they came from"
has "net: listening on port 7" && {    # to port 8, where only 127.0.0.1 listens
    printf x > /dev/udp/127.0.0.1/$HP8
    (exec 5<>/dev/tcp/127.0.0.1/$HP8 && read -t 2 -r g <&5) 2>/dev/null
}
l=
has "net: listening on port 7" \
    && l=$(exec 5<>/dev/tcp/127.0.0.1/$HP && read -t 5 -r g <&5 && printf 'hi slop\n' >&5 \
        && read -t 5 -r x <&5 && echo "$g|$x")
[ "$l" = "slop: hello|echo: hi slop" ] && has "net: a connection came in on port 7 and its line went back" \
    && ok "a program waits on port 7, greets a connection from outside whole, and sends its line back" \
    || bad "a program waits on port 7, greets a connection from outside whole, and sends its line back ($l)"
has "net: nothing from the network reached 127.0.0.1 port 8" \
    && ok "a socket bound to 127.0.0.1 gets nothing from the network, by TCP or by UDP" \
    || bad "a socket bound to 127.0.0.1 gets nothing from the network, by TCP or by UDP"
type_line "cat /proc/net/arp"   # QEMU answers ARP for 10.0.2.N with 52:55 and that address
has "10.0.2.100       0x1         0x2         52:55:0a:00:02:64     *        eth0" \
    && has "10.0.2.2         0x1         0x2         52:55:0a:00:02:02     *        eth0" \
    && ok "a host on our own network gets an ARP question, and /proc/net/arp shows its answer" \
    || bad "a host on our own network gets an ARP question, and /proc/net/arp shows its answer"
type_line "wpctl set-volume @DEFAULT_AUDIO_SINK@ 100%+; wpctl get-volume x"
has "Volume: 1.00" && type_line "wpctl set-mute x toggle; cat /dev/volume" && has "100[off]" \
    && type_line "tone; sleep 1; wpctl set-volume -l 1.0 x 10%-; wpctl set-mute x 0; wpctl get-volume x" && has "Volume: 0.90" \
    && type_line "echo 100 > /dev/volume" \
    && ok "wpctl sets the volume and mutes the sound (the wave below has no more than 2 s)" \
    || bad "wpctl sets the volume and mutes the sound (the wave below has no more than 2 s)"
type_line "tone"
has "tone: 1 s of 440 Hz went to /dev/dsp" && ok "tone writes 1 s of sound to /dev/dsp, GETODELAY says how much still waits, and mono is taken" \
    || bad "tone writes 1 s of sound to /dev/dsp, GETODELAY says how much still waits, and mono is taken"
type_line "tone - | aplay -r 22050 -c 1"   # mono at 22050 Hz, as funkey's games send it
has "tone: 1 s of 441 Hz went out at 22050 Hz" || bad "tone - writes 1 s of sound for aplay"
type_line "getent hosts localhost"
s=$SECONDS
has "::1             localhost" && [ $((SECONDS - s)) -lt 4 ] \
    && ok "glibc looks up a name at once (getent), with no wait for nscd" \
    || bad "glibc looks up a name at once (getent), with no wait for nscd"
type_line "getent hosts host"   # test/hosts, from the boot disk
has "10.0.2.2        host" && ok "a file on the boot disk takes the place of a built-in one (/etc/hosts)" \
    || bad "a file on the boot disk takes the place of a built-in one (/etc/hosts)"
type_line "dash"                # the console in line mode: dash reads whole lines
sleep 1                         # keys typed before dash starts reach it raw, as on Linux
printf 'echo hxx\177\177i there\r' >&3
n=0
has "hi there" && n=$(lines | grep -c "brix@") && printf '\004' >&3 \
    && for _ in $(seq 50); do [ "$(lines | grep -c "brix@")" -gt "$n" ] && break; sleep 0.1; done
[ "$n" -gt 0 ] && [ "$(lines | grep -c "brix@")" -gt "$n" ] \
    && ok "dash reads a whole typed line, Backspace takes back a byte, and Ctrl-D ends it" \
    || bad "dash reads a whole typed line, Backspace takes back a byte, and Ctrl-D ends it"
type_line "cd bin"
printf 'show ../RE\t\r' >&3
has "../README.md  L1-" && ok "tab completion reads the folder, and .. goes up" \
    || bad "tab completion reads the folder, and .. goes up"
printf q >&3
printf '\036' >&3            # the test image's sound brick breaks on Ctrl-^; Ctrl-U
seen_re "brick sound broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "tone 0" && has "tone: 1 s of silence went to /dev/dsp" \
    && ok "a sound brick that breaks is started again, and the card plays on" \
    || bad "a sound brick that breaks is started again, and the card plays on"
printf '\036\036\036' >&3    # broken four times: it stays out
seen_re "brick sound broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" && printf '\025' >&3 \
    && type_line "tone 0" && has "tone: failed at o" \
    && ok "with the sound brick out for good, /dev/dsp says so at once" \
    || bad "with the sound brick out for good, /dev/dsp says so at once"
# the tcpip brick breaks on Ctrl-W in the test image, once with a connection open, once
# with a program that waits for one: only the open connection is gone
type_line "net"
l=
count "net: listening on port 7" 2 && exec 5<>/dev/tcp/127.0.0.1/$HP && read -t 5 -r g <&5 && printf '\027' >&3 \
    && seen_re "brick tcpip broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" \
    && has "net: failed at" && type_line "echo ST\"\"ILL here" && seen "STILL here" \
    && count "tcpip: the network gave us 10.0.2.15" 2 && type_line "net" \
    && count "net: listening on port 7" 3 && l=up
exec 5>&-
[ "$l" = up ] \
    && ok "a tcpip brick that breaks is started again: an open connection ends, the shell lives on, and TCP and UDP go out" \
    || bad "a tcpip brick that breaks is started again: an open connection ends, the shell lives on, and TCP and UDP go out"
printf '\027' >&3
l=
count "tcpip: the network gave us 10.0.2.15" 3 \
    && l=$(exec 5<>/dev/tcp/127.0.0.1/$HP && read -t 5 -r g <&5 && printf 'still\n' >&5 \
        && read -t 5 -r x <&5 && echo "$g|$x")
[ "$l" = "slop: hello|echo: still" ] \
    && ok "a program that waits for connections gets them after the tcpip brick broke" \
    || bad "a program that waits for connections gets them after the tcpip brick broke ($l)"
type_line "dash -c 'nlink news &'"
has "nlink: waiting for news"
printf '\017' >&3            # the test image's net brick breaks on Ctrl-O; Ctrl-U
                                 # takes it out of bare's line
l=
seen_re "brick net broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "net" && count "net: 256 KiB went to cat and came back in order" 4 \
    && count "net: two UDP datagrams went out at once and came back" 4 && count "net: listening on port 7" 4 \
    && l=$(exec 5<>/dev/tcp/127.0.0.1/$HP && read -t 5 -r g <&5 && printf 'hi again\n' >&5 \
        && read -t 5 -r x <&5 && echo "$g|$x")
[ "$l" = "slop: hello|echo: hi again" ] \
    && ok "a net brick that breaks is started again: TCP and UDP go out, and a connection comes in" \
    || bad "a net brick that breaks is started again: TCP and UDP go out, and a connection comes in ($l)"
has "nlink: news yyy" \
    && ok "a netlink socket bound for route news gets it alone, from the kernel, when the address changes: GLib then sees the network come up" \
    || bad "a netlink socket bound for route news gets it alone, from the kernel, when the address changes: GLib then sees the network come up"
printf '\017\017\017' >&3    # broken four times: it stays out
seen_re "brick net broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" && printf '\025' >&3 \
    && type_line "net" && count "net: failed at c" 1 \
    && ok "with the net brick out for good, a connection out fails at once" \
    || bad "with the net brick out for good, a connection out fails at once"
printf '\016' >&3            # the test image's serial brick breaks on Ctrl-N; Ctrl-U
seen_re "brick serial broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "echo SER\"\"IAL back" && seen "SERIAL back" \
    && ok "a serial brick that breaks is started again, and the console types and shows" \
    || bad "a serial brick that breaks is started again, and the console types and shows"
# /dev/tick: the timer's period may grow to 100 ms while nothing is due. Three idle seconds
# then take far fewer than 300 timer wake-ups, and the clock and sleep stay right.
h1=$(date +%s.%N)
type_line "dash -c 'read z y x < /dev/tick; echo T\"\"S \$z; echo 100 > /dev/tick; read a b c < /dev/tick; read u x < /proc/uptime; sleep 3; read d e f < /dev/tick; read v x < /proc/uptime; echo T\"\"K \$a \$((f - c)) \$u \$v; echo 10 > /dev/tick; read g h i < /dev/tick; echo T\"\"L \$g'"
seen_re "TL [0-9]+" && h2=$(date +%s.%N)
tk=$(lines | grep -a '^TK ' | tail -1)
python3 -c 'import sys
m, n, u, v, h1, h2 = map(float, sys.argv[1:7])
sys.exit(not (m == 100 and n < 120 and 2.9 < v - u < 3.4 and 2.9 < h2 - h1 < float(sys.argv[7])))' ${tk#TK } "$h1" "${h2:-0}" $([ -n "$soft" ] && echo 20 || echo 5.5) 2>/dev/null \
    && has "TL 10" && has "TS 500" \
    && ok "with /dev/tick at 100 the timer wakes an idle CPU far less, and the clock stays right (${tk#TK }: longest period, wake-ups in 3 s, uptime before and after)" \
    || bad "with /dev/tick at 100 the timer wakes an idle CPU far less, and the clock stays right (${tk:-nothing}: longest period, wake-ups in 3 s, uptime before and after)"
# A short sleep costs one timer wake-up, not three, and a stopped program costs none.
type_line "dash -c 'echo 100 > /dev/tick; read a b c < /dev/tick; naps; read d e f < /dev/tick; yes > /dev/null & p=\$!; sleep 1; kill -STOP \$p; read g h j < /dev/tick; sleep 3; read k l m < /dev/tick; kill -9 \$p; echo 10 > /dev/tick; echo S\"\"W \$((f - c)) \$((m - j)) end'"
seen_re "SW [0-9]+ [0-9]+ end"
sw=$(lines | grep -a '^SW ' | tail -1)
python3 -c 'import sys
s, t = map(int, sys.argv[1:3])
sys.exit(not (20 <= s < int(sys.argv[4]) and t < 60))' ${sw#SW } $([ -n "$soft" ] && echo 70 || echo 45) 2>/dev/null \
    && ok "twenty short sleeps wake the CPU about once each, and a stopped program not at all (${sw#SW }: wake-ups in 2 s, in 3 s)" \
    || bad "twenty short sleeps wake the CPU about once each, and a stopped program not at all (${sw:-nothing}: wake-ups in 2 s, in 3 s)"
# A sleep under 10 ms ends on time: the timer says SOON, with no wait for the next TICK.
type_line "dash -c 'read a x < /proc/uptime; naps x; read b x < /proc/uptime; echo N\"\"P \$a \$b end'"
seen_re "NP [0-9.]+ [0-9.]+ end"
np=$(lines | grep -a '^NP ' | tail -1)
python3 -c 'import sys
a, b = map(float, sys.argv[1:3])
sys.exit(not (0.15 < b - a < 0.6))' ${np#NP } 2>/dev/null \
    && ok "a hundred sleeps of 2 ms take about 0.2 s, not a second (${np#NP }: uptime before and after)" \
    || bad "a hundred sleeps of 2 ms take about 0.2 s, not a second (${np:-nothing}: uptime before and after)"
# The same while another program keeps the CPU busy: the nap does not wait for the 10 ms tick.
type_line "dash -c 'yes > /dev/null & p=\$!; read a x < /proc/uptime; naps x; read b x < /proc/uptime; kill -9 \$p; echo N\"\"B \$a \$b end'"
seen_re "NB [0-9.]+ [0-9.]+ end"
nb=$(lines | grep -a '^NB ' | tail -1)
python3 -c 'import sys
a, b = map(float, sys.argv[1:3])
sys.exit(not (0.15 < b - a < 0.6))' ${nb#NB } 2>/dev/null \
    && ok "a hundred sleeps of 2 ms take about 0.2 s also while another program runs (${nb#NB }: uptime before and after)" \
    || bad "a hundred sleeps of 2 ms take about 0.2 s also while another program runs (${nb:-nothing}: uptime before and after)"
# The clock goes on evenly beside a busy program: a TICK that waited in the queue behind
# the program's next turn left it standing still for 10 ms of every 20.
type_line "dash -c 'yes > /dev/null & p=\$!; s=\$(still); kill -9 \$p; echo C\"\"S \$s end'"
seen_re "CS [0-9]+ end"
cs=$(lines | grep -a '^CS ' | tail -1)
cs=${cs#CS }; cs=${cs%% *}
if [ -n "$soft" ]; then
    echo "SKIP the clock beside a busy program: a CPU made in software stands still itself"
else [ "${cs:-9999}" -lt 5000 ] 2>/dev/null \
    && ok "the clock never stands still for 5 ms while another program runs ($cs us at most)" \
    || bad "the clock never stands still for 5 ms while another program runs (${cs:-nothing} us at most)"
fi
type_line "dash -c 'while read a b c; do echo I\"\"N \$a \$b \$c; done < /proc/interrupts'"
seen_re "IN 0: [0-9]+ timer" && seen_re "IN 1: [0-9]+ keyboard" \
    && ok "/proc/interrupts counts each interrupt line and names its brick" \
    || bad "/proc/interrupts counts each interrupt line and names its brick"
# The graphics card has two names under /sys. WebKit looks for the screen under 226:0; with its
# files one number off it found none, and drew 60 pictures a second in place of 120.
type_line "dash -c 'd=/sys/dev/char/226; read a < \$d:0/device/uevent; read b < \$d:128/device/uevent; echo G\"\"C \$a \$b end'"
seen "GC PCI_SLOT_NAME=0000:00:02.0 PCI_SLOT_NAME=0000:00:02.0 end" \
    && ok "both names of the graphics card say which PCI card it is" \
    || bad "both names of the graphics card say which PCI card it is"
# /dev/probe: while on, the base times each brick's messages; off, the counts stay as they were
type_line "dash -c 'cat /dev/probe; echo on > /dev/probe; sleep 1; echo off > /dev/probe; cat /dev/probe > /pr1; sleep 1; cat /dev/probe > /pr2; cmp /pr1 /pr2 > /dev/null && echo P\"\"R same; while read l; do echo P\"\"B \$l; done < /pr1; echo bad > /dev/probe || echo P\"\"R end'"
seen "PR end" && seen "PR same" && seen_re "PB probe: off, (the clock at [0-9]+ MHz|times in the clock's ticks)" \
    && seen_re "PB timer: [0-9]+ messages, [0-9]+ (ns|ticks) each, at most [0-9]+ (ns|ticks)" \
    && seen_re "PB TICK: [0-9]+ messages, [0-9]+ (ns|ticks) each" \
    && ok "/dev/probe times each brick's messages while it is on, and keeps the counts when off" \
    || bad "/dev/probe times each brick's messages while it is on, and keeps the counts when off"
type_line "dash -c 'read u x < /proc/uptime; echo UP1 \${u%.*}'"
seen_re "UP1 [0-9]+" && u1=$(lines | grep -a '^UP1 ' | tail -1) && u1=${u1#UP1 }
printf '\002' >&3            # the test image's timer brick breaks on Ctrl-B; Ctrl-U
                                 # takes it out of bare's line
seen_re "brick timer broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "dash -c 'sleep 1; read u x < /proc/uptime; echo UP2 \${u%.*}'" && seen_re "UP2 [0-9]+" \
    && u2=$(lines | grep -a '^UP2 ' | tail -1) && u2=${u2#UP2 } && [ "$u2" -ge "$((u1 + 1))" ] \
    && ok "a timer brick that breaks is started again: sleep wakes, and the clock goes on ($u1 s, then $u2 s)" \
    || bad "a timer brick that breaks is started again: sleep wakes, and the clock goes on (${u1:-} s, then ${u2:-} s)"
# with 499 in /dev/tick the test image's timer brick takes the PIT for dead: from the CPU's
# own timer to the HPET and back. A tick ended at the wrong chip left the machine deaf.
type_line "dash -c 'echo 499 > /dev/tick; echo H\"\"P0'" && seen "HP0" && printf '\002' >&3 \
    && seen "timer: the PIT stands still, so the HPET ticks" && printf '\025' >&3 \
    && type_line "dash -c 'sleep 1; echo 500 > /dev/tick; echo H\"\"P1'" && seen "HP1" && printf '\002' >&3 \
    && count "timer: the CPU's own timer ticks" 3 && printf '\025' >&3 \
    && type_line "dash -c 'sleep 1; echo H\"\"P2'" && seen "HP2" \
    && ok "a timer brick started again may go from the CPU's own timer to the HPET and back, and keys still arrive" \
    || bad "a timer brick started again may go from the CPU's own timer to the HPET and back, and keys still arrive"
# a card a brick drives has its bus mastering on; no brick drives QEMU's ES1370, so it is
# turned on here by hand, through /dev/pci at the card's command register
es=$(lines | grep -aoE "quiet: 00:[0-9a-f]{2}\.0 1274:5000" | head -n 1); es=${es#quiet: 00:}; es=${es%%.*}
[ "$es" ] && type_line "dash -c 'exec 3<>/dev/pci; dd bs=1 skip=$((0x${es:-0} << 11 | 4)) count=0 status=none <&3; printf \"\\007\" >&3; dd if=/dev/pci bs=4 skip=$((0x${es:-0} << 9 | 1)) count=1 status=none | od -An -tx4 | sed s/^/ES/'"
[ "$es" ] && seen_re "ES +[0-9a-f]{7}[4-7c-f]" || bad "the test turns on the ES1370's bus mastering through /dev/pci"
printf '\001' >&3            # the test image's quiet brick breaks on Ctrl-A; Ctrl-U
seen_re "brick quiet broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && count " 8086:10d3 asleep (D3hot)" 2 && count "quiet: 00:02.0 1234:1111 shows the screen: awake" 2 \
    && [ "$(lines | grep -cF " 1b36:0010 asleep (D3hot)")" = 1 ] && [ "$(lines | grep -cF " 1274:5000 ")" = 1 ] \
    && sleep 1 && [ "$(lines | grep -cF "other cores put to sleep")" = 1 ] \
    && ok "a quiet brick that breaks is started again and puts the cards to sleep again, but leaves each card a brick drives, and the cores as they sleep" \
    || bad "a quiet brick that breaks is started again and puts the cards to sleep again, but leaves each card a brick drives, and the cores as they sleep"
i1=$(ink "$T/s1.ppm")
printf '\030' >&3            # the test image's screen brick breaks on Ctrl-X; Ctrl-U
                                 # takes it out of bare's line
seen_re "brick screen broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "echo SC\"\"REEN" && seen "SCREEN" && i2=$(ink "$T/s2.ppm") \
    && [ "$i2" -gt 0 ] && [ "$i2" -lt "$i1" ] \
    && ok "a screen brick that breaks is started again: a clean screen, and new text on it ($i1 -> $i2 pixels)" \
    || bad "a screen brick that breaks is started again: a clean screen, and new text on it (${i1:-} -> ${i2:-} pixels)"
type_line "pwd > /tmp/gone"
type_line "pwd > /README.md"
type_line "dash -c 'sync && echo SY\"\"NCED'"     # no wait after it: the restart below needs sync
has "SYNCED" && ok "sync waits until the disk has the files that changed" \
    || bad "sync waits until the disk has the files that changed"
# a power cut in the middle of a save: Ctrl-G holds the saves while a 2.6 MB file is
# made over; a second Ctrl-G lets the next save write one piece, then the power goes
# (dd needs next to no memory; seq once took so much here that its own file had no room)
type_line "dd if=$G4 bs=4096 count=650 status=none > /cut.txt; dash -c 'sync && echo CUT\"\"1'"
has "CUT1" && printf '\007' >&3
type_line "dd if=$G4 bs=4096 skip=1 count=650 status=none > /cut.txt; echo CUT\"\"2"
has "CUT2" && printf '\007' >&3
has "linux: test: the power goes now, one piece into a save"
[ "$(python3 -c 'import struct, sys; print(struct.unpack_from("<I", open(sys.argv[1], "rb").read(512), 20)[0])' "$D/disk.img")" = 1 ] \
    && ok "before a save's first piece goes, the first sector says a save to the spare region began" \
    || bad "before a save's first piece goes, the first sector says a save to the spare region began"
# the graphics brick: QEMU has no such chip, and the brick says so when it is asked.
# The message is type 32, past the 32 types the base once had room for
type_line "echo 1 > /dev/gpu"
has "gpu: no Intel graphics chip this brick knows" \
    && ok "a write to /dev/gpu reaches the gpu brick, which finds no chip of its own in QEMU" \
    || bad "a write to /dev/gpu reaches the gpu brick, which finds no chip of its own in QEMU"
# the vmx brick: with VT-x (a test machine inside KVM) a small guest runs in four pages
# of its own, and its read at 0x20000, outside them, is stopped; a CPU made in software has no VT-x
type_line "echo 1 > /dev/vmx"
VX="vmx: this CPU has no VT-x"
{ [ -w /dev/kvm ] && [ -z "${ACCEL:-}" ]; } && VX="vmx: a guest ran in memory of its own; its read outside was stopped at: 00020000"
has "$VX" && type_line "echo VX\"\"ALIVE" && seen "VXALIVE" \
    && ok "a write to /dev/vmx runs a guest in memory of its own on a CPU with VT-x, and stops its read outside" \
    || bad "a write to /dev/vmx runs a guest in memory of its own on a CPU with VT-x, and stops its read outside"
# /dev/kvm: a program runs a 16-bit guest that writes "4" and the byte the program
# answers to its IN, and stops; a CPU made in software has no VT-x, so no /dev/kvm
type_line "kvm"
KV="kvm: no VT-x"
{ [ -w /dev/kvm ] && [ -z "${ACCEL:-}" ]; } && KV="kvm right: 4K"
has "$KV" \
    && ok "a program runs a guest through /dev/kvm: its ports, its HLT, its memory and its registers" \
    || bad "a program runs a guest through /dev/kvm: its ports, its HLT, its memory and its registers"
type_line "memfds"
has "memfds: 600 at once" \
    && ok "600 memfds at once: gaze's tabs, frame and Mesa need more pieces of shared memory than 512" \
    || bad "600 memfds at once: gaze's tabs, frame and Mesa need more pieces of shared memory than 512"
# a program's own batch: objects, an address space, a queue and a sync object through
# the calls Mesa makes. With no chip the gpu brick reads the batch itself, through the
# page tables the linux brick built. 40 runs: what a program made goes back at its end
type_line "echo s135 > /dev/gpu; echo p25 > /dev/gpu; echo c > /dev/gpu; gputest"
has "gputest: the driver is xe, the chip is 00001234" \
    && ok "a program learns the driver's name and what the chip is like, as Mesa asks" \
    || bad "a program learns the driver's name and what the chip is like, as Mesa asks"
type_line "dash -c 'gputest copy | grep -q \"BATCH RAN: 51090004\" && echo \"the copy engine ran it.\"'"
has "the copy engine ran it." \
    && ok "a program runs a batch on the copy engine too" \
    || bad "a program runs a batch on the copy engine too"
type_line "dash -c 'read d < /sys/dev/char/226:128/device/device; read v < /sys/dev/char/226:128/device/vendor; echo \"the card is \$v \$d.\"'"
has "the card is 0x8086 0x1234." \
    && ok "the graphics chip shows as a PCI card under /sys, where Mesa looks for it" \
    || bad "the graphics chip shows as a PCI card under /sys, where Mesa looks for it"
type_line "dash -c 'i=0; n=0; while [ \$i -lt 40 ]; do gputest | grep -q \"BATCH RAN: 51090004\" && n=\$((n+1)); i=\$((i+1)); done; echo \"gpu ran \$n of 40.\"'"
has "gpu ran 40 of 40." \
    && ok "a program runs a batch of its own in its own graphics address space, 40 times over" \
    || bad "a program runs a batch of its own in its own graphics address space, 40 times over"
type_line exit
has "[bare has ended]" && ok "exit ends bare" || bad "exit ends bare"
part cores
# big and small cores: a test image calls cores 0 and 1 big and the rest small. A program
# that has only worked for long goes to a small core, and stays there (2 in /dev/cores)
if [ -z "$SKIP" ] && [ -n "${PM:-}" ]; then
    nasm -f bin -dBARE -dTEST -dKINDFAKE brix.asm -o "$T/kind.efi" || exit 1
    CARDS="$PM -smp 4" boot "$T/kind.efi"
    has "brix@"
    seen_re "quiet: [1-3] other cores put to sleep"
    type_line "dash -c 'echo 2 > /dev/cores; (while :; do :; done) & p=\$!; for i in 1 2 3 4 5 6; do sleep 2; read a b c d < /dev/cores; done; kill \$p; echo 0 > /dev/cores; echo \"SORT \$a \$b \$c \$d.\"'"
    seen_re "SORT 2 [1-3] [0-9]+ [1-9][0-9]*\\." \
        && ok "a program that works for long runs on a small core, also when it is the only one that works" \
        || bad "a program that works for long runs on a small core, also when it is the only one that works"
fi
part disk
# no PIT, so the HPET must tick; no screen checks, since QEMU's screen dumps sometimes go
# stale with MWAIT on
CARDS="$PM -smp 4 -machine pc,pit=off" DISK="$D/disk.img" boot "$T/bare.efi"
has "brix@"
# the energy setting: a number up to 255 is taken, and the core checks below run with it set
type_line "dash -c 'echo e192 > /dev/cores; echo EP\"\"A \$?; echo e > /dev/cores 2>/dev/null; echo EP\"\"B \$?; echo e300 > /dev/cores 2>/dev/null; echo EP\"\"C \$?; echo ea > /dev/cores; echo EP\"\"D \$?'"
seen "EPA 0" && seen "EPB 1" && seen "EPC 1" && seen "EPD 0" \
    && ok "e192 in /dev/cores sets the energy setting; no number, or one over 255, is refused" \
    || bad "e192 in /dev/cores sets the energy setting; no number, or one over 255, is refused"
# a second core: /dev/cores 1 lets it run the program code the tick cut. Two programs that
# only count come back with every register right, one that never stops is killed there,
# and a thread spins on it while its program maps and unmaps memory. The sleeping core
# hears the call through MWAIT; where QEMU has none, quiet lends no core and all still runs
seen_re "quiet: [1-3] other cores put to sleep"
tw="0 [0-9]+ 0"; al=0; [ -n "${PM:-}$soft" ] && tw="[1-3] [1-9][0-9]* 0" && al=3
type_line "twin"
seen "TWINTHR ok" && seen "TWINKILL ok" && seen_re "TWIN 1 $tw" \
    && [ "$(lines | grep -cx "TWINOK")" = 2 ] && ! lines | grep -q "TWINBAD" \
    && ok "a second core runs program code: two counters come back whole, a kill and a thread's memory calls reach it" \
    || bad "a second core runs program code: two counters come back whole, a kill and a thread's memory calls reach it"
# all cores: six programs that only work make the three sleeping cores join, one by one
type_line "dash -c 'echo 1 > /dev/cores; for i in 1 2 3 4 5 6; do (while :; do :; done) & p=\"\$p \$!\"; done; sleep 6; read a b c < /dev/cores; kill \$p; echo 0 > /dev/cores; echo \"ALL \$a \$b.\"'"
seen "ALL 1 $al." \
    && ok "every sleeping core joins when more programs work than cores run: three more for six programs" \
    || bad "every sleeping core joins when more programs work than cores run: three more for six programs"
type_line "sha256sum /cut.txt"
seen "$(head -c $((4096 * 650)) $G4 | sha256sum | cut -c1-64)  /cut.txt" \
    && ok "a power cut one piece into a save loses that save alone: a file is as the last whole save left it" \
    || bad "a power cut one piece into a save loses that save alone: a file is as the last whole save left it"
type_line "show /new.txt"
has "/new.txt  L1-1/1" && printf q >&3 && type_line "show /note" && has "/note  L1-3/3" \
    && ok "the files bare and scribe made are there after a restart, from the disk" \
    || bad "the files bare and scribe made are there after a restart, from the disk"
printf q >&3
type_line "show /README.md"
has "/README.md  L1-2/2" && printf q >&3 && type_line "show /tmp/gone" \
    && has "show: cannot open file: /tmp/gone" \
    && ok "a changed built-in file stays changed after a restart, and /tmp starts empty" \
    || bad "a changed built-in file stays changed after a restart, and /tmp starts empty"
type_line "show /bin/bigmem"
has "show: cannot open file: /bin/bigmem" && type_line "show /bin/stripconf" \
    && has "show: cannot open file: /bin/stripconf" \
    && ok "a built-in file that was deleted or moved stays gone after a restart" \
    || bad "a built-in file that was deleted or moved stays gone after a restart"
type_line "dash -c 'read l < /proc/stat; echo \"S \$l\"'"
[ -n "$nap" ] && seen_re "S cpu  [0-9]+ 0 [0-9]+ [1-9][0-9]* 0 0 0 0 0 0" \
    && { [ -z "$PM" ] || seen_re "idle: the CPU sleeps by MWAIT 0x[0-9a-f]{2}"; } \
    && ok "an idle CPU sleeps by MWAIT when it has it, else by HLT, and /proc/stat counts both" \
    || bad "an idle CPU sleeps by MWAIT when it has it, else by HLT, and /proc/stat counts both"
up() {  # up N: Brix OS's uptime and this machine's clock, side by side
    type_line "dash -c 'read u i < /proc/uptime; echo U$1 \$u'"
    seen_re "U$1 [0-9]+\.[0-9]{2}" && echo "$(lines | grep -a "^U$1 " | tail -1 | cut -d' ' -f2) $(date +%s.%N)"
}
u1=$(up 1); sleep 3; u2=$(up 2)
r=$(python3 -c 'import sys; a, b, c, d = map(float, sys.argv[1:5]); print("%.2f %.2f" % (c - a, d - b))' $u1 $u2 2>&1)
has "timer: the PIT stands still, so the HPET ticks" \
    && python3 -c 'import sys; s, h = map(float, sys.argv[1:3]); sys.exit(not (h - float(sys.argv[3]) < s < h + 0.5))' $r "$([ -n "$soft" ] && echo 2 || echo 0.5)" \
    && ok "with no PIT the HPET ticks, at the right speed ($r: Brix OS's seconds, then this machine's)" \
    || bad "with no PIT the HPET ticks, at the right speed ($r: Brix OS's seconds, then this machine's)"
n=$(lines | grep -c "brix@")
type_line "echo kept > /kept.txt && reboot"     # at once: no time for the save each second
count "brix@" $((n + 1)) && has "reboot: saving the files" && has "reboot: files saved, starting again" \
    && type_line "dash -c 'echo K2 \$(cat /kept.txt)'" && has "K2 kept" \
    && ok "reboot says each step, saves the files that changed, then starts the machine again" \
    || bad "reboot says each step, saves the files that changed, then starts the machine again"
printf '\034' >&3            # the test image's disk brick breaks on Ctrl-\; Ctrl-U
seen_re "brick disk broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && seen "linux: the disk is back, so every file is saved to it again" \
    && type_line "dash -c 'seq 12000 > /back.txt; sync; cat /proc/bricks'" \
    && seen_re "disk broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" \
    && n=$(lines | grep -c "brix@") && type_line reboot && count "brix@" $((n + 1)) \
    && type_line "dash -c 'echo B2 \$(tail -1 /back.txt)'" && has "B2 12000" \
    && ok "a disk brick that breaks is started again, and the files are saved to it again" \
    || bad "a disk brick that breaks is started again, and the files are saved to it again"
# reboot kept the log of the run before it: the line about the disk is in the file now
type_line "dash -c 'while read -r l; do case \$l in *disk\\ is\\ back*) echo KE\"\"PT;; esac; done < /var/log/last.log'" \
    && has "KEPT" && ok "reboot and poweroff keep the log in /var/log/last.log" \
    || bad "reboot and poweroff keep the log in /var/log/last.log"
printf '\034\034\034\034' >&3  # broken four times: after three restarts it stays out
seen_re "brick disk broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" && printf '\025' >&3 \
    && type_line "dash -c 'echo x > /x; sync; echo SY\"\"NC2 \$?; cat /proc/bricks'" && seen "SYNC2 0" \
    && seen_re "disk broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" && seen "linux" \
    && has "linux: the disk failed, so files are not saved from now on" \
    && ok "a brick that breaks a fourth time stays out, bare and /proc/bricks say why, and sync does not wait" \
    || bad "a brick that breaks a fourth time stays out, bare and /proc/bricks say why, and sync does not wait"
type_line poweroff
for _ in $(seq $((W / 2))); do kill -0 $Q 2>/dev/null || break; sleep 0.1; done
kill -0 $Q 2>/dev/null && bad "poweroff switches the machine off" || ok "poweroff switches the machine off"
# a disk someone prepared: /kept.txt's entry says it is a device. Only files and folders load:
# it alone is dropped, and /back.txt after it loads. The word after the bytes in use is not read:
# a ciphered place has random bytes there when that piece had no memory at the save.
[ -z "$SKIP" ] && dd if="$D/disk.img" of="$D/disk2.img" bs=1M conv=sparse status=none && python3 -c '
import struct, sys
d = open(sys.argv[1], "r+b"); h = d.read(512)
o = (2 << 20) + ((4 << 30) if struct.unpack_from("<I", h, 16)[0] == 2 else 0)
d.seek(o); b = d.read(1 << 30)
e = b.find(b"/kept.txt\0") - 24
assert e > 0 and e % 8 == 0
d.seek(o + e + 16); d.write(struct.pack("<I", 0x21B6))
d.seek(o + struct.unpack_from("<Q", h, 8)[0]); d.write(b"\x55" * 8)  # and the 0 that ends the list is no 0
' "$D/disk2.img" \
    && DISK="$D/disk2.img" boot "$T/bare.efi" && has "brix@" \
    && has "linux: a damaged file on the disk is dropped, and those after it stay: /kept.txt" \
    && lines | grep -a -q -E "linux: on the disk, entry at [0-9a-f]{9} of [0-9a-f]{9} fails check 6: " \
    && ! lines | grep -a -q -F "so it and those saved after it are gone" \
    && type_line "dash -c 'echo T3 \$(test -e /kept.txt && echo there || echo gone) \$(tail -1 /back.txt)'" \
    && seen "T3 gone 12000" \
    && ok "an entry on the disk that is no file and no folder is dropped alone: the line names it, and the file after it loads" \
    || bad "an entry on the disk that is no file and no folder is dropped alone: the line names it, and the file after it loads"
rm -f "$D/disk2.img"
# a save writes its pieces one by one while programs run. Ctrl-T makes the next save wait
# after its first piece, the one with /w/a.txt's entry; then /w/b.txt, whose entry is 2.6 MB
# further on, takes its name. Without the second look that piece would be on the disk as
# it was before the move and the other's as it is after: a.txt twice, the old one found first.
printf SLOPDISK > "$D/wdisk.img"
truncate -s 8200M "$D/wdisk.img"
DISK="$D/wdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "mkdir /w; seq 400000 > /w/a.txt; cp /w/a.txt /w/b.txt; dash -c 'sync && echo W\"\"1'" && has "W1" \
    && printf '\024' >&3 && type_line "echo x >> /w/a.txt" \
    && has "linux: test: one piece of a save went, and the rest waits" \
    && type_line "mv /w/b.txt /w/a.txt; echo W\"\"3" && has "W3" && printf '\024' >&3 \
    && has "linux: test: that save is whole, and no save follows" \
    && DISK="$D/wdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "sha256sum /w/a.txt" && seen "$(seq 400000 | sha256sum | cut -c1-64)  /w/a.txt" \
    && type_line "dash -c 'echo W4 \$(find /w | grep -c txt) \$(dmesg | grep -c damaged)'" \
    && seen "W4 1 0" \
    && ok "a file that moves while a save runs is on the disk once, as it is after the move" \
    || bad "a file that moves while a save runs is on the disk once, as it is after the move"
rm -f "$D/wdisk.img"
# a save cut short after some pieces went: the region not in use has a piece newer than the
# one in use, and the first sector says a save to it began (dword 20). The next start must
# write that region anew; else its next save would keep the newer piece, and the start
# after that would read files at two moments. Staged here by hand: one byte of /c/a.txt.
printf SLOPDISK > "$D/kdisk.img"
truncate -s 8200M "$D/kdisk.img"
DISK="$D/kdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "mkdir /c; seq 400000 > /c/pad.txt; seq 400000 > /c/a.txt; seq 400000 > /c/b.txt; dash -c 'sync && echo K\"\"0'" && has "K0" \
    && DISK="$D/kdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "echo x > /c/e.txt; dash -c 'sync && echo K\"\"1'" && has "K1" \
    && type_line "echo y > /c/f.txt; dash -c 'sync && echo K\"\"2'" && has "K2" \
    && { kill $Q; { [ -z "$Q" ] || wait $Q; } 2>/dev/null; python3 -c '
import struct, sys
d = open(sys.argv[1], "r+b"); h = bytearray(d.read(512))
assert struct.unpack_from("<I", h, 20)[0] == 0      # the last save was whole
use = (4 << 30) if struct.unpack_from("<I", h, 16)[0] == 2 else 0
d.seek(use + (2 << 21)); p = bytearray(d.read(1 << 21))  # piece 1: inside /c/a.txt
p[1 << 20] = ord("X")
d.seek((4 << 30) - use + (2 << 21)); d.write(p)
struct.pack_into("<I", h, 20, 1); d.seek(0); d.write(h)' "$D/kdisk.img"; } \
    && DISK="$D/kdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "echo z > /c/g.txt; dash -c 'sync && echo K\"\"3'" && has "K3" \
    && DISK="$D/kdisk.img" boot "$T/bare.efi" && has "brix@" \
    && type_line "dash -c 'echo K4 \$(dmesg | grep -c damaged) \$(sha256sum /c/a.txt | cut -c1-64)'" \
    && seen "K4 0 $(seq 400000 | sha256sum | cut -c1-64)" \
    && ok "a save cut short leaves nothing behind that a later save takes for a copy" \
    || bad "a save cut short leaves nothing behind that a later save takes for a copy"
rm -f "$D/kdisk.img"
# a save cut short: /back.txt's entry on the disk makes no sense now; /kept.txt, saved before it, stays.
# /back.txt is 59 KB, too big for a hole a deleted file left before /kept.txt, so it comes after it.
# The first sector names the region in use (dword 16: 2 for the second, which starts 4 GiB on).
[ -z "$SKIP" ] && python3 -c '
import struct, sys
d = open(sys.argv[1], "r+b"); h = d.read(512)
o = (2 << 20) + ((4 << 30) if struct.unpack_from("<I", h, 16)[0] == 2 else 0)
d.seek(o); b = d.read(1 << 30)
k, e = b.find(b"/kept.txt\0"), b.find(b"/back.txt\0") - 24
assert 0 < k < e and e % 8 == 0
d.seek(o + e); d.write(b"\x77" * 8)
d.seek(288); d.write(struct.pack("<QI", 0x1234, 5))' "$D/disk.img" \
    && DISK="$D/disk.img" boot "$T/bare.efi" && has "brix@" \
    && has "linux: a file on the disk is damaged (a save cut short?), so it and those saved after it are gone" \
    && has "linux: that list was damaged in memory before it was saved: entry at 000001234 fails check 5" \
    && lines | grep -a -q -E "linux: on the disk, entry at [0-9a-f]{9} of [0-9a-f]{9} fails check 1: 7777777777777777 " \
    && type_line "dash -c 'echo T2 \$(cat /kept.txt) \$(test -e /back.txt && echo there || echo gone)'" \
    && seen "T2 kept gone" \
    && ok "a file damaged on the disk by a save cut short is dropped with those after it, and the rest load" \
    || bad "a file damaged on the disk by a save cut short is dropped with those after it, and the rest load"
printf '\037' >&3                # the test image's linux brick breaks on Ctrl-_
seen_re "brick linux broke: CPU fault 6 at 0xffffffff8[0-9a-f]+" \
    && ok "when the linux brick breaks, the base itself says so on the console" \
    || bad "when the linux brick breaks, the base itself says so on the console"
# the first bare has ended, so QEMU has written all it played: 1 s of a 440 Hz wave from
# tone, and 1 s more through aplay
r=$(python3 -c '
import struct, sys
d = open(sys.argv[1], "rb").read()[44:]
left = struct.unpack("<%dh" % (len(d) // 4 * 2), d[:len(d) // 4 * 4])[0::2]
loud = sum(1 for x in left if abs(x) > 2000) / 44100
turns = sum(1 for a, b in zip(left, left[1:]) if (a > 0) != (b > 0))
print("%.2f s, %d turns" % (loud, turns))' "$T/tone.wav" 2>&1)
case "$r" in 1.9*|2.0*) t=${r#*, }; t=${t% turns} ;; *) t=0 ;; esac
[ "$t" -gt 1680 ] && [ "$t" -lt 1880 ] \
    && ok "the sound card plays 440 Hz, 1 s from tone and 1 s that aplay turned into 48 kHz stereo ($r)" \
    || bad "the sound card plays 440 Hz, 1 s from tone and 1 s that aplay turned into 48 kHz stereo ($r)"
part crypt
# a ciphered files' place, made on this machine by tools/mkcrypt:
# the crypt brick asks for the passphrase and stands between linux and
# the disk. Few rounds, so the keys are made fast where QEMU has no KVM
truncate -s 8200M "$D/cdisk.img"
echo "test pass 1" > "$T/cpw"
echo "FAKE-SECRET-0123456789" > "$T/csec"
echo "$T/csec => /home/brix/.secret" > "$T/clist"
tools/mkcrypt --iter 2000 --pass-file "$T/cpw" "$D/cdisk.img" "$T/clist" > /dev/null \
    && DISK="$D/cdisk.img" boot "$T/bare.efi" && has "crypt: passphrase: " \
    && type_line "not it" && has "crypt: wrong passphrase" \
    && type_line "test pass 1" && has "crypt: the saved files are open" && has "brix@" \
    && type_line "cat /home/brix/.secret" && seen "FAKE-SECRET-0123456789" \
    && ! lines | grep -q "not it\|test pass" \
    && ok "a ciphered files' place opens with its passphrase and no other; the keys typed reach no program, and a file put in it on Linux reads" \
    || bad "a ciphered files' place opens with its passphrase and no other; the keys typed reach no program, and a file put in it on Linux reads"
type_line "echo PLAIN\"\"TEXT-77 > /c.txt; dash -c 'sync && echo SY\"\"NC7'"
has "SYNC7" && DISK="$D/cdisk.img" boot "$T/bare.efi" && has "crypt: passphrase: " \
    && type_line "test pass 1" && has "brix@" && type_line "cat /c.txt /home/brix/.secret" \
    && seen "PLAINTEXT-77" && seen "FAKE-SECRET-0123456789" \
    && ! grep -a -q 'PLAINTEXT-77\|FAKE-SECRET' "$D/cdisk.img" \
    && ok "what a program saves there reads back after a restart, and the disk shows none of it in the clear" \
    || bad "what a program saves there reads back after a restart, and the disk shows none of it in the clear"
# with ciphered files in use the hardware files need their passphrase, which only unlock
# may give; the right goes to the command it runs and what that starts, and no further
hw="for f in mem pci port msr boot brick nvme; do dd if=/dev/\$f of=/dev/null bs=4 count=1 2>/dev/null || echo -n \"\$f \"; done"
type_line "dash -c '$hw; echo SH\"\"UT1'"
has "SHUT1"                             # the next line, typed sooner, mixes with this one's
type_line "dash -c 'p=tes; printf %s \"\${p}t pass 1\" > /dev/unlock || echo NOT\"\"GATE; $hw; echo SH\"\"UT2'"
seen "mem pci port msr boot brick nvme SHUT1" && has "NOTGATE" && seen "mem pci port msr boot brick nvme SHUT2" \
    && ok "with ciphered files in use, no program may touch the hardware files, or try a passphrase itself" \
    || bad "with ciphered files in use, no program may touch the hardware files, or try a passphrase itself"
type_line "unlock dash -c 'echo RA\"\"N1'"
has "unlock: passphrase: " && type_line "not it" && has "unlock: wrong passphrase" \
    && type_line "unlock dash -c 'dash -c \"echo PCI \\\$(dd if=/dev/pci bs=4 count=1 status=none | od -An -tx4)\"; unlock echo RA\"\"N2'" \
    && count "unlock: passphrase: " 2 && type_line "test pass 1" \
    && seen_re "PCI [0-9a-f]{4}8086" && seen "RAN2" \
    && type_line "dash -c '$hw; echo SH\"\"UT3'" && seen "mem pci port msr boot brick nvme SHUT3" \
    && ! lines | grep -q "RAN1\|not it\|test pass" \
    && ok "unlock gives them to one command and its children for the passphrase, and to no other; it shows no key" \
    || bad "unlock gives them to one command and its children for the passphrase, and to no other; it shows no key"
printf '\013' >&3               # Ctrl-K gives the test image's quiet brick a made-up backlight
type_line "dash -c 'brightnessctl; brightnessctl s +10%; brightnessctl s 5%-; echo LE\"\"VEL \$(cat /dev/backlight)'"
seen "60%" && seen "70%" && seen "LEVEL 650 1000" \
    && ok "brightnessctl sets the backlight through the brick that drives the screen chip, with nothing unlocked" \
    || bad "brightnessctl sets the backlight through the brick that drives the screen chip, with nothing unlocked"
DISK="$D/cdisk.img" boot "$T/bare.efi"
has "crypt: passphrase: " && printf '\r' >&3
has "crypt: no passphrase, so the saved files stay locked" && has "brix@" \
    && type_line "dash -c 'cat /c.txt; echo LOCK\"\"ED \$?'" && seen "LOCKED 1" \
    && ok "an empty passphrase leaves the place locked, and the programs start without its files" \
    || bad "an empty passphrase leaves the place locked, and the programs start without its files"
type_line "dash -c 'dd if=/dev/pci bs=4 count=1 2>/dev/null || echo NO\"\"PCI'; unlock echo RA\"\"N3"
seen "NOPCI" && has "unlock: passphrase: " && type_line "test pass 1" && has "unlock: the saved files are not open" \
    && ! lines | grep -q "RAN3" \
    && ok "with the place locked, the hardware files stay locked too" \
    || bad "with the place locked, the hardware files stay locked too"
# a machine with no battery the linux brick can read: the battery's files will not open
type_line "cat < /sys/class/power_supply/BAT0/capacity"
has "BAT0/capacity: cannot open" && ok "with no battery to read, the battery's files do not open" \
    || bad "with no battery to read, the battery's files do not open"
# the CPU's heat, as Linux's x86_pkg_temp zone: QEMU's CPU may lack the two counters
# (dd, since cat takes a read that fails for the end of the file)
type_line "dash -c 'cd /sys/class/thermal/thermal_zone0; cat type; dd if=temp status=none || echo NO\"\"HEAT'"
seen "x86_pkg_temp" && { seen "NOHEAT" || seen_re "[0-9]+000"; } && type_line "echo after\"\"heat" && has "afterheat" \
    && ok "the CPU's heat is in Linux's file, or the file says there is none, and the programs run on" \
    || bad "the CPU's heat is in Linux's file, or the file says there is none, and the programs run on"
# Ctrl-V gives the test image's dell brick a controller made of a table, whose charge
# rises 1% at each look; Ctrl-U takes the key out of bare's line
type_line "dash -c 'dd if=/dev/input/event0 bs=24 count=8 status=none | od -An -v -tu2 -w24 | { while read a b c d e f g h t k v w; do [ \$t = 1 ] && echo -n \"KE\"\"Y\$k:\$v \" && s=\$((a + b * 65536)); done; echo; echo EV\"\"T \$s; }' &"
sleep 0.5
printf '\026\025' >&3
sleep 1.5                       # numbers older than a second are asked for anew
type_line "dash -c 'cd /sys/class/power_supply/BAT0; echo BA\"\"T \$(cat capacity status voltage_now current_now ../AC/online)'"
seen "BAT 76 Charging 12000000 1000000 1" && has "dell: the battery can be read" \
    && ok "the battery's files show what the dell brick reads, anew after a second, with one look for five files" \
    || bad "the battery's files show what the dell brick reads, anew after a second, with one look for five files"
# the same made-up controller has two events: the firmware's two brightness keys
has "KEY225:1 KEY225:0 KEY224:1 KEY224:0" \
    && ok "a laptop's two brightness keys, which come through its firmware, reach a program" \
    || bad "a laptop's two brightness keys, which come through its firmware, reach a program"
has "EVT " && n=$(lines | grep -m1 -oE 'EVT [0-9]+' | cut -d' ' -f2) && d=$(($(date +%s) - n)) \
    && [ "${d#-}" -le 30 ] \
    && ok "an input event carries the time since 1970, as on Linux, so frame's X event times come from one clock" \
    || bad "an input event carries the time since 1970, as on Linux, so frame's X event times come from one clock"
# 16 programs work without end; the one that reads the keyboard still gets its key at once
type_line "first"
sleep 2
echo "sendkey shift" >&4
t0=$(date +%s%N)
[ -n "$SKIP" ] || for _ in $(seq 300); do lines | grep -qx "FIRSTGOT" && break; sleep 0.01; done
ms=$((($(date +%s%N) - t0) / 1000000))
[ "$ms" -le 200 ] \
    && ok "with 16 busy programs, the one that reads the keyboard gets a key at once ($ms ms)" \
    || bad "with 16 busy programs, the one that reads the keyboard gets a key at once ($ms ms)"
sleep 1
# Ctrl-F gives the test image's touchpad brick a made-up touchpad and four reports: a
# finger lands, moves, a second one lands with the button down, and both let go (the
# console echoes Ctrl-F and its erasing into the first lines, so those are looked for in part)
type_line "dash -c 'dd if=/dev/input/event0 bs=24 count=33 status=none | od -An -v -td2 -w24 | { l=T\"\"P; while read a b c d e f g h t k v w; do if [ \$t = 0 ]; then echo \"\$l\"; l=T\"\"P; else l=\"\$l \$t:\$k:\$v\"; fi; done; }'"
sleep 0.5
printf '\006\025' >&3
has "touchpad: 0000:0000, 5 fingers in report 3, its mode in report 4" \
    && ok "the touchpad brick reads a precision touchpad's description: five fingers, the report, the mode" \
    || bad "the touchpad brick reads a precision touchpad's description: five fingers, the report, the mode"
# The Dell's firmware gives the I2C controller no address; the brick finds one past every
# 64-bit BAR and bridge window on bus 0 (QEMU's virtio cards have such BARs)
# A setup transfer that fails leaves a line with the controller's state (made up here)
has "touchpad: try 5, why 00001000, raw 00002450, status 00000006, queues 00020000, 12 bytes, clock 80000001" \
    && ok "a failed touchpad transfer is told with the controller's state: why, raw, status, queues, bytes, clock" \
    || bad "a failed touchpad transfer is told with the controller's state: why, raw, status, queues, bytes, clock"
has "touchpad: enable 00000001, enabled 00000000, con 00000065, tar 0000002C, resets 00000007, idle 00000004 then 00000000, pm 00000008" \
    && ok "a failed touchpad transfer also tells whether the controller came on, its settings and its sleep states" \
    || bad "a failed touchpad transfer also tells whether the controller came on, its settings and its sleep states"
has "touchpad: ready after 00000030; right after the bytes: queue 00000002, raw 00000410; 208 05000000, ltr 00000800 00000800" \
    && ok "a failed touchpad transfer tells whether the controller's queue took the bytes" \
    || bad "a failed touchpad transfer tells whether the controller's queue took the bytes"
has "touchpad: reset try 2: answered after 37 ms, and its reports' description did not come (step 7)" \
    && ok "each try of the touchpad's power on and reset says how long the pad took and whether it went well" \
    || bad "each try of the touchpad's power on and reset says how long the pad took and whether it went well"
has "touchpad: the firmware was told the pad runs on I2C, answer 00002081" \
    && ok "the touchpad brick says what Dell's firmware answered when told the pad runs on I2C" \
    || bad "the touchpad brick says what Dell's firmware answered when told the pad runs on I2C"
has "touchpad: a pretend controller took both bytes, the last with STOP" \
    && ok "a touchpad transfer sends its bytes when the controller's queue has room (0.0.252-0.0.260 sent none)" \
    || bad "a touchpad transfer sends its bytes when the controller's queue has room (0.0.252-0.0.260 sent none)"
has "touchpad: 8 reports in a row were no touchpad report; touchpad mode is set again (00010004)" \
    && ok "eight reports in a row that are no touchpad report set touchpad mode again, and that is said" \
    || bad "eight reports in a row that are no touchpad report set touchpad mode again, and that is said"
seen_re "touchpad: a controller with no address would go at [0-9A-F]{9}000" \
    && ok "the touchpad brick finds an address no card on bus 0 uses, for a controller the firmware left without one" \
    || bad "the touchpad brick finds an address no card on bus 0 uses, for a controller the firmware left without one"
has "TP 3:57:0 3:53:1000 3:54:500 1:330:1 1:325:1 3:0:1000 3:1:500" \
    && has "TP 3:53:1010 3:54:505 3:0:1010 3:1:505" \
    && seen "TP 3:53:1020 3:54:510 3:47:1 3:57:1 3:53:2000 3:54:600 1:272:1 1:325:0 1:333:1 3:0:1020 3:1:510" \
    && seen "TP 3:47:0 3:57:-1 3:47:1 3:57:-1 1:272:0 1:330:0 1:333:0" \
    && ok "touchpad reports reach a program as Linux's multitouch events: slots, fingers, button, two-finger tool" \
    || bad "touchpad reports reach a program as Linux's multitouch events: slots, fingers, button, two-finger tool"
# the timer brick reads the clock chip and says CLOCK
type_line "dash -c 'echo NO\"\"W \$(date +%s)'"
seen_re "NOW [0-9]+" && n=$(lines | grep -m1 -oE '^NOW [0-9]+$' | cut -d' ' -f2) && d=$(($(date +%s) - n)) \
    && [ "${d#-}" -le 5 ] \
    && ok "the clock is this machine's, to within 5 s ($d)" || bad "the clock is this machine's, to within 5 s (${d:-none})"
printf '\026' >&3               # and Ctrl-V again breaks it: started again, it has no table
seen_re "brick dell broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && type_line "cat < /sys/class/power_supply/BAT0/capacity" && count "BAT0/capacity: cannot open" 2 \
    && type_line "echo after\"\"dell" && has "afterdell" \
    && ok "a dell brick that breaks starts again and says what it finds, and the programs run on" \
    || bad "a dell brick that breaks starts again and says what it finds, and the programs run on"
# tools/brixsync, on Linux: it brings back a file Brix OS made, and puts one in the place
echo "PUSHED-88" > "$T/cpush"
touch -d @1700000000 "$T/cpush"
printf '%s\n' "$T/cpush => /home/brix/pushed.txt" "$T/cback => /c.txt" > "$T/clist2"
HOME="$T" tools/brixsync --pass-file "$T/cpw" pull "$D/cdisk.img" "$T/clist2" > /dev/null \
    && grep -qx "PLAINTEXT-77" "$T/cback" \
    && HOME="$T" tools/brixsync --pass-file "$T/cpw" push "$D/cdisk.img" "$T/clist2" > /dev/null \
    && DISK="$D/cdisk.img" boot "$T/bare.efi" && has "crypt: passphrase: " \
    && type_line "test pass 1" && has "brix@" \
    && type_line "cat /home/brix/pushed.txt /c.txt /home/brix/.secret" \
    && seen "PUSHED-88" && seen "PLAINTEXT-77" && seen "FAKE-SECRET-0123456789" \
    && type_line "stat -c %Y /home/brix/pushed.txt" && seen "1700000000" \
    && ok "tools/brixsync brings a file Brix OS made back to Linux and puts one in the place with its date; the place's other files stay" \
    || bad "tools/brixsync brings a file Brix OS made back to Linux and puts one in the place with its date; the place's other files stay"
# a list that names one place twice (two folders under one CLAUDE.md) puts the file there once
truncate -s 8200M "$D/tdisk.img"
printf '%s\n' "$T/cpush => /home/brix/twice.txt" "$T/cpush => /home/brix/twice.txt" > "$T/clist4"
tools/mkcrypt --iter 2000 --pass-file "$T/cpw" "$D/tdisk.img" "$T/clist" > /dev/null \
    && HOME="$T" tools/brixsync --pass-file "$T/cpw" push "$D/tdisk.img" "$T/clist4" > /dev/null \
    && [ "$(HOME="$T" tools/brixsync --pass-file "$T/cpw" ls "$D/tdisk.img" | grep -c ' /home/brix/twice.txt$')" = 1 ] \
    && ok "tools/brixsync puts a file in the place once when the list names it twice" \
    || bad "tools/brixsync puts a file in the place once when the list names it twice"
# a place saved before 0.0.341 has the home folder under its old name
echo "$T/cpush => /home/slop/old.txt" > "$T/clist5"
tools/mkcrypt --iter 2000 --pass-file "$T/cpw" "$D/tdisk.img" "$T/clist5" > /dev/null \
    && [ "$(HOME="$T" tools/brixsync --pass-file "$T/cpw" ls "$D/tdisk.img" | grep -c ' /home/brix/old.txt$')" = 1 ] \
    && ok "tools/brixsync reads a file saved under the home's old name as one in /home/brix" \
    || bad "tools/brixsync reads a file saved under the home's old name as one in /home/brix"
rm -f "$D/tdisk.img"
# the guest that still runs on this disk saves now and then, over what Linux puts there
kill $Q 2>/dev/null; { [ -z "$Q" ] || wait $Q; } 2>/dev/null
mkdir -p "$T/cj"
printf 'one\ntwo\nstick\n' > "$T/cj/log.jsonl"
printf 'stick' > "$T/cj/other.txt"
echo "$T/cj => /home/brix/cj" > "$T/clist3"
HOME="$T" tools/brixsync --pass-file "$T/cpw" push "$D/cdisk.img" "$T/clist3" > /dev/null
printf 'one\ntwo\nhere\n' > "$T/cj/log.jsonl"
printf 'here' > "$T/cj/other.txt"
touch -d '+5 seconds' "$T/cj/log.jsonl" "$T/cj/other.txt"
HOME="$T" tools/brixsync --pass-file "$T/cpw" pull "$D/cdisk.img" "$T/clist3" > /dev/null
[ "$(cat "$T/cj/log.jsonl")" = "$(printf 'one\ntwo\nhere\nstick')" ] && [ "$(cat "$T/cj/other.txt")" = here ] \
    && [ "$(cat "$T/cj/other.txt.from-slopos")" = stick ] \
    && HOME="$T" tools/brixsync --pass-file "$T/cpw" push "$D/cdisk.img" "$T/clist3" > /dev/null \
    && [ "$(HOME="$T" tools/brixsync --pass-file "$T/cpw" ls "$D/cdisk.img" | grep -c 'from-slopos')" = 0 ] \
    && ok "tools/brixsync pull joins a log of lines that grew on both sides; another changed file stays, with the stick's copy beside it" \
    || bad "tools/brixsync pull joins a log of lines that grew on both sides; another changed file stays, with the stick's copy beside it"
rm -f "$D/cdisk.img"

part map files
if [ -z "$SKIP" ]; then    # its setup takes minutes, and no other part needs it
# the files' place inside another system's disk: an NVMe disk with three pieces that a
# map on the boot disk names, a mark in the last piece's last 4 KiB, and a guard sector
# on each side of every piece. Brix OS must keep its files in the pieces and write
# nowhere else; with a map whose mark does not match it must leave the disk alone.
truncate -s 10G "$D/nvs.img"
python3 -I test/nvplace.py "$T"
nvguards() {
    for s in 0 1 4095 12288 1999999 2002000 2999999 19783416; do
        dd if="$D/nvs.img" bs=512 skip=$s count=1 status=none
    done | sha256sum
}
g0=$(nvguards)
# QEMU's firmware stalls in four boots of ten on an NVMe disk when nothing else wakes
# QEMU's main loop (here 12 of 30 boots, for over 90 s); a network card of QEMU's own
# network does (12 of 12 boots came up)
NVS="-nic user,model=virtio-net-pci -drive if=none,id=nvs,format=raw,file=$D/nvs.img -device nvme,serial=slop,drive=nvs"
# 384 MiB: in 256 files have room for 4 MB here, and the two copies of /big.txt need more
NET=" " CARDS="$NVS" MAP="$T/good.map" boot "$T/bare.efi" 384
has "nvme: the files' place on that disk is there, and only it is written" && has "brix@" \
    && type_line "dash -c 'seq 600000 > /big.txt; echo kept-small > /small.txt; sync; echo NV\"\"S1 \$(cksum < /big.txt)'" \
    && has "NVS1 3739489296 4088895" && NET=" " CARDS="$NVS" MAP="$T/good.map" boot "$T/bare.efi" 384 && has "brix@" \
    && type_line "dash -c 'echo NV\"\"S2 \$(cksum < /big.txt) \$(cat /small.txt)'" \
    && has "NVS2 3739489296 4088895 kept-small" && [ "$g0" = "$(nvguards)" ] \
    && ok "a map on the boot disk names the files' place on an NVMe disk: files come back, and no sector beside a piece is written" \
    || bad "a map on the boot disk names the files' place on an NVMe disk: files come back, and no sector beside a piece is written"
kill $Q 2>/dev/null
{ [ -z "$Q" ] || wait $Q; } 2>/dev/null
all=$(sha256sum < "$D/nvs.img")
NET=" " CARDS="$NVS" MAP="$T/bad.map" boot "$T/bare.efi"
has "nvme: the files' place is not where the map says, so the disk is left alone" && has "brix@" \
    && type_line "dash -c 'echo lost > /lost.txt; sync; echo NV\"\"S3 \$?'" && has "NVS3 " && sleep 2
kill $Q 2>/dev/null
{ [ -z "$Q" ] || wait $Q; } 2>/dev/null
[ "$all" = "$(sha256sum < "$D/nvs.img")" ] && has "the disk is left alone" \
    && ok "a map whose mark is not on the disk makes the nvme brick leave the whole disk alone" \
    || bad "a map whose mark is not on the disk makes the nvme brick leave the whole disk alone"
rm -f "$D/nvs.img"

# the next image, in the files' place (next.asm): the image on the boot disk starts it once,
# goes back to itself if nobody said it was good, and starts it each time once somebody did.
# /dev/boot is the room for it, and no sector beside a piece is written.
truncate -s 12G "$D/nvs.img"
sleep 1                                 # the build's number is its second
nasm -f bin -dBARE -dTEST -dSWAPMAP="$T/next.sym" brix.asm -o "$T/next.efi"
python3 -I test/nextplace.py "$T" lay "$T/next.efi" "$T/next.sym" > /dev/null
new=$(awk '$2 == "BUILD_STAMP" { print tolower($1) }' "$T/next.sym")
nxguards() {
    for s in 4095 12288 19999999 20002000 2999999 19834568 20099999 22140000; do
        dd if="$D/nvs.img" bs=512 skip=$s count=1 status=none
    done | sha256sum
}
g0=$(nxguards)
nxboot() {      # nxboot TAG: start, say which build runs, stop
    NET=" " CARDS="$NVS" MAP="$T/next.map" boot "$T/bare.efi" 768
    has "brix@" && type_line "dash -c 'read a b < /dev/brick; echo NX\"\"$1 \$a'" && has "NX$1 "
    sleep 1
    lines | grep -q "NX$1 0*$new" && nxr=new || nxr=own     # not echoed: in $( ) the machine's pipes would keep it waiting
}
nxboot A; a=$nxr$(python3 -I test/nextplace.py "$T" state)
nxboot B; b=$nxr$(python3 -I test/nextplace.py "$T" state)
type_line "dash -c 'echo NX\"\"D \$(dd if=/dev/boot bs=512 count=1 | cut -c1-8)'" && has "NXD BRIXNEXT" && d=room || d=none
python3 -I test/nextplace.py "$T" state 3 > /dev/null
nxboot C; c=$nxr$(python3 -I test/nextplace.py "$T" state)
kill $Q 2>/dev/null
{ [ -z "$Q" ] || wait $Q; } 2>/dev/null
[ "$a $b $c $d" = "new2 own2 new3 room" ] && [ "$g0" = "$(nxguards)" ] \
    && ok "a newer image in the files' place gets one try, the boot disk's own comes back after it, and one said to be good stays" \
    || bad "a newer image in the files' place gets one try, the boot disk's own comes back after it, and one said to be good stays ($a $b $c $d)"
rm -f "$D/nvs.img" "$T/next.efi" "$T/slot"

# the same place ciphered: tools/mkcrypt makes it in a file of the place's size, as it
# would in the file on the other system's disk; nvmove.py lays the file into the disk's
# pieces. Brix OS must open it with the passphrase and read the file Linux put there, and
# tools/brixsync must read what Brix OS wrote once the pieces are a file again.
truncate -s 10G "$D/nvs.img"
python3 -I test/nvplace.py "$T"
truncate -s $((8200 * 1048576 + 4096)) "$D/place.img"
echo "FAKE-SECRET-0123456789" > "$T/nsec"
echo "$T/nsec => /home/brix/.secret" > "$T/nlist"
tools/mkcrypt --iter 2000 --pass-file "$T/cpw" "$D/place.img" "$T/nlist" > /dev/null
python3 -I test/nvmove.py "$T" lay
g0=$(nvguards)
# this boot disk has the map under its name from before 0.0.343
NET=" " CARDS="$NVS" MAP="$T/good.map" MAPNAME=slopmap boot "$T/bare.efi" 384
has "crypt: passphrase: " && type_line "test pass 1" && has "crypt: the saved files are open" && has "brix@" \
    && type_line "dash -c 'echo NV\"\"C1 \$(cat /home/brix/.secret); echo from-slop > /nc.txt; sync; echo NV\"\"C2'" \
    && has "NVC1 FAKE-SECRET-0123456789" && has "NVC2" && sleep 2
kill $Q 2>/dev/null
{ [ -z "$Q" ] || wait $Q; } 2>/dev/null
python3 -I test/nvmove.py "$T" gather
echo "$T/nback => /nc.txt" > "$T/nlist2"
HOME="$T" tools/brixsync --pass-file "$T/cpw" pull "$D/place.img" "$T/nlist2" > /dev/null
[ "$(cat "$T/nback" 2>/dev/null)" = from-slop ] && has "NVC1 FAKE-SECRET-0123456789" && [ "$g0" = "$(nvguards)" ] \
    && ok "a ciphered files' place in the mapped pieces opens with the passphrase, and Linux reads what Brix OS wrote there" \
    || bad "a ciphered files' place in the mapped pieces opens with the passphrase, and Linux reads what Brix OS wrote there"
rm -f "$D/nvs.img" "$D/place.img"

fi
part net
# no \files on the boot disk: Brix OS starts with its own files, and /bin/sh is bare. The
# other end of its network card is test/flood.py: it answers DHCP, then sends 20 SYNs to
# port 9 from addresses that never answer, then a SYN and a UDP datagram with a wrong
# checksum and with a right one, and SYNs with a wrong IP header checksum or version.
# It reads the SYNs of 4 connections flood makes.
NOFILES=1 NET="-netdev dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port=$((HP + 3)),remote.type=inet,remote.host=127.0.0.1,remote.port=$((HP + 2)) -device virtio-net-pci,netdev=n0,mac=52:54:00:12:34:56" boot "$T/bare.efi"
has "brix@" && ok "Brix OS starts with no files on its boot disk" \
    || bad "Brix OS starts with no files on its boot disk"
type_line "flood"
seen "flood: listening" && python3 test/flood.py $((HP + 2)) $((HP + 3)) > "$T/flood"
grep -qx "flood: sent 20" "$T/flood" && type_line "go" && has "flood: y" \
    && ok "20 SYNs from forged addresses fill no queue: a real connection still gets in, and accept hands out only it" \
    || bad "20 SYNs from forged addresses fill no queue: a real connection still gets in, and accept hands out only it"
grep -qx "flood: only the SYN with right checksums and IP version got an answer" "$T/flood" && has "flood: yy" \
    && ok "a packet with a wrong TCP, UDP or IP header checksum, or not IPv4, is dropped" \
    || bad "a packet with a wrong TCP, UDP or IP header checksum, or not IPv4, is dropped ($(grep 'SYN, ACK went' "$T/flood"))"
has "flood: yyy" \
    && ok "bytes that arrive before the ones in front of them are kept: nobody has to send them twice" \
    || bad "bytes that arrive before the ones in front of them are kept: nobody has to send them twice"
has "flood: yyyy" \
    && ok "a datagram of 1514 bytes goes whole from this machine to itself, where 1472 was the most" \
    || bad "a datagram of 1514 bytes goes whole from this machine to itself, where 1472 was the most"
grep -qx "flood: our SYN says window scale 5, and 112000 bytes nobody read were taken" "$T/flood" \
    && ok "a connection Brix OS opens scales its window: 112,000 bytes wait unread, where 64 KiB was the most" \
    || bad "a connection Brix OS opens scales its window: 112,000 bytes wait unread, where 64 KiB was the most ($(grep 'our SYN' "$T/flood"))"
grep -qx "flood: past three gaps, the answer names 5600-7000 8400-9800 2800-4200" "$T/flood" \
    && ok "three segments past gaps are all kept, and the answer names the three stretches, the newest first" \
    || bad "an answer names the stretches kept past gaps, so the other end sends only what is missing ($(grep 'three gaps' "$T/flood"))"
grep -qx "flood: with nothing acked, Brix OS sent 14600 bytes" "$T/flood" \
    && ok "a new connection sends ten segments and waits for an answer, where it sent all it had at once" \
    || bad "a new connection sends ten segments and waits for an answer, where it sent all it had at once ($(grep 'nothing acked' "$T/flood"))"
grep -qx "flood: our 4 SYNs start at numbers far apart" "$T/flood" \
    && ok "a connection's first sequence number is random, so nobody off the network can guess it" \
    || bad "a connection's first sequence number is random, so nobody off the network can guess it ($(grep 'our 4' "$T/flood"))"
grep -qx "flood: all of the 20 forged SYNs got a SYN, ACK" "$T/flood" \
    && ok "a burst of 20 SYNs gets 20 answers: the card gives its buffers out back in time" \
    || bad "a burst of 20 SYNs gets 20 answers: the card gives its buffers out back in time ($(grep forged "$T/flood"))"
grep -qx "flood: a full queue: 34 SYN, ACKs and 0 resets" "$T/flood" \
    && ok "a listener keeps 32 connections, and a full queue drops the next ones quietly, as Linux" \
    || bad "a listener keeps 32 connections, and a full queue drops the next ones quietly, as Linux ($(grep 'full queue' "$T/flood"))"
grep -qx "flood: the reset to a stray ACK has 0 in its ack field" "$T/flood" \
    && ok "a reset to a stray ACK tells nothing of another connection's numbers" \
    || bad "a reset to a stray ACK tells nothing of another connection's numbers ($(grep reset "$T/flood"))"

# the other end of the card is test/probe.py: it answers probe's SYN, acks its one byte
# and then says nothing of its own. Brix OS must ask whether it is still there; probe.py
# answers the first two asks and no more: probe's read must end, with ETIMEDOUT as the reason.
NOFILES=1 NET="-netdev dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port=$((HP + 3)),remote.type=inet,remote.host=127.0.0.1,remote.port=$((HP + 2)) -device virtio-net-pci,netdev=n0,mac=52:54:00:12:34:56" boot "$T/bare.efi"
has "brix@" && type_line "probe"
[ -n "$SKIP" ] || python3 test/probe.py $((HP + 2)) $((HP + 3)) > "$T/probe"
grep -qx "probe: 5 asks" "$T/probe" && seen "probe: timed out" \
    && ok "a quiet connection asks whether the other end is there, and ends when three asks get no answer" \
    || bad "a quiet connection asks whether the other end is there, and ends when three asks get no answer ($(cat "$T/probe"))"

part usb desk
# a USB stick and no virtio disk: the files go on the stick's second partition
truncate -s 4200M "$D/stick.img"
python3 -c '
import struct, sys
f = open(sys.argv[1], "r+b")
e = lambda t, s, n: bytes([0, 0, 0, 0, t, 0, 0, 0]) + struct.pack("<II", s, n)
f.seek(446); f.write(e(0xEF, 2048, 131072) + e(0xDA, 133120, 8400000) + bytes(32) + b"\x55\xaa")
f.seek(133120 * 512); f.write(b"SLOPDISK")' "$D/stick.img"
# with a USB stick, KVM's own 8259 sometimes stops passing interrupts on (Brix OS goes deaf
# until a key comes, and that key is lost); QEMU's 8259 never did in 16 boots
STICK="-machine kernel-irqchip=split -drive if=none,id=stick,format=raw,file=$D/stick.img -device qemu-xhci -device usb-storage,drive=stick"
USB="$STICK -device qemu-xhci -device intel-hda -device pcie-root-port,id=rp1,chassis=1 -device e1000e,bus=rp1" boot "$T/bare.efi"
has "brix@"
has " 8086:2668 " && [ "$(lines | grep -cF " 1b36:000d ")" = 1 ] \
    && ok "quiet puts a second xHCI and an HD audio card to sleep, and keeps the stick's xHCI awake" \
    || bad "quiet puts a second xHCI and an HD audio card to sleep, and keeps the stick's xHCI awake"
# a port whose only card sleeps is found and named (QEMU's ports have no power switch to set)
has " 8086:10d3 asleep (D3hot)" && has " 1b36:000c has no power switch" \
    && ok "quiet finds the port above a card it put to sleep" \
    || bad "quiet finds the port above a card it put to sleep"
type_line "pwd > /usb.txt"
type_line "dash -c 'i=0; while [ \$i -lt 3000 ]; do printf \"%01000d\\\\n\" \$i; i=\$((i+1)); done > /big'"
type_line exit
has "[bare has ended]"
sleep 2
# the second time the stick sits behind a USB hub with a keyboard, and a mouse sits behind a
# second hub on that hub
HUB="-machine kernel-irqchip=split -drive if=none,id=stick,format=raw,file=$D/stick.img -device qemu-xhci,id=xhci
 -device usb-hub,bus=xhci.0,port=1 -device usb-kbd,bus=xhci.0,port=1.1 -device usb-storage,bus=xhci.0,port=1.2,drive=stick,id=st
 -device usb-hub,bus=xhci.0,port=1.3 -device usb-mouse,bus=xhci.0,port=1.3.2"
USB="$HUB" boot "$T/bare.efi"
has "brix@"
sleep 1
keys s h o w spc slash u s b dot t x t ret
has "usb: hub" && has "usb: disk" && has "/usb.txt  L1-2/2" \
    && ok "behind a USB hub the stick has the files after a restart, and the hub's keyboard types" \
    || bad "behind a USB hub the stick has the files after a restart, and the hub's keyboard types"
has "timer: the CPU's own timer ticks" \
    && ok "the CPU's own timer ticks, so a PIT whose interrupt never comes stops nothing" \
    || bad "the CPU's own timer ticks, so a PIT whose interrupt never comes stops nothing"
has "usb: mouse" && ok "a mouse behind a hub on that hub is found" || bad "a mouse behind a hub on that hub is found"
printf q >&3
# then a keyboard comes in while Brix OS runs, and QEMU's keys go to it
echo "device_add usb-kbd,bus=xhci.0,port=2,id=k2" >&4
count "usb: keyboard" 2
keys s h o w spc slash b i g ret
has "/big  L1-" && has "/3001" \
    && ok "a 3 MB file, which the stick writes in the background, is whole after a restart" \
    || bad "a 3 MB file, which the stick writes in the background, is whole after a restart"
count "usb: keyboard" 2 && has "/big  L1-" && ok "a keyboard plugged in while Brix OS runs types" \
    || bad "a keyboard plugged in while Brix OS runs types"
printf q >&3
echo "device_add usb-kbd,bus=xhci.0,port=1.4,id=k3" >&4
count "usb: keyboard" 3 && ok "a keyboard plugged into a hub while Brix OS runs is found" \
    || bad "a keyboard plugged into a hub while Brix OS runs is found"
printf '\035' >&3            # the test image's usb brick breaks on Ctrl-]; Ctrl-U
seen_re "brick usb broke: CPU fault 6 at 0xffffffff8[0-9a-f]+, started again" && printf '\025' >&3 \
    && count "usb: keyboard" 6 && seen "linux: the disk is back, so every file is saved to it again" \
    && keys e c h o spc u s b spc b a c k ret && seen "usb back" \
    && type_line "dash -c 'echo USB\"\"MARK > /ub.txt; sync; echo UB\"\"DONE'" && seen "UBDONE" \
    && grep -qa USBMARK "$D/stick.img" \
    && ok "a USB brick that breaks is started again: its keyboards type, and the stick saves files" \
    || bad "a USB brick that breaks is started again: its keyboards type, and the stick saves files"
echo "device_del st" >&4
has "usb: disk gone"
type_line "pwd > /after.txt"
sleep 2
type_line "show /after.txt"
has "usb: disk gone" && has "/after.txt  L1-2/2" && ok "a stick pulled out stops the saves, and programs go on" \
    || bad "a stick pulled out stops the saves, and programs go on"
printf q >&3
sleep 1
before=$(ink "$T/bb.ppm")
printf '\031' >&3            # the test image's base breaks on Ctrl-Y: the last thing this boot does
seen_re "Brix OS: the base broke: CPU fault 0x06 at 0xffffffff8[0-9a-f]+\. Hold the power key to switch off\." \
    && after=$(ink "$T/bb.ppm") && [ "$after" -gt "$before" ] \
    && ok "a base that breaks says so on the screen too, with the fault and where ($before, then $after text pixels)" \
    || bad "a base that breaks says so on the screen too, with the fault and where"

exec 3>&- 4>&-
# a USB controller with no interrupt line of its own, as new laptops have (the image reads
# 255 for its line): the stick is looked at on the timer's tick
USB="$STICK" boot "$T/noline.efi"
has "brix@"
sleep 1
type_line "show /usb.txt"
has "usb: disk" && has "/usb.txt  L1-" \
    && ok "a USB controller with no interrupt line still shows the stick and its files" \
    || bad "a USB controller with no interrupt line still shows the stick and its files"
printf q >&3
type_line exit
has "[bare has ended]"
# and a ciphered stick on such a controller: the passphrase is asked for before bare starts
truncate -s 8200M "$D/cstick.img"
tools/mkcrypt --iter 2000 --pass-file "$T/cpw" "$D/cstick.img" "$T/clist" > /dev/null \
    && USB="${STICK/stick.img/cstick.img}" boot "$T/noline.efi" && has "crypt: passphrase: " \
    && type_line "test pass 1" && has "crypt: the saved files are open" && has "brix@" \
    && type_line "cat /home/brix/.secret" && seen "FAKE-SECRET-0123456789" \
    && ok "a ciphered USB stick on a controller with no interrupt line asks for its passphrase and opens" \
    || bad "a ciphered USB stick on a controller with no interrupt line asks for its passphrase and opens"
part desk
# on the desk the greeter asks for the passphrase, not the console: the right one opens
# the ciphered files and is the login; after a log out it is checked against them
USB="${STICK/stick.img/cstick.img} -device usb-kbd -device usb-mouse" boot "$T/desk.efi" 2048
has "brix-greet: ready" && ! lines | grep -qF "crypt: passphrase: " && sleep 1 && keys n o ret \
    && has "brix-greet: auth REFUSED" && ! lines | grep -qF "tile: fork-exec: " \
    && ok "brix-greet asks for a ciphered stick's passphrase, and a wrong one opens nothing" \
    || bad "brix-greet asks for a ciphered stick's passphrase, and a wrong one opens nothing"
keys t e s t spc p a s s spc 1 ret
has "crypt: the saved files are open" && has "brix-greet: auth ok" \
    && has "frame: first PAGE_FLIP rc=0" && count "tile: fork-exec: " 3 \
    && ok "the right passphrase opens the ciphered files and starts the desk" \
    || bad "the right passphrase opens the ciphered files and starts the desk"
sleep 3; keys meta_l-shift-e
count "brix-greet: ready" 2 && sleep 1 && keys n o ret && count "brix-greet: auth REFUSED" 2 \
    && keys t e s t spc p a s s spc 1 ret && count "brix-greet: auth ok" 2 && count "tile: fork-exec: " 6 \
    && ok "after a log out, the open files' passphrase is the login and no other is" \
    || bad "after a log out, the open files' passphrase is the login and no other is"
# bolt covers the status bar (its clock's block is cc99cc) until the passphrase is right
sleep 3; keys meta_l-caps_lock; sleep 3; keys n o ret; sleep 2
dark=$(ink "$T/f.ppm" cc99cc 22)
keys t e s t spc p a s s spc 1 ret; sleep 2
lit=$(ink "$T/f.ppm" cc99cc 22)
has "tile: fork-exec: /usr/local/bin/bolt" && [ "$dark" = 0 ] && [ "$lit" -gt 1500 ] \
    && ok "bolt locks the screen, and only the open files' passphrase unlocks it ($dark, $lit pixels)" \
    || bad "bolt locks the screen, and only the open files' passphrase unlocks it ($dark, $lit pixels)"
rm -f "$D/cstick.img"
USB="-device qemu-xhci -device usb-kbd -device usb-mouse" boot "$T/desk.efi" 2048
# login KEYS...: type a password at brix-greet
login() { sleep 1; keys "$@" ret; }
has "brix-greet: ready" && ok "the desk starts with brix-greet, its login screen" \
    || bad "the desk starts with brix-greet, its login screen"
has "linux: the login screen's clock is at $(date +%z)" \
    && ok "the login screen's clock runs at the time zone file's offset" \
    || bad "the login screen's clock runs at the time zone file's offset"
login x y z
has "brix-greet: auth REFUSED" && ok "brix-greet refuses a wrong password" || bad "brix-greet refuses a wrong password"
keys b r i x ret
has "brix-greet: auth ok" && ok "brix-greet takes the right password and starts the session" \
    || bad "brix-greet takes the right password and starts the session"
has "frame: first PAGE_FLIP rc=0" && ok "frame, the CHasm display server, takes the screen" \
    || bad "frame, the CHasm display server, takes the screen"
# three starts; frame's own lines may land inside tile's, so only the start of each counts
count "tile: fork-exec: " 3 && ok "tile starts the status bar, astro's live wallpaper and glass" \
    || bad "tile starts the status bar, astro's live wallpaper and glass"
sleep 3
clock=$(ink "$T/f.ppm" cc99cc 22)       # LCARS blocks: a colour for each segment
[ "$clock" -gt 1500 ] && ok "the status bar draws the clock in its block ($clock pixels)" \
    || bad "the status bar draws the clock in its block ($clock pixels)"
moon=$(ink "$T/f.ppm" 9999ff 22)
[ "$moon" -gt 300 ] && ok "the status bar shows the moon ($moon pixels)" \
    || bad "the status bar shows the moon ($moon pixels)"
cpu=$(ink "$T/f.ppm" 99ccff 22)
mem=$(ink "$T/f.ppm" cc6666 22)
[ "$cpu" -gt 600 ] && [ "$mem" -gt 600 ] && ok "the status bar shows CPU and memory ($cpu, $mem pixels)" \
    || bad "the status bar shows CPU and memory ($cpu, $mem pixels)"
red=$(ink "$T/f.ppm" ff0000 130)      # below a tip, if bare shows one
[ "$red" -gt 100 ] && ok "glass shows bare's red prompt ($red red pixels)" \
    || bad "glass shows bare's red prompt ($red red pixels)"
p1=$(spot "$T/p1.ppm" 7f7f7f)       # the grey inside frame's arrow
mouse PS/2
echo "mouse_move 200 100" >&4
sleep 1
p2=$(spot "$T/p2.ppm" 7f7f7f)
read -r x1 y1 <<< "$p1"
read -r x2 y2 <<< "$p2"
# programs/framerc sets the pointer's speed to 130 percent; a step may be lost in rounding
near() { [ $(($1 - $2)) -ge -2 ] && [ $(($1 - $2)) -le 2 ]; }
[ "$p1" != none ] && near $((x2 - x1)) 260 && near $((y2 - y1)) 130 \
    && ok "frame draws the mouse pointer, and it moves with the PS/2 mouse ($p1 -> $p2)" \
    || bad "frame draws the mouse pointer, and it moves with the PS/2 mouse ($p1 -> $p2)"
has "usb: mouse" && mouse "HID Mouse"
echo "mouse_move -100 -50" >&4
sleep 1
p3=$(spot "$T/p3.ppm" 7f7f7f)
read -r x3 y3 <<< "$p3"
[ "$p2" != none ] && near $((x3 - x2)) -130 && near $((y3 - y2)) -65 \
    && ok "the pointer moves with the USB mouse too ($p2 -> $p3)" \
    || bad "the pointer moves with the USB mouse too ($p2 -> $p3)"
# 170 rows: bare may print a tip under the welcome line, and tty's answer is the sixth line
white=$(ink "$T/f.ppm" ffffff 170)
keys p w d ret
sleep 2
white2=$(ink "$T/g.ppm" ffffff 170)
[ "$white2" -gt $((white + 100)) ] && ok "keys from the USB keyboard reach bare in glass ($white -> $white2 white pixels)" \
    || bad "keys from the USB keyboard reach bare in glass ($white -> $white2 white pixels)"
keys t t y                              # fstat on a window's terminal (0.0.92 broke it)
sleep 1
white3=$(ink "$T/t1.ppm" ffffff 170)
keys ret
sleep 2
white4=$(ink "$T/t2.ppm" ffffff 170)
[ "$white4" -gt $((white3 + 100)) ] && ! lines | grep -q ' broke: CPU' \
    && ok "tty in glass names its terminal, /dev/pts/0 ($white3 -> $white4 white pixels)" \
    || bad "tty in glass names its terminal, /dev/pts/0 ($white3 -> $white4 white pixels)"
keys s c r i b e spc slash shift-r shift-e shift-a shift-d shift-m shift-e dot m d ret
sleep 3
md=$(ink "$T/h.ppm" 5fd7ff -30)
[ "$md" -gt 20 ] && ok "scribe in glass fits its status bar to glass's width ($md pixels of ft:md)" \
    || bad "scribe in glass fits its status bar to glass's width ($md pixels of ft:md)"
keys caps_lock shift-semicolon q shift-1 ret      # frame makes Caps Lock the Esc key
sleep 2
keys a s t r o ret
sleep 4
bar=$(ink "$T/j.ppm" 005f87 -30)
[ "$bar" -gt 5000 ] && ok "astro, the Fe2O3 sky planner, draws in glass ($bar pixels of its bar)" \
    || bad "astro, the Fe2O3 sky planner, draws in glass ($bar pixels of its bar)"
keys q
sleep 1
keys t o c k ret
sleep 4
bar=$(ink "$T/k.ppm" 262626 -30)
[ "$bar" -gt 5000 ] && ok "tock, the Fe2O3 calendar, makes its files and draws ($bar pixels of its bar)" \
    || bad "tock, the Fe2O3 calendar, makes its files and draws ($bar pixels of its bar)"
keys q
sleep 1
if [ -n "$GLUON" ]; then
    keys slash b i n slash g l u o n ret
    sleep 8
    keys spc                            # past kastrup's welcome: no mail source yet
    for _ in $(seq 20); do
        lc=$(ink "$T/g1.ppm" ff9900 -778)       # the LCARS arms
        [ "$lc" -gt 50000 ] && break
        sleep 1
    done
    keys shift-q
    sleep 2
    lc2=$(ink "$T/g2.ppm" ff9900 -778)
    [ "$lc" -gt 50000 ] && [ "$lc2" -lt 1000 ] \
        && ok "gluon opens its SQLite store and shows Home as LCARS, and Q ends it ($lc -> $lc2 orange pixels)" \
        || bad "gluon opens its SQLite store and shows Home as LCARS, and Q ends it ($lc -> $lc2 orange pixels)"
fi
keys z e n i t y spc minus minus i n f o ret
gtk=0; [ -n "$SKIP" ] || for _ in $(seq 30); do
    gtk=$(ink "$T/m.ppm" fafafb -30)
    [ "$gtk" -gt 20000 ] && break
    sleep 1
done
[ "$gtk" -gt 20000 ] && ok "zenity, a GTK4 program with 129 libraries, draws its dialog ($gtk pixels)" \
    || bad "zenity, a GTK4 program with 129 libraries, draws its dialog ($gtk pixels)"
keys ret
sleep 2
keys slash u s r slash b i n slash x m e s s a g e spc h i ret
sleep 4
win=$(ink "$T/l.ppm" ffffff 20)
[ "$win" -gt 500 ] && ok "xmessage, a Debian X11 program, opens its window ($win pixels)" \
    || bad "xmessage, a Debian X11 program, opens its window ($win pixels)"
o0=$(ink "$T/n.ppm" ff9900 -778)       # below the status bar
keys esc                                # frame sends Esc as F12, and tile runs launch
sleep 4
o1=$(ink "$T/o.ppm" ff9900 -778)
keys esc                                # launch finds the one that runs and ends it
sleep 3
o2=$(ink "$T/p.ppm" ff9900 -778)
[ "$o1" -gt $((o0 + 20000)) ] && [ "$o2" -lt $((o1 - 20000)) ] \
    && ok "Esc opens launch, the Fe2O3 launcher, and Esc again closes it ($o0 -> $o1 -> $o2 orange pixels)" \
    || bad "Esc opens launch, the Fe2O3 launcher, and Esc again closes it ($o0 -> $o1 -> $o2 orange pixels)"
keys meta_l-2                           # an empty workspace: only the wallpaper
sleep 2
plain=$(ink "$T/q.ppm" 102030 -778)     # frame's plain colour, there without a wallpaper
black=$(ink "$T/q.ppm" 000000 -778)     # glass's, there when the workspace never changed
[ "$plain" -lt 1000 ] && [ "$black" -lt 1000 ] \
    && ok "an empty workspace shows astro's live wallpaper ($plain plain, $black black pixels)" \
    || bad "an empty workspace shows astro's live wallpaper ($plain plain, $black black pixels)"
keys meta_l-shift-e                     # log out
count "brix-greet: ready" 2 && has "[tile-strip has ended]" && has "[astro has ended]" && has "[bare has ended]" \
    && ok "Mod4+Shift+e logs out to brix-greet, and the session's programs end (the bar, astro, bare)" \
    || bad "Mod4+Shift+e logs out to brix-greet, and the session's programs end (the bar, astro, bare)"
login b r i x
count "tile: fork-exec: " 6 && ok "a second login starts the desk again" || bad "a second login starts the desk again"
sleep 3
keys meta_l-shift-e
count "brix-greet: ready" 3
keys esc                                # brix-greet ends, and Brix OS starts a new one
count "brix-greet: starting" 2 && count "brix-greet: ready" 4 \
    && ok "Esc ends brix-greet, and Brix OS starts a new one" || bad "Esc ends brix-greet, and Brix OS starts a new one"
login b r i x                           # 3 sessions and 2 greeters: 10 pictures, in 6 places
count "tile: fork-exec: " 9 && ok "a third login finds room: each ended program gave its pictures back" \
    || bad "a third login finds room: each ended program gave its pictures back"
# a program in front in /tmp: the new window's shell starts there too (test/here.sh)
sleep 3; keys d a s h spc minus c spc apostrophe c d spc slash t m p semicolon s l e e p spc 9 9 apostrophe ret
sleep 2; keys meta_l-shift-ret; sleep 2; keys h e r e ret; sleep 1
here=$(ink "$T/f.ppm" 09c84d)
[ "$here" -gt 50000 ] && ok "Mod4+Shift+Return opens a terminal in the folder of the program in front ($here pixels)" \
    || bad "Mod4+Shift+Return opens a terminal in the folder of the program in front ($here pixels)"
keys meta_l-caps_lock; sleep 3; keys n o ret; sleep 2
dark=$(ink "$T/f.ppm" 09c84d)
keys b r i x ret; sleep 2
lit=$(ink "$T/f.ppm" 09c84d)
[ "$dark" = 0 ] && [ "$lit" = "$here" ] && ok "bolt locks the screen with no ciphered files, and the login's password unlocks it" \
    || bad "bolt locks the screen with no ciphered files, and the login's password unlocks it ($dark, $lit pixels)"
part files
# a FAT stick: `fat` reads a USB stick's FAT32 partition through /dev/stick: long names,
# a folder in a folder, a 3 MB file. The stick is never written.
if command -v mkfs.vfat > /dev/null; then
    kill $Q 2>/dev/null
    { [ -z "$Q" ] || wait $Q; } 2>/dev/null
    mkdir -p "$T/ft/Pictures 2026/deep" && echo hello-fat > "$T/ft/notes.txt" && echo deep > "$T/ft/Pictures 2026/deep/x.TXT" \
        && seq 50000 > "$T/ft/Pictures 2026/A long name with spaces.txt" && head -c 3000000 /dev/urandom > "$T/ft/BIG.BIN" \
        && truncate -s 300M "$D/fat.img" && python3 -I -c '
import struct, sys
f = open(sys.argv[1], "r+b"); f.seek(446)
f.write(bytes([0, 0, 0, 0, 0x0C, 0, 0, 0]) + struct.pack("<II", 2048, 612352) + bytes(48) + b"\x55\xaa")' "$D/fat.img" \
        && mkfs.vfat -F 32 -s 1 --offset 2048 "$D/fat.img" 306176 > /dev/null && python3 -I test/mkfat.py "$D/fat.img" "$T/ft" $((2048 * 512))
    fsum=$(sha256sum < "$D/fat.img")
    USB="-machine kernel-irqchip=split -drive if=none,id=fstick,format=raw,file=$D/fat.img -device qemu-xhci -device usb-storage,drive=fstick" boot "$T/bare.efi"
    has "brix@" && type_line "dash -c 'fat ls | tr -s \" \\n\" \" +\"; echo; fat cat /notes.txt; echo FT1 \$(fat cat /big.bin | cksum); fat get \"/Pictures 2026\" /tmp/p; echo FT2 \$(cksum < \"/tmp/p/A long name with spaces.txt\") \$(cat /tmp/p/deep/x.TXT); echo x > /dev/stick; echo FT3 \$?'"
    has "3000000 BIG.BIN+ 10 notes.txt+ Pictures 2026/+" && seen "hello-fat" && seen "FT1 $(cksum < "$T/ft/BIG.BIN")" \
        && seen "FT2 2937936293 288894 deep" && seen "FT3 1" && sleep 1
    kill $Q 2>/dev/null
    { [ -z "$Q" ] || wait $Q; } 2>/dev/null
    [ "$fsum" = "$(sha256sum < "$D/fat.img")" ] && seen "FT3 1" \
        && ok "fat lists a FAT32 USB stick, reads a 3 MB file byte for byte and copies a folder with long names, and the stick is not written" \
        || bad "fat lists a FAT32 USB stick, reads a 3 MB file byte for byte and copies a folder with long names, and the stick is not written"
    rm -f "$D/fat.img"
else
    echo "SKIP the FAT stick test: no mkfs.vfat"
fi
# FUSE: fuse2fs serves an ext4 disk picture as the folder /mnt. fuse2fs is GPL and not in
# the repo: `apt-get download fuse2fs`, then `dpkg-deb -x` it to ~/.cache/slop-fuse/x
F2=${FUSE2FS:-$HOME/.cache/slop-fuse/x/usr/bin/fuse2fs}
if [ -x "$F2" ] && command -v mkfs.ext4 > /dev/null; then
    mkdir -p "$T/fx/sub" && printf 'hello from ext4\n' > "$T/fx/hello.txt" && printf 'deep\n' > "$T/fx/sub/deep.txt" \
        && head -c 300000 /dev/urandom > "$T/fx/big.bin" && truncate -s 8M "$T/fuse.img" \
        && mkfs.ext4 -q -F -d "$T/fx" "$T/fuse.img"
    { cat files.list test/files.list
      printf '%s\n' "$F2 => /usr/bin/fuse2fs noldd" /usr/lib/x86_64-linux-gnu/lib{ext2fs.so.2,com_err.so.2,fuse3.so.4,blkid.so.1,uuid.so.1} \
          "$T/fuse.img => /fuse.img" "$T/fx/big.bin => /big.ref" /usr/sbin/e2fsck $(command -v sqlite3); } > "$T/fuse.list"
    tools/mkfiles "$T/fuse.list" "$T/fusefiles.asm" && nasm -f bin "$T/fusefiles.asm" -o "$T/fusefiles" \
        && FILES="$T/fusefiles" boot "$T/bare.efi" 400 && has "brix@"
    type_line "dash -c 'mkdir /mnt; fuse2fs -o ro,fakeroot -f -s /fuse.img /mnt > /tmp/f.log 2>&1 & echo \$! > /tmp/fpid; sleep 1; cat /mnt/hello.txt /mnt/sub/deep.txt | tr \"\\n\" +; echo'"
    seen "hello from ext4+deep+" && ok "fuse2fs mounts an ext4 disk picture, and files in it and in a folder of it read right" \
        || bad "fuse2fs mounts an ext4 disk picture, and files in it and in a folder of it read right"
    type_line "dash -c 'cmp /mnt/big.bin /big.ref && echo F1 same; cd /mnt/sub && sed s/^/F2/ ../hello.txt; ls /mnt | tr \"\\n\" +; echo'"
    seen "F1 same" && seen "F2hello from ext4" && has "lost+found/  sub/+" \
        && ok "a 300 KB file from ext4 is the same byte for byte, a path from a folder in it works, and ls lists it" \
        || bad "a 300 KB file from ext4 is the same byte for byte, a path from a folder in it works, and ls lists it"
    type_line "dash -c 'echo x > /mnt/new; echo F3 \$?; mkdir /mnt/d; echo F4 \$?; dd if=/mnt/hello.txt bs=1 skip=6 count=4 status=none | sed s/^/F5/; echo; cp /mnt/hello.txt /tmp/h && sed s/^/F6/ /tmp/h'"
    has "Read-only file system" && seen "F3 2" && seen "F4 1" && seen "F5from" && seen "F6hello from ext4" \
        && ok "a write into the mounted folder is refused, a read from the middle of a file and a copy out work" \
        || bad "a write into the mounted folder is refused, a read from the middle of a file and a copy out work"
    type_line "dash -c 'kill \$(cat /tmp/fpid); sleep 1; cat /mnt/hello.txt; echo F7 \$? \$(wc -l < /tmp/f.log); fuse2fs -o ro,fakeroot -f -s /fuse.img /mnt > /dev/null 2>&1 & echo \$! > /tmp/fpid; sleep 1; sed s/^/F8/ /mnt/sub/deep.txt'"
    seen "F7 1 1" && seen "F8deep" \
        && ok "fuse2fs ends in good order at a signal, the folder is empty again, and a second mount works" \
        || bad "fuse2fs ends in good order at a signal, the folder is empty again, and a second mount works"
    # mounted for writing; Linux's own e2fsck then checks the disk picture, on Brix OS
    type_line "dash -c 'kill \$(cat /tmp/fpid); sleep 1; fuse2fs -o fakeroot -f -s /fuse.img /mnt > /tmp/f.log 2>&1 & echo \$! > /tmp/fpid; sleep 1; echo hi > /mnt/new; echo W1 \$? \$(cat /mnt/new); mkdir /mnt/d; echo a > /mnt/d/a; echo b >> /mnt/d/a; echo W2 \$(cat /mnt/d/a | tr \"\\n\" +); echo longer > /mnt/t; echo s > /mnt/t; echo W3 \$(cat /mnt/t) \$(stat -c %s /mnt/t)'"
    seen "W1 0 hi" && seen "W2 a+b+" && seen "W3 s 2" \
        && ok "a file is made and written in the mounted folder, a second write adds to its end, and a new write cuts it first" \
        || bad "a file is made and written in the mounted folder, a second write adds to its end, and a new write cuts it first"
    type_line "dash -c 'cp /big.ref /mnt/big2; cmp /big.ref /mnt/big2 && echo W4 same; mv /mnt/new /mnt/d/moved; echo W5 \$? \$(ls /mnt/d | tr \"\\n\" +); rmdir /mnt/d; echo W6 \$?; rm /mnt/d/a /mnt/d/moved; rmdir /mnt/d; echo W7 \$? \$(ls /mnt | tr \"\\n\" +); mkdir /mnt/sub; echo W8 \$?'"
    seen "W4 same" && seen "W5 0 a moved+" && seen "W6 1" && seen "W7 0 big.bin big2 hello.txt lost+found/ sub/ t+" && seen "W8 1" \
        && ok "a 300 KB file copied in reads back the same, a file is renamed into a folder, and files and an empty folder are taken away" \
        || bad "a 300 KB file copied in reads back the same, a file is renamed into a folder, and files and an empty folder are taken away"
    if command -v sqlite3 > /dev/null; then     # kastrup's sort of database: SQLite with a write-ahead log
        type_line "dash -c 'sqlite3 /mnt/x.db \"pragma journal_mode=wal; create table t(a); insert into t values(42); insert into t values(58);\" > /dev/null; sqlite3 /mnt/x.db \"insert into t select a+1 from t; select count(*), sum(a) from t; pragma integrity_check;\" | tr \"\\n\" +; echo'"
        seen "4|202+ok+" && ok "SQLite keeps a database with a write-ahead log in the mounted folder, and a second run finds and checks it" \
            || bad "SQLite keeps a database with a write-ahead log in the mounted folder, and a second run finds and checks it"
    fi
    type_line "dash -c 'utime /mnt/t; stat -c \"U1 %Y\" /mnt/t; utime /mnt/t fd; stat -c \"U2 %Y\" /mnt/t; utime /mnt/none; echo own > /tmp/own; mv /tmp/own /mnt/in; echo M1 \$? \$(cat /mnt/in); mv /mnt/in /tmp/back; echo M2 \$? \$(cat /tmp/back) \$(ls /mnt/in 2>&1 | wc -l)'"
    seen "UTIME 00" && seen "U1 1234567890" && seen "U2 1111111111" && seen "UTIME 02" \
        && ok "utimensat sets the times of a file in the mounted folder, by path and by open file" \
        || bad "utimensat sets the times of a file in the mounted folder, by path and by open file"
    seen "M1 0 own" && seen "M2 0 own 1" \
        && ok "mv moves a file into the mounted folder and out again, by copying" \
        || bad "mv moves a file into the mounted folder and out again, by copying"
    type_line "dash -c 'kill \$(cat /tmp/fpid); sleep 1; /usr/sbin/e2fsck -fn /fuse.img > /tmp/e.log 2>&1; echo W9 \$? \$(wc -l < /tmp/f.log); fuse2fs -o ro,fakeroot -f -s /fuse.img /mnt > /dev/null 2>&1 & echo \$! > /tmp/fpid; sleep 1; cmp /big.ref /mnt/big2 && echo W10 same; sed s/^/W11/ /mnt/t'"
    seen "W9 0 1" && seen "W10 same" && seen "W11s" \
        && ok "after the writes Linux's e2fsck finds the ext4 disk picture whole, and a new mount has the files" \
        || bad "after the writes Linux's e2fsck finds the ext4 disk picture whole, and a new mount has the files"
    type_line "dash -c 'kill \$(cat /tmp/fpid); sleep 1; (fuse2fs -o fakeroot -f -s /fuse.img /mnt > /dev/null 2>&1; echo FUSE-ENDED \$?) & sleep 1; echo z > /mnt/z; echo Z \$?; poweroff'"
    seen "Z 0" && seen "FUSE-ENDED 0" \
        && ok "poweroff unmounts the folder first and waits until fuse2fs has ended in good order" \
        || bad "poweroff unmounts the folder first and waits until fuse2fs has ended in good order"
    # the store: an ext4 file system in a file on another system's disk, which both systems
    # use. Here an NVMe disk has it in two pieces that a second map on the boot disk names
    # (test/nvstore.py), with a guard sector on each side of every piece. Brix OS must mount
    # it from /dev/store, write files that Linux's e2fsck finds whole, and write nowhere
    # else; with a map whose mark is not on the disk it must leave the disk alone. The
    # same disk has the files' place (test/nvplace.py), as the laptop's disk has both.
    kill $Q 2>/dev/null
    { [ -z "$Q" ] || wait $Q; } 2>/dev/null
    mkdir -p "$T/sx/sub" && printf 'hello-store\n' > "$T/sx/hello.txt" && printf 'deep\n' > "$T/sx/sub/deep.txt" \
        && truncate -s 16M "$T/store.fs" && mkfs.ext4 -q -F -d "$T/sx" "$T/store.fs" \
        && truncate -s 10G "$D/nvs.img" && python3 -I test/nvplace.py "$T" && mv "$D/nvs.img" "$D/nvst.img" \
        && python3 -I test/nvstore.py make "$T"
    sg0=$(python3 -I test/nvstore.py guards "$T" | sha256sum)
    NVT="-nic user,model=virtio-net-pci -drive if=none,id=nvs,format=raw,file=$D/nvst.img -device nvme,serial=slop,drive=nvs"
    NET=" " CARDS="$NVT" MAP="$T/good.map" STORE="$T/store.map" FILES="$T/fusefiles" boot "$T/bare.efi" 400
    has "nvme: the files' place on that disk is there, and only it is written" \
        && has "nvme: the store on that disk is there, and only it and the files' place are written" && has "brix@" \
        && type_line "dash -c 'mkdir -p /mnt; (fuse2fs -o fakeroot -f -s /dev/store /mnt > /dev/null 2>&1; echo STORE-ENDED \$?) & sleep 2; cat /mnt/hello.txt /mnt/sub/deep.txt | tr \"\\n\" +; echo; echo kept > /keep.txt; sync; echo from-slop > /mnt/new.txt; seq 20000 > /mnt/seq.txt; echo S1 \$(cksum < /mnt/seq.txt); poweroff'" \
        && seen "hello-store+deep+" && seen "S1 3231941463 108894" && seen "STORE-ENDED 0" && sleep 2
    kill $Q 2>/dev/null
    { [ -z "$Q" ] || wait $Q; } 2>/dev/null
    python3 -I test/nvstore.py take "$T"
    e2fsck -fn "$T/store.out" > /dev/null 2>&1 && [ "$(debugfs -R 'cat /new.txt' "$T/store.out" 2>/dev/null)" = from-slop ] \
        && [ "$(debugfs -R 'cat /seq.txt' "$T/store.out" 2>/dev/null | cksum)" = "3231941463 108894" ] \
        && [ "$sg0" = "$(python3 -I test/nvstore.py guards "$T" | sha256sum)" ] && seen "STORE-ENDED 0" \
        && ok "the store on an NVMe disk, beside the files' place, mounts from /dev/store; Linux finds what Brix OS wrote and the file system whole, and no sector beside a piece is written" \
        || bad "the store on an NVMe disk, beside the files' place, mounts from /dev/store; Linux finds what Brix OS wrote and the file system whole, and no sector beside a piece is written"
    sall=$(sha256sum < "$D/nvst.img")
    NET=" " CARDS="$NVT" STORE="$T/storebad.map" FILES="$T/fusefiles" boot "$T/bare.efi" 400
    has "nvme: the store is not where its map says, so it is left alone" && has "brix@" \
        && type_line "dash -c 'echo x > /dev/store; echo S2 \$?; sync'" && seen "S2 1" && sleep 2
    kill $Q 2>/dev/null
    { [ -z "$Q" ] || wait $Q; } 2>/dev/null
    [ "$sall" = "$(sha256sum < "$D/nvst.img")" ] && seen "S2 1" \
        && ok "a store map whose mark is not on the disk gives no /dev/store, and the whole disk is left alone" \
        || bad "a store map whose mark is not on the disk gives no /dev/store, and the whole disk is left alone"
    rm -f "$D/nvst.img"
else
    echo "SKIP the FUSE tests: no fuse2fs in ~/.cache/slop-fuse/x (apt-get download fuse2fs, dpkg-deb -x)"
fi
part swap
if [ -z "$SKIP" ]; then    # its setup takes minutes, and no other part needs it
# bricks swapped in while Brix OS runs, in an image with a swap room for two linux bricks but
# not three (test/swapblobs.py). gap N: wait until /dev/brick says the next brick goes to
# the Nth place of $T/places, and take the bytes free there into $room
gap() {
    local at want
    want=$(cut -d' ' -f"$1" "$T/places")
    for _ in $(seq 20); do
        gapn=$((${gapn:-0} + 1))
        type_line "dash -c 'echo G$gapn \$(cat /dev/brick)'"
        has "G$gapn 0" || return 1      # what was typed has a $ there
        sleep 0.2
        read -r _ _ at room < <(lines | grep -aoE "G$gapn( [0-9a-f]+){3}")
        [ "$at" = "$want" ] && return 0
        sleep 0.5
    done
    return 1
}
# swap_in NAME: write that brick to /dev/brick; the shell must answer after it
swap_in() {
    swapn=$((${swapn:-0} + 1))
    type_line "dd if=/swap/$1 of=/dev/brick bs=256K status=none; dash -c 'echo S$swapn \$?'"
    has "S$swapn 0"
}
SR=0x34000                              # room for two linux bricks (0x18000 each since 0.0.381) and sound-c, not three linux bricks
nasm -f bin -dBARE -dTEST -dSWAP_ROOM=$SR -dSWAPMAP="$T/swap.map" brix.asm -o "$T/swap.efi" \
    && python3 test/swapblobs.py "$T/swap.map" "$T" $SR > "$T/places" \
    && tools/mkfiles "$T/swap.list" "$T/swapfiles.asm" && nasm -f bin "$T/swapfiles.asm" -o "$T/swapfiles" \
    && FILES="$T/swapfiles" boot "$T/swap.efi" && has "brix@" && gap 1 && [ "$room" = "$(printf %016x $((SR)))" ] \
    && swap_in linux-a && has "base: brick linux swapped in" \
    && gap 2 && swap_in linux-b \
    && gap 1 && swap_in linux-a && gap 2 && swap_in linux-b && gap 1 && swap_in linux-a && gap 2 \
    && count "base: brick linux swapped in" 5 \
    && ok "a brick that was swapped out gives its room back: five linux bricks, in a room for two" \
    || bad "a brick that was swapped out gives its room back: five linux bricks, in a room for two"
type_line "sleep 8 &"                   # it falls asleep in linux-a, and wakes there
read -r p1 p2 p3 _ < "$T/places"        # what is left after two linux bricks, and one's size
swap_in linux-b && gap 3 && [ "$room" = "$(printf %016x $((SR - 0x$p3 + 0x$p1)))" ] && swap_in sound-c \
    && has "base: brick sound swapped in" && gap 1 && [ "$room" = "$(printf %016x $((0x$p2 - 0x$p1)))" ] \
    && ok "a linux brick's room stays its own until the last program asleep in it has woken" \
    || bad "a linux brick's room stays its own until the last program asleep in it has woken"
# sound-c has nothing but its entry in the base's table to say that it is there
swap_in linux-a && gap 2 && [ "$room" = "$(printf %016x $((0x$p3 - 0x$p2)))" ] \
    && ok "a swapped-in brick with no pointers of its own keeps its room" \
    || bad "a swapped-in brick with no pointers of its own keeps its room"
# the base itself: each of the broken ones must leave the old one at work, with every
# program still there (the shell's variable), then a whole one takes over, and another
FILES="$T/swapfiles" boot "$T/swap.efi" && has "brix@"
type_line "dash"
sleep 1                                 # what is typed while it starts is lost
type_line "still=here"
# base_in NAME PLACE TEXT N: swap that base in at the place; the base must say TEXT for the
# Nth time, and the shell still know its variable
base_in() {
    gap "$2" && swap_in "$1" || return 1
    for _ in $(seq 50); do
        [ "$(lines | grep -acE "base: the new base $3")" -ge "$4" ] && break
        sleep 0.1
    done
    [ "$(lines | grep -acE "base: the new base $3")" = "$4" ] && sayn=$((${sayn:-0} + 1)) \
        && type_line "echo \"N$sayn \$still\"" && has "N$sayn here"
}
back="at 0x[0-9A-Fa-f]{16}; the old one goes on"
base_in base-loop 1 "broke: CPU fault 06 $back" 1 \
    && ok "a new base that breaks in its loop gives way to the old one" \
    || bad "a new base that breaks in its loop gives way to the old one"
base_in base-hang 1 "hung $back" 1 \
    && ok "a new base that hangs gives way to the old one" \
    || bad "a new base that hangs gives way to the old one"
base_in base-irq 1 "broke: CPU fault 06 $back" 2 && base_in base-fault 1 "broke: CPU fault 06 $back" 3 \
    && base_in base-door 1 "broke: CPU fault 06 $back" 4 \
    && ok "and so does one that breaks in an interrupt, in a fault, or in a door" \
    || bad "and so does one that breaks in an interrupt, in a fault, or in a door"
base_in base-a 1 stays 1 && ok "a new base takes over while Brix OS runs, and stays" \
    || bad "a new base takes over while Brix OS runs, and stays"
base_in base-b 4 stays 2 && base_in base-c 5 stays 3 \
    && base_in base-late 6 "broke: CPU fault 06 $back" 5 \
    && ok "a swapped-in base can be swapped too, and goes on when the next one breaks" \
    || bad "a swapped-in base can be swapped too, and goes on when the next one breaks"
echo "mce 0 1 0xb200000000000000 0x5 0 0" >&4       # the last test: Brix OS stops after it
has "Brix OS: machine check, bank 0x01, status 0xb200000000000000" \
    && ok "a machine check is caught, and Brix OS says which bank and its status" \
    || bad "a machine check is caught, and Brix OS says which bank and its status"
fi
part kvm
# QEMU itself on /dev/kvm: Brix OS boots Brix OS as its guest (test/kvmq.sh) and the guest
# answers a typed command. Only where this Linux has KVM and QEMU's firmware; 2 minutes.
if [ -z "$SKIP" ] && [ -w /dev/kvm ] && [ -z "${ACCEL:-}" ] && [ -f $OVMF/OVMF_CODE_4M.fd ]; then
    kill $Q 2>/dev/null; { [ -z "$Q" ] || wait $Q; } 2>/dev/null     # never two QEMUs at once
    test/kvmq.sh 100 'mkdir -p /var/tmp; cp /usr/share/OVMF/OVMF_VARS_4M.fd /tmp/vars.fd' \
        'qemu-system-x86_64 -accel kvm -machine pc,kernel-irqchip=split -cpu max -m 64 -net none -display none -bios /opt/tiny.bin -device isa-debug-exit,iobase=0x501 -serial stdio -monitor none < /dev/null; true' \
        'sh -c "(sleep 50; echo dirname /guest-answer/x; sleep 3; echo dd if=/dev/msr bs=8 skip=99999 count=1 status=none \|\| echo msr-is-none; sleep 4) | qemu-system-x86_64 -accel kvm -machine pc,kernel-irqchip=split -cpu max -smp 4 -m 296 -net none -display none -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=/tmp/vars.fd -drive if=virtio,format=raw,file=fat:rw:/opt/esp -serial stdio -monitor none >/tmp/q.out 2>/tmp/q.err & sleep 62; kill $!; wait; grep -q 3.other.cores /tmp/q.out && grep -v answer/x /tmp/q.out | grep -q guest-answer && echo the-guest-answered; grep -v echo.msr /tmp/q.out | grep -q msr-is-none && echo the-guest-lacks-it"' \
        > "$T/kq.out" 2>&1
    grep -qx "KVM1T" "$T/kq.out" \
        && ok "a guest's TEST, CMP, AND, OR and other sums on a device's memory come out right" \
        || { bad "a guest's TEST, CMP, AND, OR and other sums on a device's memory come out right"; tail -n 5 "$T/kq.out"; }
    grep -qx "the-guest-answered" "$T/kq.out" \
        && ok "QEMU boots Brix OS as a guest with four cores through /dev/kvm, and the guest runs a typed command" \
        || { bad "QEMU boots Brix OS as a guest with four cores through /dev/kvm, and the guest runs a typed command"; tail -n 5 "$T/kq.out"; }
    grep -qx "the-guest-lacks-it" "$T/kq.out" \
        && ok "a guest's read of a register its CPU lacks is an error in the guest" \
        || { bad "a guest's read of a register its CPU lacks is an error in the guest"; tail -n 5 "$T/kq.out"; }
fi
[ $fails = 0 ] && echo "all passed" || { echo "$fails failed"; tail -c 800 "$T/serial"; }
exit $fails
