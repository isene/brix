# Brix OS Atlas

A map of Brix OS: its parts, how a key press travels through them, how it
compares with Linux and BSD, and where each file lives. It is kept up to
date with each release. [ATLAS.html](https://raw.githack.com/isene/brix/master/ATLAS.html)
is the same map to click through, with the plan to split the linux brick.

## The picture

```
                UEFI firmware
                     │  loads brix.efi, hands over the screen and the memory map
                     ▼
 ┌────────────────────────── the base: brix.asm ──────────────────────────┐
 │ boot · page tables · interrupt entry · a queue of 32-byte messages · loop │
 └───────────────────────────────────────────────────────────────────────────┘
        │ each message goes to every brick, in the order bricks.inc lists them
        ▼
  serial   screen   keyboard   usb ─┬─ shell          (make)
                                    └─ timer, quiet, dell, ish, disk, sound, cavs, crypt, linux, tcpip, net  (make bare, make desk)
                                                             │ answers system calls
                                                             ▼
                         Linux programs, unchanged: bare, show, scribe, frame,
                         tile, glass, dash, zenity, WebKit, gaze ...
```

## The Lego part

### The base

`brix.asm` (1,280 lines) does five jobs and nothing else:

1. Boots as a UEFI program, takes the screen and the memory map, and leaves UEFI.
2. Builds its own page tables and moves itself to `0xFFFFFFFF80000000`.
3. Turns every hardware interrupt into an `IRQ` message. They come through the old
   8259 chips, and the base sets the CPU's local APIC to pass them on itself.
4. Runs the loop: take the oldest message, hand it to each brick that hears its type, and
   put the CPU to sleep when the queue is empty: as deep as `MWAIT` goes on a
   CPU that has it, else `HLT`.
5. Unplugs a brick that crashes the CPU, or that runs 10 s without a break (a
   loop that never ends, a card that never answers), says so on the console, and tells
   the others with `FAULT`; the linux brick lists why in `/proc/bricks`. A brick marked
   `RESTART` in `bricks.inc` gets its memory zeroed and START again, three times
   at most; every brick but linux and shell is, and after a disk restart the linux
   brick saves every file again. It
   refuses a send or an interrupt line that a brick's manifest does not name, and
   says so.
6. Walls the bricks off from each other (`wall`): each brick's memory starts on a page of
   its own, and only the brick running may write its pages; the others are read-only.
   A write into another brick's memory is a page fault in the brick that made it.
   The linux brick's memory sits on 2 MiB lines, so wall closes most of it with two
   writes to the page directory instead of 839 page entries.
   A brick marked `RING3` runs in ring 3 (`r3_call`), on `r3_pml4`, where only its
   own code and its open memory are reachable. Its door calls and its `ret` fault, and
   `r3_trap` turns them into the call or the return; any other fault unplugs it.
7. Makes the code read-only after boot, with the data that never changes; only the
   linux brick's data part (its list of built-in files) stays writable.

It also offers bricks a few helpers: `send`, `print`, `irq_on` and `power`. `print` also keeps
the last 4 KiB of what the base and the bricks said, which `dmesg` reads from `/proc/log`.

`echo on > /dev/probe` makes the base time each message it hands a brick; `cat /dev/probe`
shows per brick and per message type how many came, how long each took and the longest.
Off, as Brix OS starts, it costs one compare per message.

A brick reaches every helper through a door: a short jump through one table (`doors` in
`brix.asm`). `test/doors.py` checks that no brick goes around the doors. What the base knows while it
runs is one block of memory, from `base_state` to `base_state_end`, where nothing moves and
new variables go last.

So the base can be swapped too, with every program left running: `tools/swap base` builds
`brix.asm` for the swap room, and between two messages the doors lead to the new one
(`base_apply`). It runs on trial for a second. All interrupts and faults come to the old
base first (`trial_in`), which goes back to work if the new one breaks, or leaves messages
lying for 0.3 s.

A new base must keep the shape of the frames `irq` and `fault` hand to the
linux brick. One case ends in a restart by hand: a new base that stops with interrupts off.

### The bricks

A brick is one file in `bricks/` and one line in `bricks.inc`. Three lines at
its top are its manifest: the message types it hears, the types it sends, and
the interrupt lines it may open (`types.inc` lists the types; README has the
table). The base hands it only the types it hears.

A brick can be swapped while Brix OS runs: `tools/swap quiet` builds
`bricks/quiet.asm` against the running build's map and writes it to
`/dev/brick`. The base puts its code in a 2 MiB swap room and lets it take
over between two messages.

A brick swapped out gives its place back once no program
sleeps in its code any more. Most bricks start afresh with START; linux and
crypt keep their memory as it was and get SWAP, so programs and keys survive.

`tools/keep dell linux` keeps such bricks over a restart: `tools/keep --start` swaps them in
again after the login, for that same build only.

| Brick | Lines | What it owns |
|-------|------:|--------------|
| serial | 89 | the first serial port: `TEXT` out, `KEY` in |
| screen | 1,021 | the screen UEFI handed over: draws `TEXT` in the 8x13 font, and the pictures and pointer frame lends with `PICTURE` and `POINTER` |
| keyboard | 226 | the PS/2 chip: `SCAN`, `KEY` and `MOUSE` |
| usb | 1,759 | the xHCI USB chip: keyboards, mice, hubs, one stick |
| timer | 366 | the CPU's own timer, else the PIT chip, or the HPET when the PIT stands still: a `TICK` 100 times a second; the clock chip, read once for `CLOCK` |
| quiet | 2,589 | cards no brick drives: asleep from the start; RC6 for Intel graphics (0x7Dxx); NVIDIA power cut (D3cold) on one laptop's firmware; started again if it breaks |
| dell | 631 | a Dell's embedded controller: the battery (`LOOK` asks, `BATTERY` answers), the lid, and the backlight while it is closed |
| ish | 524 | Intel's sensor hub: greets it as Linux does, so the Dell's touch row follows the light; answers "is the system awake?" |
| gpu | 1,200 | Intel's graphics chip in the Dell: asleep until `/dev/gpu` is written, then one ring and one batch on the render engine, and a log line on how it went. Since 0.0.289 it also runs a program's own batch, on the render engine or (0.0.293) the copy engine, asked for by the linux brick |
| vmx | 1,818 | the CPU's own way to run a guest machine (Intel VT-x): asleep, with VT-x off, until `/dev/vmx` is written; then one small guest in four pages of its own (EPT), whose read outside them the CPU stops, and a log line on how it went |
| wifi | 3,652 | Intel wifi cards (iwlwifi): loads the firmware, scans, joins a WPA2 network (`wpa.asm` has the key math); then a network card to tcpip, as net is |
| disk | 219 | QEMU's virtio disk: `DISK` asks, `DONE` answers |
| sound | 191 | the AC97 sound card: `SOUND` lends samples, `ROOM` gives them back, `VOLUME` says how loud |
| cavs | 1,558 | Intel's Arrow Lake sound chip and its four amplifiers: loads their firmware, then plays what `SOUND` lends; asleep when nothing plays |
| crypt | 829 | a ciphered files' place: asks for the passphrase, makes the keys (PBKDF2, HMAC-SHA1), then AES-256-XTS between linux's `VAULT` and the disk's `DISK` |
| shell | 230 | a tiny shell: `help bricks mem echo clear reboot off` |
| linux | 26,930 | Linux programs (below) |
| tcpip | 2,856 | TCP, UDP and ping over IPv4, with ARP and DHCP: the connections behind linux's sockets, which `LINK` names; `FRAME` in, `WIRE` out |
| net | 330 | QEMU's virtio network card: `FRAME` brings frames in, `WIRE` lends one out, `SENT` gives it back |
| crash | 25 | breaks on purpose, so `make test` can watch the base unplug it |
| spin | 22 | hangs on purpose, so `make test` can watch the watchdog unplug it |
| hostile | 77 | attacks from ring 3 on purpose, so `make test` can watch the walls stop it |

The base and the bricks come to 54,387 lines of assembly. The linux brick is
50% of them.

### A key press, step by step

In `make bare`, where bare draws straight on the screen:

1. The PS/2 chip raises interrupt line 1. The base posts `IRQ` with n = 1.
2. The keyboard brick reads the scan code and sends `SCAN` and `KEY`.
3. The linux brick puts the key in the console's buffer, wakes bare, and
   sends itself `RESUME`.
4. On `RESUME`, the linux brick runs bare until bare waits again.
5. bare writes its answer. Each write becomes `TEXT` messages, which the
   serial and screen bricks print.

In `make desk` the same key takes a longer road, all inside the linux brick:
`SCAN` becomes an input event on `/dev/input/event0`, frame reads it and sends
an X11 key event to glass over a Unix socket, glass writes it into a terminal
(`/dev/ptmx`), and bare reads it there.

bare's answer goes back the same way. frame shows the new picture through
`/dev/dri/card0`; the linux brick lends it to the screen brick with `PICTURE`.

### Running is a message too

There is no scheduler of its own. A program runs while the linux brick
handles a `RESUME` message, until it waits for something (a key, a byte from
another program, a child, some time). A program that runs through a whole
10 ms tick is stopped and waits its turn. So programs and bricks share one
loop, and a busy program cannot keep the keyboard brick from hearing keys.

A signal waits until its program comes back from a system call; then the
program's handler runs. A program asleep in `poll` or `nanosleep` wakes with
`EINTR`, as on Linux. This is how astro tells frame a new wallpaper is ready.

Programs come in groups (`setpgid`, `setsid`), and `kill` can reach a whole
group: that is how a log-out ends the bar, astro and every glass at once.
When a glass closes, the bare inside it gets `SIGHUP`, saves its history
and ends.

The linux brick has room for 1024 programs and threads at once. Loops over them
stop at the highest slot ever used, so slots nobody used cost no time. When a
table is full (the slots, the open files, one program's 128 fds, the pipes and
sockets), the log says so once a boot, with the program that asked.

`sync` waits until the disk has every file that changed: the linux brick
starts a save, or one more after the save that runs, and wakes the program
when it ends. `reboot` and `poweroff` wait the same way, then call the base's
`power`.

## Inside the linux brick

| Part | What it does | Starts at line |
|------|--------------|---------------:|
| Start | finds memory, sets up the system call entry, starts the first program | 879 |
| Running programs | `RESUME`, switching between programs, the 10 ms turn | 1504 |
| A second core | off until `echo 1 > /dev/cores`: a core the quiet brick lends runs program code, and any system call or fault there sends the program back | 1811 |
| System calls | the table: 161 Linux calls, by Linux's own numbers; signals and their handlers | 2942 |
| Memory | 2 MiB pieces, given on first touch; `mmap` and `munmap` | 3591 |
| Programs | `fork`, `execve`, the ELF loader, `ld.so` for shared libraries, threads | 4525 |
| Time | the clocks, `nanosleep` | 7251 |
| Open files | the table of open files each program has | 7529 |
| Built-in files | finding a path; `open`, `stat`, `getdents64`, files programs make | 7966 |
| Reading and writing | `read` and `write` for each kind of file | 10336 |
| eventfd and shared memory | `eventfd`, `memfd_create`, `/proc` files written at each read | 11312 |
| FUSE | `/dev/fuse`, `mount` and `umount2`: a folder whose files a program serves, for reading and writing | 11709 |
| Hardware files | `/dev/mem`, `/dev/msr`, `/dev/port`, `/dev/pci`, `/dev/boot` (the boot partition, so Brix OS installs itself) | 13455 |
| Channels | 64 KiB rings of bytes under pipes, sockets and terminals | 16168 |
| Named pipes | `mknod` and `mkfifo`: a pipe with a name, an empty file on disk and a ring in memory | 16690 |
| Terminals and line mode | `/dev/ptmx`, `/dev/pts/N`, Enter and Backspace | 16887 |
| Sockets | Unix sockets, and TCP and UDP when there is a network card | 17251 |
| The files on disk | loads them at start, saves each changed 2 MiB piece, through `DISK` | 17906 |
| Sound | `/dev/dsp`: full buffers go to the sound brick by `SOUND` | 19189 |
| The network | the sockets behind TCP and UDP: their rings, ports and what `LINK` says; the tcpip brick has the connections | 19425 |
| Waiting on many files | `poll` and `epoll` | 20214 |
| Device settings | `ioctl` for terminals, the screen and input | 20821 |
| `/dev/dri/card0` | one screen, one mode; pictures go to the screen brick by `PICTURE` | 21115 |
| `/dev/kvm` | one guest machine with up to four CPUs for a program such as QEMU, run by the vmx brick; its memory comes from the program's own room. It keeps the guest's local APIC and its timer, does the guest's instructions on device memory, and takes event files for a device's ports and interrupts | 21884 |

## Memory

| Addresses | What is there |
|-----------|---------------|
| `0x200000` to 64 GiB | the running program's own memory, with its own page tables |
| `0xFFFF800000000000` up | all of the machine's memory, seen as one block, for the base and bricks |
| `0xFFFFFFFF80000000` up | the base and the bricks, at fixed addresses |
| the top GiB | files programs make, 2 MiB at a time; never the last 32 MiB, and a deleted file gives its pieces back |

Every buffer in the base and the bricks has a fixed size. Only the linux
brick hands out memory, and only to programs: 2 MiB the first time a program
touches a part of its room. Each program's memory is a compartment of its
own: no other program can reach it, and it may have at most half of the
machine, so one that eats memory is ended before the others run short.

## Where the Lego rules bend

The README says no brick knows another exists, and that bricks never share
memory. Four places bend that:

- **Lent memory.** `DISK`, `SOUND`, `WIRE`, `FRAME`, `PICTURE` and `POINTER`
  messages carry an address: 2 MiB to read or write, 4 KiB of samples, a
  network frame, or a picture. The brick that gets it uses it until `DONE`,
  `ROOM` or `SENT`, and a picture while it is shown. A `FRAME` is lent until
  it has passed every brick, so the net brick sits after tcpip.
- **Read memory.** The linux and tcpip bricks read each other's table of sockets
  and connections, and the bytes lie in rings in memory both reach. Each writes
  only its own table; `LINK` says which entry changed.
- **The base's insides.** The linux brick hooks the timer (`tick_hook`) and
  page faults (`pf_hook`), and edits the base's page tables.
- **One mode for most bricks.** Programs run in user mode
  (ring 3), so they cannot reach the base's memory, a port or the interrupt
  flag. Each thread's system calls run on a kernel stack of its own, and the
  linux brick checks every address a program hands it. A brick marked `RING3`
  runs in user mode too, behind its own page tables: the test brick
  hostile, and since 0.0.288 nvme, which reaches its own disk through five
  doors. The others share the most trusted mode with the base, so
  a brick with a bug can reach any memory. wifi moves to ring 3 next.

## Splits the December 2026 review proposes

Each brick was read for bugs and for parts that could stand alone. The first one, tcpip
out of linux, was done in 0.0.235. The rest are open; ATLAS.html shows them under "Proposed bricks".

| New brick | Cut from | Why |
|-----------|----------|-----|
| files | linux | paths, the files programs make and the disk save; sizes checked at one door |
| loader, memory, time | linux | three parts with a narrow door: `LOAD`, `PIECE`, `SLEEP` |
| wlan | wifi | joining and WPA2 apart from the card's driver, so a second card needs a driver only |
| storage | usb | the stick takes one step per message, so a stick that stalls does not cost the keyboard |
| picture | screen | a bug in the picture half leaves the text console alive |
| keys | keyboard | scan codes to keys, the same for PS/2 and USB |

quiet stays whole, and so do signals, the table of programs and the open files in linux.

## How Linux-like, how BSD-like

To a program, Brix OS looks like Linux. Inside, it is neither Linux nor BSD.

| | Linux | FreeBSD | Brix OS |
|---|---|---|---|
| Shape | one big kernel, with loadable modules | one big kernel, with modules | a small base and bricks that talk by messages |
| Walls | programs in user mode, kernel apart | the same | programs in user mode; a brick marked `RING3` too; the base and the other bricks share the most trusted mode |
| System calls | over 400 of its own | its own, plus Linux's through its Linux layer | 161 of Linux's, same numbers |
| Programs it runs | Linux programs | FreeBSD programs, and Linux ones | Linux programs, unchanged |
| Files | many file systems under one tree | the same | one list of paths: built-in, from the boot disk, and made by programs |
| `/dev`, `/proc` | real, from the kernel | `/dev` real, `/proc` optional | a few entries, made up by the linux brick |
| CPUs | many, with a full scheduler | many | one; running a program is a message |
| Source | the kernel only; a distro adds the programs | kernel and programs in one tree | one repo makes the whole system |

Its closest relatives are other systems that answer Linux's system calls
without being Linux: FreeBSD's Linux layer, Windows' first WSL, and Google's
gVisor. The message bus is closer to small kernels such as Minix or QNX,
where parts talk by messages, though those keep each part behind a wall.

It shares one thing with BSD: one repo makes the whole system.

## The folders

### The repo

```
brix/
├── brix.asm       the base
├── bricks.inc     which bricks are in, in the order they hear messages
├── types.inc      the message types
├── font.inc       the 8x13 font (tools/font.py writes it)
├── bricks/        one file per brick
├── programs/      Linux programs built into the image, and the desktop's settings
├── userland/      the tools in /bin, in Simpler (`make userland` rebuilds them); mkdir, kill, env, uname, xargs, yes, dd, timeout, mktemp, realpath, nohup, stat, truncate, shuf, stty, tty, clear, sync, reboot, poweroff, aplay in asm
├── files.list     Debian programs to bring along as \files (dash, zenity ...)
├── web.list       what `make web` adds (WebKit, Mesa, GStreamer for video)
├── tools/         mkfiles (builds \files), mkstick (a bootable USB stick), mkhome (your settings for it), font.py
├── test/          run.sh (`make test`) and small test programs
├── img/           the logo and screenshots
├── build/         made by make, not in git
└── disk.img       where QEMU keeps the files programs make, not in git
```

### The tree programs see

The paths follow Linux and Debian, so programs find what they expect.

```
/bin          bare (/bin/sh too, unless \files brings dash), show, scribe, pointer, the configurators,
              the tools in Simpler (ls, cat, cp, mv, rm, sort, find, diff, ps ...), mkdir, kill, xargs, reboot ...;
              on the desktop also frame, tile, tile-strip, glass, tock, astro, launch, bits-*
/dev          null, zero, urandom, random, tty, ptmx, pts/N, dsp, dri/card0, input/event0, shm;
              backlight, volume, wifi, probe, tick, unlock and brick (Brix OS's own); mem, msr, port,
              pci, boot, nvme and vault (the hardware and the ciphered place)
/proc         self/maps, meminfo, stat, loadavg, uptime, ps; a folder N for each program,
              with comm, stat, status and cmdline
/sys          class/drm/card0-eDP-1/status and modes: the screen's size, for astro
/etc          hosts, nsswitch.conf, resolv.conf (and fonts/fonts.conf from \files)
/home/brix    the user's home, with the desktop's rc files
/tmp          emptied at each start
/usr/share/fonts/truetype/dejavu   the desktop's font
/README.md    this project's README
```

Files come from three places, searched in this order:

1. **Built in.** Part of the image: the programs in `programs/`, the folders
   and `/dev` and `/proc` entries.
2. **From the boot disk.** `\files`, which UEFI reads at boot: dash, zenity,
   WebKit and the shared libraries they need, at the same paths as on Debian.
3. **Made by programs.** Kept in memory and saved to `disk.img` (or the
   stick's second partition) about a second after a change.

## Where each part comes from

| Origin | Parts |
|---|---|
| Written from scratch in assembly | The base (`brix.asm`), every brick in `bricks/`, the CHasm programs (bare, show, glass, tile, strip, frame, bolt, the `bits-*` bar segments) and 30 small tools in `/bin` (mkdir, kill, env, dd, aplay ...) |
| Written in Simpler | 66 tools in `/bin`: ls, cat, cp, mv, rm, sort, find, diff, ps, grep, awk ..., and the readers of FAT sticks and Linux disks, `fat` and `ext4` (`userland/*.smplr`) |
| Written in Rust, our own | The Fe2O3 programs (scribe, pointer, astro, tock, launch, the configurators), gaze and deck |
| Taken unchanged from Debian or Ubuntu | dash, zenity, ssh, e2fsck and fuse2fs, glibc and its loader, and what gaze needs: WebKit, GTK, Mesa and GStreamer. They are copied from the builder's Linux at build time and are not in the repo |
| Taken unchanged from elsewhere | Claude Code and Syncthing (their makers' Linux builds), Intel's firmware for wifi, screen and sound, the DejaVu fonts, Mozilla's list of trusted roots |
| From the Linux kernel | No code. Brix OS answers the same system calls, and its drivers use facts read from Linux's drivers and Intel's papers: register numbers and the order of steps |

## Four images from one source

| Make | NASM flag | Bricks | Size |
|------|-----------|--------|-----:|
| `make` | none | serial, screen, keyboard, usb, shell | 24 KB |
| `make test` | `-dTEST` | the same, plus timer (for the watchdog), crash and spin | |
| `make bare` | `-dBARE` | serial, screen, keyboard, usb, timer, quiet, dell, ish, disk, sound, cavs, crypt, linux, tcpip, net; bare, the Fe2O3 programs and the Simpler tools | 25 MB |
| `make desk` | `-dDESK` | the same, plus the desktop's programs, settings and font | 66 MB |

`make web` boots the desk image with a bigger `\files` that adds WebKit.
