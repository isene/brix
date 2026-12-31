#!/bin/bash
# kvmq.sh [SECONDS] COMMAND...: one boot of Brix OS (bare, with VT-x where this Linux
# has KVM) whose files have QEMU in them. Types each COMMAND, waits up to SECONDS (60)
# for the last to end, and prints what the serial port said from the first one on.
# For work on /dev/kvm: the suite's own boots have no QEMU in their files.
set -u
cd "$(dirname "$0")/.."
wait_s=60
case "${1:-}" in [0-9]*) wait_s=$1; shift ;; esac
mkdir -p /tmp/slopw build
T=$(mktemp -d /tmp/slopw/kq.XXXX)
nasm -f bin -dBARE -dTEST brix.asm -o "$T/bare.efi" || exit 1
make -s asmtools build/testfiles > /dev/null || exit 1
nasm -f bin ${LOOPS:+-dLOOPS=$LOOPS} test/kvmq-bios.asm -o build/kvmq-bios.bin || exit 1
cmp -s "$T/bare.efi" build/kvmq-guest.efi || cp "$T/bare.efi" build/kvmq-guest.efi  # the guest: this same build
{
    cat files.list test/files.list
    echo "$(readlink -f "$(command -v qemu-system-x86_64)") => /usr/bin/qemu-system-x86_64"
    for f in /usr/share/OVMF/OVMF_CODE_4M.fd /usr/share/OVMF/OVMF_VARS_4M.fd /usr/share/seabios/*.bin \
             /usr/share/qemu/efi-*.rom /usr/share/qemu/kvmvapic.bin /usr/share/qemu/linuxboot*.bin; do
        [ -f "$f" ] && echo "$(readlink -f "$f") => $f"
    done
    echo "build/kvmq-bios.bin => /opt/tiny.bin"
    echo "build/kvmq-guest.efi => /opt/esp/EFI/BOOT/BOOTX64.EFI"
    echo "build/testfiles => /opt/esp/files"
    [ -f build/kvmq-guest.img ] && echo "build/kvmq-guest.img => /opt/guest.img"
    [ -f build/kvmq-run.sh ] && echo "build/kvmq-run.sh => /opt/run.sh"       # a longer script than one typed line
} > "$T/list"
if ! cmp -s "$T/list" build/kvmq.list || [ ! -s build/kvmqfiles ] \
    || [ build/kvmq-bios.bin -nt build/kvmqfiles ] || [ build/kvmq-guest.efi -nt build/kvmqfiles ] || [ build/testfiles -nt build/kvmqfiles ] \
    || [ build/kvmq-guest.img -nt build/kvmqfiles ] || [ build/kvmq-run.sh -nt build/kvmqfiles ]; then
    cp "$T/list" build/kvmq.list
    tools/mkfiles build/kvmq.list build/kvmqfiles.asm && nasm -f bin build/kvmqfiles.asm -o build/kvmqfiles || exit 1
fi
mkdir -p "$T/esp/EFI/BOOT"
cp "$T/bare.efi" "$T/esp/EFI/BOOT/BOOTX64.EFI"
cp build/kvmqfiles "$T/esp/files"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$T/vars.fd"
mkfifo "$T/s.in" "$T/s.out"
export TMPDIR=$T
qemu-system-x86_64 ${ACCEL:--accel kvm -accel tcg} -cpu max -m "${MEM:-1536}" -net none -display none \
    -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
    -drive if=pflash,format=raw,file="$T/vars.fd" \
    -drive if=virtio,format=raw,file=fat:rw:"$T/esp" \
    -serial pipe:"$T/s" -monitor none 2>/dev/null &
Q=$!
trap 'kill $Q 2>/dev/null; rm -rf "$T"' EXIT
cat "$T/s.out" > "$T/serial" &
exec 3<>"$T/s.in"
lines() { tr -d '\r' < "$T/serial"; }
for _ in $(seq 600); do lines | grep -qF "brix@" && break; sleep 0.1; done
lines | grep -qF "brix@" || { echo "no prompt"; lines | tail -n 20; exit 1; }
from=$(lines | wc -l)
n=0
for c in "$@"; do
    n=$((n + 1))
    printf '%s; echo KQ""END%s\r' "$c" "$n" >&3
    w=20; [ "$n" = "$#" ] && w=$wait_s
    for _ in $(seq $((w * 10))); do lines | grep -qxF "KQEND$n" && break; sleep 0.1; done
done
[ -n "${BOOT:-}" ] && lines | head -n "$from" | cut -c1-"${COLS:-200}" | tail -n "$BOOT"   # BOOT=N: the last N boot lines too
# the shell's own colour codes and title lines are left out
lines | tail -n +"$from" | sed -e 's/\x1b\[[0-9;?]*[a-zA-Z]//g' -e 's/\x1b\][^\x07\\]*[\x07\\]//g' \
    | grep -av '^.\{0,3\}brix@\|^\s*$' | cut -c1-"${COLS:-200}" | tail -n "${TAIL:-60}"
