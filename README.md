# Brix OS - one brick, several bricks, all the Brix

<img src="img/brix.svg" align="left" width="150" height="150">

![Version](https://img.shields.io/badge/version-0.0.380-blue)
![Assembly](https://img.shields.io/badge/language-x86__64%20Assembly-purple)
![License](https://img.shields.io/badge/license-Unlicense-green)
![Platform](https://img.shields.io/badge/platform-UEFI%20x86__64-blue)
![Dependencies](https://img.shields.io/badge/dependencies-none-brightgreen)
![Binary](https://img.shields.io/badge/binary-24KB-orange)
![Design](https://img.shields.io/badge/design-Lego-ff6600)
![Stay Amazing](https://img.shields.io/badge/Stay-Amazing-important)

Brix OS is a tiny operating system in x86-64 assembly, built like Lego: a
base, and bricks that snap onto it. It boots on a UEFI PC, draws text on
the screen, reads the keyboard and the serial port, and runs a small shell.
The whole thing is one 24 KB file. Add the linux brick and it runs CHasm
programs from the same files Linux runs, unchanged: bare, the CHasm shell,
the whole CHasm desktop, with frame (the display server), tile (the
window manager) and glass (the terminal), and Fe2O3 programs written in
Rust: scribe (the editor), pointer (the file manager), tock (the
calendar), astro and the CHasm configurators. Debian's own shell, dash,
runs too, with its shared C library, and so do WebKit's test browser,
gaze, ferry (which keeps folders in step) and the ssh client, put on the
boot disk through `files.list`. OpenSSH's server runs too, when the boot disk brings
it: a key login gets bare on a terminal of its own. When the boot disk
brings `/etc/rc`, `/bin/sh` runs it at boot, so a stick can start sshd.

It started as a question: can Claude Code write a working OS? Its first
name was SlopOS, a joke on the "AI slop" fight; since 0.0.339 it is Brix OS,
after what it is made of. At rest it draws about what Linux draws on the
same laptop ([BATTERY.md](BATTERY.md)).

It is pure NASM assembly: no C, no libc, no linker. NASM writes the UEFI
file header itself.
<br clear="left"/>

![Brix OS in QEMU](img/screenshot.png)

## The design

The whole design fits in eight lines:

1. **One file boots.** `brix.efi` is a UEFI program. UEFI hands over the
   screen and a map of the memory, then Brix OS takes the machine.
2. **One place to live.** One CPU and one address space for the base and
   its bricks, and no memory allocator: every buffer has a fixed size.
   Only the linux brick hands out memory, to the programs it runs.
3. **One message shape.** 32 bytes: a type, a number `n`, and three data
   words. Text rides inside the message, 24 bytes at a time. A disk,
   sound or network request, or a picture to show, lends its memory by
   address instead, until the answer. A frame that comes in is lent until its message has
   passed every brick, so the network card's brick comes last.
4. **One rule, and a manifest.** Three lines at the top of a brick name
   the message types it hears, the types it sends, and the interrupt lines
   it may open. The base hands it only what it hears, and refuses the rest
   and says so. No brick knows another brick exists.
5. **One loop.** Take the oldest message and hand it to each brick in
   turn. When no message waits, the CPU sleeps until an interrupt: by
   `MWAIT` in the deepest C-state it lists, or by `HLT` on a CPU without
   `MWAIT`. An interrupt does nothing but post an `IRQ` message.
6. **A broken brick is unplugged.** If a brick crashes the CPU, or runs
   10 s without a break, the base takes it out, reports it, and the rest
   runs on. A brick marked `RESTART` in `bricks.inc` (all but linux and
   shell) is started again with its memory back to zeros, three times at
   most.
7. **A wall between bricks.** A brick may write only its own memory:
   while it runs, every other brick's memory is read-only. A stray write
   into another brick breaks the brick that made it, which is unplugged
   as in 6, and the other brick never sees it.
   A brick marked `RING3` in `bricks.inc` runs in the CPU's user mode, on
   page tables where only its own code and memory are open. It cannot read
   another brick, use a port or stop interrupts, and it reaches the base
   only through fourteen of the doors, which check what it points at.
   The nvme brick runs this way. It takes its disk as its own card at
   `START` (`pci_own`); the base then writes that card's PCI settings for
   it (`pci_put`) and shows it 16 KiB of that card's registers and no
   other memory (`window`).
8. **Code that cannot change.** After boot the code of the base and of
   every brick is read-only, and so is the data that never changes. A
   stray write into it breaks the brick that made it, as in 6.

Delete a line in `bricks.inc` and that brick is gone; nothing else changes.

[ATLAS.md](ATLAS.md) maps the whole system: its parts, a key press step by
step, how it compares with Linux and BSD, and where each file lives.
[ATLAS.html](https://raw.githack.com/isene/brix/master/ATLAS.html) shows it
as a map to click through, with the plan to split the linux brick.

[COURSE.html](https://raw.githack.com/isene/brix/master/COURSE.html) teaches
Brix OS in 13 lessons, each with links into the Atlas, and ends with the roadmap.
[BATTERY.md](BATTERY.md) tells what Brix OS does to save battery, what each step
gained, and what is still open.

## The bricks

| Brick | What it does |
|-------|--------------|
| serial   | Prints `TEXT` to the first serial port; turns bytes from it into `KEY`s |
| screen   | Draws `TEXT` on the screen in the 8x13 misc-fixed font, scaled to fit about 40 lines; reads terminal codes; shows the pictures `PICTURE` lends it, with the pointer from `POINTER`. Before each draw it wakes a panel that shows its own copy of the picture (self refresh, see quiet). Its first line names Brix OS, its version, the CPU and the memory; the cursor shows once every brick has started |
| keyboard | Turns PS/2 keyboard scan codes into `KEY`s (US layout), and passes each raw code on as `SCAN`; turns the PS/2 mouse's moves into `MOUSE` |
| usb      | Drives the USB chip (xHCI): turns what USB keyboards and mice report into the same `SCAN`, `KEY` and `MOUSE`; answers `DISK` for one USB stick, writing in the background; finds them behind USB 2 hubs too, and when they are plugged in later |
| timer    | Ticks 100 times a second, by the PIT or by the HPET when the PIT stands still, and sends `TICK`; says `SOON` after a wait under 10 ms that a brick asked for; reads the clock chip at START and says `CLOCK` (comes with the linux brick) |
| quiet    | At start, puts the cards no brick drives to sleep (D3hot): a laptop's second GPU, a wifi card the wifi brick does not drive, an NVMe disk. The card that shows the screen stays awake; on Meteor Lake and Arrow Lake its GPU gets RC6, so it rests when idle, and a panel that can keeps a still picture itself (self refresh), so the chip stops sending it and sleeps deeper; with Intel's screen firmware (`/lib/firmware/i915/mtl_dmc.bin`) among the files it loads that too. On one laptop, whose firmware it checks byte for byte, it cuts the NVIDIA card's power (D3cold). It also starts every core but the one Brix OS runs on and puts each in its deepest sleep, so the whole chip can sleep. Started again, as after `tools/swap quiet`, it leaves each card a brick drives as it is and repeats none of its chip setup (comes with the linux brick) |
| dell     | On a Dell laptop, alone talks to the embedded controller: reads the battery when the linux brick asks with `LOOK` and answers `BATTERY`; passes the two brightness keys on, which only the firmware sees; looks at the lid once a second, and turns the backlight off while it is closed. Another make of laptop gets a brick of its own, with the same messages (comes with the linux brick) |
| ish      | Greets Intel's sensor hub (ISH) as Linux's driver does: starts the link and the hub's bus, asks what each of its clients is, and answers that the system is awake. On the Dell XPS 14 the touch row above the keys then follows the room's light. It reads no sensor; once the hub runs it waits on the hub's interrupt, with no timer (comes with the linux brick) |
| gpu      | Intel's graphics chip in the Dell XPS 14 (Arrow Lake). The driver's first step inside Brix OS: a write to `/dev/gpu` makes the render engine run a ring and a batch from the brick's own memory, and the log says how it went. Since 0.0.289 it also runs a program's own batch: the program makes objects, an address space of its own for the chip, a queue and a sync object through the calls Mesa makes on `/dev/dri/renderD128` (the linux brick builds the page tables), and `gputest` shows it. Since 0.0.293 a queue may name the copy engine too (`gputest copy`). The brick looks for the batch's end for a moment (some 0.2 ms), then every ms while one runs. At rest it touches nothing and the chip sleeps. |
| vmx      | The CPU's own way to run a guest machine (Intel VT-x). It runs the guest of `/dev/kvm` for the linux brick: with QEMU on top, Brix OS boots as a guest of Brix OS. The guest's local APIC is kept by the CPU's own APIC virtualization. A guest has up to four CPUs, which take turns on one core. Asleep, with VT-x off, until a guest runs or `/dev/vmx` is written. Then it switches VT-x on and runs a small guest once in four pages of its own, given through a second set of page tables (EPT). The guest starts as a PC does, leaves a mark in its memory and reads an address outside it; the CPU stops that read. Then VT-x goes off and the log says how it went |
| touchpad | Reads a laptop's touchpad on Intel's I2C bus as a precision touchpad with up to five fingers: finds it in the firmware's tables, starts the I2C controller, switches the pad to touchpad mode, and sends each report as `MOUSE` (bit 31 set). A report rings line 14 through the GPIO pins; the controller sleeps after a second with no report |
| wifi     | Drives Intel's BE201 wifi card. It sleeps (D3hot) until the linux brick has read the files and sends `NETS`. Then it starts the card's firmware (`/lib/firmware/iwlwifi-bz-b0-fm-c0-c101.ucode` from linux-firmware, among the files), sets it up, prints the card's address, scans every channel once and names each network it hears, with its channel and signal. `/etc/wifi` names the networks to join, a line `name=...` each, with a line `password=...` after it for one with WPA2; it joins the best one in reach (2.4 GHz first, then the strongest). It does WPA2's four key messages (SHA-1, PBKDF2 and AES key unwrap in `bricks/wpa.asm`) and gives the card the keys; of the passwords only that network's PMK stays in memory. Then it is a network card to the tcpip brick, as the net brick is: `SENT` with its address, `FRAME` for each frame in, and it sends what `WIRE` lends it. The card ciphers (CCMP); the brick checks the packet numbers of frames in and drops one played back. Frames go out at 24 Mbps. After an error, or when the network sends it away, the card sleeps until the next boot (comes with the linux brick) |
| disk     | Drives QEMU's virtio disks: says each one is there with `DRIVE`, reads or writes on `DISK`, answers `DONE` (comes with the linux brick) |
| nvme     | Reads the laptop's own NVMe disk, as `/dev/nvme`: wakes it on the first read, answers `DISK` with `DONE`. It writes only inside a files' place that a map on the boot disk names (`tools/mkplace`), and says that place is there with `DRIVE` |
| sound    | Drives QEMU's AC97 card: plays the samples `SOUND` lends it, and gives them back with `ROOM` once played (comes with the linux brick) |
| cavs     | Drives the sound chip of Intel's Arrow Lake laptops (8086:7728) and four Cirrus CS35L56 amplifiers on its SoundWire wires. At boot it starts the chip's firmware (`/lib/firmware/intel/sof-ipc4/arl/sof-arl.ri`) and gives the amplifiers theirs (`/lib/firmware/brix/amps`, made by `tools/ampfile`), says so with `ROOM`, and lets the chip sleep. A `SOUND` wakes it; 2 s after the last sample it sleeps again (comes with the linux brick) |
| crypt    | Opens a ciphered files' place (AES-256-XTS) with the passphrase typed on the console or at the login screen, then ciphers what the linux brick saves and deciphers what it reads, between `VAULT` and `DISK` (comes with the linux brick) |
| shell    | Gathers `KEY`s into a line and runs it: `help bricks mem echo clear reboot off` |
| linux    | Runs Linux programs in user mode (ring 3), walled off from the base and the bricks, answering their system calls: bare (`make bare`) or the CHasm desktop (`make desk`) |
| tcpip    | The network itself: TCP, UDP and ping over IPv4, with ARP and DHCP. The linux brick has the sockets and their rings of bytes, this one the connections; `LINK` goes between them. If a bad packet breaks it, the open connections end and nothing else does: it is started again, gets an address, and programs that wait on a port go on waiting (comes with the linux brick) |
| net      | Drives QEMU's virtio network card: sends `FRAME` for each frame that comes in, sends the ones `WIRE` lends it, and gives them back with `SENT` (comes with the linux brick, after the tcpip brick) |

## The message types

| Type | Meaning |
|------|---------|
| `START` | Sent once, at boot |
| `KEY`   | `n` is a typed character |
| `TEXT`  | `n` bytes (1 to 24) of text, in the data words |
| `CLEAR` | Wipe the screen |
| `IRQ`   | Hardware interrupt line `n` fired |
| `FAULT` | A brick broke and was unplugged: `n` is the CPU fault (256: it hung), then the brick, the address, and 1 if it was started again |
| `RESUME` | The linux brick runs its program a bit further (it sends this to itself) |
| `SIZE`  | How much text the screen fits: `n` columns, the first data word rows |
| `TICK`  | The timer ticked: the first data word is milliseconds since boot |
| `SOON`  | A wait under 10 ms that a brick asked the timer for is over, and no `TICK` is due |
| `SCAN`  | `n` is a raw scan code (PS/2 set 1), from the PS/2 or a USB keyboard, or a Dell's brightness keys |
| `PICTURE` | Show a picture in place of the text: `n` is the bytes per row, the data words where it is and its width and height (lent until the next `PICTURE`) |
| `MOUSE` | A mouse moved: `n` is the buttons held, the data words the steps right, down and up on the wheel |
| `DISK`  | Read or write a disk: `n` is the disk times 2, plus 1 to write; the data words the first sector, the memory (lent until `DONE`) and the bytes |
| `DONE`  | A disk did what `DISK` asked: `n` is 0 if it went well, the first data word which disk |
| `DRIVE` | A disk is there: `n` is which, the first data word its sectors, the third the brick it is on |
| `SOUND` | Play samples (16-bit stereo, 48 kHz): `n` is the bytes, the first data word where they are (lent until `ROOM`) |
| `ROOM`  | The sound card played `n` of the lent buffers; at start, it is there and takes `n` at once |
| `FRAME` | A network frame came in: `n` is the bytes, the first data word where it is (lent until the message has passed every brick) |
| `WIRE`  | Send a network frame: `n` is the bytes, the first data word where it is (lent until `SENT`). With `n` 0 it asks the card's brick to say `SENT` again |
| `SENT`  | The network card sent `n` of the lent frames; at start, it is there, takes `n` at once, and the first data word is its MAC address |
| `GPU`   | The linux brick asks the gpu brick to try the chip (`/dev/gpu` was written), to run a program's batch, or to ask the chip for a speed |
| `GPUDONE` | The gpu brick's answer: the batch ran, did not run, or the engine stood still |
| `GUEST` | The linux brick asks the vmx brick to run a guest once (`/dev/vmx` was written) |
| `LINK`  | Between the linux brick, which has the sockets, and the tcpip brick, which has the connections: `n` says what changed, the first data word which one |
| `POINTER` | Draw the mouse pointer on the picture: `n` is its bytes per row, the data words where it is (0 for none), where it goes, and its size |
| `VAULT` | The linux brick asks the crypt brick, for a ciphered files' place: `n` is the disk times 4, plus 0 to read, 1 to write or 2 to open it; the data words are as `DISK`'s |
| `VDONE` | The crypt brick did what `VAULT` asked: `n` is 0 if it went well, the first data word the disk |
| `NETS` | The linux brick has read the files: `n` is the bytes of `/etc/wifi` (0 if there is none), the first data word where they are. The wifi brick starts its card then. With the second data word 1, wifi is switched off: the card leaves its network and sleeps |
| `BATTERY` | The laptop's battery, from the dell brick, at START and after each `LOOK`: `n` is 1, plus 2 with a charger in, 4 if it loses charge, 8 if it gains; the first data word holds mAh now, mAh when full, mA and mV, the third the brick |
| `LOOK` | The linux brick asks the laptop's brick to read the battery |
| `VOLUME` | How loud the sound card plays: the first data word is 0 (silent) to 0x7FFFFFFF (the samples as they are). It follows the `ROOM` a sound card starts with, and a write to `/dev/volume` |
| `LIGHT` | The screen's backlight: `n` 0 sets it to the first data word, in the chip's own steps. The quiet brick answers with `n` 1, the level now and the full level, as it does at start |
| `CLOCK` | The timer brick read the clock chip at its START: the first data word is the seconds since 1970 |

New types go in `types.inc`.

## Write a brick

A brick is one file in `bricks/` with one label, its name, and a manifest
above it. The base calls it with `rdi` pointing at a message it hears.
This one answers the key `h`:

```nasm
; hello: says hi when someone types h
hello_hears equ bit(KEY)
hello_sends equ bit(TEXT)
hello_lines equ 0
hello:  cmp dword [rdi], KEY
        jne .ret
        cmp dword [rdi + 4], 'h'
        jne .ret
        lea rsi, [.hi]
        mov edx, 4
        jmp print
.ret:   ret
.hi:    db "hi!", 10
```

Add `BRICK hello` to `bricks.inc` and run `make`. A brick keeps `rbx`,
`rbp` and `r12` to `r15` as it found them. The base offers:

- `send`: post a message (`edi` type, `esi` n, `rdx`, `rcx`, `r8` data);
  `eax` is 0, or -1 when the manifest does not name the type, or the
  queue (4,096 messages) was full and the message is lost.
- `print`: send `rdx` bytes from `rsi` as `TEXT`.
- `irq_on`: let hardware interrupt line `edi` through, if the manifest
  names it.
- `power`: reboot (`edi` 0) or switch off (`edi` 2).
- What UEFI told it: `fb_base`, `fb_w`, `fb_h`, `fb_pitch` for the screen,
  `mm_buf`, `mm_size`, `mm_dsize` for the memory map, `acpi_rsdp` for
  where ACPI's tables are.

## Build and run

```sh
make            # needs nasm; makes brix.efi
make test       # boots it in QEMU and types at it; needs qemu-system-x86_64 and OVMF
make run        # try it in this terminal, over the serial port (Ctrl-A X quits)
make window     # the same in a QEMU window, to see the screen
make bare       # run bare, the CHasm shell, in place of the shell
make desk       # the CHasm desktop in a QEMU window (QEMU gets 2 GiB)
```

On Debian and Ubuntu, `apt install nasm qemu-system-x86 ovmf` gives all
three.

## Running bare

![bare on Brix OS](img/bare.png)

[bare](https://github.com/isene/bare) is the CHasm shell, a Linux program
in assembly. `make bare` builds Brix OS with the linux brick in place of the
shell, and the brick carries a copy of bare (`programs/bare`), byte for byte
the file Linux runs.

The brick loads bare at its usual address (`0x400000`) and starts it.
When bare makes a system call, the CPU jumps into the brick, which
answers 136 of them: keys for `read`, `TEXT` for `write`, a terminal for
`ioctl`, and files for `open`, `stat` and `getdents64`. bare runs until it
waits for a key; then the loop goes on with other messages. A program that
runs through a whole timer tick (10 ms) waits its turn too, so a thread
that spins on a lock lets the thread holding it run. The brick then looks at
its queue before the next program runs, and lets the program that reads the
keyboard and pointer (frame) run first when a key or a move came. So the
pointer keeps moving while a browser works with twenty threads.

The files are built in: `/bin/bare`, `/bin/show`, the Fe2O3 programs and
`/README.md`, plus the desktop's programs, settings and font with `make desk`.
Programs can make, change, rename and delete files too. Those live in
memory, which they get 2 MiB at a time as they grow, up to 4 GiB. Files
never take the last 32 MiB: a write gets ENOSPC there, so programs can
still start, and a deleted file gives its memory back. About a
second after a change they are on the disk `disk.img` (on a real PC, the
stick's second partition), while programs run on, so they are back at the next start. A built-in file that was changed stays changed,
and one that was deleted or renamed stays gone. Files
under `/tmp` go at each start. A file made while Brix OS runs keeps its
mode (`umask`, `chmod`), so ssh-keygen's private key is only its
owner's; there is one user, `brix`, in `/etc/passwd`. A program can
give root up (`setuid`) and shut itself in a folder (`chroot`), as sshd
does before it reads from the network. Programs land at random addresses
at each start (ASLR), as on Linux, and sshd's part that reads from the
network before a login runs in its seccomp sandbox. Programs reach each
other by 127.0.0.1, with or without a network card. Type `show README.md` and
[show](https://github.com/isene/show), the CHasm pager, pages through this
file; `q` brings bare back.

The everyday tools are there too: `ls`, `cat`, `echo`, `head`, `tail`,
`wc`, `grep`, `sort`, `uniq`, `cut`, `tr`, `tee`, `seq`, `find`, `which`,
`basename`, `dirname`, `cp`, `mv`, `rm`, `rmdir`, `touch`, `ps`, `top`,
`dmesg`, `free`, `uptime`, `date`, `sleep`, `diff`, `cmp`, `du`, `nl`, `rev`,
`tac`, `xxd`, `sha256sum`, `md5sum`, `pgrep`, `pkill`, `sed`, `awk`, `tar`, `base64`, `paste`, `fold`, `comm`,
`expand`, `cal`, `nproc`, `whoami`, `id`,
`printenv`, `factor`, `strings`, `split`, `lspci`, `expr`, `od`, `cksum`,
`sha1sum`, `true` and `false`. They are written in
[Simpler](https://github.com/isene/simpler) (`userland/`) and use the
glibc that `\files` brings along; `make userland` builds them again.
`mkdir`, `kill`, `env`, `ping`, `uname` (and `hostname`), `xargs`, `yes`, `dd`, `timeout`, `mktemp`, `realpath`
(and `readlink`), `nohup` (and `nice` and `setsid`), `stat`,
`truncate`, `shuf`, `stty`, `tty`, `chmod`,
`clear`, `welcome`, `df`, `sync`, `reboot` and `poweroff` are small asm programs, since
Simpler has no call for their jobs. `ps` reads `/proc/ps`, a line per
program with the memory and the CPU time it uses; `top` reads it twice,
a second apart, and lists the busiest programs first. `sync` waits until the disk has every
file that changed; `reboot` and `poweroff` do the same first, so a file
written a moment before is not lost. They also keep the log of that run in
`/var/log/last.log`, so what went wrong before a restart can be read after it.
`brightnessctl s 60%` sets the screen's backlight on a laptop with an Intel screen
chip of Meteor Lake or Arrow Lake (`s +10%` brighter, `s 10%-` darker, no word: says the level). The brightness keys of a Dell laptop
work too. A closed lid
makes the screen dark within a second, and opening it lights it as fast; Brix OS never suspends. `df` tells how much room is left
for files: they live in memory, 4 GiB at most, and leave 32 MiB for
programs to start. `ping 9.9.9.9` asks a machine four times whether it
answers (`-c 2` for two times); it takes an address in numbers. Brix OS
itself answers no ping from the network. `poweroff` and `reboot` use
the ports ACPI's tables name, and UEFI's own call only if that fails.
`watts` tells where the power goes: what the CPU chip drew over 5
seconds (its cores and its graphics apart), and how much of that time
the chip and this core slept, by depth. It is a dash script that reads
`/proc/power`, the CPU's own counters. The battery's number in the bar
is the whole laptop; the gap between the two is the screen and the
cards. `cat /proc/interrupts` shows how often each interrupt line
has fired since boot and which brick owns it, so one read at rest
names what wakes the CPU.
The timer's period grows from 10 ms to 100 ms while nothing is due,
so an idle machine is woken about 10 times a second; `echo 10 >
/dev/tick` keeps the period fixed, and `echo 100 > /dev/tick` lets it
grow again.

`echo on > /dev/probe` makes the base time each message it hands a brick.
`cat /dev/probe` then shows, per brick and per message type, how many came
and how long each took; `echo off > /dev/probe` stops the timing and keeps
the counts. Off, which is how Brix OS starts, it costs one compare a message.

`echo 1 > /dev/cores` lets the other cores run programs: one the timer cut
off, while another waits for a turn, goes on there. Those cores run program
code only; a system call or a fault sends the program back to the first
core. A core joins only when a program is cut off with all that joined busy,
up to 15 of them. `echo 2 > /dev/cores` is a trial: the same, and on a chip
with big and small cores a program that has only worked for 200 ms, with no
system call, moves to a small one. `cat /dev/cores` shows the 0, 1 or 2, how many cores joined,
how many times a program went to one, and how many of those went to a core
of the other sort than the first. `echo 0 > /dev/cores` brings all back.

`/proc/N/task/N/children` lists the pids of the programs N started, as on
Linux. deck reads it, so that an idle Claude Code with a job in the
background is left awake until the job ends.

`cat /proc/calls` lists every thread: its pid, its program's pid, R, S or Z,
the number of the system call it made last, that call's first argument, the
ms until its sleep ends by itself (0 for no end), and its name. It shows
where a program is stuck.

The volume keys work as on Linux: `wpctl set-volume x 10%+` (or `40%`, `10%-`),
`wpctl set-mute x toggle` and `wpctl get-volume x` are PipeWire's words for them.
`cat /dev/volume` gives the percent, with `[off]` when muted, and `echo 40 >
/dev/volume` sets it. Every boot starts at 30.

Seven files reach the hardware itself: `/dev/mem`, `/dev/msr`, `/dev/port`,
`/dev/pci`, `/dev/boot`, `/dev/brick` and `/dev/nvme`. With ciphered files in use
they are locked, since each of them can take over the machine. `unlock COMMAND`
asks for the passphrase and runs a command that may use them, as may all that it
starts: `unlock make install`, `unlock tools/swap quiet`. `unlock` alone gives such a
shell. Without ciphered files there is no passphrase, and nothing is locked. The lock
does not protect against a script that was changed before you run it unlocked.

`cat /dev/tick` gives the longest period, the one running now, and
how often the timer has woken the CPU.
`wifi` tells which network the machine is on and lists those the last
scan heard. `wifi NAME PASSWORD` saves that network first in
`/etc/wifi` and joins it at once; `wifi NAME` alone keeps the password
the file has for it. Of the networks in reach Brix OS
joins the one the file names first, however weak; `wifi again` joins anew after you
changed the file by hand. `wifi off` leaves the network, and the card sleeps until
`wifi again` or a join. `/dev/wifi` gives the network's name and, on a second line,
its signal in dBm; it is empty while the machine is on no network, and an empty line
and `off` while wifi is switched off. The bar's net
segment (chasm-bits `net`, as `bits-net`) reads it, and asks `curl` for the outside
address and the speed once each time the network changes.
[roam](https://github.com/isene/roam) does the same in a list: the
networks the last scan heard, Enter to join one (it asks for a
password the first time), `f` to forget one, `r` to scan anew when on
no network, `d` or `w` to switch wifi off and `w` to switch it on. It is roam built with
`--no-default-features`, which reads these files where Linux's build
asks NetworkManager.

[ferry](https://github.com/isene/ferry) keeps folders the same on several machines. Each
machine talks only to one relay, named in `~/.ferry/config`, and the files are ciphered
before they leave. `/bin/ferry` is its static build.

![show on Brix OS](img/show.png)

Each program gets its own 64 GiB of addresses. A 2 MiB piece of memory
comes the first time the program touches that part, so a program may set
aside more room than the machine has; WebKit sets aside 8 GiB as it
starts. `munmap` gives whole pieces back, `fork` copies the pieces a
program has, `execve` replaces them, and when a program waits (for a
key, a byte from another program, a child) the next one runs.

No program may have more than half of the memory. One that asks for
more is ended, the way Linux ends a program when memory runs out, so a
program that eats memory never leaves frame or the others with none.

## Running the CHasm desktop

![The CHasm desktop on Brix OS](img/desktop.png)

![The login screen](img/login.png)

`make desk` boots to brix-greet, the login screen: a night sky over a
valley of toy bricks. Type the password `brix` and press Enter.
brix-greet then starts greet-session,
which starts frame, the CHasm X11 display server, and tile, the window
manager. tile starts its
status bar, astro and glass, the terminal, and glass starts bare. All of
them are the files Linux runs. astro draws frame's wallpaper each hour:
the sky over you, the Moon in its phase and, with a network, the
forecast. Mod4+2 shows it on an empty workspace.

The brick plays the parts of Linux they use:

- a screen, `/dev/dri/card0`: frame draws a picture in memory and asks
  to show it, and the brick copies it to the real screen. A program's
  pictures are freed when it ends;
- a keyboard and mouse, `/dev/input/event0`, fed by the PS/2 and USB
  keyboards and mice, and the mouse pointer, which the brick draws over frame's
  picture as a graphics card would;
- Unix sockets, so tile and glass talk X11 to frame;
- terminals (`/dev/ptmx`), so glass can run bare, and line mode, where
  a typed line waits for Enter and Backspace takes back a byte;
- pipes, `poll`, the clock, and word when a child program ends;
- signals with handlers (`sigaction`, `kill`): astro signals frame when
  a new wallpaper is ready, and frame reads it. A handler may run on a
  stack of its own (`sigaltstack`). A CPU fault in a program (a bad
  address, a division by zero) reaches its handler as `SIGSEGV`,
  `SIGFPE` or `SIGILL`, which Go makes a panic; with no handler the
  program ends and the console says where, as "linux: NAME broke: CPU
  fault 14 at 0x18 ip 0x…";
- `epoll` sets of up to 128 fds, with `EPOLLET`, which says each
  change once, so Go's network code sleeps until something changes
  (a read makes what comes next news again, as crossterm needs);
- `/etc/ssl/certs/ca-certificates.crt`, Mozilla's roots for TLS, made
  at build time from the building machine's copy of them;
- groups of programs (`setpgid`, `setsid`) and `kill` of a whole group,
  so a log-out ends every program of the session; a closed glass sends
  `SIGHUP` to its bare, which saves its history and ends;
- `/proc/stat`, `/proc/meminfo`, `/proc/loadavg` and `/proc/uptime`,
  written afresh at each read, for the status bar's CPU and memory
  segments (`bits-cpu` and `bits-mem` from chasm-bits);
- on a Dell laptop, the battery's files in `/sys/class/power_supply`
  (charge, status, current, voltage, charger), read from the laptop's
  embedded controller, for the bar's battery segment (`bits-battery`);
- `/sys/class/thermal/thermal_zone0/temp`, the CPU's heat from its own
  counters, as Linux's `x86_pkg_temp` gives it, for the cpu segment;
- `/proc/log`, the last 4 KiB of what the base and the bricks printed,
  but not what programs printed (`dmesg` shows it);
- `/proc/pci`, a line per card on the PCI bus, which `lspci` names;
- `/proc/bricks`, a line per brick with why the base unplugged it, if
  it did; the base says so on the console too, as "brick disk broke: CPU
  fault 6 at 0x…", even when the brick that broke is linux;
- shared memory (`memfd_create`), counts to wait on (`eventfd`), timers
  (`timerfd`), sockets that keep each message apart, and open files sent
  through a socket, which WebKit's helper programs use;
- TCP and UDP, through a virtio network card: Brix OS asks the
  network for its address, gateway and name server (DHCP) and asks
  again to keep them when half the lease is gone; in QEMU that gives
  10.0.2.15. `/etc/resolv.conf` names the server DHCP gave. In bare, `getent hosts example.com` looks up a name. A
  program can wait on a TCP port (`listen`, `accept`); QEMU's
  `hostfwd` lets this machine connect to it. A packet with a bad
  IPv4 header or a wrong TCP or UDP checksum, a piece of a bigger
  packet, or an RST with the wrong number is dropped. A SYN keeps nothing until its ACK comes back
  (SYN cookies), so SYNs from forged addresses fill no table. A
  machine on the same network gets its frames straight, once it
  answers ARP; `/proc/net/arp` lists them;
- sound, through QEMU's AC97 card: a program writes 16-bit stereo
  samples at 48 kHz to `/dev/dsp`, as with Linux's old OSS. `make`
  plays them through PulseAudio or PipeWire (`AUDIO=none` for
  silence), and `tone` in bare plays a beep.

Mod4 (the Windows key) + Return opens another glass, and Mod4+Tab
changes the layout. Mod4+Shift+e logs out to brix-greet, and Esc there
starts a fresh login screen. brix-greet is a copy of bolt-greet, the
CHasm suite's greeter, with its menu and fingerprint reader taken out;
it paints its picture itself, at the screen's size. A click in the QEMU window
hands the mouse to Brix OS; Ctrl+Alt+G gives it back. The settings are
in `programs/`: `tilerc`, `striprc`, `glassrc` and `framerc`. The idle
desktop costs QEMU about
1% of one CPU core.

Mod4 with Caps Lock locks the screen with [bolt](https://github.com/isene/bolt).
The login's password opens it again; with ciphered files, their passphrase does.

The password is checked by greet-auth (`/usr/local/bin/bolt-greet-auth`)
against `programs/greet-pass`, which becomes `/etc/greet-pass`: a salt,
a number of rounds and a SHA-256 hash, never the password itself. To set
another password, write a new file and build again:

```
python3 - NEWPASS > programs/greet-pass <<'EOF'
import hashlib, os, sys
p = sys.argv[1].encode(); s = os.urandom(16); h = hashlib.sha256(s + p).digest()
for _ in range(99999): h = hashlib.sha256(h + p).digest()
print(s.hex(), 100000, h.hex())
EOF
```

## Running Fe2O3 programs

![scribe in glass on Brix OS](img/scribe.png)

[scribe](https://github.com/isene/scribe), the Fe2O3 editor, runs in
glass or straight in bare: type `scribe README.md`. So do
[pointer](https://github.com/isene/pointer), the file manager, and the
configurators bareconf, glassconf, tileconf and stripconf. On the
desktop, tock shows the calendar, and astro the sky planner, with the
weather fetched over https. Fe2O3 programs are
Rust, so the brick runs them as static musl builds, made with

```
RUSTFLAGS="-C relocation-model=static -C target-feature=+crt-static --remap-path-prefix=$HOME=/build" \
    cargo build --release --target x86_64-unknown-linux-musl
```

Rust needs a few calls the CHasm programs never make: `arch_prctl` (where
each program keeps its thread-local data), `epoll` (to wait for keys),
`getrandom` (bytes from the CPU's RDRAND), `/dev/tty` meaning the program's own terminal, and threads
(`clone` and `futex`). A program whose crates build C code, such as
astro, also needs `CC_x86_64_unknown_linux_musl=clang`.

[gluon](https://github.com/isene/gluon), the Fe2O3 app for mail,
calendar, tasks and Claude, runs on the desk with its Home dressed as an
LCARS panel. It is 19 MB and a static glibc build, so it is not in this
repo: `make gluon` builds it from a gluon checkout beside this one, and
the desk takes it from then on (Gluon in the launcher, or `/bin/gluon`).

Its mail store is SQLite, which needs `ftruncate` and `F_GETLK`. Claude
Code itself runs on Brix OS: in QEMU, `claude -p` reaches Anthropic over
the network. It is not free software, so it is not in the image, and the
Claude pane says it could not start.

## Running programs with shared libraries

Most Linux programs are not one file: they load shared libraries as they
start. dash, the shell Debian uses for scripts, runs on Brix OS this way.
Type `dash -c 'echo $((6*7))'` in bare.

A script runs as on Linux: when a file starts with `#!`, its first line names the
program that reads it, such as `#!/bin/dash` or `#!/usr/bin/env python3`. `env` is in
both `/bin` and `/usr/bin`, and runs a program with settings added: `env NAME=value program`.

`files.list` names the programs to bring along, and `tools/mkfiles`
copies them from the Linux that builds Brix OS (paths as on Debian and
Ubuntu), with each shared library `ldd` says a program needs: for dash,
the C library `libc.so.6` and `ld-linux-x86-64.so.2`, the loader that
puts shared libraries in place. They are not in this repo. They go into
`build/files`, and `make bare` and `make desk` put that file beside
Brix OS on the boot disk as `\files`. Brix OS reads it while UEFI still
runs, so a program too big for the image can live there.

The brick loads dash and the loader side by side and starts the loader,
as Linux does. The loader opens libc, puts its pieces in place with
`mmap`, and starts dash.

On the desktop, `zenity --info` shows a GTK4 dialog: zenity is a
Debian program with 129 shared libraries (GTK4, libadwaita, cairo,
pango, fontconfig and more), 90 MB in all. In QEMU there is no graphics
chip, so the desktop tells GTK to draw with cairo (`GSK_RENDERER=cairo`).
On a laptop whose chip the driver knows (the files in `/lib/gpu`), the
desktop draws through Mesa on the chip instead; a file `~/.cpudraw`
brings the CPU drawing back at the next login.

![zenity, a GTK4 program, on Brix OS](img/zenity.png)

`make web` adds WebKit (`web.list`). Type
`/usr/lib/x86_64-linux-gnu/webkitgtk-6.0/MiniBrowser data:text/html,hello`
in glass, and WebKitGTK's test browser shows the page. WebKit runs as
three programs that talk through sockets. It needs GL even when GTK
draws with cairo, so Mesa draws it on the CPU (`LIBGL_ALWAYS_SOFTWARE=1`).
The files come to 452 MB and live in memory, so QEMU gets 3 GiB.

![WebKit's MiniBrowser on Brix OS](img/minibrowser.png)

[gaze](https://github.com/isene/gaze), a GTK4 browser built on WebKit,
runs the same way: add the path of its binary to `web.list`, run `make
web`, and start it in glass with an address: `gaze https://en.wikipedia.org`.
`web.list` brings GLib's TLS module and the certificates it trusts, so
pages load over https.

![gaze on Brix OS, showing Wikipedia over https](img/gaze.png)

`xmessage hi` opens a window too, from the older X11 toolkit. It has no
text yet, since frame has no X11 fonts of its own (the old core fonts
that xmessage asks for).

Type `dash` in bare for Debian's shell; Ctrl-D ends it.

## A folder a program serves (FUSE)

A Linux program can serve a folder's files itself, through `/dev/fuse` and
`mount`, as on Linux. `fuse2fs` serves an ext4 disk or disk picture that way:

    mkdir /mnt
    fuse2fs -o fakeroot -f -s /disk.img /mnt &
    ls /mnt

`kill` ends it in good order, and the folder is empty again; with `-o ro` it
serves the disk for reading only. Files are opened, made, read, written, cut,
renamed and deleted there, and folders made, listed and removed. `fsync`
waits until the serving program has written the file out. After such writes
Linux's own `e2fsck` finds the ext4 disk whole.

`mmap` gives a program its own copy of a file's bytes, as for Brix OS's own
files, so SQLite keeps a database with a write-ahead log there while one
program has it open. A file in such a folder cannot be run as a program yet,
links in it are not followed, and a file keeps the times the serving program
gave it. `mv` from another folder into it is refused; copy, then delete. Stop
the serving program with `kill` before Brix OS is switched off, or its last
writes may be missing. Two such folders can be mounted at once.

fuse2fs is GPL, so it is not in this repo. The tests take it from
`~/.cache/slop-fuse/x` (`apt-get download fuse2fs`, then `dpkg-deb -x` it
there) and skip their FUSE part when it is missing.

## Files with tags (TFS, a first version)

`tfs` keeps files with tags in one image file. Each file has one fixed path, and
all else about it is tags. A tag comes from a short list (`tfs kin IMG sun
astronomy` makes the tag `sun` and puts it under `astronomy`), and a view by a
wide tag also shows the files under its narrower tags.

    tfs new img                          tfs tag img /notes/sun.md sun
    tfs put img /notes/sun.md sun.md     tfs ls img tag/astronomy
    tfs snap img before                  tfs get img /notes/sun.md out @before

A save never writes over the old bytes: it adds records to the image's end, then
one commit record. What follows the last whole commit does not count, so a power
cut in a save loses that save alone. Every record has a checksum (`tfs check`),
and a named commit is a snapshot that can be read as the image was then.

`tfsd img /mnt [@snapshot]` shows such an image as a folder, through FUSE. It
is an ordinary program, so it runs outside the base, behind the wall:

    /mnt/files/...       every file, as the tree its paths make
    /mnt/tag/NAME/...    the same tree with only the files under that tag
    /mnt/type/EXT/...    the same tree with only the files of that type

Under `files/` programs make, change, rename and remove files as in any folder.
A file's new bytes stay in memory while it is open; its close adds them to the
image as one record and a commit. A renamed file keeps its tags. `type/` and
a snapshot are read only.

Under `tag/` only the tags change, never a file or its path:

    mkdir /mnt/tag/food                            a new tag
    mv /mnt/files/notes/sun.md /mnt/tag/food/      the file gets the tag
    mv /mnt/tag/food/notes/sun.md /mnt/tag/sky/    it loses `food` and gets `sky`
    rm /mnt/tag/sky/notes/sun.md                   it loses `sky`

A tag the file only has through a narrower one is taken away there, so `rm`
under the wider tag is refused. A file manager can tag files in this way too.

Limits of this version: a file is one record (1 GiB at most, eight open for
writing at once), nothing is ever freed, a folder is not renamed, an empty
folder made with `mkdir` lasts until tfsd ends, and tfsd reads the image once
at its start (a `tfs put` from outside shows in a new tfsd).

## On a real PC

`sudo tools/mkstick /dev/sdX` turns a USB stick of 8 GB or more into one
that boots the desktop and keeps the files programs make on its second
partition. On a stick of 3 GB or more that partition keeps two copies, and
each save goes to the older one before the first sector names it, so a power
cut in the middle of a save loses that save alone. It wipes the stick, so
check the name with `lsblk` first. Switch
off Secure Boot and boot from the stick. It needs a CPU with 1 GiB pages
(Intel since 2010, AMD since 2007), and a PS/2 keyboard, which is what most
laptop keyboards are inside, or a USB one plugged in before it boots. It has not been tried on real hardware yet.

To bring your own settings along, run `make homefiles` as yourself first, then
`sudo tools/mkstick --home /dev/sdX`. It copies your `~/.tilerc`, `~/.framerc`,
`~/.glassrc` with its fonts, `~/.barerc` and `~/.pointer` to `/home/brix`. tile
keeps Brix OS's start lines, and your home folder's name becomes `/home/brix` in
them. Your `~/.launch` comes with the lines Brix OS can run, then Brix OS's own, and
`~/.deck/matrix` (deck's Matrix decode) if you have it. `make homefiles CLAUDE=1` adds Claude Code, bash and your Claude login,
in plain text on the stick, so keep such a stick to yourself.

Or cipher the saved files: `make homefiles CLAUDE=1 CRYPT=1`, then
`sudo tools/mkstick --home --crypt /dev/sdX`. It asks for a new passphrase
twice. On the desk the login screen asks for it (it reads the keyboard as
a US one): the right one opens the files and logs you in, and after a log
out the same one lets you back in. With no desk, Brix OS asks on the
console, and an empty answer starts it without those files.
The Claude login then goes to the ciphered part alone, and your
`~/.ssh/id_ed25519` and `known_hosts` come along there too. Without the
passphrase nobody reads those files, you included.
The programs and settings in the first partition stay
in the clear. Needs `python3-cryptography` and a CPU with AES steps (any
from the last ten years).

`make homefiles CRYPT=1 WIFI=1` brings wifi for a laptop with Intel's BE201 card: its
firmware from your Linux, in the clear, and `/etc/wifi` in the ciphered part, with the
name and password of each network NetworkManager has saved. Brix OS joins the best
one in reach once you have logged in. On your own, write `/etc/wifi` by hand: a line
`name=...` for each network, and a line `password=...` after it if it has one.

`make homefiles CLAUDE=1 CRYPT=1 DECK="DIR..."` is for going on with a Claude Code
session on the stick, in [deck](https://github.com/isene/deck). It adds deck, fleet,
git, make, nasm, ld and python3, and writes `build/sync.list`: each DIR, its sessions,
and your Claude Code settings, hooks, skills and sign-in. `tools/brixsync` carries what that
list names to the stick's ciphered part and back:

```
sudo tools/brixsync push /dev/sdX2 build/sync.list   # before you boot the stick
sudo tools/brixsync pull /dev/sdX2 build/sync.list   # when you are back on Linux
```

A pull leaves alone, and names, any file you changed on Linux since the last push.
A session's log that grew on both sides is joined: the lines from Linux, then the stick's.
The stick also gets `/etc/alias`, one line such as `/home/you /home/brix`: it gives
Brix OS's home folder the name your home has on Linux, so the paths a session
remembers work on both. `getcwd` answers with that name too.

`make homefiles PASS=1` asks for a login password of your own, in place of
`brix`. The stick gets its salted hash, in the ciphered part with `CRYPT=1`.

`make homefiles SSHD=DIR` adds an OpenSSH server, where DIR is an unpacked
`openssh-server` package from Debian or Ubuntu (`dpkg-deb -x`). It starts at
boot and lets in the keys in your `~/.ssh/authorized_keys` and
`~/.ssh/id_ed25519.pub`, never a password. Each machine makes its own host key
the first time and keeps it on the stick. ferry starts at boot too, when the
place brings its settings. `sudo tools/mkstick --home --update /dev/sdX`
puts a new Brix OS and settings on a stick made before, and keeps its files.

Brix OS can keep its files inside another system's disk, with no partition of its
own. On Linux, `tools/mkplace FILE 50` makes FILE (50 GiB, on ext4) and writes
`build/brixmap`: where on the disk the file's pieces are. Copy that map to the boot
disk as `\brixmap` (`tools/mkstick --map` does it for a stick).
At start the nvme brick reads a mark in the file's last 4 KiB; if
it matches the map, the file is Brix OS's files' place, and the brick writes nowhere
else on the disk. Linux must never delete, shorten or move the file while a map of
it is on a boot disk: Brix OS would then write over whatever took its room.
`tools/mkcrypt FILE` makes the place in the file a ciphered one, and `tools/brixsync`
carries files to and from it, as both do for a stick's second partition.

A Brix OS that keeps its files there can still install a new one, without Linux:
`unlock make install` builds it and puts it in the files' place. At the next start
the Brix OS on the boot disk finds it, checks its sum and starts it, once. After a
good start say `unlock tools/nextput good`, and it starts from then on. If nobody
says so, the one on the boot disk is back at the start after. `tools/nextput drop`
forgets the new one, and so does a Brix OS on the boot disk that is newer. In GRUB,
`chainloader FILE own` starts the one on the boot disk whatever waits. The new image
brings the bricks and the built-in programs; `\files` stays the boot disk's.

## How it boots

UEFI loads the file anywhere in memory. Brix OS asks for the screen and the
memory map, then calls ExitBootServices.

It builds its own page tables: the first 512 GiB of memory stay where they
are, and Brix OS itself appears at `0xFFFFFFFF80000000`. From there on, all
code uses plain fixed addresses. While a program runs, the first 64 GiB
are its own.

Then it points the CPU's interrupt table at its own entry points, moves the
hardware interrupts to vectors 32 to 47, and sends `START`.

## What it cannot do yet

USB only for keyboards, mice and one stick, straight into the computer or through
USB 2 hubs (a USB 3 hub's USB 3 half is skipped). The files stay on the disk or stick
found at boot: one plugged in later is not used for them. No disk but QEMU's own (virtio) or that stick, and
no sound card but QEMU's AC97 and Intel's Arrow Lake chip with Cirrus CS35L56
amplifiers (its speakers: no headphones, no microphone). Wifi is Intel's BE201 card only, on open and WPA2
networks, at one fixed speed; it does not join again when a network drops it, and
it does not take a new key for frames to all when a network changes it. Ctrl-C in a
terminal stops nothing: it reaches the program as a key. Power saving is the CPU's
deep sleep between interrupts and the quiet brick's sleeping cards; neither is
measured on a laptop yet.

## License

[Unlicense](https://unlicense.org/): public domain.
