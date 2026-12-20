# make: build slopos.efi    make test: check it in QEMU
# make run: try it in this terminal (Ctrl-A X quits)    make window: see its screen
# make bare: the same, running bare (the CHasm shell) in place of the shell
# make desk: the CHasm desktop (frame, tile, glass) in a QEMU window
# make web: the desktop with WebKit's MiniBrowser too (web.list; QEMU gets 3 GiB)
# make gluon: build gluon from a checkout beside this one; the desk takes it from then on
OVMF ?= /usr/share/OVMF
MEM = 256
# a network card, TCP and UDP out through QEMU (NET="-net none" for none)
NET = -nic user,model=virtio-net-pci,ipv6=off
# a sound card, AC97, played through PulseAudio or PipeWire (AUDIO=none for silence)
AUDIO = pa
# a USB keyboard and mouse, which take QEMU's keys and moves from the PS/2 ones (USB= for none)
USB = -device qemu-xhci -device usb-kbd -device usb-mouse
QEMU = qemu-system-x86_64 -accel kvm -accel tcg -cpu max -m $(MEM) $(NET) \
	-audiodev $(AUDIO),id=snd -device AC97,audiodev=snd $(USB) \
	-drive if=pflash,format=raw,readonly=on,file=$(OVMF)/OVMF_CODE_4M.fd \
	-drive if=pflash,format=raw,file=build/vars.fd \
	-drive if=virtio,format=raw,file=fat:rw:$(ESP) \
	-drive if=virtio,format=raw,file=$(DISK)
ESP = build/esp
# the disk that keeps the files programs make: SLOPDISK, then room for 4 GiB;
# make clean leaves it
DISK = disk.img
# an image bigger in memory than slopos.asm's IMG_MAX times 2 MiB restarts the machine
# at boot, so it fails here instead, and make drops it
FITS = s=$$(od -An -tu4 -j144 -N4 $@); m=$$(sed -n 's/^IMG_MAX equ \([0-9]*\).*/\1/p' slopos.asm); \
	[ $$s -le $$((m * 2097152)) ] || { echo "$@ takes $$s bytes, over IMG_MAX"; exit 1; }
.DELETE_ON_ERROR:

slopos.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc
	nasm -f bin slopos.asm -o $@
	@$(FITS)

test:
	test/run.sh

build/esp/EFI/BOOT/BOOTX64.EFI: slopos.efi
	mkdir -p build/esp/EFI/BOOT
	cp slopos.efi $@

build/vars.fd:
	mkdir -p build
	cp $(OVMF)/OVMF_VARS_4M.fd $@

$(DISK):
	printf SLOPDISK > $@
	truncate -s 4098M $@

run: build/esp/EFI/BOOT/BOOTX64.EFI build/vars.fd $(DISK)
	$(QEMU) -nographic

window: build/esp/EFI/BOOT/BOOTX64.EFI build/vars.fd $(DISK)
	$(QEMU) -serial stdio

# the tools in /bin written in Simpler, and ext4 and fat in Rust: rebuild programs/ from userland/
# (needs simpler, and rustc with the musl target)
userland:
	for f in userland/*.smplr; do simpler build $$f -o programs/$$(basename $$f .smplr) || exit 1; done
	rustc --edition 2021 -C opt-level=s -C panic=abort -C strip=symbols -C relocation-model=static \
	    -C target-feature=+crt-static --remap-path-prefix=$$HOME=/build \
	    --target x86_64-unknown-linux-musl userland/ext4.rs -o programs/ext4
	rustc --edition 2021 -C opt-level=s -C panic=abort -C strip=symbols -C relocation-model=static \
	    -C target-feature=+crt-static --remap-path-prefix=$$HOME=/build \
	    --target x86_64-unknown-linux-musl userland/fat.rs -o programs/fat

# Mozilla's roots alone: this machine's bundle may hold roots added for one workplace
build/ca-certificates.crt: $(wildcard /usr/share/ca-certificates/mozilla/*.crt)
	mkdir -p build
	cat /usr/share/ca-certificates/mozilla/*.crt > $@

build/files: files.list tools/mkfiles build/ca-certificates.crt programs/fonts.conf
	mkdir -p build
	tools/mkfiles files.list build/files.asm
	nasm -f bin build/files.asm -o $@

# test/run.sh boots with these: build/files and the files of test/files.list
build/testfiles: files.list test/files.list test/hosts tools/mkfiles build/ca-certificates.crt programs/fonts.conf
	mkdir -p build
	cat files.list test/files.list > build/test.list
	tools/mkfiles build/test.list build/testfiles.asm
	nasm -f bin build/testfiles.asm -o $@

# your own settings for a stick only you use; CLAUDE=1 adds Claude Code and your login,
# SSHD=DIR an OpenSSH server from an unpacked openssh-server .deb, CRYPT=1 keeps your
# login and ssh key for a ciphered stick (tools/mkstick --crypt). SKIP="NAMES" leaves out
# the keys and bar segments in your settings that name one of these programs
homefiles: files.list tools/mkfiles tools/mkhome build/ca-certificates.crt
	tools/mkhome $(if $(CLAUDE),--claude) $(if $(SSHD),--sshd $(SSHD)) $(if $(CRYPT),--crypt) $(if $(PASS),--pass) $(if $(WIFI),--wifi) $(if $(SKIP),--skip "$(SKIP)") $(foreach d,$(DECK),--deck $(d))
	cat files.list build/home.list > build/homeall.list
	tools/mkfiles build/homeall.list build/homefiles.asm
	umask 077; nasm -f bin build/homefiles.asm -o build/homefiles

build/bigmem build/share build/net build/tone build/wall build/churn build/sig build/orphan build/slots build/poll build/excl build/holes build/utime build/alarm build/atcalls build/segv build/edge build/naps build/first build/twin build/modes build/creds build/chld build/ptyname build/aslr build/secc build/lo build/many build/flood build/probe build/unix build/nlink build/herd build/crange build/mremap build/elfs: build/%: test/%.asm
	mkdir -p build
	nasm -f elf64 $< -o $@.o && ld $(LDTEST) $@.o -o $@

build/bigmem: LDTEST = -Ttext-segment=0x200000
build/aslr: LDTEST = -pie --no-dynamic-linker

# the tools in /bin written in asm, where Simpler has no call for the job
ASMTOOLS = build/brightnessctl build/aplay build/mkdir build/kill build/sync build/reboot build/poweroff build/uname build/env build/ping build/clear build/welcome build/yes build/xargs build/df build/dd build/timeout build/mktemp build/realpath build/nohup build/stat build/truncate build/shuf build/stty build/tty build/chmod build/unlock

build/slop-greet: userland/greetfont.inc userland/slop-wall.inc
build/reboot build/poweroff: userland/keeplog.inc
# make test builds these first: the test image takes them as they are on disk
asmtools: $(ASMTOOLS) build/greet-session build/greet-auth build/slop-greet

$(ASMTOOLS) build/greet-session build/greet-auth build/slop-greet: build/%: userland/%.asm
	mkdir -p build
	nasm -f elf64 $< -o $@.o && ld $@.o -o $@

slopos-bare.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc programs/* README.md build/bigmem build/share build/net build/tone build/wall build/churn build/sig build/orphan build/slots build/poll build/excl build/holes build/utime build/alarm build/atcalls build/segv build/edge build/naps build/first build/twin build/modes build/creds build/chld build/ptyname build/aslr build/secc build/lo build/many build/flood build/probe build/unix build/nlink build/herd build/crange build/mremap $(ASMTOOLS)
	nasm -f bin -dBARE slopos.asm -o $@
	@$(FITS)

bare: ESP = build/bare
bare: slopos-bare.efi build/vars.fd build/files $(DISK)
	mkdir -p build/bare/EFI/BOOT
	cp slopos-bare.efi build/bare/EFI/BOOT/BOOTX64.EFI
	cp build/files build/bare/files
	$(QEMU) -nographic

slopos-desk.efi: slopos.asm types.inc bricks.inc bricks/*.asm font.inc programs/* README.md $(ASMTOOLS) build/twin build/greet-session build/greet-auth build/slop-greet $(wildcard build/gluon)
	@mkdir -p build
	nasm -f bin -dDESK $(if $(wildcard build/gluon),-dGLUON) slopos.asm -o $@
	@$(FITS)

desk: ESP = build/desk
desk: MEM = 2048
desk: slopos-desk.efi build/vars.fd build/files $(DISK)
	mkdir -p build/desk/EFI/BOOT
	cp slopos-desk.efi build/desk/EFI/BOOT/BOOTX64.EFI
	cp build/files build/desk/files
	$(QEMU) -serial stdio

# gluon is a static glibc build, so it stays in build/ and never goes in the repo
GLUON_SRC ?= ../gluon
gluon:
	cd $(GLUON_SRC) && CARGO_TARGET_DIR=$(CURDIR)/build/gluon-target \
	    RUSTFLAGS="-C target-feature=+crt-static --remap-path-prefix=$$HOME=/build" \
	    cargo build --release --target x86_64-unknown-linux-gnu
	objcopy --strip-all build/gluon-target/x86_64-unknown-linux-gnu/release/gluon build/gluon

build/webfiles: files.list web.list tools/mkfiles
	mkdir -p build
	cat files.list web.list > build/web.list
	tools/mkfiles build/web.list build/web.asm
	nasm -f bin build/web.asm -o $@

web: ESP = build/web
web: MEM = 3072
web: slopos-desk.efi build/vars.fd build/webfiles $(DISK)
	mkdir -p build/web/EFI/BOOT
	cp slopos-desk.efi build/web/EFI/BOOT/BOOTX64.EFI
	cp build/webfiles build/web/files
	$(QEMU) -serial stdio

# On SlopOS: build the desk image and put it on the stick SlopOS started from, as
# EFI/BOOT/BOOTX64.EFI. The one before stays as EFI/BOOT/PREV.EFI. gluon comes from the
# running system, since build/ stays on Linux.
install:
	@[ -f build/gluon ] || [ ! -f /bin/gluon ] || { mkdir -p build; cp /bin/gluon build/gluon; }
	rm -f slopos-desk.efi   # always fresh: files copied from Linux carry no times
	$(MAKE) -s slopos-desk.efi
	tools/fatput --keep PREV.EFI /dev/boot EFI/BOOT/BOOTX64.EFI slopos-desk.efi
	tools/swap --save-map   # so tools/swap can build bricks for it once it runs

clean:
	rm -rf slopos.efi slopos-bare.efi slopos-desk.efi build

.PHONY: test run window bare desk web clean userland gluon homefiles install asmtools
