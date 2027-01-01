# Changelog

## 0.0.391

A program with many libraries starts faster, found by the Brix session on the Dell.

- The loader maps each library whole and then maps its pieces again in the same room.
  Brix OS copied the bytes both times. The second map now copies nothing when the
  bytes are the file's already.
- Any write to the file or to the room between the two maps gives a fresh copy, as before.
- New check `remap` proves the four cases.

Idle cost: none. A map or mprotect call does four more compares.

## 0.0.390

- The suite wastes less time, found by the Brix session on the Dell.
  - Two checks that pass always waited their full time first, for a line that never
    comes alone. 40 s less here, 168 s less on Brix OS.
  - A wait now ends by the clock. On Brix OS one look at a large log takes 0.3 s, so a
    wait of 20 s lasted 84 s, and each failed check cost that.
  - The disk part builds the image its walls checks need.

## 0.0.389

- The suite runs in parts: `test/run.sh PART...` runs those parts alone, with the parts
  they need. The parts are base, walls, linux, cores, disk, crypt, map, net, usb, desk,
  files, swap and kvm. With no part it runs them all, as before. Made by the Brix
  session, for short rounds: the net part takes under a minute.
- A guest's one-byte read or write at port 0x80, its "wait a microsecond", is done inside
  the vmx brick. It went out to QEMU and back before, 76 us each on the Dell, so a
  brick's nap of 100 ms lasted 7 s in a guest and the brick was taken for hung.
  Also from the Brix session.

## 0.0.388

- A guest on `/dev/kvm` went deaf to its serial port, cured. The Brix session found it
  on the Dell and made the cure there, swapped in live.
  - Cause: when KVM_RUN came back with no guest stop (a signal, a full queue, the window
    exit), the two bytes that tell QEMU "an interrupt can go in now" were left from the
    stop before. QEMU then handed over a second interrupt on top of one that still
    waited. The first never reached the guest, and QEMU's interrupt chip kept that line
    marked as in service for good.
  - Cure: `lx_kvready` writes the two bytes on each of these returns, as Linux does.
  - On the Dell: keys flooded in while lines were typed on the serial port. 1 of 6 runs
    went deaf before the cure, 0 of 18 after. A whole suite run had no deaf guest.
  - No suite check: the fault needs two interrupts within one guest entry, which a quiet
    test machine does not make. The Dell's flood test is the proof.
- The on-loan VM lines in `/proc/calls` stay one more round.

## 0.0.387

- On loan, for the guest that goes deaf on the Dell after its timer moves to the HPET:
  `/proc/calls` starts with the VM's state while a VM is there. One line of counts
  (KVM_RUN calls, window stops, signal returns, interrupts handed over), then a line for
  each of the guest's cores: what it waits for, what waits for it, its flags and where
  it stands. Read on demand only; the cost is four adds on `/dev/kvm`'s own paths.
- No cure yet: a nested test machine did not show the fault in twelve tries.

## 0.0.386

- A guest on `/dev/kvm` may AND, OR, XOR, ADD, ADC, SUB and SBB a device's memory. The
  third suite run on the Dell's own `/dev/kvm` went to the end, and its log named
  `and dword [r13], ~1` (the USB chip's stop) seven times and an AND on the HPET twice.
  The memory is read, the sum is made with the guest's flags, and the new value is
  written: two stops at QEMU for one instruction. A sum into a register reads once.
- A guest's read of an MSR its CPU lacks is a fault in the guest, as on Linux's KVM.
  Before, every unknown one read as 0, so a guest's `/dev/msr` gave no error for
  register 99999 and its `/proc/power` showed sleep counters that are not there. The
  ranges Linux's KVM answers still read as 0.
- A typed line may be 4095 bytes long before Enter, as on Linux; it was 255. A line the
  suite typed before the shell was ready was cut there, so `kill -STOP` became
  `kill -S` and the checks after it failed. In a guest on the Dell's `/dev/kvm`, where
  the shell is slower, every long line was cut. Cost: 34 KiB more memory.
- The tiny guest of the suite does those sums on the IOAPIC's first register, and the
  guest Brix OS reads register 99999 and must get an error: two checks more (353).
  Cost: none at rest; the code runs only while a guest does.
- `netwait` also waits until the name server answers, once a second, up to the same
  60 s. On the Dell the tab gaze showed first at login stayed black, and a tab loaded
  later worked. That first load went out 33.6 s after the start; ferry's name lookup had
  failed at 32 s, with the server already named, and worked at 37 s.

## 0.0.385

- The clock no longer jumps 49 days ahead. The second suite run on the Dell's own
  `/dev/kvm` lost 25 of 28 checks after the guest's clock went forward by 2^32 ms. When
  the timer's period ended in the moment `tick_set` gave it a new length, the base took
  the new period's ms off `tick_due`, which then stood below 0 until the interrupt came.
  A brick that asked for the time with interrupts off read that as about 4295000 s, and
  the clock never goes back. Now the waiting interrupt is told to add nothing
  (`tick_skip`), and `tick_due` stays at 0 or above. On a real CPU the moment is a few
  instructions long; under `/dev/kvm` it is up to 10 ms, since the guest's chip hears of
  its timer only at the next stop. No test reaches it: it needs that moment.
  Cost: one byte read in each timer interrupt.
- `test/run.sh` run on Brix OS itself asks QEMU for the split interrupt chip, which is
  the one its `/dev/kvm` has. Before, every boot there ended at once unless ACCEL was set.

## 0.0.384

- A guest on `/dev/kvm` may TEST and CMP a device's memory. The first suite run on the
  Dell's own `/dev/kvm` stopped at the guest's NVMe disk: its driver asks
  `test byte [r12 + 4], 0x0f` of the controller, and the linux brick knew only moves, so
  the guest stood still there. The memory is read and only the guest's flags change.
  The suite's small guest does eight such compares on the IOAPIC's first register.
  No cost at rest: the code runs only when a guest stops on such an instruction.
- `/dev/nvme` reads at any place and any length, as `/dev/store` does. A read had to be
  whole sectors of at most 64 KiB, and fuse2fs reads a partition's table of block groups
  in one call of several hundred KiB, so it could not open the laptop's Linux disk. Now
  `fuse2fs -o ro,fakeroot,offset=BYTES -f -s /dev/nvme /mnt` can, with BYTES the
  partition's first sector times 512. The suite reads 7 bytes at an odd place and
  200000 bytes at once.
- New: `netwait CMD`, a Python script, runs CMD once DHCP has given a name server, or
  after 60 s. It waits on netlink's news of a new route, so it takes no CPU meanwhile.
  `tools/mkhome` starts gaze through it at login: gaze started before the network and
  showed blank pages at every start.

## 0.0.383

- A guest on `/dev/kvm` has up to four CPUs (`-smp 4`). They take turns on one core of
  the machine: a CPU of the guest that runs gives way at the next tick at the latest, and
  one that waits in HLT takes no turn.
- One CPU of the guest starts another (INIT and a start address), and sends it interrupts;
  the program's chip names the CPU an interrupt is for.

## 0.0.382

- A guest on `/dev/kvm` gives the core to QEMU's other threads. Before, on one core, the
  guest ran until the next timer tick while QEMU waited with a disk's answer: a guest with
  an NVMe disk got 10 disk commands a second, and its firmware never finished.
- Tried in a test machine: a guest with the suite's four cards (e1000e, bochs-display,
  nvme, ES1370) reaches its prompt and runs typed commands.

## 0.0.381

- QEMU runs on `/dev/kvm`: Brix OS boots as a guest of Brix OS, from QEMU's own firmware
  (OVMF) and a virtio disk, to a prompt that runs typed commands. Start QEMU with
  `-accel kvm -machine pc,kernel-irqchip=split`. One vCPU; `-smp` above 1 is not there yet.
- `/dev/kvm` keeps the guest's local APIC and its timer (the split interrupt chip). The
  CPU's own APIC virtualization does the common reads and writes with no stop of the guest.
  The board's chips stay QEMU's, which sends each interrupt as a message.
- `/dev/kvm` does a guest's instruction on a device's memory (MMIO) and its string port
  instructions, and hands them to the program. Known: the plain moves. An unknown one
  goes in the log as "kvm! " and its bytes.
- New calls: `KVM_IOEVENTFD` and `KVM_IRQFD`, so a virtio device hears a guest's write and
  sends its interrupt through event files; the MSRs, debug registers, XSAVE state and
  events QEMU saves and restores.
- A guest stop cost 1.8 ms where Linux is the host: one locked write lay across two cache
  lines, and Linux halts a thread for each such write. 20000 stops took 37 s, now under 8.
- The suite boots Brix OS under QEMU on `/dev/kvm`, where Linux gives it VT-x (2 minutes
  more). `test/kvmq.sh` is the rig for it. No such check can run without VT-x.
- Idle cost: none. All of it runs only while a program has `/dev/kvm` open.

## 0.0.380

Made on Brix OS itself, on the Dell; the last item was found and cured on Linux.

- A program can get 128 KiB of words and settings; it was 8 KiB, so `grep word dir/*`
  over about 100 files said "Argument list too long". Linux allows 2 MiB.
- New: `tools/tagdir FOLDER IMAGE` copies a folder into a new tagged image (TFS). Each
  file's tag is the name of its folder. `tagdemo IMAGE` on Brix OS opens it in pointer.
- New: `/dev/kvm`, the calls a Linux program makes to run a guest machine. One VM with
  one vCPU, for the program that made it. The vmx brick runs the guest with VT-x until
  it uses a port, stops (HLT), or touches memory with no page yet. That memory comes
  from the program's own room, as KVM gives it. A guest's CPUID is answered without
  VT-x in it. On a CPU with no VT-x, open says ENODEV. Still missing: MMIO, MSRs, an
  interrupt controller. The test `kvm` runs a 16-bit guest that writes "4" and the byte
  the program answers to its IN.
- Room for 2048 pieces of shared memory and 2048 objects for the graphics chip, all
  programs together; it was 512 of each. Every buffer Mesa makes takes one of both, so
  gaze with a few tabs, frame and Mesa took them all, and the page of minecraft.net
  broke: Mesa got no buffer and read through an empty pointer. The log now says when
  either is full, and names a GPU call that fails the same way again only once. The
  test `memfds` keeps 600 memfds at once.
- `/dev/kvm` broke on a CPU with VT-x: the vmx brick wrote the guest's registers into
  the linux brick's memory, which the wall forbids. It now runs the guest from a copy
  in its own memory, and the linux brick takes the registers back when the guest stops.

## 0.0.379

Made and tested on Brix OS itself, on the Dell, but for the three tool cures at the end.

- A disk with files that grew had less room than `df` said. A growing file gets up to twice
  its size as room, and kept it for good. When a new file finds no place, each file with
  over 2 MiB to spare now keeps 1 MiB and gives the rest back.
- A program can send up to 2006 bytes in one datagram to its own machine; it was 1472.
  QEMU's cable between two guests is such datagrams, and lost every full frame, so a new
  connection in the `flood` test sent 0 bytes.
- Both names of the graphics card, `card0` and `renderD128`, say which PCI card they are.
  One was wrong, so gaze could not match the screen: 61 pictures a second, now 119 (test
  screen).
- The CPU boost at the start of a scroll (0.0.373) is out: nobody could feel a
  difference, and it cost about 4 W while it was on.
- Tags can be changed in tfsd's folder: move a file into `tag/NAME` to tag it, remove it
  there to take the tag off. `mkdir` under `tag/` makes a tag. Its folders have a date now.
- A folder can be renamed in place while a FUSE program runs. Before, each folder rename
  outside its folder failed too, and `cargo` could not make its build folder.
- A text file opened in pointer comes up in scribe. No editor was named at the login, so
  pointer tried vim, which is not here.
- The test suite no longer waits for ever when a QEMU ends at once.
- A program that asks which CPUs it may use (`sched_getaffinity`) hears one, as `nproc` says.
  It got "no such call", and QEMU's libraries warned at every start.
- `tools/nextput` refuses an image and a map from two different builds.
- Idle cost: none. The files are walked only when a new file finds no place.
- New: `setsid` (the `nohup` program under a third name). fleet starts each session's
  window through it, so on Brix OS Enter on a session said "No such file or directory".
- A socket bound or connected inside the machine now says its address is 127.0.0.1. It
  gave the network card's address before.
- The file for the CPU's heat says "no such device" where the CPU has no such counter. It
  showed a made-up number.
- New call: `waitid`. glibc uses it to clear away a program that could not be started.
  fleet had gathered 19 such dead entries in half an hour.
- The suite allows for a CPU made in software, which is slow and loses timer ticks: longer
  waits for the mmap test, wider limits for the clocks, and one check less.
- `cp` keeps a file's rights, so a copied program can still be run.
- `touch` sets the time of a file that is there. It did nothing to such a file before.
- `fat` reads clusters that lie side by side in one go, up to 64 KiB at a time.

## 0.0.378

The KVM brick's second step: the guest has memory of its own.

- The guest of the vmx brick gets four pages through a second set of page tables
  (EPT), and nothing else of the machine. It starts as a PC does: 16-bit, no paging.
- It leaves a mark in its memory, which the brick then finds there. Then it reads an
  address outside its memory. The CPU stops that read and hands the guest back.
- The log line is now "vmx: a guest ran in memory of its own; its read outside was
  stopped at: 00020000". A CPU without EPT says it cannot give a guest such memory.
- Next: the `/dev/kvm` file, with the calls QEMU makes.
- Idle cost: none. The brick does nothing until `/dev/vmx` is written.

## 0.0.377

The first step of a KVM brick, so the test suite can run at full speed on Brix OS itself.

- A new brick, vmx, switches on the CPU's own way to run a guest machine (Intel VT-x).
  A write to `/dev/vmx` makes it run a guest of three instructions once, and the log
  says how it went: "vmx: a guest ran and came back; why it ended: 00000012".
- VT-x is on only while that guest runs, so a machine that never asks pays nothing.
- The guest still runs on the brick's own memory. A guest behind a wall of its own,
  and the `/dev/kvm` file QEMU asks for, are the next steps.
- Idle cost: none. The brick does nothing until `/dev/vmx` is written.

## 0.0.376

Three faults the Brix OS session found on the Dell and cured there, and two tools.

- After the wifi card joined its network again, nothing reached the outside. The join
  forgets the router's MAC, and it was asked for again only when the address changed.
  With the same address back, every packet went to all cards, and a router drops those.
  The tcpip brick now asks for the router's MAC while it does not know it, once a second.
- A new file could get "no room" with 594 MiB free: a file asked for twice its size in
  one stretch, or nothing. The spare room now shrinks to a half, a quarter and none.
- Beside a busy program the clock stood still for 10 ms of every 20, and sleepers woke
  10 ms late. A program that a tick cut off asked to run again before the timer brick
  had sent that tick. What waits in the queue now goes first. New test `test/still.asm`.
- `head -c` reads only the bytes asked for. It read the whole file first, so
  `head -c N /dev/urandom` never ended and took the machine's memory.
- `cat` passes bytes as they are, and what comes in goes out as it comes. It changed
  bytes that are no text, and showed nothing before its input ended. (Simpler a7eff37)
- `wc -c` counts bytes, read in steps. It counted letters, so 3000 random bytes came
  out as about 2250.

Still open: one program that reads without end can still take the whole machine.

## 0.0.375

The test suite ran on Brix OS itself for the first time, from end to end, in QEMU with
no KVM. What it needed was found and written on the Dell by the Brix OS session.

- The linux brick has named pipes (`mknod`, `mkfifo`), `kill(pid, 0)` says when a program
  is gone, paths through `/dev/fd/N`, `AT_EXECFN`, file locks for QEMU, extended
  attributes that answer "none", and `chown` as a call that does nothing.
- The clock a program reads moves in steps of a nanosecond, from the APIC timer's count.
  It moved in steps of 1 to 12 ms, and QEMU's guest clocks stood still between them.
- The timer brick, started anew, hears its interrupts again when it picks the HPET.
- `tools/mkcrypt` and `tools/brixsync` take AES from OpenSSL's library, so they run where
  Python has no `cryptography`. 2000 random blocks give the same bytes as before.
- The suite: one image of the files for a whole run, large test disks served by
  `test/holes.py` where files have no holes, and longer waits without KVM.
- A file write that fails stops a tool with a message. `cp` on a full disk left an empty
  copy and said nothing (Simpler a856a0d).
- `tr` reads `\r` and octal codes such as `\12`, a range may start and end in one, and
  `-c` takes the characters not in the set. `tr -d '\r'` removed every r.
- The push sends `cat`, `cp`, `mkfs.vfat` and `sfdisk` from Linux too.

Known and open: `cat` reads its input as text and writes only when it ends, so two bytes
in a binary file can change. The suite on Brix OS uses Linux's `cat` until Simpler can
read and write bytes as they come.

## 0.0.374

- `rm`, `mv`, `cp` and the other tools written in Simpler keep no undo copy of a file
  larger than 1 MB. Files live in memory here, so the copy of a deleted film cost its
  whole size until the next `rm`. Brix OS sets `SIMPLER_KEEP_MAX=1048576` for every
  program it starts; Simpler on other systems keeps its 16 MB.
- The tools in `programs/` are built anew with that Simpler.
- The suite can run without KVM (`ACCEL="-accel tcg"`), as it will on Brix OS itself.

## 0.0.373

Found, written and measured on the Dell by the Brix OS session; tested here in the suite.

- A new Brix OS can be installed from Brix OS itself when its files are in another
  system's disk. `make install` puts it in the files' place, and the one on the boot
  disk starts it: once, and then each time after `tools/nextput good` (`next.asm`).
  Never run on real firmware yet.
- frame's own buffer goes on the panel, so the screen brick's copy of each picture is
  gone: a plain GL window at 120 a second draws 8.32 W where it drew 9.01 W. It needs
  frame 0.1.77 (GTK programs hear of a picture when the flip is taken) and `flush = 1`.
- The first second of a scroll no longer drags: the CPU gets energy setting 32 for
  2 s from the second picture after a rest of 150 ms. Typing gives none.
- The Copilot key reaches programs (scan code 0x6E is key 193); it goes to workspace 10.
- The opening terminal has workspace 9, and fleet is alone on 10.
- A file that grows into the free place after it stays where it is, and a small file's
  free rest starts in the piece its bytes end in. Copying a 2 MB file with little memory
  free works again (open since 0.0.372). The Dell has not run it yet.

## 0.0.372

All of this was found, written and run live on the Dell by the Brix OS session.

- The dark screen draws 1.05 W where it drew 1.50 to 1.59 W: the panel's power is cut
  in the dark from the start (`p2`; `echo p0 > /dev/backlight` turns it off). A panel
  without power needs the whole link training and must be told the right speed. The
  Dell's panel names 2.7 Gbit/s but runs at its own table's third speed, which left
  the screen blank before.
- If the link does not lock, the power is cut and tried once more. Proven with a wrong
  speed given on purpose.
- The touch row above the keys goes dark when the screen dims: about 0.07 W.
- The status bar shows the level the screen has after it dims or lights by itself.
- `tools/swap base` froze the Dell: the base sent message 31 as one no brick hears, and
  31 is CORE since 0.0.269, so a sleeping core started on page tables at address 0. The
  base now sends BUS_SHOWN, and `test/doors.py` refuses a bare number there.
- A brick in ring 3 can be swapped live.
- "No space left" came with a quarter of the room free. Free places next to each other
  now become one, a file takes only the room it needs from a free place, and the last
  file can move when it grows.
- A folder can be renamed (it said EXDEV before, so `mv` copied it).
- A folder's date moves when a file in it is made, removed or renamed. fleet reads a
  folder again only then, so new items never reached the phone.
- The last 256 file lookups are remembered: a search walked all 17000 entries.
- A program that lists a folder while it deletes in it skips no name.
- `tools/keep` can keep the base too.
- git can fetch over https (`git-remote-https` is on the disk).
- Known and open: with under about 40 MB of memory free, copying a 2 MB file can fail
  with "no room". A free place's header then takes a whole 2 MiB piece of memory.
  The Dell has gigabytes free. The suite's copy check uses a 600 KB file until it is cured.
- `tools/keep BRICK...` keeps bricks that were swapped in live, with no install. Their
  sources and the running build's map go to `~/.next/bricks`, and `tools/keep --start`
  swaps them in again after a restart, once the login's passphrase is given. Another build
  skips them, and so does the start after one that died within ten seconds of its swaps.
  On the Dell two bricks came back in 4 seconds, behind deck.

## 0.0.371

- A session that builds a frame on Brix OS can try it without a new release: an
  executable file at `~/.next/frame` is started at the next login, once. The launcher
  renames it to `frame.tried` first, so a frame that breaks costs one login and the
  start after it is the shipped frame again. To keep it, the file is put there again.

## 0.0.370

- A program's first batch on the render engine now starts from a clean state: the one the
  chip saved after the graphics brick's own small batch, which `/etc/rc` runs at the start.
  Before, nothing was loaded, so the engine kept what the program before it had set. One
  gaze start in 214 hung on that on the Dell; 614 starts with the change gave none. The
  Brix OS session found it and wrote the patch.
- The engine reset of 0.0.369 ran for real on the Dell when that hang came: the engine
  came back, 143 starts after it ran clean, and the chip slept again.
- The graphics brick's two short waits let the core doze (TPAUSE) where they read a port:
  12.54 to 12.67 W while a page scrolls against 12.76 to 13.06 W, at the same rate. The
  Brix OS session's patch.

## 0.0.369

- frame 0.1.76 with `flush = 0`: frame no longer writes the screen buffer from the CPU's
  cache back to memory after a paint. The screen brick copies that buffer with the CPU, so
  the step did nothing here. A full picture took 1.43 ms against 1.71 on a scratch frame
  on the Dell. The Brix OS session wrote the patch.
- A graphics batch did not end on 0.0.368, and the chip stayed awake until the restart,
  at about 3 W more. The cause is not found. The brick now resets the engine of such a
  batch, that engine alone: the batch counts as one that did not run, its queue starts
  anew, and the chip can sleep again. If the engine does not come back, the brick stops
  running batches, as before.
- The brick's report of a hung batch has one more line: the batch that ended before it,
  how long the engine stood idle between the two, and whether the chip was woken for it.
  On loan until the cause is known.

## 0.0.368

- frame 0.1.75: wide rows go to the screen buffer with streaming stores, so the buffer's
  lines are no longer read into the cache before they are written. The Brix OS session
  wrote the patch on the Dell: its copy test went from 1.1 ms to 0.8 ms a picture.
- `borrow` is off again: it tore the page in gaze on the Dell. The cause is not found.

## 0.0.367

- frame 0.1.74 with `borrow = 1`: a GL window is shown from the program's own buffer, so
  one of the two copies of each picture is gone. A third of frame's own time went to that
  copy while a page scrolled in gaze.
- Graphics chip: the gpu brick looks 300 times for a batch's end right after its start.
  On the Dell every batch ended in those looks: 104 pictures a second where 98 were.

## 0.0.366

- Graphics chip: after each batch the gpu brick waited 0.2 ms, holding the only core, for
  the chip to save its state. That wait now counts from the batch's end and is taken
  before the next batch starts, when most of it has passed already. While a page
  scrolled, the brick used a third of the core this way.

## 0.0.365

- Saved files: the check of the file list in memory runs only when a save has something
  to write. Since 0.0.361 it read every file's header once a second, also at rest.
- Network: the checksum adds 8 bytes a round, where it added 2, for every byte sent
  or received.

## 0.0.364

- Short sleeps end on time also while another program runs. Before, the timer woke
  sleepers only every 10 ms as long as any program kept the CPU busy. A browser that
  times its pictures with an 8 ms sleep then drew 100 a second on a 120 Hz screen.
  A tick of CPU time is still 10 ms: the shorter wake-ups count none.
- gaze 0.3.77 draws pages at the screen's rate (`GAZE_FULL_RATE=1`, set by the
  session when the graphics chip draws). WebKit held pages near 60 a second.

## 0.0.363

- 120 pictures a second for gaze: frame 0.1.73 with `frame_sync = 1` in its settings.
  GTK drew 60 times a second on a timer of its own, whatever the screen's rate. It
  follows the screen only when it is told when each picture got there, and frame
  now tells it. A GTK 4 test window went from 60 to 120 pictures a second on a test
  frame. The Dell's own number is still to be read.
- frame's clock tick counts in microseconds. It was 8 ms at 120, which is 125 a
  second, so a GL window got 123 pictures a second on a panel that shows 119.8.

## 0.0.362

- Saved files: the "damaged file" line after a power-off was a false alarm, and no
  file was lost. The load read the word after the last file, which should be 0. That
  word can lie in a 2 MiB piece that never got memory, and such a piece is never
  saved. A ciphered place then gives random bytes there. The load now stops at the
  bytes in use and does not read that word.
- Touchpad: the first try waits 100 ms for the pad's answer to its reset, where
  0.0.361 waited a second on every start. The Dell's pad never gives that answer and
  is ready anyway. The second try waits 500 ms, the third a second.
- Idle cost: none. Both run once, at start.

## 0.0.361

- Touchpad: the start waits 60 ms after power on, waits up to a second for the pad's
  answer to its reset, and tries power on and reset up to three times. On 0.0.360
  one start in two failed: the pad gave no bytes right after its reset.
- Each try leaves a line: `touchpad: reset try 1: answered after 12 ms`.
- Saved files: an entry that is damaged but has a sane length is dropped alone, and
  the files after it load. Before, every file saved after it was lost.
- A damaged entry is told with its place, the check it fails and its first words.
- Before each save the list is checked in memory. Damage found there is said and
  noted on the disk, and the next start says so. That tells damage made by the
  running system from damage made by a save or the disk.
- Idle cost: none. The check reads each file's header once per save, and a save
  runs only when a file changed. The touchpad's waits run once, at start.

## 0.0.360

- frame 0.1.71: the panel's real size now reaches programs. frame 0.1.70 read it
  only in its `--modeset` test mode, not where the server itself picks the panel,
  so 0.0.358 and 0.0.359 still said 508 x 286 mm and WebKit kept its 60 Hz timer.
- Idle cost: none. The size is read once, when frame takes the screen.

## 0.0.359

- ferry 0.3.2 as `/bin/ferry` (was 0.3.0): its log names each file it sends, and a
  folder that was never synced on this machine is made and filled.
- A folder that was synced before and is gone now is skipped with a log line, and
  the other folders sync on.
- Idle cost: none. ferry sleeps until a file changes, as before.

## 0.0.358

- frame 0.1.70: programs are told the panel's real size in mm, the one the card's
  connector gives (300 x 190 here), where frame said 508 x 286 for every screen.
- Why: WebKit finds its screen on the card by that size. With two sizes it found
  none, and gaze drew on its own 60 Hz timer although 0.0.357 answers the wait.
- Idle cost: none. The size is read once, when frame takes the screen.

## 0.0.357 - a "next picture" wait for WebKit

- `/dev/dri/card0` answers WAIT_VBLANK: a program sleeps until the screen's next
  picture, counted from the clock. WebKit paces its drawing by this call; without
  it gaze drew on a 60 Hz timer of its own.
- The card is under `/sys/dev/char/226:0` too, where WebKit looks for the screen.
- `echo r120 > /dev/backlight` says how many pictures a second the screen shows
  (30 to 240, 60 at start). `/etc/rc` sets 120, as Brix OS's framerc does.
- Its cost: one wake a picture while a program waits, none at rest.

## 0.0.356 - a program's start time in /proc/PID/stat

- The 22nd field of `/proc/PID/stat` is when the program was made, in 1/100 s
  since boot. It was 0, so fleet could not tell a new program from an ended one
  that had the same pid in an earlier boot's session file.

## 0.0.355 - file dates come along, and cmdline has every word

- `tools/brixsync push` carries each file's date. Before, nearly every file in
  the place had the date 0 (1970), so fleet showed a session's age as 20812 days.
- `/proc/PID/cmdline` has the words a program was started with, read from
  the program's own memory (2048 bytes at most). It had the name alone, so fleet could not match `claude --resume ID` to
  its session and showed it as off.

## 0.0.354 - an endless stat, and /proc/PID as a folder

- `stat` lost its place in the format when its 4096 byte buffer was written
  out, and then ran for ever. `ls -la` of a folder with many files never ended,
  and a broken-off `ls` left a `stat` behind that drew about 1 W.
- `/proc/PID` is a folder while that program runs. fleet asks for it to see
  whether a session's program is alive, and showed every session as off.
- `/proc/stat` has a `btime` line: when the system started.

## 0.0.353 - ferry's folders are made at boot

- `/etc/rc` makes `~/.transfer` and `~/.fleet/relay` before it starts ferry. On
  0.0.352 the relay folder was missing, so ferry ended at boot and nothing synced.
- The screen brick may send its one log line. The base refused it ("screen may
  not send a message of type 2"), so a panel that missed a picture went unlogged.

## 0.0.352 - tfsd takes saves through its folder

- Under `files/` a program can make, write, cut, rename and remove files, and
  make folders. A file's new bytes stay in memory while it is open; its close
  adds one record and one commit to the image, so old bytes are never written
  over and a power cut loses that save alone.
- A renamed file keeps its tags. `tag/`, `type/` and a snapshot stay read only.
- Two more checks in the suite: the saves as programs see them, and the same
  image read back by `tfs` with every record whole.

## 0.0.351 - tfs and tfsd: files with tags, first version

- `tfs` (in Simpler) keeps files with tags in one image file: one fixed path per
  file, tags from a short list, a tag under wider tags, views by tag, type and
  month. A save adds records and one commit, so it never writes over old bytes;
  every record has a checksum, and a named commit is a snapshot.
- `tfsd` (assembly, about 19 KB) shows such an image as a folder through FUSE,
  read only: `files/`, `tag/NAME/` and `type/EXT/`, each the tree the paths make.
  It is an ordinary program, outside the base. It sleeps in one read, so it
  costs nothing while nobody asks.
- Two checks in the suite. Nothing uses an image yet: your files stay where
  they are.

## 0.0.350 - frame 0.1.69, told to run at 120

- frame 0.1.69 has a `refresh` key: the rate programs are told the screen has, and
  the clock tick that gives waiting pictures their turn. Brix OS sets it to 120.
- On a scratch frame 40 pictures take 315 ms at 120 against 618 ms at 60. What it
  costs in watts while scrolling is read on the laptop.

## 0.0.349 - ferry starts at boot

- `/etc/rc` starts ferry when the files' place brings its settings, so the transfer
  folder syncs with no command typed. Measured on 0.0.348: no extra watts at rest.
- The home files no longer carry Syncthing: it has no other device left to talk to.

## 0.0.348 - inotify

- The linux brick answers inotify: `inotify_init`, `inotify_init1`, `inotify_add_watch`
  and `inotify_rm_watch`. A program that watches a folder reads a new file, a write's
  close, a rename, a delete, a folder made or removed, and the watched folder's own end.
  ferry 0.3.0 needs it: on 0.0.347 it ended at once with "Function not implemented".
- Limits: 4 inotify queues of 4 KiB, 128 watched folders, the brick's own files only
  (a FUSE program's folder is not watched). A full queue says IN_Q_OVERFLOW once.
- Test: `inot` (test/inot.asm) makes each change and reads each event; the same file
  gives the same answer on Linux.
- Cost at rest: none. With no watch, each create, close, delete and rename costs one
  compare more.

## 0.0.347 - ferry 0.3.0

- `/bin/ferry` is ferry 0.3.0. Since ferry 0.2.0 each folder has its own key, so the
  0.1.0 in 0.0.346 could not read what a newer ferry sent.
- Test: the start check looks for the new version.
- Cost at rest: none while it does not run.

## 0.0.346 - ferry, the Fe2O3 file sync, is in /bin

- `/bin/ferry` is ferry 0.1.0, built static. It keeps folders the same on several
  machines through one relay; `~/.ferry/config` names the relay and the folders.
- Test: it starts and says its version. A sync through a relay is first run on the Dell.
- Cost at rest: none while it does not run.

## 0.0.345 - On battery the CPU weighs saving more

- On battery the CPU's energy setting is 192; with a charger in, or with no battery, it
  is 128 as before. On the Dell gaze scrolled at 60 pictures a second both ways, and
  drew 12.62 W at 192 against 13.31 W at 128.
- `echo e128 > /dev/cores` sets it by hand, and it stays; `echo ea > /dev/cores` lets it
  follow the charger again.
- Test: the knob's check takes "ea". QEMU has no battery, so the change itself is first
  run on the Dell.
- Cost at rest: one compare every 5 s, in a check that ran already.

## 0.0.344 - The bar's CPU reading every 10 s, and a knob for the energy setting

- The bar reads the CPU's load every 10 s, as on Linux, where it read every 4 s. Each
  reading drew the bar again, which ends the panel's rest.
- A trial: `echo e192 > /dev/cores` sets the CPU's energy setting on every core (0 speed
  first, 255 saving first, 128 at start). The first core takes it at once, each other
  core when it next takes a thread. Nothing is written until that write.
- Test: the number is taken or refused; the core checks run with it set.
- Cost at rest: none. One compare each time another core takes a thread.

## 0.0.343 - The map on the boot disk is named brixmap

- The base reads `\brixmap` and `\brixstore` from the boot disk. A boot disk written
  before this release has `\slopmap` and `\slopstore`; the base reads those when the
  new names are not there.
- `tools/mkplace` and `tools/mkstick` write `build/brixmap` and `build/brixstore`.
- `tools/brixsync` says "the place" where it said "the stick": on the laptop the files
  go to a file on the disk, not to a stick.
- Test: one check boots with the map under its old name.
- Cost at rest: none.

## 0.0.342

- The login screen shows the name alone: the line "Simple Lego Open Project OS" under
  it is gone, and the name sits in the middle (it was laid out for six letters).
- Cost at rest: none.

## 0.0.341

- The user is `brix` and the home folder is `/home/brix` (they were `slop` and
  `/home/slop`). The login screen's own password is `brix`; a password of your own
  from `make homefiles PASS=1` stays as it is.
- Saved files move by themselves: `tools/brixsync` reads a file saved under
  `/home/slop` as one in `/home/brix`, and the next push writes it back under the new
  name. A path that starts with `/home/slop` still reaches the home folder, for a
  saved line or a config that has it.
- An older Brix OS started on a place pushed by this one finds its home folder empty.
- roam 0.1.14: its texts say Brix OS.
- Cost at rest: none. Each path a program opens gets one compare of 8 bytes more.

## 0.0.340

- The rename goes on: the repo is `isene/brix`, the base is `brix.asm`, the images are
  `brix.efi`, `brix-bare.efi` and `brix-desk.efi`, and the tools are `tools/brixsync` and
  `brix-greet`. The host name is `brix` and the small shell's prompt is `brix> `. A new
  stick gets the label BRIX; `mkstick --update` takes a stick with the old label too.
- Kept: the user `slop` and its home, the boot disk's `\slopmap` and `\slopstore`, and
  the marks inside a files' place, so every disk and stick made before still works.

## 0.0.339

- SlopOS is now **Brix OS**: one brick, several bricks, all the Brix. The screen's first
  line, the shell, `uname`, the login screen and every text say the new name. The files,
  the folders on the boot disk and the repo keep the name slopos for now, so nothing that
  starts the system changes. The entries below keep the old name.

## 0.0.338

- New dim times written to `/dev/backlight` count from that write. They counted from
  the last key, so a write after a long rest made the screen go dark at once.

## 0.0.337

- A trial, off unless asked for: the panel itself goes off while the screen is dark.
  With the backlight at 0 the panel still shows a black picture, and that is the
  0.5 W between SlopOS dark (1.52 W) and Linux with its screen off (0.97 W).
- `echo p1 > /dev/backlight`: at the dark step the panel is told to sleep. `p2`: its
  power is cut as well. `p0`: neither, as at start. A key, a touch or a new level
  brings the panel back: the chip trains the link again by ending self refresh, and
  the log says whether the panel's link locked.
- Not tested: QEMU has no such panel. The first run on the Dell is the test, and a
  screen that stays dark needs the power button.
- Cost at rest: none while the trial is off.

## 0.0.336

- bare 0.2.63. After Up, Home and Delete to an empty line, the next Up loaded the
  same history line but drew nothing, so the line was there unseen. That was the
  "screen that stopped following" of 0.0.332: a fault in bare, not in the timer or
  the panel.
- Also in that bare: Home, End and Delete work on a line wider than the screen.

## 0.0.335

- At rest the timer sleeps up to 500 ms again, as in 0.0.332: 3 wake-ups a second
  for 12, and about 0.1 W less. On 0.0.334 a held Delete followed on the screen in
  six tries of six at 500 ms, so the stale screen was not the timer's doing.
- The log line of 0.0.334 showed once, at boot: the panel does miss the word that a
  new picture came. The second word 20 to 40 ms later stays.

## 0.0.334

- A trial cure for the held Delete key whose screen stopped following. The screen
  brick tells the panel about a new picture before it draws. A panel that is just
  going into self refresh may miss that, and then shows its old copy until the next
  picture. Now the brick tells it once more, 20 to 40 ms after the last picture.
- If the panel shows its own copy that soon, it missed the first word, and the log
  says so once: "screen: the panel kept its own copy after a new picture". That line
  is the proof or the disproof of this guess.
- Cost: the screen brick hears each TICK (one compare), and asks for two ticks 20 ms
  apart after a picture. Nothing more at rest.

## 0.0.333

- The timer's longest sleep is 100 ms again. With 500 (and with 250) a held Delete
  key in glass deleted the characters but the screen stopped showing it until the
  next key. Something on the way to the screen waits for a TICK; until that is
  found, 100 stays. `echo 500 > /dev/tick` still saves the 0.11 W by hand.

## 0.0.332

- At rest the timer sleeps up to 500 ms, where it slept 100. On the Dell that is 3
  wake-ups a second for 13, and 2.60 W for 2.71 W. A brick that needs the timer
  sooner still gets it. The brightness keys and a USB keyboard's first key can come
  up to half a second late. `echo 100 > /dev/tick` is the old way.

## 0.0.331

- A key, a pointer move or a finger report wakes only the programs that read the
  keys or poll a device. Before, each one woke every sleeping thread, 100 times a
  second while a finger moved.
- A battery reading wakes only the program that asked for it.

## 0.0.330

- On battery the screen dims to a tenth after 3 minutes with no key, pointer move,
  finger or sound, and goes dark after 6. The first key or touch brings the level
  back. `echo d180 360 > /dev/backlight` sets the two times in seconds; 0 is never.
  A line like that in /etc/rc makes it last.
- The gpu brick no longer looks for a batch's end right after its start. On the
  Dell that gave 59.0 pictures a second at 11.54 W, against 57.7 at 13.05 W with
  100 looks. `echo p100 > /dev/gpu` brings the looks back.

## 0.0.329

- The base's PCI door reads every part of a card again. Since 0.0.326 it read each
  part as part 0, so on the Dell the wifi brick found no card, the touchpad stopped,
  and chips stayed awake: no wifi and 4 to 11 W.
- wifi: 0.0.328's changes to the key messages, the lent count and the random
  numbers are out until a boot on the Dell has shown wifi works. The check of a
  network name's length stays.

## 0.0.328

Fixes from the second review round, which read 0.0.327.

- A program that died in a read of the disk or a stick could leave the next save
  with no end. The first fix for this looked at the wrong flag.
- wifi: a network name over 32 bytes is refused. Key message 3 is taken only after
  a message 1 of the same join, and only with that message's nonce.
- wifi: a frame the base refused is no longer counted as lent.
- crypt: a disk request the base refused no longer leaves the brick busy for ever.
- tcpip: a new network forgets the last one's hosts and gateway, and a keepalive
  question gets its answer.
- A FUSE file name that is too long is refused. A read of an eventfd wakes on
  eventfd writes only.
- Small: a TEXT message with no length, a serial port that is not there, the sensor
  hub's reset count, a CPU that gives no random number.

## 0.0.327

Twenty more fixes from the read-through, each checked in the code first. None has a
test of its own; the suite covers the paths.

- `pipe2`, `socketpair`, `connect` and `/dev/ptmx` give back what they took when a
  later step fails. Before, a loop of failed calls used up every channel and open file.
- `mmap` at a fixed place checks the fd before it zeroes anything, and lets a shared
  piece go where it zeroed it for every program that shared it.
- A shared map over a private piece lowers the owner's count of pieces.
- A packet write reads all its buffers before the size goes into the ring.
- `close` takes the fd out of the program's epoll sets.
- `execve` with a shared fd table (CLONE_FILES) gets its own copy; a slot whose fd
  table is still in use is not handed out.
- A path over 255 bytes says ENAMETOOLONG where a file of half that name was made.
- A file replaced by `rename`, emptied by O_TRUNC or moved gives its old memory back.
- `sendmsg` takes its queued fds back when the write fails.
- futex: a wake reaches waiters in another program on a shared word; REQUEUE and
  CMP_REQUEUE wake all waiters where they said ENOSYS.
- Graphics: a batch or a GPUDONE lost on a full message queue no longer leaves a
  waiter for ever; the same when the chip's brick breaks. SYNCOBJ_WAIT checks its list
  again after each sleep. VM_DESTROY keeps the tables once an engine stood still.
- With 2 in `/dev/cores`: a thread that came home is counted once.
- Idle cost: none. `close` of a file's last fd adds one pass over the program's fds.

## 0.0.326

Fixes from a read-through of the linux brick, the gpu brick and the base. Each was
checked in the code first. None has a test of its own yet; the suite covers the paths.

- A program that ends during a disk call (`/dev/stick`, `/dev/boot`) no longer leaves
  the disk held. Before, no save ran until a restart, and `sync` never ended.
- `execve` from a program's main thread ends its other threads first.
- `fcntl(F_SETFL)` keeps O_APPEND.
- `rename` of a file onto a folder's name says EISDIR.
- A Linux program that faults at a high address is no longer taken for a ring 3 brick.
- A fault in ring 0 while a ring 3 brick's tables are in use goes back to the usual ones.
- `pci_put` and `pci` refuse a setting over 0xFF.
- `timerfd_settime` wakes a thread that sleeps in poll on that timer.
- `/proc/ps` stops when its text is full (about 250 programs).
- A chip bind with an offset past the object is refused before the sum can wrap.
- A futex wait with a real-time limit before the boot times out at once.
- A sleep under 1 ms sleeps 1 ms; it came back at once before.
- The chip's own test does not start while a program's batch runs.
- Idle cost: none. The timer wake adds one pass over the sleepers per `timerfd_settime`.

## 0.0.325

On the Dell, 0.0.324 drew 58.8 pictures a second at 13.15 W. The gpu brick took 14.8
of the 60 seconds, most of it looking for a batch's end right after its start.

- For one measuring run: `echo p25 > /dev/gpu` sets how many times the gpu brick
  looks for a batch's end right after its start (100 from boot, `p0` for none), and
  `echo c > /dev/gpu` puts its counts in the log without running the brick's test.
  A boot is as before.

## 0.0.324

On the Dell, 0.0.323 with frame 0.1.68 drew 57.3 pictures a second (48.1 before), at
13.51 W. In a third of the samples 58 to 77 threads were set to run at once, and the
linux brick took 22.8 of the 60 seconds.

- A write to an eventfd wakes only the programs that wait in poll or read an eventfd.
  It woke every sleeper: a browser's threads wake each other through eventfds all the
  time, and each write set all threads asleep on a lock or a clock to run for nothing.

## 0.0.323

On the Dell, 0.0.322 drew the same 48 pictures a second as 0.0.321 for 7.07 W in
place of 12.82 W, with the first core 80% idle. What held it at 50 was frame's clock.

- `programs/frame` is frame 0.1.68. SlopOS's screen sends no "picture shown" event,
  so frame gives waiting GL pictures a tick from its clock. The 16 ms ran from when
  the wait began; a page that draws for 4 ms got a picture every 20 ms. They now run
  from the last tick: 62 a second at most.

## 0.0.322

The samples of 0.0.321 on the Dell (gaze scrolling, chip at 1350 MHz): frame slept in
poll 94% of the time, yet in 250 of 396 samples every program that waits in poll was
set to run at once. The linux brick took 23 of the 60 seconds.

- A chip batch's end no longer wakes programs that wait in poll. Since 0.0.317 it woke
  those that wait for the chip, and also every poll on a file that is no pipe or
  socket: some 25 programs, 190 times a second, each looking again for nothing.
  Nothing poll reports changes when a batch ends.
- The touchpad brick sets touchpad mode again five times at most (0.0.321 had no
  limit, only its log line had one).

## 0.0.321

On the Dell, 0.0.320 drew 13 pictures a second with no speed asked of the chip, 43 at
800 MHz, and 50 at both 1350 and 2250 MHz. At rest the ask cost nothing (2.69 W).

- The gpu brick asks the chip for 1350 MHz from boot (`GP_SPEED`, 81 steps), at each
  batch's start as before. A write of `s` and a number to `/dev/gpu` still changes it,
  and `s0` stops the asking. Cost at rest: none, as no batch runs then.
- The touchpad brick counts reports that are no touchpad report. After 8 in a row it
  sets touchpad mode again and says so (five times at most). On the Dell the pointer
  once stood still while the pad still sent reports; a pad that resets itself sends
  mouse reports, which the brick dropped without a word. Not yet seen to be the cause.
  The test image plays eight such reports and looks for the line.

## 0.0.320

The chip's speed line of 0.0.317 gave the cause of the low picture rate on the Dell:
the chip ran at 200 MHz (12 steps of 16.67 MHz). It says itself that it can do 800
to 2250 MHz, and Linux gives it that range. SlopOS asked for nothing.

- A write of `s` and a number to `/dev/gpu` (`echo s135 > /dev/gpu`) makes the gpu
  brick ask the chip for that speed at each batch's start, in steps of 16.67 MHz and
  within what the chip says it can do. `s0` stops the asking. Nothing is asked until
  such a write, so a boot is as before: this is for one measuring run on the Dell.

No test reaches the chip: QEMU has none. `make test` runs a batch after such a write.
Idle cost: none.

## 0.0.319

- Wifi has an off switch. A write of `off` to `/dev/wifi` (or `wifi off`) makes the
  card leave its network and sleep, with no tries by itself, until another write
  (`wifi again`, a join). `/dev/wifi` then reads an empty line and `off`.
- roam 0.1.13 uses it: `d` (leave) and `w` (radio) switch wifi off, `w` or Enter
  on a network switches it on. Metered marks, VPN and `--watch` stay out: SlopOS
  counts no data per network and runs no VPN.

`make test` checks the switch with no card. With a card the brick stops as it does
for a new `/etc/wifi`; that part is not tested on the air. Idle cost: none.

## 0.0.318

- `script` (util-linux) never ended after its program had: it stayed asleep, the
  child ended but not asked about. A signalfd's read gave 128 bytes with only the
  signal's number. It now names the child, says that it ended by itself or by a
  signal, and with what. script acts only on a record that says "ended".
  `make test` checks the record (chld's sixth letter); Linux gives the same.
- roam 0.1.12: on no network, `r` asks the wifi brick for a new scan. Before, a
  network that came up after boot was found only by a reboot. Not tested on the air.

Idle cost: none.

## 0.0.317

Three waits that a measuring run on the Dell showed, while a page scrolled in gaze
on the chip (15 pictures a second, the first core idle 40% of the time):

- The gpu brick looked for a batch's end in a loop for 2 ms and more. Meanwhile no
  program got a system call done: the brick had the first core 41% of the time.
  It looks for some 0.2 ms now, and the timer's SOON does the rest each ms.
- Each batch's end woke every sleeping thread, some 100 on a desktop, 60 times a
  second. Only threads that may wait for the chip wake now.
- frame, about to read a picture, waited until the chip had no batch at all, also
  those handed in after its call. It slept two thirds of the time. It waits for
  the batches handed in before its call now.
- On loan: the count line of `/dev/gpu` has a second line with the chip's speed at
  a batch's end (last, most), what is asked of it, and its range.
- No test reaches these: QEMU has no chip. Idle cost: none.

## 0.0.316

- Short waits end on time. The timer could wake the CPU only on a 10 ms grid, so a
  program that slept 2 ms slept 10. A brick may now ask the timer for 1 to 9 ms, and
  the timer says `SOON` when that time is up. A hundred sleeps of 2 ms took over
  1 s; they take 0.2 s.
- The linux brick asks so when the first program due wakes in under 10 ms. The gpu
  brick looks for a batch's end every ms after its first 2 ms, where it looked every
  10 ms. The count line of `/dev/gpu` has three numbers now: fast, soon, by TICK.
- After a long timer period several TICKs come at once, and the linux brick's clock
  lagged until the last one. Each TICK now names the last one's time. Twenty sleeps
  of 100 ms woke the CPU 28 times; they wake it 20 times.
- Idle cost: none. A wait under 10 ms cost one wake-up before and costs one now.

## 0.0.315

- The chip's interrupt of 0.0.313 and 0.0.314 is taken out. The trial on the Dell
  drew a page for 60 s, but the chip's interrupts did not arrive (line 16 did not
  rise), and the laptop froze hard a little later, when the chip went to rest. The
  same had happened on 0.0.313. The gpu brick is that of 0.0.312 again.
- Kept, on loan: a write to `/dev/gpu` prints how programs' batches ended so far,
  fast or by timer. On the Dell 1740 ended fast and 1125 at a TICK in one minute.
- Idle cost: none.

## 0.0.314

- The chip's interrupt of 0.0.313 is off until asked for: `echo irq > /dev/gpu`
  switches it on from the next batch. With 0.0.313 the Dell froze hard soon after the
  login (its light blinked a fault code); no log of that boot was saved, so the
  cause is a guess.
- The guess: the chip had other interrupts waiting than the engines', nobody took
  them, and the chip interrupted without end. Now the brick switches the chip's other
  interrupt sources off first, takes both of the engines' lists, and switches the
  interrupt off for good if anything else waits.
- Without the trial the brick works as in 0.0.312. Idle cost: none.

## 0.0.313

- The graphics chip says with an interrupt of its own (MSI) when an engine has put a
  context away, and the gpu brick starts the next batch then. Before, a batch that
  took over 2 ms was found at a 10 ms TICK and let go one TICK later. On the Dell
  gaze drew 6.5 pictures a second on the chip with the CPU 75% idle.
- The look right after a batch's start is 0.3 ms with the interrupt on (2 ms without).
  A chip that interrupts over 64 times for one batch is told to stop, and the TICKs
  do the work again.
- A write to `/dev/gpu` also prints how batches ended so far: fast, by signal, by
  timer. That line is a measurement on loan.
- QEMU has no chip, so only the Dell can prove it; the chip test passes in QEMU.
  Idle cost: none (the chip interrupts only while batches run).

## 0.0.312

- The desktop draws with the graphics chip where the chip's facts are (`/lib/gpu/q0`):
  GTK and WebKit go through Mesa's iris driver. On the Dell a page that scrolls itself
  in gaze took 3.28 W on the chip against 10.33 W on the CPU, equally smooth by eye.
- Elsewhere (QEMU has no chip) all is drawn by the CPU as before. A file `~/.cpudraw`
  brings the CPU drawing back at the next login.
- Test: the choice is in the session launcher. Cost: two file lookups at login. Idle
  cost: none.

## 0.0.311

- Programs may have 128 chip queues at a time, up from 32. gaze with the page drawn
  by the chip asked for more than 32 (GTK, WebKit and each page program make several),
  got "no room", and the page program then ended itself: "The page crashed" on every
  page, on the Dell.
- Cost: 10 MiB more memory set aside for the chip's contexts. Idle cost: none.
- No test: it would need a program that makes 33 queues. The chip test still passes.

## 0.0.310

- The desktop sets `INTEL_DEBUG=noccs,nofc`: Mesa uses no packed colour pictures (CCS)
  and no quick clears. On the Dell a page program's batch stood still after some
  seconds of a real web page, at a flush right after such a clear. Linux's driver
  prepares the chip for those; this one does not yet.
- With the two words the same page ran for 60 s of scrolling with no batch standing
  still, and the page program used a fifth of the CPU time.
- Test: the setting is in the session's environment. Idle cost: none.

## 0.0.309

- A program fills a chip object's memory with gathered writes ("write combining"), as
  on Linux, where Mesa asks for that. The view went around the CPU's cache entirely,
  so every byte took its own trip to memory: a web page's pictures went to the chip
  very slowly, and a scrolled page on the Dell was jumpy.
- Each core sets PAT entry 1 for it; no page used that entry before. EXEC ends the
  gathering with SFENCE. An object Mesa wants cached keeps the slow, safe view.
- The suite passes and a web page runs in QEMU. The speed needs the Dell. Idle cost:
  none.

## 0.0.308

- A batch that did not end shows where the engine stands: four more "gpu:" lines with
  the 32 words of the batch around that place, read through the program's tables. The
  line of registers also has the high half of the place, INSTDONE and the batch's
  address.
- On the Dell a page program's batch stands still at the same place each time, so one
  certain command stops the engine. The wait of 0.0.307 did not change that.
- Checked in QEMU with a lab build. No test in the suite: it has no chip. Idle cost:
  none.

## 0.0.307

- The gpu brick waits about 0.2 ms after a batch's end before it starts the next.
  Since 0.0.304 it went on as soon as the ring's head was saved, but the engine saves
  the rest of the context after the head. On the Dell a batch stood still after some
  15 s of a page drawn by the chip; this is the likely cause, not a proven one.
- At a TICK the brick waits one TICK more again, as before 0.0.304.
- No test reaches this: QEMU has no chip. Idle cost: none.

## 0.0.306

- The log names a graphics call that failed: "drm no CALL ERRNO ...", until now only
  in a lab build. On the Dell a browser's page program ends itself (signal 6) after
  a page drawn by the chip has loaded; Mesa does that when a call fails.
- A wait that timed out and a question with no answer are left out, and 16 lines a
  boot are the most.
- No test: the suite has no failing graphics call. Idle cost: none.

## 0.0.305

- The log says when a signal ends a program: "linux: NAME ended by signal N", for
  every signal but SIGTERM. Only a CPU fault left a line before. On the Dell the page
  program of gaze dies when a page drawn by the chip is scrolled, with no line at all.
- Idle cost: none.

## 0.0.304

- The gpu brick finds a batch's end within microseconds, not at the next timer TICK.
  It looked only every 10 ms, and waited one TICK more before the next batch, so the
  chip ran under 50 batches a second. A scrolled page needs several per picture: on
  the Dell scrolling was jumpy.
- Right after a batch starts the brick now looks for about 2 ms. A longer batch is
  left to the TICKs, and there the extra TICK is gone too.
- It knows the engine has put the context away when the ring's head is saved as the
  ring's end, so the next batch starts at once.
- No test reaches this: QEMU has no chip. Idle cost: none (it looks only while a
  batch runs).

## 0.0.303

- frame waits for the chip before it reads a picture. Its "I read now" call on the
  picture's file (DMA_BUF_IOCTL_SYNC) was answered at once, so frame could read rows
  the chip had not drawn yet. On the Dell a scrolled page showed grey rows, a
  checkerboard and dashes of an older picture.
- The call now waits until every batch handed in has run. Which batch draws into
  which object is not known, so it waits for all; they take milliseconds.
- No test reaches this: QEMU has no chip. Idle cost: none.

## 0.0.302

- frame reads a picture the chip drew through the CPU's cache now, as on Linux. The
  view went around the cache, and frame reads each picture twice (to find the rows
  that changed, then to copy them): scrolling a page drawn by the chip was very slow
  on the Dell. frame already drops its cache lines for the rows before it reads.
- A program's own view of a chip object still goes around the cache.
- A crash line ends with the CPU's code for the fault: bit 1 the page was there,
  bit 2 it was a write. frame broke once on the Dell while a page scrolled.
- No test reaches the speed: QEMU has no chip. Idle cost: none.

## 0.0.301

- A page drawn by the graphics chip no longer crashes WebKit's page program. Two
  causes, both found with WebKit's test browser in QEMU:
  - a batch may now name up to 1024 sync entries (was 8; the page program sent more
    and got "wrong argument");
  - the call SYNCOBJ_TIMELINE_WAIT is answered, as SYNCOBJ_WAIT with up to 64 objects.
- No test in the suite: it has no WebKit. The lab run in QEMU is the check so far.
- Idle cost: none.

## 0.0.300

- Room for 256 sync objects (was 16) and 32 graphics address spaces (was 8), for all
  programs together. gaze with its helper programs ran out of sync objects on the
  Dell: a call failed with "no such thing" and Mesa then stopped the program.
- No test reaches this: the suite has no program that makes that many.
- Idle cost: none. 4 KB more memory.

## 0.0.299

- The chip now keeps each queue's drawing state from one batch to the next. Before,
  the gpu brick told the chip to load nothing but a few registers at every batch, so
  the state was whatever the engine had last: another queue's, or none after a sleep.
- A program sets its drawing state once and counts on it. This is the likely cause of
  the GTK dialog that came out at double width with blank columns on the Dell.
- A queue's first batch still starts from an empty context. The linux brick marks it.
- When a batch does not end, the log has one more line: queue and engine, the batch's
  number, and the number that landed.
- No test reaches this: QEMU has no graphics chip. The Dell run is the check.
- Idle cost: none.

## 0.0.298

- The gpu brick no longer reads the chip's own page table before it takes places there.
  0.0.296 and 0.0.297 refused every graphics run on the Dell because of that look. The
  table keeps its content over a warm restart: the Dell showed this brick's own entry
  from the boot before at the first place, and bytes nobody wrote further on. A place
  with something in it says nothing about use.
- Only the firmware's screen, at the table's start, and this brick use the table.
- No test reaches this: QEMU has no graphics chip. The Dell run is the check.
- Idle cost: none.

## 0.0.297

- 0.0.296 stopped every graphics run on the Dell: its new look at the chip's own page
  table took the firmware's filler for something in use. The firmware points every
  unused place at one spare page. A place that reads the same as the place after the
  brick's last now counts as free.
- When a place is taken after all, the log line says which place, what it has and what
  a spare place has.
- No test reaches this: QEMU has no graphics chip. The Dell run is the check.
- Idle cost: none.

## 0.0.296

- A program may make 32 queues on the graphics chip, where it was 4. GTK with its GL
  renderer makes more than 4 and Mesa stopped the program; zenity now draws that way in
  a test desk. Each queue has its own context in the gpu brick: 3.3 MB of memory more,
  touched only when the chip is used.
- The gpu brick looks before it takes places in the chip's own page table for those
  contexts. A place that something else has makes the run fail with a line in the log.
- gputest makes 12 queues, so the suite fails if the room shrinks again.
- Idle cost: none. The chip stays asleep until a program uses it.

## 0.0.295 (2026-12-21)

- A picture the chip drew can be handed to another program as a file. This
  is how a window's picture will reach frame without a copy through Mesa.
  - New calls: an object as a file and back (PRIME), and the three calls a
    program makes on such a file. The file's end is the object's size.
  - Closing an object now gives its memory back, once no batch runs and no
    file or map of it is left. Before, it stayed until the program ended.
  - Room for 512 objects and 512 pieces of shared memory (was 64 of each).
  - `gputest` shares its target this way and reads it through the file.
  - Idle cost: none.

## 0.0.294 (2026-12-21)

- Mesa's own driver for the chip (iris) starts, makes its address space and
  queues, sends a batch and ends clean, in QEMU.
  - The chip shows as a PCI card under `/sys/dev/char/226:128/device`, which
    is where Mesa reads what chip it has.
  - New graphics calls: GET_CAP, sync objects set, cleared and handed out as
    a file, and a run with no batch, which tells when a queue is idle.
  - An object can sit anywhere in a 48-bit address space.
  - `gputest` makes the new calls too.
  - No drawing yet: QEMU has no chip, and the laptop still draws with the
    CPU until Mesa's batches are proven there.
  - Idle cost: none.

## 0.0.293 (2026-12-21)

- The gpu brick runs batches on the chip's copy engine too. Mesa copies
  pictures there, and makes a queue for it before it draws anything.
  - A queue names its engine (render or copy). `gputest copy` runs the test
    batch on the copy engine.
  - The copy engine has its own register page and its own page for what it
    switched to. One batch runs at a time, on either engine.
  - Proven in QEMU only as far as the calls go: QEMU has no chip. The proof
    is `gputest copy` on the laptop.
  - Idle cost: none.

## 0.0.292 (2026-12-21)

- A program can ask what the graphics chip is like (step four of the driver,
  first part).
  - The call DEVICE_QUERY answers from files, `/lib/gpu/q0` to `q9`, one for
    each question Mesa asks. They are one laptop's own facts, so they are
    never in this repo.
  - With `/lib/gpu/q2` in place the driver's name is "xe", which is what Mesa
    looks for. Without it nothing changes: programs draw with the CPU.
  - `gputest` asks both and prints the chip's number.
  - Idle cost: none.

## 0.0.291 (2026-12-21)

- A program's batch runs on the real chip: five of five on the laptop, with
  the chip asleep again 5 s later and idle watts unchanged (2.69 W).
- Fix: after a program's batch the gpu brick said "step two did not finish"
  and then broke with a page fault.
  - The count of looks left for a program's batch stayed set, so the next
    TICK took it for step two's self-test.
  - The line that lets the chip sleep after the self-test had lost the
    register that points at the chip (my change in 0.0.290).
  - No test can catch this: QEMU has no chip, so the self-test never waits.

## 0.0.290 (2026-12-21)

- Fix: a program's batch did not run on the real chip. The engine stood still
  at the batch's first address.
  - The chip reads memory itself and does not see what still waits in the
    CPU's cache. The linux brick now flushes each page table entry it writes
    for the chip, and each fresh piece of memory it hands over.
  - A program's view of an object made for the chip is not cached, so the
    batch it writes is in memory when the chip reads it.
  - When a batch gets stuck, the gpu brick prints the engine's registers at
    once.
  - QEMU has no chip and no such cache, so no test can catch this. The proof
    is one `gputest` run on the laptop.

## 0.0.289 (2026-12-21)

- A program runs a batch of its own on the graphics chip (step three of the
  driver).
  - The linux brick answers the calls Mesa's driver makes on
    `/dev/dri/renderD128` and `/dev/dri/card0`: an object (memory the program
    maps and the chip reads), an address space of its own for the chip, a
    queue, a sync object, bind, run and wait.
  - The linux brick builds the chip's page tables, so a program names
    addresses and never memory. What a program made goes back when it ends,
    after its last batch has ended.
  - The gpu brick runs one batch at a time in one of four contexts and
    answers with the new message `GPUDONE`.
- `gputest` runs such a batch and prints what the target has after it.
- In the test, with no chip, the gpu brick reads the batch itself through the
  program's tables, so the suite checks the calls and the tables.
- Limits for now: an object costs 2 MiB at least and is freed only when its
  program ends; a batch's end is seen within 10 ms.
- Fixed: a new base on trial that broke just as a ring-3 brick returned made
  the old base take that return for a fault, and start the brick again. The
  way back is now kept in the state both bases share.
- Idle cost: none. The brick does nothing until a program runs a batch, and
  lets the chip sleep when no batch waits.

## 0.0.288 (2026-12-21)

- The nvme brick runs in ring 3, the first hardware brick behind real walls.
  - Taken over, it can no longer read or write another brick, the base, a
    port, or any card but the disk and the port that leads to it.
  - Still open: the disk itself writes to any memory address the brick
    names in a command. Closing that needs the IOMMU.
- Five new doors, which ring 3 may use: `pci_own` (take a card as the
  brick's own, at `START` only), `pci_put` (write a PCI setting of an own
  card), `window` (see up to 64 KiB of an own card's registers), `nap`
  (wait some microseconds) and `bootfile` (a copy of the map the base loaded).
- The window uses the last 16 pages of the image's room, so `make` now
  fails 64 KiB sooner on an image that is too big.
- A brick in ring 3 cannot be swapped while SlopOS runs yet, so nvme cannot.
- Test: the hostile brick asks for a card after `START` and for a window,
  and is refused both. The nvme checks now run through the new doors.
- Idle cost: each message to nvme (every `TICK` and `DISK`, about 15 a
  second at rest) now costs two table switches and a fault, and each door
  call one fault more. Watts on the Dell are not measured yet.
- A new base on trial no longer counts a ring-3 brick's way back (a fault at an address
  in the base, on purpose) as the new base breaking. The suite's base swaps found it.

## 0.0.287 (2026-12-21)

- A gpu brick: the graphics driver's first step inside SlopOS.
  - A write to `/dev/gpu` gives the Dell's render engine one context. A ring
    and a batch store three numbers, and the log says whether they landed.
  - New against the lab program: the pages are RAM, and the batch lies in
    an address space of its own, as a program's batches will.
  - The brick wakes the chip only for the run. Until `/dev/gpu` is written
    it reads the chip's PCI id and nothing more.
- The base has room for 63 message types, up from 32, which were all taken.
- Fixed: lines shown early at boot were marked with type 31, which later
  became `CORE`. The quiet brick could read such a line as a call for a core.
  The mark is now type 63, which no brick may hear or send.
- Test: a write to `/dev/gpu` in QEMU reaches the brick (type 32), which
  says it finds no chip. The run itself needs the Dell.
- Idle cost: one compare per timer tick in the gpu brick.

## 0.0.286 (2026-12-20)

- The card reader's port keeps its link again; the USB controller's idle bit
  stays. A test build, to see which step costs watts outside the chip.
  - On 0.0.285 the chip drew 0.2 to 0.3 W less, but the battery read 2.73
    to 2.80 W where 0.0.284 read 2.65 W.
  - Clearing the USB idle bit by hand made the drain jump, so that step
    saves power. The reader, reset when its link went off, is the suspect.
- No test here: QEMU has neither part. A reading after a boot decides.
- Idle cost: none.

## 0.0.285 (2026-12-20)

- Two more parts of the chip switch off at rest. The quiet brick now does
  what was done by hand on 2026-12-12:
  - The second USB controller, which no brick drives, gets its idle bit
    before it sleeps. Sleep alone left its part of the chip on.
  - The card reader's port switches its link off once the reader sleeps.
    The reader is gone until a restart; no brick drives it.
- Each logs one line at start: "quiet: a USB controller no brick drives is
  idle" and "quiet: the card reader's port switched its link off".
- No test here: QEMU has neither part. The laptop's boot log and the chip's
  list of awake parts (XHCI, SPA and RSVD46 before) show it.
- Idle cost: none; both steps run once, at the first start.

## 0.0.284 (2026-12-20)

- Fixed: a YouTube video in gaze stopped after about 50 seconds.
  - frame's list of input devices had only the two main devices. GTK
    counts a seat's mice from the ones under them and found none, so
    every page was told that the machine has no mouse.
  - YouTube then stopped sending video after a minute of film. Hover
    styles were off on every site as well.
  - frame 0.1.67 lists a mouse and a keyboard under the main devices.
- No test here: frame's own test counts the devices. A boot on the
  laptop shows the video.
- Idle cost: none.

## 0.0.283 (2026-12-20)

- Fixed: the wifi brick once took bytes that were no answer for the
  card's answer about its ring for data frames. It then sent every
  frame to ring 59197, and the network was lost until a restart.
  - It takes one such answer for each time on a network, and only a
    ring number the card can have.
  - A buffer's packets are read only while each says ring 0, as
    Linux checks. Old bytes behind a packet are skipped, and the log
    says so once.
- No test: QEMU has no such card. The wifi rig checks that frames
  still come in.
- Its cost: none while idle, one more compare for each packet.

## 0.0.282 (2026-12-20)

- Fixed: `cp`, `mv` and the other tools that may touch the whole disk
  refused a path with `..` in it, so `cp ../notes.txt .` failed. Simpler
  now lets a program whose top line names `/` use every path, and all
  66 Simpler tools are built again with it.
- Its cost: none while idle.

## 0.0.281 (2026-12-20)

- Changed: `fat` and `ext4` are written in Simpler now, as the other
  tools in `/bin` are. SlopOS's own tools have no Rust left.
  - Simpler got `sys.files.readBytesAt(path, from, n)`, which reads a
    part of a file. A program can now read a 32 GB stick or a Linux
    disk without holding it in memory.
  - Both tools give the same answers as before. `fat` reads the file
    table 8 KiB at a time, where it read each cluster's number alone.
- Its cost: none while idle.

## 0.0.280 (2026-12-20)

- New: a FAT USB stick can be read.
  - `/dev/stick` is the stick the usb brick has, whole, for any user, for
    reading only. A stick plugged in after the start is seen too.
  - `fat ls`, `fat cat` and `fat get` list, show and copy its files and
    folders: FAT12, FAT16 and FAT32 with long names, on a partition or
    on the whole stick. exFAT and NTFS are not read, and `fat` says so.
  - `fat` is in Rust, as `ext4` is: Simpler cannot read part of a file yet.
- Its cost: none while idle.

## 0.0.279 (2026-12-20)

- New: the store, a file on the laptop's Linux disk that both systems
  can keep mail and messages in, with an ext4 file system inside.
  - A second map on the boot disk, `\slopstore`, names the file's
    sectors. The nvme brick checks the store's mark, as it does for the
    files' place, and writes only inside the two.
  - Root reads and writes it as `/dev/store`, at any place and length.
    `fuse2fs -o fakeroot -f -s /dev/store /mnt` mounts it.
  - A map whose mark is not on the disk gives no store.
- New: `tools/mkplace --heal` writes zeros where the file has a hole or
  a block Linux set aside and never wrote. mkfs.ext4 and a loop mount
  leave such parts, and SlopOS must never write by a map of them.
- Its cost: none while idle, and nothing at all with no `\slopstore`.

## 0.0.278 (2026-12-20)

- New: three things a mail store in a mounted folder needs.
  - A program can set a file's times there (`utimensat`, by path or by
    open file). `cp -a` and `tar` keep a file's times with it.
  - `poweroff` and `reboot` unmount every mounted folder first, and wait
    until the program that serves it has ended. fuse2fs writes its last
    blocks only after its folder is unmounted, so they are no longer lost.
  - `mv` copies and removes when the file goes to another disk, where a
    rename cannot work.
- New: `tools/mkplace --store` makes a store file and its map.
- Its cost: none while idle. Power-off waits at most 10 s for a folder.

## 0.0.277 (2026-12-20)

- Fix: a program ran out of addresses when it mapped and unmapped memory
  for long. mmap handed out room upward only, and room given back with
  munmap came back only when it was the top room. A browser that plays a
  video maps and unmaps all the time, so its 64 GiB of addresses went.
  - Each program now has a list of up to 64 holes. munmap and mremap put
    the room they free there, zeroed, and mmap takes the smallest hole
    that fits before it takes new room. Holes that touch are joined.
  - This may be why a video in gaze stopped after about 50 s on the
    laptop. That is not shown yet.
  - Its cost: a walk over 64 entries per mmap and munmap, none while idle.
- Change: the desktop's programs no longer get `LS_COLORS`. pointer reads
  the palette in `~/.local/share/lscolors.sh` when the setting is not
  there, and the push now copies that file.

## 0.0.276 (2026-12-20)

- New: the desktop's programs get `LS_COLORS`, so pointer and `ls` colour
  folders, links, programs, archives, pictures, video and sound. Before,
  pointer showed every file grey.
- New: `/proc/calls` is back, with one more column. It lists every thread:
  its pid, its program's pid, R, S or Z, the system call it made last, that
  call's first argument, the ms left of its sleep, and its name.
  - It is there to find why a video in gaze stops after about 50 s, and
    goes again once that is found.
  - Its cost: two stores per system call, none while idle.

## 0.0.275 (2026-12-19)

- Fix: with 0.0.274's choice of core on, the laptop's desktop lagged, keys
  came late, and gaze took no clicks, until the power button.
  - The choice went by the time of a program's newest system call. That
    time came from a clock that stands still while the machine idles, so a
    program that had just woken looked like one that had worked for long,
    and went to a small core. The display server was one of them.
  - Now each tick that cuts a program in its own code is counted, and a
    system call sets the count to 0. 20 ticks in a row make it one that
    has worked for long.
- `echo 1 > /dev/cores` is again as in 0.0.273, with no choice of core.
  The choice is a trial behind `echo 2 > /dev/cores`.
- A system call now does one read and one write more, where 0.0.274 did
  three.
- No test can reach the lag: QEMU has no desktop on real big and small
  cores. The suite's check for the move to a small core now uses mode 2.
- Idle cost: none.

## 0.0.274 (2026-12-19)

- Cores, step three: on a chip with big and small cores, each program gets
  the sort that suits it.
  - A program that made a system call in the last 200 ms goes to a big core.
    That is the desktop and the program typed in.
  - A program that has only worked for longer goes to a small core.
  - When the sort wanted has no free core, a free one of the other sort takes
    the program, and one more of the sort wanted is asked for.
  - This is so also when it is the only program that works: it leaves the
    first core, which then only looks every 10 ms for one that came back.
  - One that has worked for long on a big core comes home once a small core
    is free, and goes there.
- Fix: cores asked for while the other cores still started never came, and
  no more were asked for. That is now forgotten after 10 s.
- `echo 2 > /dev/cores` turns the cores on with no such choice, to compare
  watts. `/dev/cores` shows a fourth number: programs given to a core of the
  other sort than the first core's.
- The quiet brick can be asked for a sort of core by its name.
- Each system call now notes its time: two reads and one write more.
- Test: on an image that calls two of four cores small, the only program
  that works ends on a small core.
- Still off until `echo 1 > /dev/cores`. Idle cost: none.

## 0.0.273 (2026-12-19)

- Cores, step two: every sleeping core can join, up to 15 beside the first.
  0.0.269 had one.
- A core is asked for only when the timer cuts a program off, another program
  waits, and all cores that joined are busy. So an idle desktop wakes none.
- The cores of the first core's kind come first (the laptop's big ones). When
  none of them answers twice within a second each, a core of any kind is asked
  for.
- When the first core has nothing to run, one program comes home from another
  core, as before.
- `/dev/cores` now shows how many cores joined, where it showed 0 or 1.
- The quiet brick: a call for a core that no core took gives way to the next
  call, and the call may ask for a core of any kind.
- Test: six programs that only work make all three sleeping cores of a
  four-core machine join. `twin` passes as before.
- Still off until `echo 1 > /dev/cores`. Idle cost: none.

## 0.0.272 (2026-12-19)

- New file `/proc/N/task/N/children`: the pids of the programs N started, as
  on Linux.
- This is the real cause of the lost wake-up after a long background job. deck
  stops an idle Claude Code with SIGSTOP to save power, unless Claude Code runs
  a command of its own. It reads that from this file, which SlopOS did not
  have. So Claude Code was stopped while the job ran, and its end woke nobody.
- deck waits 60 s before it stops Claude Code, so a job shorter than that
  worked.
- deck 0.1.94 reads the file of the first thread when it cannot list the
  `task` folder, which SlopOS cannot do.
- `/proc/calls` and its store per system call are gone. It showed all of
  Claude Code's threads ready to run and never running, which led here.
- Test: a shell reads its own children file and finds its `sleep`; a write is
  refused.
- Idle cost: one store less per system call.

## 0.0.271 (2026-12-19)

- A signal sent to a whole program now goes to a thread that lets it in. Before,
  it always went to the first thread, and waited there for good if that thread
  blocked it.
- This is why the end of a background job did not wake Claude Code on SlopOS.
  Claude Code has no pidfd here, so a thread of its own waits for SIGCHLD. The
  job's shell stayed a zombie until the next key press.
- `kill` and a child's end pick the thread; `tkill` and `tgkill` still mean the
  one thread they name.
- Test: `chld` has a fifth check, where the first thread blocks SIGCHLD and a
  second thread must run the handler. Without the fix it prints `yyyyn`.
- Idle cost: none. The search runs once per signal, and only when the first
  thread blocks it.

## 0.0.270 (2026-12-19)

- `twin`, the test of the second core, is now in the desk image too. In 0.0.269
  it was only in the test image, so the laptop had no `/bin/twin`.
- New file `/proc/calls`: a line per thread with its pid, its program's pid,
  R, S or Z, the number of the system call it made last, the ms until its
  sleep ends by itself (0 for no end), and its name.
- Why: on the laptop a background job that runs for minutes does not wake
  Claude Code when it ends, and a short one does. Seven plain ways of being
  woken after 70 s all work in QEMU. This file shows which call Claude Code
  sleeps in when the wake-up is lost.
- New test: a sleeping `sleep` shows call 230 and its ms, and a write is refused.
- Idle cost: none. A running program pays one store per system call.

## 0.0.269 (2026-12-19)

- A second core can run program code. It is off until `echo 1 > /dev/cores`;
  `echo 0` brings everything back to the first core.
- How it works: the quiet brick lends one of the sleeping cores to the linux
  brick. A program the timer cut off, while another program waits for a turn,
  goes on there.
- The second core runs program code only. A system call or a fault there sends
  the program back, and the first core does that work as before.
- `cat /dev/cores` prints three numbers: on or off, whether the second core is
  there, and how many times a program went to it.
- A CPU with no MWAIT lends no core (a sleeping core could not hear the call),
  and so does a quiet brick that was started again. Programs then stay on the
  first core.
- New test, `twin`: two counting programs come back with every register right,
  a program is killed while on the second core, and a thread spins there while
  its program maps and unmaps memory. `SOAK=1 make test` runs the four-core
  boot with every program allowed onto the second core.
- Idle cost: none. The first core calls the program home before it sleeps, so
  the second core sleeps whenever the first one does.

## 0.0.268 (2026-12-19)

- The pointer stopped for a second after a click in gaze. SlopOS runs all
  programs on one core, and each busy thread had its 10 ms before the next
  pointer move was even looked at.
- Now a round of programs stops when one of them ran through a whole tick. The
  linux brick then looks at its queue (a move, a key, a timer), and the next
  round goes on where the last one stopped.
- The program that reads `/dev/input/event0` (frame) runs first when a key or a
  move came.
- New test: with 16 busy programs, a key reaches its reader in 37 ms. Before
  it took 3,346 ms.
- Idle cost: none. No program runs when idle, so no round does.

## 0.0.267 (2026-12-19)

- The touchpad's pointer was too fast on the Dell: SlopOS set frame's speed to
  130, right for the PS/2 steps of before. The touchpad brick hands frame the
  same steps as Linux, so `tools/mkhome` now keeps the speed in your own
  `~/.framerc`. Without one, SlopOS's 130 stays.
- No test: the suite never builds a home from a personal `~/.framerc`.
- Idle cost: none.

## 0.0.266 (2026-12-19)

- FUSE: `mmap` of a file in a served folder. The program gets its own copy of
  the bytes, as it does of SlopOS's own files.
- With that, SQLite keeps a database with a write-ahead log on an ext4 disk
  served by fuse2fs: a test makes one, fills it, opens it again and runs
  SQLite's own check. This is the sort of database kastrup has.
- Idle cost: none.

## 0.0.265 (2026-12-19)

- FUSE, second slice: writing. In a folder a program serves, files are now
  made, written, added to, cut, renamed and deleted, and folders made and
  removed. `fsync` and `fdatasync` wait until the serving program has written
  the file out.
- With fuse2fs on an ext4 disk picture: a 300 KB file copied in reads back the
  same, and after the writes Linux's own `e2fsck`, run on SlopOS, finds the
  disk whole. A new mount has the files.
- The serving program is asked to make or remove only what a lookup allows, as
  Linux does. fuse2fs marks its disk as broken when asked to make a folder
  that is there.
- Not yet: mapping such a file into memory, running a program from one, links,
  setting a file's times, and stopping the serving program when SlopOS is
  switched off. SlopOS's `mv` does not copy when a rename is refused.
- Idle cost: none. `fsync` compares one counter with 0 when no FUSE folder is
  mounted.

## 0.0.264 (2026-12-19)

- FUSE, first slice: a Linux program can serve a folder's files. `/dev/fuse`,
  `mount` and `umount2` are new in the linux brick (161 system calls now).
  Ubuntu's fuse2fs mounts an ext4 disk picture, and files in it can be read,
  listed and copied out. A 300 KB file comes out the same byte for byte.
- This is the way to the shared store: one ext4 file on Linux's disk that
  Linux and SlopOS both read and write. Writing is the next slice; a write
  gets "Read-only file system" for now.
- `tools/mkfiles`: "FILE => NAME noldd" adds a fetched program without
  running ldd on it.
- Idle cost: none. Without a mounted FUSE folder a path lookup and a program's
  end each compare one counter with 0.

## 0.0.263 (2026-12-19)

- The touchpad works on I2C now (0.0.262 on the Dell: set up, reports on
  line 14). It also still sent each move as a PS/2 mouse, so the cursor got
  two streams and jumped about. Once the pad is set up, the brick now tells
  Dell's firmware that the pad runs on I2C, as Linux does, and the PS/2
  stream stops. It never does so before the set-up has worked.

## 0.0.262 (2026-12-18)

- The touchpad brick no longer pauses inside a transfer. In 0.0.261 the pad
  took its address and first byte, then said no to the second: the brick had
  held the bus for 22 ms to take eight looks at the controller, and such pads
  let go of a bus held over 20 ms or so. The looks, and the PCI settings
  dump, are gone; both have answered what they were added for.

## 0.0.261 (2026-12-18)

- The touchpad brick now sends its bytes. Since 0.0.252 its check for room in
  the controller's queue said "full" whenever there was room, so every setup
  transfer stopped before its first byte. The fixes in 0.0.254 to 0.0.260
  chased readings that were never taken.
- A new test sends two bytes to a pretend controller in memory and checks that
  both went out, the last with STOP.

## 0.0.260 (2026-12-18)

- Before the touchpad's controller is set up, the brick now puts it in D3 and
  back to D0, as Linux's runtime power management does between uses. Linux's
  copy reads 0 at register 0x24C; SlopOS's read 8 ("restore me") at boot.
  `TPD_CYCLE equ 0` leaves this out.
- The eight looks after the first byte now span 0 to 16 ms, and each also
  says whether the controller still answers: its type register, the LPSS
  resets, its sleep in D0 and its PCI sleep state. This tells whether the
  reads of 0 come from a controller that went away.
## 0.0.259 (2026-12-18)

- 0.0.258 left SlopOS with no pointer: its firmware call took the touchpad off
  PS/2 (the firmware answered 0x2002), while the I2C controller still dropped
  every byte. The call is off again (`TPD_HAND equ 0`), so the pad works as a
  PS/2 mouse as in 0.0.257. QEMU has no Dell firmware, so no test can reach it.
- In 0.0.258 every look at the controller in the 64 us after a byte read 0,
  even its status, which a working controller never shows. A failed setup now
  also prints the controller's 256 bytes of PCI settings, to set beside Linux's.
## 0.0.258 (2026-12-18)

- The touchpad's bytes still vanished in 0.0.257. Dell's firmware may keep the
  pad as a PS/2 mouse until the system says it runs the pad on I2C, which
  Linux's first question to the pad's ACPI device does. The brick now makes
  the same firmware call (function 8, bytes 0x81 0x20, port 0xB2) before it
  greets the pad, and logs the answer. `TPD_HAND equ 0` turns it off.
- A failed setup transfer gets a fifth log line: eight looks at the
  controller's queue, status and raw state, 0 to 64 us after the first byte.
## 0.0.257 (2026-12-18)

- On the Dell the touchpad's I2C controller dropped every byte: its queue held
  0 right after the bytes went in, and its "queue empty" mark was not yet up.
  Linux sends the first bytes only once that mark is up. The brick now waits
  for it too, and the fourth log line says how long that took.

## 0.0.256 (2026-12-18)

- roam's top row broke on SlopOS: it took all of /dev/wifi as the network's
  name, the signal on its second line too. roam 0.1.11 reads the first line.
- The touchpad's I2C controller is on in 0.0.255, yet no byte goes out. Its
  LPSS register at 0x24C reads 8 on the Dell and 0 on Linux; the brick now
  writes that bit back, which [assumption] clears "restore me".
- A failed transfer gets a fourth log line: what the controller's queue held
  right after the bytes went in, what had happened by then, and the LPSS
  registers 0x208, 0x210 and 0x214. `make test` checks the line's form.

## 0.0.255 (2026-12-18)

- On the Dell the touchpad's I2C controller never started a transfer: it showed
  no start on the wires, no abort and empty queues. The brick now waits until the
  controller says it is on before it sends the first command, as Linux does.
- If the controller sleeps in its own D0 sleep (the LPSS register at 0x24C, bit
  2), the brick wakes it and waits while it is busy.
- A failed transfer gets a third log line: the enable register and what the
  controller says back, its settings, its address, the LPSS reset register, the
  D0 sleep when woken and at the end, and the PCI sleep state. `make test` checks
  the line's form.

## 0.0.254 (2026-12-18)

- The touchpad brick stopped on the Dell at step 5: reading the pad's descriptor
  failed or came back as zeros. Linux also loses its first two reads of this pad
  at boot. While setting the pad up, each transfer now gets five tries 1 ms
  apart, waits up to 25 ms for a byte instead of 5, and a descriptor that comes
  back wrong is read again.
- A transfer that still fails is broken off cleanly, and a second log line tells
  how it ended: why it broke off, what the controller saw, its queues, the bytes
  that came and the LPSS clock register. `make test` checks the line's form.

## 0.0.253 (2026-12-18)

- The touchpad brick stopped on the Dell at step 3: the firmware gives the I2C
  controller no address, and Linux picks one itself on every boot. The brick now
  does the same. It places the controller's 4 KiB past the highest 64-bit address
  any card or bridge on bus 0 uses, and the log says where. `make test` runs that
  search over QEMU's cards.

## 0.0.252 (2026-12-18)

- A new brick, `touchpad`, reads a laptop's touchpad on Intel's I2C bus as a
  precision touchpad with up to five fingers, so two fingers scroll in frame. The
  firmware's tables (ACPI) say where the pad is: its I2C controller, its address,
  its speed and the pin it pulls low when a report waits. The brick starts the
  controller, greets the pad, reads its own description of its reports, and
  switches it from mouse to touchpad mode.
- A waiting report rings interrupt line 14 through the chip's GPIO pins. At start
  the brick checks once that the line rings; if it stays silent, the brick says so
  and the timer looks every 20 ms instead. The controller sleeps (D3) after a
  second with no report. On a machine whose firmware names no touchpad it does
  nothing.
- The linux brick turns each report into the multitouch events Linux makes on
  `/dev/input/event0`: a slot per finger, `BTN_TOUCH`, the finger-count keys, and
  the oldest finger as `ABS_X`/`ABS_Y`. `make test` plays four made-up reports and
  checks all 33 events.

## 0.0.251 (2026-12-18)

- YouTube in gaze gets its sound. WebKit offers Opus to a page that streams in
  pieces (Media Source, which YouTube uses) only when GStreamer has an Opus parser,
  so `web.list` brings `opusparse`. It also brings `wavparse`, so a page can play
  a WAV file.
- `env -u NAME` drops a setting before it runs a program. `make test` checks it.
- `make test` builds the small asm tools first. The test image took them as they
  were on disk, so it ran an old `env` and the new check failed.

## 0.0.250 (2026-12-17)

- gaze can play video with sound. `web.list` brings GStreamer's plugins for what
  YouTube sends (VP9 and Opus in WebM, or MP4) and osssink, which plays through
  `/dev/dsp`: about 4 MB, plus the libraries they need. H.264 is left out (180 MB).
- GStreamer's code compiler (ORC) crashed every program that converted sound. It
  writes code through one shared map of a file and runs it from a second map.
  SlopOS gives each map its own copy, so the second map stayed empty. A shared map
  of a file that may run code now gets EPERM, as on a disk mounted noexec, and ORC
  takes anonymous memory instead. `test/share` checks it.
- `/dev/dsp` takes mono. GStreamer asks for it and never reads the answer, so a
  mono video played at twice its speed. Each sample now goes in twice, left and
  right, and the sizes the program is told are halved. `test/tone` checks it.
- `SNDCTL_DSP_GETODELAY` says how many bytes still wait to play, so a video keeps
  its picture in step with its sound.

## 0.0.249 (2026-12-17)

- SlopOS runs 1024 programs and threads at once, up from 128. Gaze with five tabs
  and Claude Code took all 128, so deck could not start a thread. Each slot sets
  aside about 22 KB at boot, 23 MB in all. Loops over the slots, the timer's
  among them, stop at the highest slot ever used, so unused slots cost no time.
- When a table is full, the log says so once a boot, with the program that asked:
  the slots, the open files (1024 in all), one program's fds (128) and the pipes
  and sockets (144). `test/slots` opens files until EMFILE, then starts threads
  until clone says no.
- `pause` works. SlopOS had no such call, so a program that waited with it spun
  instead of sleeping; the test's 1000 threads wait in it.
- The test machines have 296 MB instead of 256: the bigger slot table left the
  memory tests too little room.
- WebKit paints a page straight to its window (`WEBKIT_DISABLE_COMPOSITING_MODE=1`
  in the desk's and greet-session's settings): with no GL on one core, gaze draws
  pages much faster.
- A linux brick swapped in from 0.0.248 is refused, since its slot table grew.
  Restart instead.

## 0.0.248 (2026-12-17)

- A text link in gaze can be clicked, and the pointer turns green over it.
  SlopOS used Linux's font settings without the files they read, so "sans-serif"
  led nowhere. WebKit then gave each text link in such a font a box 0 pixels
  tall, and a pointer over it found the paragraph instead. Pictures and buttons
  worked, text links never. SlopOS now has its own `/etc/fonts/fonts.conf`
  (`programs/fonts.conf`): sans-serif, serif and monospace lead to DejaVu fonts,
  and `web.list` brings DejaVu Serif and DejaVu Sans Mono.
- The desk's PATH has `/home/slop/bin`, so `gaze` typed in a glass starts, as on
  Linux.

## 0.0.247 (2026-12-17)

- Over a link, GTK programs show frame's green hand, as on Linux. SlopOS had
  neither the file (`/usr/share/chasm/xcursors/default/cursors/hand`, from frame)
  nor `XCURSOR_PATH`, so gaze kept the arrow and hovering looked dead.
- An `.html` file of your own opens as a page in gaze. `web.list` brings
  shared-mime-info's `mime.cache`; without it WebKit showed the page's source.
- Clicks in gaze on the Dell still do nothing. In QEMU they work with the USB
  mouse, the PS/2 mouse, a fast click and the network on; the cause is not found.

## 0.0.246 (2026-12-17)

- An input event from `/dev/input/event0` carries the time since 1970, as Linux
  stamps it. It carried the time since boot. frame takes X's event times from
  these stamps, and its other times from the clock since 1970. GTK saw times from
  two clocks, and a click in gaze did nothing while glass, which uses no event
  times, worked.

## 0.0.245 (2026-12-17)

- A byte through a pipe, socket or terminal wakes only the programs that wait on
  that channel. Before, every sleeping program woke to look again. In QEMU a round
  trip through a pipe took 11 µs alone, 17 µs with 8 programs asleep and 55 µs with
  60. Now it takes 11.5 µs in each case. A desktop has some 100 threads asleep.
- A futex wake runs only the threads it wakes, and a thread in a futex wait or a
  nanosleep no longer wakes for bytes on any channel.
- `/proc/ps` therefore shows S for a waiting program far more often. It showed R
  when a program was woken only to look again.

## 0.0.244 (2026-12-17)

- The CPU may run from its lowest to its highest speed, with the energy setting
  halfway (128), on every core. It was capped at its most efficient speed with
  "save the most", and gaze drew pages row by row. Idle stays the same on the Dell
  (2.79 W against 2.89 W).
- A netlink socket bound for news of routes gets the route as news when our address
  comes or goes, as on Linux. GLib's network monitor waits for that news: without
  it, gaze started before the wifi joined kept "only loopback, no network" for good.
  Its resolver then dropped every address it found.

## 0.0.243 (2026-12-17)

- `tools/swap quiet` no longer puts the Dell's sound chip to sleep under the cavs
  brick (sound then hung). A quiet brick that starts again leaves every card a brick
  drives as it is: such a card has its bus mastering on.
- A quiet brick that starts again repeats none of its chip setup: it loaded the
  screen's firmware (DMC) again while that ran, and started the sleeping cores anew.
  After a quiet swap the chip never rested (3.70 W where a clean start gives 3.11 W);
  which of the two did it is not known yet.
- The start screen's first line names SlopOS in the toy bricks' colours, with its
  version, the CPU's name and the memory. The cursor waits until every brick has
  started, so it no longer sits alone in the corner while the USB brick starts.
- The bar's network segment gives the wifi name 21 columns, up from 13
  (chasm-bits v0.1.9).
- A new base could be refused by `tools/swap base` (since 0.0.239): the check that
  keeps ring-3 bricks from a swap read a byte past the bricks' table for a base, and
  took it for the ring-3 mark when that byte happened to have the bit. A base skips it.

## 0.0.242 (2026-12-17)

- funkeys shows the games' pictures in glass, where it drew half blocks: the copy in
  `programs/` was built before glow drew kitty pictures without ImageMagick, which
  SlopOS does not have. bigger is built anew with it.
- `make homefiles` brings your `~/.launch`: the lines SlopOS can run (their programs
  come along), then SlopOS's own list without the names you already have. A group
  left empty is left out. `~/.launchrc` comes too.
- `make homefiles` brings `~/.deck/matrix`, so deck's Matrix decode is on as on Linux.

## 0.0.241 (2026-12-17)

- The bar shows the same segments as on Linux. The net segment is chasm-bits `net`
  (`bits-net`), with the outside address, the signal and the speed; the mail segment
  is `mailbox-multi` (`bits-mailbox-multi`), so the colours after it line up again.
- `/dev/wifi` gives the network's signal in dBm on a second line. The wifi brick takes
  it from each frame its network sends and passes it on with each SENT.

## 0.0.240 (2026-12-17)

- `tools/swap quiet` put the laptop's disk to sleep while the nvme brick used it, and files
  stopped being saved. A quiet brick that starts again now leaves NVMe disks and HD audio
  as they are, since the nvme and cavs bricks may have woken them.
- `/sys/class/thermal/thermal_zone0/temp` gives the CPU's heat, as Linux's `x86_pkg_temp`
  does, so the bar's cpu segment shows it as on Linux.

## 0.0.239 (2026-12-17)

- A brick can run in the CPU's ring 3: `RING3` on its line in `bricks.inc`. It runs on
  page tables of its own, where only its code and its memory are open, so it cannot read
  another brick, write the base, use a port or turn interrupts off.
- Its door calls and its return fault on purpose, and the base turns them into the call
  or the return. It may use nine doors; print and phys only on its own memory.
- A test brick, `hostile`, makes seven attacks from ring 3; each one breaks it, and it
  works again after it is started again.

## 0.0.238 (2026-12-17)

- `/dev/probe` times what each brick does with its messages. `echo on > /dev/probe`
  starts it; `cat /dev/probe` shows per brick and per message type how many came, how
  long each took, and the longest. `echo off` stops it and keeps the counts.
- Off, which is how SlopOS starts, it costs one compare each time a brick gets a message.

## 0.0.237 (2026-12-17)

- On a full disk, `seq`, `cat`, `cp`, `tar` and the other Simpler tools now say that their
  output could not be written in full, and end with 1. Before, they ended with 0 and the file
  was cut short with no word about it. They are built again with Simpler's fix.
- `yes` ends with 1 when it cannot write, as GNU `yes` does.

## 0.0.236 (2026-12-17)

- A new brick, `ish`, greets Intel's sensor hub the way Linux's driver does. On the Dell the
  touch row above the keys follows the room's light only after that greeting; without it the
  row keeps one dim light, too dim in a bright room.
- It reads no sensor. Once the hub runs, the brick waits on the hub's interrupt and asks for
  no timer. On a machine with no such hub it does nothing at all.
- `test/ishplay.py` plays the hub against the brick's own code: the start, a hub that never
  answers, one that resets again and again, and a machine with none.

## 0.0.235 (2026-12-17)

- The network is a brick of its own, `tcpip`: TCP, UDP, ping, ARP and DHCP, 2,800 lines cut
  out of the linux brick. This is the code that strangers on the network reach.
- When something breaks it, the base starts it again. Open connections end, as if the other
  end had reset them. The desktop, the programs and those that wait on a port go on.
  Until now such a break took every program with it.
- `SO_ERROR`, `getpeername` and the rest work as before; `bind` on a connected socket now
  says `EINVAL`, as Linux does.
- This version changes the linux brick's memory, so it needs a restart, not `tools/swap`.
- Idle cost: none. The network brick wakes for a frame, a program's call or its own timers,
  as before; each of those now takes one or two messages more inside the machine.

## 0.0.234 (2026-12-17)

- The files that reach the hardware (`/dev/mem`, `/dev/msr`, `/dev/port`, `/dev/pci`,
  `/dev/boot`, `/dev/brick` and `/dev/nvme`) are locked while the saved files are
  ciphered. Until now any program could take over the machine through them.
- `unlock COMMAND` asks for the passphrase and gives them to that command and to what it
  starts: `unlock make install`, `unlock tools/swap quiet`. `unlock` alone starts a shell.
- `brightnessctl` needs no such file any more. It reads and writes `/dev/backlight`, and
  the `quiet` brick, which knows the screen chip, sets the level (message `LIGHT`). It
  works on Meteor Lake and Arrow Lake chips.
- With no ciphered files in use there is no passphrase to ask for, and nothing is locked.
- Idle cost: none. The check runs only when one of those files is read or written.

## 0.0.233 (2026-12-17)

- gaze, the web browser, runs. A program that asks for the machine's addresses got an
  answer that did not say who sent it, and then an end of file that Linux never gives.
  glibc took that for a broken system and ended the program.
- Such a socket now works as on Linux: it names the sender, tells an answer's size before
  it is read, waits when there is nothing to read, and also gives the way out (the route).
- The log says "wifi: the radio sleeps between beacons" once the card has agreed to it.
- Idle cost: none. `poll` said all the time that such a socket had something to read; now
  it says so only when it has.

## 0.0.232 (2026-12-17)

- The brightness keys of a Dell laptop work. Only the laptop's firmware sees them, so the
  `dell` brick switches it to ACPI mode at start, as Linux does, and asks it which key was
  pressed. The key then goes to programs like any other.
- `DL_ACPI equ 0` in `bricks/dell.asm` turns this off, and the firmware is never called.
- In ACPI mode a short press of the power key may do nothing. Holding it down still
  switches the laptop off.
- Idle cost: one read of a port ten times a second, at moments the CPU is awake anyway.

## 0.0.231 (2026-12-17)

- Fixed: the second brick swapped in could land on top of the first, while that one was
  still in use. On the laptop a new base was written over the running `dell` brick, and
  SlopOS stopped. The look for free room began two bytes beside the line it needed, so it
  never saw the table of the bricks' entries.
- The test system now has that table's start off the line too, so the tests see this.
- `tools/mkhome`: the brightness keys tell the bar their new level.
- Idle cost: none. The look runs only when a swap is near.

## 0.0.230 (2026-12-16)

- Volume: the keys for mute, quieter and louder reach programs, and so do a Dell's two
  brightness keys and the keys for play, next and previous song.
- `/dev/volume` holds the volume in percent, and `wpctl` sets it with the words of
  PipeWire's tool, so key bindings from Linux work as they are.
- A new message, `VOLUME`, tells the sound card how loud. Both sound bricks take it while
  they play. Every boot starts at 30, also on the AC97 card, which was at full before.
- `tools/mkhome` brings the volume binds and the bar's volume number along.
- Idle cost: none. The message is sent when a sound card starts and when the volume is set.

## 0.0.229 (2026-12-16)

- Sound on the laptop: the new brick `cavs` drives Intel's Arrow Lake sound chip and its
  four Cirrus amplifiers. What a program writes to `/dev/dsp` goes to the speakers.
- The chip and the amplifiers need firmware, and the amplifiers what the factory measured
  on each speaker, which keeps them whole. `tools/ampfile` makes one file of that from
  Linux, and `tools/mkhome` brings it along. With no such files there is no sound card.
- It starts at a low volume. There are no volume keys, headphones or microphone yet.
- The sound brick leaves `SOUND` alone when its own card is not there. Before, it would have
  written to ports that belong to others.
- Idle cost: none while nothing plays. The chip is awake for about a second at boot, then
  sleeps (D3hot) and is woken by `SOUND`. While it plays, the brick looks 100 times a second.

## 0.0.228 (2026-12-16)

- The screen can be locked: Mod4 with Caps Lock starts bolt. The login's password opens it
  again, and with ciphered files their passphrase does. The crypt brick checks it, and only
  for the greeter and bolt's own gate, since each guess keeps the CPU busy.
- Mod4+Shift+Return opens a terminal in the folder of the program in front, as on Linux:
  `/proc/N/cwd` can be read as a link, and `/proc/N/stat` says which group is in front.
- `tools/mkhome` reads `~/.tilerc` and `~/.striprc`, and brings each program in `~/bin` that
  a key or a bar segment names, with the programs its script names. `--skip` (`SKIP=` with
  `make homefiles`) leaves out those that cannot work here.
- The status bar shows the backlight's level. Ctrl+F6, Ctrl+F7 and Mod4+Shift+z (a new bar)
  update it at once, so nothing asks for the level in between.
- `ping` takes `-c3` and `-W1` and ends with Linux's line of times, so the bar's `bits-ping`
  works. `pkill` takes `-x` and names of signals.
- `select` and `pselect6` are answered, so bash can read a line with its editing keys.
  `ioprio_set` is taken and does nothing: one priority for all.
- A path that is no address gives `EFAULT`. Before, it ended the program, and Rust's library
  asks `statx` so when the first file it looks at is missing.
- `/dev/fd/N` opens a copy of fd N, which bash's `<(...)` needs. `grep` takes `-o`.
- Idle cost: none. The locked screen waits for a key.

## 0.0.227 (2026-12-16)

- The base can be swapped while SlopOS runs, with every program left as it was:
  `tools/swap base` builds `slopos.asm` and puts it in. Every part of SlopOS but its boot
  code can now be changed without a restart.
- A new base runs on trial for a second. The old one gets each interrupt and fault first,
  and goes back to work if the new one breaks or hangs. `dmesg` says what happened and where.
- The trial cannot catch a new base that stops with interrupts off. Then the power key
  is left.
- `make test` puts in five bases that are broken on purpose, in the loop, an interrupt, a
  fault and a door, and one that hangs. The shell goes on after each. Then three whole ones
  take over in turn, and the last one goes on when another broken one comes.
- Idle cost: none. The trial's code runs only during that second.

## 0.0.226 (2026-12-16)

- A brick that was swapped out gives its room back, so bricks can be swapped for as long
  as SlopOS runs. Before, each swap used up more of the 2 MiB room until a restart.
- A program asleep in a system call goes on in the linux brick it fell asleep in. So the
  base first looks for addresses that still point into the old brick, and keeps it until
  there are none.
- `make test` swaps bricks in a running SlopOS now: five linux bricks in a room for two,
  with the shell still answering, and a program asleep across a swap.
- Idle cost: none. The base looks for old addresses only when `/dev/brick` is read, which
  takes a few ms.

## 0.0.225 (2026-12-16)

- The bricks call the base through 18 doors: a short jump each, through one table. First
  of the steps towards a base that can be swapped while SlopOS runs: a new base writes its
  own routines in the table, and every brick calls those, with its code unchanged.
- What the base knows while it runs sits in one block of memory, with room at its end. A
  new base finds it there. The tables that bricks read have a part of their own.
- `make test` checks that no brick goes around the doors.
- Idle cost: one more jump for each call into the base, and no new wake-up.

## 0.0.224 (2026-12-16)

- A new brick, `dell`, talks to a Dell laptop's embedded controller: the battery, the lid,
  and the backlight while the lid is closed. This sat in the linux brick, where a fault
  would end every program. The dell brick just starts again, and `tools/swap dell`
  changes it while SlopOS runs.
- Another make of laptop gets a brick of its own beside it, with the same messages
  and no change to the linux brick. A brick that does not find its own machine stays still.
- The linux brick asks for the battery with `LOOK` and gets `BATTERY`. Numbers younger
  than a second are used again, so the bar's reads share one look at the controller.
- The timer brick reads the clock chip and says the time with `CLOCK`.
- The linux brick touches hardware only where a program asks it to, in `/dev/mem`,
  `/dev/port`, `/dev/msr` and `/dev/pci`, and in `/proc/power` and `/proc/pci`.
- The log no longer lists the controller's events; they are still read.
- Idle cost: the lid's one read a second as before, and no new wake-up. One more brick
  hears each TICK.

## 0.0.223 (2026-12-16)

- Closing the lid makes the screen dark within a second, and opening it lights it as
  fast. It took up to 30 s, since the lid was looked at only when the bar read the battery.
- The linux brick now looks at the lid once a second, on a timer wake-up that comes anyway.
- Idle cost: one read of the laptop's controller a second, no new wake-up. Measured at
  rest: 2.76 and 2.72 W, 11 to 13 timer wake-ups a second, the same as before.

## 0.0.222 (2026-12-16)

- The wifi radio sleeps between a network's beacons. Once the keys are in, the wifi brick
  sends the two commands Linux sends to this card: one lets the firmware keep the beacons
  that say nothing new, one lets the radio sleep.
- Measured on the Dell at rest, 60% backlight: 3.20 W became 2.90 W. Pings after each
  quiet spell: 4 of 4.
- Idle cost: none; two commands at each join.

## 0.0.221 (2026-12-16)

- The wifi comes back after `tools/swap wifi`, and after the wifi brick breaks and starts
  again. Only a boot told the brick what /etc/wifi says, so a fresh one left the card
  asleep for good. It now asks for the file itself.
- `/dev/wifi` is empty until that new brick is on a network. It kept the old name, which
  made the swap look as if it had worked.
- A network brick that starts again is lent no more frames than it can take.
- Idle cost: none.

## 0.0.220 (2026-12-15)

- A program's short sleep costs one wake-up of the CPU, not three. The timer's period
  could grow only at a timer interrupt, so each sleep had its own wake-up, one 10 ms
  later and one more to grow again. The linux brick now sets the period to the next
  thing due as soon as no program runs. Twenty sleeps of 100 ms: 60 wake-ups, now 22.
- A stopped program (SIGSTOP) costs none. It counted as one that runs, which kept the
  timer at 100 wake-ups a second. The deck stops Claude Code after ten idle minutes, so
  a laptop left alone with a deck open paid for this all the time.
- The programs' clock is right between two ticks too, where it was up to 100 ms behind
  when something else than the timer woke the CPU.
- Idle cost: fewer timer wake-ups; one more read of the CPU's timer for each run of the
  programs. Not measured on the Dell yet.

## 0.0.219 (2026-12-15)

- Claude Code no longer stops for ever on the first request after some quiet minutes. The
  server ends a quiet connection after 400 s; from then on only an eventfd wakes the thread
  that opens a new one. That thread never reads the eventfd, and SlopOS reported its
  writes to an epoll set with EPOLLET once only. Each write is now reported, as on Linux.
- `getsockopt` answers SO_TYPE: python's TLS refused every connection without it.
- The touch key row stays lit on the Dell now that the controller's event words are read.

## 0.0.218 (2026-12-15)

- The timer's longest period is 100 ms from the start, where it was 10 ms. Measured on
  the Dell at rest: 0.3 W less than with the fixed 10 ms period, and deep package sleep
  95% of the time where it was 85%. `echo 10 > /dev/tick` gives the old way back.
- The counters that named who kept the timer short (0.0.215, 0.0.216) are gone; they
  answered: no brick, but the sleeps of a running Claude Code, about ten a second a thread.
- The test for the touch key row (0.0.217) never ran on the Dell: its controller does not
  raise the "an event waits" bit. The event words are now read at each battery read,
  with no question first. Still a test, on loan. No test reaches it: QEMU has no controller.
- Idle cost: four more reads of the controller each 30 s on a laptop; fewer timer wake-ups.

## 0.0.217 (2026-12-15)

- A test for the laptop's touch key row, which goes dim two minutes after SlopOS starts and
  stays lit under Linux. On SlopOS two events of the laptop's controller waited unread for
  ever. The linux brick now answers them as an ACPI system does, where the bar reads the
  battery (every 30 s): it asks which event waits and reads the event words. The log says
  the first eight. Nothing is done with the events yet. QEMU has no such controller, so
  the first test is the laptop.

## 0.0.216 (2026-12-15)

- On loan, with 0.0.215's lines: the laptop named the linux brick as the caller that keeps
  the timer short, since some program's sleep is always about to run out. A write to
  `/dev/tick` now also logs each program whose sleeps ran out since the last write
  (`tick: pid N woke COUNT`). It costs one division per sleep that runs out.

## 0.0.215 (2026-12-15)

- On loan, to find what keeps the timer at 100 wake-ups a second on the laptop when
  `/dev/tick` allows 100 ms: a write to `/dev/tick` puts a line in the log for each caller
  that asked for a sooner tick since the last write (`tick: by ADDRESS COUNT`). It costs
  nothing while the period is fixed at 10 ms, which is how SlopOS starts.

## 0.0.214 (2026-12-15)

- A closed lid makes the screen dark, and an open lid lights it again at the level it had.
  SlopOS never suspends. The lid is read from the laptop's controller where the bar reads
  the battery, every 30 s, so the screen can stay lit for up to 30 s after the lid closes.
  It costs one more read of the controller per battery read and no wake-up of its own.
  Not run yet: QEMU has no such controller, so the first test is a lid closed on the laptop.

## 0.0.213 (2026-12-15)

- The keyboard brick no longer holds the start up. It waited for each answer from the
  keyboard chip by looking at the chip's port 65536 times. On the laptop one look takes long,
  so a mouse that never answered cost seconds: the 0.0.212 start screen stood with two toy
  bricks for half of the wait. It now looks every 0.1 ms, for 0.1 s at most.
- `/proc/interrupts`: a line per interrupt line that has fired since boot, with its count
  and the brick that owns it (`0: 5123 timer`, `16: 88 wifi`). One read at rest shows who
  wakes the CPU. Cost: one add per interrupt.

## 0.0.212 (2026-12-15)

- The start shows what it does. The lines the bricks print while they start waited in the
  queue until every brick had started, so on the laptop the screen stayed plain blue for nine
  seconds and then showed them all at once. The base now hands each brick's lines to the
  screen as soon as that brick has started, and draws one toy brick per started brick along
  the screen's bottom.

## 0.0.211 (2026-12-15)

- Fix: the wifi brick takes a new group key from the network. A network hands its stations a
  new key for frames to all now and then; the brick dropped that message once it was on the
  network, so from then on it could not read a question for its address and the network
  stopped reaching it. It now checks the message, gives the firmware the key, answers, and
  logs "wifi: the network gave a new group key". A frame to all under another key than the
  one in use is dropped and does not move the count of such frames.

## 0.0.210 (2026-12-14)

- Fix: the login screen's clock showed UTC, an hour behind in central Europe in winter. The linux
  brick now reads the offset for the time at boot from `/etc/localtime` and hands it to
  the greeter. The log says it: "linux: the login screen's clock is at +0100".
- New: `reboot` and `poweroff` keep the log of the run in `/var/log/last.log` (yours
  alone to read), so a fault that ends in a restart leaves its lines behind.
- New: `brightnessctl`, with the words of the Linux tool: `brightnessctl s 60%`,
  `s +10%`, `s 10%-`, and no word to read the level. It writes the Intel screen chip's
  backlight register, never below 1%, and says so on a machine with another chip.
- Idle cost: none. One file lookup more at each start of the login screen.

## 0.0.209 (2026-12-14)

- Fix: a connection that waited for the other end's answer never noticed that the other
  end was gone. A program on the laptop once waited 32 minutes for an answer that could
  not come. Now a connection that hears nothing for a minute asks whether the other end
  is there; five asks with no answer, 10 s apart, and it ends with ETIMEDOUT.
- A program sets its own times with TCP_KEEPIDLE, TCP_KEEPINTVL and TCP_KEEPCNT.
- Cost: one small packet a minute for each connection that sits quiet; none with no
  connection open, and none for connections to the machine itself.

## 0.0.208 (2026-12-14)

- Fix: 0.0.207 never loaded Intel's screen firmware, so its new power step never ran. The
  new line's text stood inside the firmware name's length, and the file was never found.
  The build now stops if that length is not the name's.
- The log of what the bricks print is 8192 bytes, twice what it was, so a chatty brick
  pushes fewer of the boot's lines out. It is as much as /proc/log can hand out.

## 0.0.207 (2026-12-14)

- quiet: with Intel's screen firmware loaded, the power for a second and a third screen
  (the sections PW_2, PW_B and PW_C) is switched off at start, as i915 does: one section
  a step, each waited for, and only when pipes B and C and the VGA plane are off. With
  PW_2 on the screen never reaches its deep states. The log has one line with the
  register before and after. Not yet run on the Dell; QEMU has no such chip, so no test
  reaches it. Idle cost: none.

## 0.0.206 (2026-12-14)

- Fix: the screen firmware's second program, the one for the picture path (pipe A), was
  never loaded. Its place starts at 0x90000 and the loader refused all from there on. Both
  bounds are 0x98000 now. On the Dell the chip then has all 2610 words; no gain in watts
  or sleep depth was measured yet. QEMU has no such chip, so no test reaches this.
- The pointer's speed on SlopOS is its own: `sensitivity = 130` in `programs/framerc`. The
  mouse's and touchpad's plain steps move the pointer less far than on Linux. `mkhome`
  now lets SlopOS's frame lines win over the ones copied from your `~/.framerc`.

## 0.0.205 (2026-12-14)

- Fix: a save that was cut short (the power went, or a shutdown fell inside a save) left
  newer pieces in the region not in use. A later save took that region for a copy and kept
  them, and the start after that read files at two moments: "a file on the disk is
  damaged", or a file with old and new parts. Now the first sector says a save began
  before its first piece goes, and a start after a cut save writes that region anew.
- Fix: `shutdown` and `reboot` switch the power between two saves, never inside one.

## 0.0.204 (2026-12-14)

- Fix: `tools/slopsync pull` left a file alone when it had changed on both sides, and the
  copy from SlopOS stayed in the place where nobody read it. Notes written on SlopOS were
  lost that way. Now that copy is put beside the file as NAME.from-slopos, and a push
  never carries such a copy back.

## 0.0.203 (2026-12-13)

- Fix: `wifi NAME` with no password put the network first in /etc/wifi without one, ahead of
  the saved entry, so a network that worked could no longer be joined. Now the saved
  password is kept, and each network is in the list once.
- `wifi NAME password=SECRET` is read as the password SECRET; before, the "password=" went
  into the password. Idle cost: none.

## 0.0.202 (2026-12-13)

- The backlight starts at 60% of full on an Intel screen chip. The boot firmware left it
  at 30% on battery, so power numbers from SlopOS and from Linux at 60% could not be
  compared. A backlight that is off stays off. Idle cost: none, two reads and one write
  at start.

## 0.0.201 (2026-12-13)

- Fix: a save could put a file on the disk twice, or lose it, or leave the list of files
  damaged. A save writes the files' 2 MiB pieces one by one while programs run, so a piece
  written early could change before the last one went. Now the save looks again before it
  writes the first sector, writes the pieces that changed once more, and no program runs
  during that second round.
- The warning about a damaged file on the disk also names the last whole file before it.
- `tools/slopsync` keeps each name once in the place (the newest, else the last one), also
  when its list names a place twice, and a pushed place keeps the files' times of change.
- `tools/mkhome --deck` names a `CLAUDE.md` above two session folders once.

## 0.0.200 (2026-12-13)

- `tools/mkstick --map` puts `build/slopmap` on the stick as `\slopmap`, so a stick boots
  SlopOS with its files in the place on the PC's own disk.
- New test: a ciphered files' place laid into the mapped pieces of an NVMe disk. SlopOS
  opens it with the passphrase, and `tools/slopsync` reads what SlopOS wrote there.

## 0.0.199 (2026-12-13)

- SlopOS can keep its files inside another system's disk. `tools/mkplace FILE 50` makes a
  file on Linux and a map of where its pieces are on the disk; with the map on the boot
  disk as `\slopmap`, the nvme brick takes the file as the files' place.
- The brick checks a mark in the file's last 4 KiB against the map before it writes, and
  every write is held inside one mapped piece. With no map, or a mark that does not
  match, it writes nothing: "nvme: the files' place is not where the map says, so the
  disk is left alone".
- With a map the disk is woken at start (about half a second); without one it sleeps
  until the first read, as before.

## 0.0.198 (2026-12-13)

- Wifi joins the network that `/etc/wifi` names first, of those in reach. Before, the
  strongest known network won, so an airport's open network beat a phone's hotspot.
  The signal now picks only between two access points with one name.
- `tools/mkhome --wifi` lists the networks with a password first, the last used on top,
  and the open ones last.

## 0.0.197 (2026-12-13)

- A new program, `ext4`, reads the files of a Linux disk: `ext4 ls /home` lists a folder,
  `ext4 cat FILE` shows a file, `ext4 get PATH` copies a file or a whole folder into SlopOS.
  It reads the first ext4 partition on `/dev/nvme` and never writes to the disk.
- After an unclean Linux shutdown it warns that the newest changes may be missing.

## 0.0.196 (2026-12-13)

- A new brick, nvme, reads the laptop's own NVMe disk. A program reads the disk as
  `/dev/nvme`, in whole sectors. The brick never writes: a write gets an error back.
- The disk and the port in front of it stay asleep until something reads `/dev/nvme`,
  so an idle SlopOS pays nothing for it.

## 0.0.195 (2026-12-13)

- SlopOS catches a machine check: the CPU's own alarm for broken hardware, or for a
  register read from a part that is switched off. It writes which bank of the CPU
  raised it and the bank's status word on the screen, and stops. Before, the CPU
  just stopped, and a laptop only blinked its fault light.

## 0.0.194 (2026-12-13)

- On Meteor Lake the battery lasts longer while the picture stands still: the Dell
  idles at 4.7 W, where it idled at 5.6 W. The quiet brick switches on the panel's
  self refresh: the panel shows the last picture from its own memory, the chip stops
  sending it, and for the first time rests in its deepest state (package C10, 80% of
  the time). The screen brick wakes the panel before each draw.
- With Intel's screen firmware (`/lib/firmware/i915/mtl_dmc.bin`) among the files on
  the boot disk, the quiet brick loads it and allows the screen's sleep states.
  `tools/mkhome` puts the file there when your Linux has it. The file is Intel's and
  no part of SlopOS.
- Measured by hand on 0.0.193, with the firmware loaded. Not yet measured: this
  build from a cold boot, and self refresh without the firmware. `BATTERY.md` has
  the steps and the numbers.

## 0.0.193 (2026-12-12)

- A program that reads 8 bytes of a chip's register through `/dev/mem` gets both
  halves. It got the low half twice on the Dell, since many registers are 4 bytes
  wide. The read and the write now go as two of 4 bytes.

## 0.0.192 (2026-12-12)

- On Meteor Lake the battery lasts longer: the Dell idles at 5.3 W, where it idled
  at 5.9 W. The firmware told the chip's power unit that the screen needs all the
  memory bandwidth there is, so memory never ran at its slow speed. The quiet brick
  now asks for what Linux asks with one screen on.

## 0.0.191 (2026-12-12)

- `shutdown`, `poweroff` and `reboot` say each step: "saving the files", then "files
  saved, switching off". A machine that stays on shows which step it waits at.

## 0.0.190 (2026-12-11)

- With the timer's long period on (`/dev/tick`), wifi is as fast as with the short
  one: 100 MB in 3.6 s and a ping in 20 ms. The wifi brick no longer asks for a
  tick of 10 ms while frames go by, once the card wakes it itself.

## 0.0.189 (2026-12-11)

- The wifi card wakes SlopOS when frames come in, where SlopOS looked at the card at
  each tick of 10 ms. The base has one interrupt vector for a card's own message
  (MSI-X), and a brick asks for it with `msi_on`. The tick still looks too.
- The wifi brick counts the frames the linux brick has not read yet, so two looks
  close together cannot overwrite a frame.
- A download of 100 MB takes 3.58 s (Linux 3.1 s); a ping takes 20 ms, as on Linux.

## 0.0.188 (2026-12-11)

- A download of 100 MB over wifi takes 3.65 s, where it took about 5 s. Linux takes
  3.1 s on the same network.
- A fast download overwrote its own frames on the way from the wifi brick to the
  linux brick. The brick now keeps 1,024 frames apart and hands over 900 at most
  in one look at the card.
- The card gets 1,016 buffers to fill, where it had 248. SlopOS uses 4.5 MiB more
  memory for this.

## 0.0.187 (2026-12-11)

- A download of 100 MB over wifi takes about 5 s, where it took 14.5 s. Linux takes
  3.1 s on the same network.
- A network that wants to send many frames with one answer for all of them asks
  first. SlopOS now says yes, for up to 64 frames, and tells the card's firmware.
- Frames of one such burst can arrive out of order. The check for a frame sent twice
  now takes a frame up to 64 numbers back, once.

## 0.0.186 (2026-12-11)

- A download of 10 MB over wifi takes 1.5 s, where it took 11 to 60 s. Linux takes
  0.5 s on the same network.
- The cause: the network drops stretches of a fast download, also for Linux. SlopOS
  kept one stretch of the bytes that came after a hole and dropped the rest, and it
  could not tell the server which bytes it had. The server then sent one piece per
  round trip.
- SlopOS now keeps up to 16 stretches per connection and names three of them in each
  answer (SACK), so the server sends only what is missing.

## 0.0.185 (2026-12-11)

- On a network with the fast modes the wifi card's firmware now picks each frame's
  rate, where SlopOS sent every frame at 24 Mbit/s. Data frames go on a ring of their
  own, and the firmware sends several in one go when they wait.
- An upload of 2.2 MB takes 1.0 s on the real card, where it took 2.8 s. Linux takes
  1.0 s on the same network.
- If 16 frames in a row are lost that way, SlopOS goes back to the fixed rate.

## 0.0.184 (2026-12-11)

- The wifi card gets 248 buffers for frames coming in, where it had 64. With the bigger
  window of 0.0.180 a server sends longer bursts, and a download now and then got
  under 1 MB in a minute. Three runs on the real card all finished 10 MB (11 to 45 s).

## 0.0.183 (2026-12-11)

- An upload stopped after about 88 KB since 0.0.180. With the bigger window SlopOS sent
  all it had at once, megabytes in one burst, and the network dropped most of it.
- A connection now sends ten segments first and more as answers come, up to 64 KiB
  not answered. After a loss it halves that and grows slowly.
- A lost segment goes out again when three answers in a row ask for it, where SlopOS
  waited a second for each.
- On the real card: 2.2 MB up in 2.8 s, where it never finished.

## 0.0.182 (2026-12-10)

- A wifi network that goes silent with no goodbye is noticed: the
  card's firmware counts the beacons it missed, and at 19 in a row
  the wifi brick stops and joins anew, as it does when it is sent
  away. Before, it stayed "on" a network that was gone.

## 0.0.181 (2026-12-10)

- The timer may wake an idle machine 10 times a second, where it was
  100: `echo 100 > /dev/tick` lets its period grow to 100 ms while no
  brick needs a tick sooner. A key, a frame from the network or a
  program with work cuts a long period short at once.
- It is off until it is measured on a laptop: /dev/tick starts at 10,
  which keeps the period fixed. A read gives the longest period, the
  one running now, and how often the timer has woken the CPU.

## 0.0.180 (2026-12-10)

- A connection SlopOS opens can hold 2 MiB on its way in, and tells
  the other end so (TCP window scale). The most was 64 KiB, which on
  a line with 30 ms there and back stops at about 16 Mbit/s.
- Fixed: emptying the spare connection record's kept stretch wrote
  8 bytes past the end of its table.

## 0.0.179 (2026-12-10)

- Wifi joins the fast way. SlopOS picks the 5 GHz network unless the
  2.4 GHz one is 15 dB stronger, makes its channel as wide as the
  network's (up to 80 MHz) and tells the access point it takes the
  fast rates (802.11n and 802.11ac). A fast join that never gets on
  is tried the plain way next.
- Frames the access point packs several to one (A-MSDU) are taken;
  they were dropped.
- Measured on the real card: 10 MB came down in 9.1 s, from 10.5 s.
  The next limit is in SlopOS's own network code, which never lets a
  server send more than 64 KiB at a time.

## 0.0.178 (2026-12-10)

- Downloads over wifi are about ten times faster. When one piece of a
  download went missing, SlopOS threw away every piece that came after
  it, and the server had to send them all again, one at a time. SlopOS
  now keeps the bytes that come early and joins them on when the gap
  fills. Measured on the real card: 10 MB took over 60 s, now 10.5 s.

## 0.0.177 (2026-12-10)

- Wifi no longer loses frames in a burst. When frames come close
  together the card puts several of them in one buffer, and the wifi
  brick read only the first. About half of all pings got no answer on
  a busy network, and a download crawled. The brick now reads every
  packet in a buffer, up to the card's end mark.

## 0.0.176 (2026-12-10)

- roam, the Fe2O3 wifi picker, runs on SlopOS: a list of the networks
  the last scan heard, Enter joins one and asks for its password the
  first time, `f` forgets one. Leaving a network, the radio switch and
  VPNs are not there yet. It costs nothing while it is closed.

## 0.0.175 (2026-12-10)

- `wifi` gets you onto a network from inside SlopOS. Alone it tells
  which network the machine is on and which the last scan heard.
  `wifi NAME PASSWORD` saves the network first in `/etc/wifi` and
  joins it at once, with no restart.
- The bar shows the network's name. It reads the new file `/dev/wifi`
  once in 30 seconds, which is one small program started each time. A
  write to that file makes the wifi brick read `/etc/wifi` anew.

## 0.0.174 (2026-12-10)

- The wifi card is left alone while nothing comes. On the network the
  wifi brick read one of the card's registers and wrote another on
  every tick, 200 times a second in all. The card already writes into
  memory how many frames it has delivered, so the brick now reads that
  and touches the card only for a new frame, and once in 2.5 seconds
  to look for an error. A card nobody asks can let its link sleep.

## 0.0.173 (2026-12-10)

- Wifi comes back by itself. When the network sent the card away, or
  a join failed, the card went to sleep for good. Now the wifi brick
  tries again after 10 seconds, then 20, 40, up to 160: it asks the
  linux brick for `/etc/wifi` anew and starts the card as at boot.
  - The frames the card held go back to the linux brick.
  - On a network again, the linux brick asks it for an address anew.
  - With no network saved, nothing is tried.

## 0.0.172 (2026-12-10)

- Wifi joins on a busy air. The wifi brick had one wait of 20 seconds
  for the firmware's start, the scan and the join together. Where the
  scan heard 31 networks, the join ran out of time and the card went
  to sleep. Each step now has the whole wait.
- When the firmware gives no answer, the line also says the step the
  brick waited at.

## 0.0.171 (2026-12-10)

- Claude Code 2.1.341 starts. It updated itself on SlopOS and then
  ended with "can't run this executable's compiled code". Its new Bun
  runs code compiled ahead of time and asks two things first:
  - `/proc/sys/vm/mmap_min_addr`, to see that the lowest pages stay
    empty. SlopOS now has the file; its first 2 MiB were always empty.
  - `mremap`, to move that code to a new place. SlopOS now has the
    call: memory moves by a copy, to a named place too.

## 0.0.170 (2026-12-09)

- Saving comes back after a failed save. When a save to the stick
  failed, the linux brick stopped saving until a restart, even once the
  stick answered again. Now a disk brick that reports the same disk
  again (the same size, while no disk is in use) brings the saves back,
  as it already did after the disk brick broke. Found on the Dell: a
  power test put the stick's USB link to sleep, a save failed, and
  `tools/swap usb` alone could not bring saving back.

## 0.0.169 (2026-12-09)

- Clocks show local time. SlopOS had no `/etc/localtime`, so the
  strip's clock and every program showed UTC. The file comes from the
  machine that builds the image.
- `tools/swap` keeps its symbol maps in `maps/` at the top of the
  repo. They were in `build/`, which a stick's sync leaves behind, so
  after a trip to Linux no brick could be swapped.
- A stick made with a Claude Code session gets `rsvg-convert`, so
  pointer shows SVG files.
- Fixed: the line "the CPU picks its own speed" printed the
  watermark line after it, also on machines with no such screen chip.

## 0.0.168 (2026-12-09)

- The CPU chip rests deeper: package C6 about 55% of the time, where it
  never went below C2. The firmware turns on watermark level 0 alone
  for the screen's plane, so the screen could not wait while memory
  sleeps, and memory never slept. The quiet brick now turns on levels
  1 to 5, sized from the latencies the chip reports, twice what i915
  would set. On the Dell the battery gives 6.5 W, where it gave 7.2 W
  (8.1 W with port 00:06.0 awake, which 0.0.167 puts to sleep).
- 0.0.166's "8.0 W to 7.3 W" came from the PSys counter, which reads
  less than the CPU chip alone on this Dell. The battery showed about
  0.6 W saved.

## 0.0.167 (2026-12-09)

- quiet puts a PCI port to sleep once every card behind it sleeps.
  On a Dell the card reader slept but its port stayed awake, and one
  awake port with nothing to do keeps the whole chip from resting
  deeper than its second level.
- How it was found: on Linux, on the same Dell, one power saving at
  a time was taken away and measured. Holding that one port awake
  took Linux from 82% of the time in the deepest rest to 0%, with
  91% at the second level, and the chip from 1.7 W to 2.9 W: the
  numbers SlopOS shows. A 100 Hz tick cost 0.5 W, USB and wifi
  nothing, the screen's self-refresh 0.1 W.
- Not measured on SlopOS yet. QEMU's ports have no power switch, so
  the suite checks that the port is found, not that it sleeps.

## 0.0.166 (2026-12-09)

- The quiet brick puts more unused cards to sleep at boot: a camera's
  image processor, Intel's GNA and NPU, a card reader, HD audio and
  any sound card but QEMU's AC97, a USB4 host's two parts, and each
  xHCI but the one the usb brick drives. On the Dell, measured live,
  the whole board drew 7.3 W with them asleep and 8.0 W awake.
- PCI bridges stay awake: asleep, they cut the board by 0.4 W but
  raised the CPU chip by 0.9 W, which points to something busy.

## 0.0.165 (2026-12-09)

- Python's `subprocess` starts programs again. It asks glibc to close
  the files the new program should not get, and glibc uses the call
  `close_range` for that. SlopOS had no such call, so glibc tried to
  read `/proc/self/fd` instead, found nothing, and reported "No such
  file or directory" for the program. The linux brick now answers
  `close_range`, and its table of calls reaches 439.

## 0.0.164 (2026-12-09)

- The strip shows how full the disk is: the `disk` part from
  chasm-bits, as on the Linux desktop. It runs once a minute.

## 0.0.163 (2026-12-09)

- The wallpaper gets its text. astro writes it with DejaVu Sans and
  DejaVu Sans Bold, and SlopOS had only DejaVu Sans Mono. Both fonts
  now come from the Linux that builds SlopOS, through `files.list`.

## 0.0.162 (2026-12-09)

- A brick can be swapped while SlopOS runs, with no restart:
  `tools/swap BRICK` builds `bricks/BRICK.asm` and writes it to the
  new file `/dev/brick`. The base takes it in between two messages
  and says "base: brick quiet swapped in".
  - Ten bricks start afresh, as after a crash. linux and crypt keep
    their memory as it was, so programs and the ciphered files' keys
    go on; they get the new message SWAP. A program asleep in a system
    call finishes it in the old code.
  - Each brick has 16 KiB of spare memory to grow into. A new linux
    or crypt must keep its variables where they were: new ones go at
    the end of its `.bss`. `tools/swap` checks this.
  - `tools/swap` needs the map of the running build, which
    `make install` keeps in `build/maps/` (`maps/` since 0.0.169). Swapped bricks use a 2 MiB
    room; once full, restart SlopOS.
- Any program may swap a brick, as it may write `/dev/mem`. Both must
  be locked before SlopOS is a daily system.

## 0.0.161 (2026-12-09)

- A busy core no longer makes the laptop draw 17 W. The firmware
  leaves the CPU at a fixed speed request, and one busy core ran at
  5 GHz. The quiet brick now hands the speed to the CPU itself (HWP),
  as Linux does, capped at its most efficient speed and set to save
  power first. On the Dell, one busy core: chip 16.8 W before, 5.3 W
  after. Idle stays where it was. It says "quiet: the CPU picks its
  own speed, saving power".

## 0.0.160 (2026-12-09)

- `tools/powerlab` writes down how SlopOS leaves the hardware: each
  PCI card's sleep state and link power saving, the CPU's power
  settings, and the power registers of an Intel screen chip. The
  lines are shaped as a Linux dump of the same values, so `diff`
  lists what Linux does and SlopOS does not. It only reads.
- `dd` takes `iflag=skip_bytes`, as Linux's dd: `skip=` then counts
  bytes. A CPU setting is at the place of its number in `/dev/msr`,
  and most numbers are no multiple of 8.
- Why: on the same Dell, idle, Linux draws 3 W with the chip in its
  deepest sleep 80% of the time. SlopOS draws 8 to 9 W and the chip
  never sleeps deeper than its second level.

## 0.0.159 (2026-12-09)

- pointer shows pictures sharp in glass. SlopOS's pointer was built
  before its picture library (glow 0.1.54) stopped needing
  ImageMagick, which SlopOS does not have, so it drew each picture
  as coarse colour blocks. pointer is rebuilt with today's glow.

## 0.0.158 (2026-12-09)

- 0.0.157 was built inside SlopOS and never run. Run now, in the test
  suite and by hand; two things did not work and do now:
  - `stat -c %Y` printed 0 for every file, since the `stat` tool had
    the 0 built in. It prints the file's time of change.
  - `lseek` refused the hardware files, so `dd skip=` read the wrong
    place in `/dev/msr`, `/dev/mem`, `/dev/port` and `/dev/pci`.
- Two new tests: a new file's time, and reads of `/dev/pci` and
  `/dev/msr` (a register the CPU lacks gives an error).

## 0.0.157 (2026-12-09)

- SlopOS can install itself. `make install`, run inside SlopOS, builds
  a new SlopOS and puts it on the stick's boot partition. The old one
  stays as `PREV.EFI`, so a bad build is one file rename away.
  - `/dev/boot` reads and writes the boot partition, 512 bytes at a
    time, and nothing outside it.
  - `tools/fatput` puts one file into a FAT32 partition in place. It
    writes the new file into free room first and changes the folder
    entry last, so a stop halfway leaves the old file working.
    `tools/fatput --test` checks it on a made-up partition.
- Files programs make now have a time of change. `ls -l`, `stat` and
  `utimensat` see it; they all said 1970 before. pointer uses that
  time to hand bare the folder it ended in, so on SlopOS it always
  went back to the folder it started in.
- New files to measure and tune power with (every program may use
  them, since a SlopOS program is root):
  `/dev/mem` (memory by its address), `/dev/msr` (CPU settings: the
  file position is the setting's number), `/dev/port` (I/O ports) and
  `/dev/pci` (PCI settings: the position is bus, device, function and
  offset, as `bus << 16 | dev << 11 | fn << 8 | offset`).

## 0.0.156 (2026-12-09)

- The cores SlopOS does not use now sleep. The firmware left them in
  a light nap. A laptop drew 10.6 W in the chip with nothing running,
  and those cores are the likely cause. The quiet brick starts each one
  anew at boot and leaves it in its deepest sleep (MWAIT, or HLT on a
  CPU without it). It says "quiet: 15 other cores put to sleep".

## 0.0.155 (2026-12-09)

- `uname` says SlopOS, and SlopOS's own version as the release:
  `uname -sr` prints "SlopOS 0.0.155". It said "Linux 6.1.0".
- The system call behind it still answers "Linux 6.1.0", since
  Linux programs ask it what they run on.

## 0.0.154 (2026-12-09)

- Claude Code no longer keeps the CPU busy while it waits. It used a
  whole core on SlopOS, so the laptop drew 15 W and the pointer
  stuttered.
- Why: it asks epoll to say once that the terminal can take output
  (EPOLLONESHOT). SlopOS said so on every call, 8,000 times a
  second. Now such an entry is said once and then waits until the
  program asks for it anew.

## 0.0.153 (2026-12-08)

- Claude Code's Write, Edit and Bash tools work. They open a folder
  and then name its files as `/proc/self/fd/N/name`; such a path now
  leads into the folder open on fd N, as on Linux.
- `utime`, `utimes` and `utimensat` answer. A file keeps no times
  here, so they change nothing, but Claude Code's lock files no
  longer fail on them.
- Intel graphics at 00:02.0 counts as the screen's card when there is
  a screen. On one Dell laptop the screen's memory is in none of the
  card's address ranges, so the card was put to sleep and its GPU
  was never allowed to rest (RC6).
- A held key repeats after 250 ms, 30 times a second, as on Linux.
  It was 500 ms and 11.
- The PS/2 pointer counts 8 steps a mm, twice as many as before.

## 0.0.152 (2026-12-08)

- SIGSTOP stops a program and SIGCONT lets it go on. Before, a
  stop signal ended the program.
- Why it mattered: deck pauses an idle Claude Code this way after a
  minute, so every deck session on SlopOS ended a minute after its
  first answer.
- SIGTSTP, SIGTTIN and SIGTTOU stop a program too, unless it has a
  handler for them.

## 0.0.151 (2026-12-08)

- `shutdown` switches a Dell laptop off. It stayed on, with the screen
  frozen, and only the power button ended it.
- Why: the brick gave the ACPI port the sleep number and "sleep now"
  in one write, and cleared the port's other bits. Now it keeps the
  other bits, writes the number first and "sleep now" second, as
  Linux does.

## 0.0.150 (2026-12-08)

- Wifi no longer dies after 128 frames out. The network sent the card
  away about a second into any real use (a Claude Code session, a
  download), and nothing answered after that, not even a ping.
- Why: the ring for frames out has 128 places, but this card wants
  its write index to count on to 65536. The brick went back to 0 at
  128, so the card took it as 65408 frames to send.
- Not fixed yet: once a network sends the card away, the brick does
  not join again before a reboot.

## 0.0.149 (2026-12-08)

- `watts` tells what the CPU chip drew over 5 seconds, its cores and
  its graphics apart, and how much of that time the whole chip and
  this core slept, by depth. `watts 20` measures 20 seconds.
- `/proc/power` has the counters it reads, a name and a hex number a
  line. A counter the CPU does not have is left out.
- Why: SlopOS drew 15 to 17 W idle on a Dell where Linux draws 2.4 W.
  These numbers tell the CPU's part from the screen's and the cards'.

## 0.0.148 (2026-12-08)

- `poweroff` (also `shutdown` and `halt`) switches a real laptop off.
  It writes the "off" word that ACPI's tables give to the port they
  name. Before, it called UEFI, and on a Dell that call broke and the
  prompt came back with no word. `reboot` uses the reset port the same
  way. UEFI's call is still tried last.
- `ping 9.9.9.9` asks a machine whether it answers, four times, and
  says how long each answer took, in steps of 10 ms. `-c 2` asks two
  times. It takes an address in numbers, no name.
- A ping socket, as on Linux: `socket(AF_INET, SOCK_DGRAM,
  IPPROTO_ICMP)`. SlopOS still answers no ping from the network.
- Not tried on the Dell yet. QEMU's suite checks both, with UEFI's
  call cut out by hand once for `poweroff` and `reboot`.

## 0.0.147 (2026-12-08)

- `tools/slopsync pull` joins a log of lines (`.jsonl`) that grew on
  both sides since the last push: the lines from Linux, then the
  stick's. So a Claude Code session used on Linux after the push, and
  then on the stick, loses neither part.
- The list `tools/mkhome --deck` writes now has your sign-in to Claude
  and `/etc/alias` (both since 0.0.146, not said there). A sign-in
  renewed on the stick comes back with a pull.
- Seen in QEMU: Claude Code 2.1.322 starts on SlopOS in a session's
  folder, and the session's hooks in bash and python run.

## 0.0.146 (2026-12-08)

- A script runs as on Linux. When a file that may run starts with
  `#!`, `execve` starts the program its first line names, with the one
  word the line may give and then the script's path. Before, only
  shells could run a script, and only as their own kind.
- `env` runs a program: `env NAME=value program words`, with `-i` for
  no settings. It is in `/usr/bin` too, where `#!/usr/bin/env python3`
  looks for it. With no program it lists the settings, as before.
- `tools/mkhome --deck` writes `/etc/gitconfig` with no pager, since
  SlopOS has none, and carries your `~/.gitconfig`.
- `tools/slopsync`: a list line `!name/` leaves out folders of that
  name only. `!build` also left out a file named `build`.
- Seen once in QEMU and not again in 60 tries: a program ended with a
  fault inside a call that takes a folder and a path. Not found yet.

## 0.0.145 (2026-12-08)

- `/etc/alias` gives a folder another name: one line,
  `/home/you /home/slop`. A path that starts with the other name
  reaches the folder, and `getcwd` answers with the other name. So a
  program that remembers paths from another machine finds its files.
- `tools/slopsync` carries files between Linux and a stick's ciphered
  part: `push` puts the files a list names on the stick and keeps the
  stick's other files, `pull` brings them back. A pull leaves alone a
  file changed on Linux since the last push, and names it.
- `tools/mkhome --deck DIR` (`make homefiles DECK=DIR`) readies a stick
  for a Claude Code session in deck: deck, fleet, git, make, nasm, ld,
  python3 and this Linux's grep, sed, awk and find, plus
  `build/sync.list` for slopsync.
- Tried in QEMU with those files: git reads a repository, and `make`
  builds SlopOS inside SlopOS.
- Not there yet: a script does not start from its first line (`#!`),
  and files have no time of change, so `make` and git cannot tell a
  changed file by its time.

## 0.0.144 (2026-12-08)

- Files that programs make may fill 4 GiB, up from 1 GiB. They still
  live in memory and are saved in 2 MiB pieces. Their room moved to
  addresses of its own, so it no longer ends where addresses end.
- A place for the files now needs 4 GiB, or 8 GiB for the two copies
  that a power cut cannot tear. A disk or stick from an older SlopOS
  must be made anew (`tools/mkstick`): its second copy sits where
  this one does not look.
- Not in the suite: a file past 1 GiB. One of 1.5 GiB was written,
  added to and saved by hand in QEMU.

## 0.0.143 (2026-12-07)

- Wifi carries the network. Once the card has the WPA2 keys, the wifi
  brick is a network card to the linux brick, as the net brick is in
  QEMU: it says so with `SENT`, passes each frame in as `FRAME` and
  sends what `WIRE` lends it. The linux brick then asks for an address
  (DHCP) as on a cable. Open networks work the same way, in the clear.
- The card ciphers each frame (CCMP) and numbers the frames out. Of
  the frames in, the brick takes only those the card deciphered
  whole, with a packet number above the last: a frame played back is
  dropped.
- `/etc/wifi` may name many networks: a line `name=...` each, and a
  line `password=...` after it. The brick joins the best one in reach.
  Its copy of the file is wiped when the scan ends; only the PMK of
  the network picked stays.
- The card now sleeps until the linux brick has read the files, and
  hands over `/etc/wifi` with the new message `NETS`. So the file can
  be in the ciphered part of a stick, read after the login.
- `make homefiles CRYPT=1 WIFI=1` brings the card's firmware and the
  wifi networks NetworkManager has saved, the passwords in the
  ciphered part only.
- New check: test/wififrames.py lends the brick frames and plays the
  card, for frames out and in, the names in `/etc/wifi` and the PMK.
- Not done yet: joining again after a network drops the card, a new
  key for frames to all, and more than one speed (24 Mbps now).
- Tried on the air: on a WPA2 network it joined, got an address and
  looked up a name.

## 0.0.142 (2026-12-07)

- slop-greet, a login screen of SlopOS's own, takes the place of
  bolt-greet. It is a copy of bolt-greet with the session menu and the
  fingerprint reader taken out: it asks for one thing, and Enter starts
  the desk. It paints its own picture, at the screen's size: a night
  sky, stars, a valley of toy bricks and the name in six colours.
- On the desk the login screen asks for the passphrase of the ciphered
  files; the console prompt among the start lines is gone. The right
  one opens the files and starts the desk. After a log out the same
  passphrase lets you back in, and the password `slop` no longer does.
  Without the desk, the console asks as before.
- `/dev/vault` is how the login screen hands the passphrase over. Only
  the login screen may write to it. The crypt brick can now take a
  passphrase with the request to open, and can check one against a
  place that is open already without touching the keys in use.

## 0.0.141 (2026-12-07)

- The battery of a Dell laptop shows in the status bar: its charge in
  percent, whether it charges, and the watts. The linux brick reads the
  numbers from the laptop's embedded controller and shows them as the
  files Linux has in `/sys/class/power_supply`. On other machines the
  files do not open and the bar shows no battery.

## 0.0.140 (2026-12-07)

- One password at start. When your passphrase opens the ciphered
  files, the desk starts with no login screen. Log out, and the login
  screen asks for a password as before. With no ciphered files, or an
  empty passphrase, the login screen comes first as it did.

## 0.0.139 (2026-12-07)

- The USB brick looks for a stick for about two seconds at start. A
  real stick shows a moment after its controller starts; on the Dell
  it came after the login screen, too late for the saved files, the
  passphrase and your own login password.
- `shutdown` and `halt` are names for `poweroff`.

## 0.0.138 (2026-12-07)

- The CPU's own timer takes its speed from the CPU's crystal (CPUID
  leaf 0x15) on a real machine. On the Dell the PIT's second counter
  never ended, so 0.0.137 fell back to the PIT and still had no tick.
  `dmesg` now names the timer in every case.
- The desk's first terminal starts `/bin/welcome` by its full path.
  glass searches no PATH, so 0.0.137 showed no welcome line.

## 0.0.137 (2026-12-07)

- The CPU's own timer ticks, when it has one that goes on while the
  CPU sleeps. On a 2025 Dell laptop the PIT counted but its interrupt
  never came: no clock, no status bar, and a busy program froze the
  machine. `dmesg` says which timer ticks.
- A USB controller with no interrupt line of its own (255 on new
  laptops) is looked at on each tick. Before, the stick's files, the
  passphrase prompt and your own login password never showed there.
- The desk's first terminal says "Welcome to SlopOS" with the version.
  `uname -v` gives the version too.

## 0.0.136 (2026-12-07)

- `make homefiles PASS=1` asks for a login password of your own for
  the stick, in place of `slop`. With `CRYPT=1` its hash goes in the
  ciphered part.

## 0.0.135 (2026-12-07)

- When the base breaks, it says so on the screen, with the fault and
  where. Before, the line went to the serial port alone, so a laptop
  only froze.
- When a brick breaks or hangs while the desktop shows, its line is
  drawn over the desktop. Before, it was hidden until the desktop
  ended.

## 0.0.134 (2026-12-07)

- `make homefiles` without `CRYPT=1` stopped with an error after
  0.0.133, and left the old bundle in place. Fixed.

## 0.0.133 (2026-12-07)

- A new brick, crypt, keeps the saved files ciphered (AES-256-XTS).
  `sudo tools/mkstick --home --crypt /dev/sdX` asks for a passphrase
  and makes such a stick; SlopOS asks for it at each start. A stick
  that is lost or stolen then shows none of the saved files.
- A wrong passphrase is asked for again. An empty one starts SlopOS
  without the saved files.
- `make homefiles CRYPT=1` moves the Claude login to the ciphered
  part, and brings `~/.ssh/id_ed25519` and `known_hosts` there too.
  Without `CRYPT=1` no private ssh key goes on a stick.
- `tools/mkcrypt` makes the ciphered part on Linux (needs
  `python3-cryptography`). The passphrase goes through 500,000
  rounds of PBKDF2, about a second at each start.

## 0.0.132 (2026-12-07)

- The OpenSSH server on your own stick lets in no `ssh-rsa` key. An
  old RSA key in `~/.ssh/authorized_keys` went along before.

## 0.0.131 (2026-12-07)

Every brick was read line by line for bugs. These are fixed:

- A program file that lies about its sizes is refused. Before, its
  pieces could land on the base's memory.
- The message a brick broke on still reaches the bricks after it.
  Before, they never heard it: a key that broke one brick was lost.
- A picture of no size, or of more than 8192 dots a side, is refused.
  One of size 0 handed a program memory another program had used.
- A file entry on the disk that is neither a file nor a folder is not
  loaded. A prepared disk could plant a device that reaches the base.
- A file that landed in the room of a larger, deleted one kept all of
  that room at the next start. With 200 MB of it on a 256 MB machine,
  no program could start. The start now trims each file to its bytes.
- A write, a truncate or a move past all the room is refused, as are
  negative places in a file. The size sum could wrap.
- Only the DHCP server that gave the address may take it back, and
  frames that claim to come from this machine itself are dropped.
- When the disk brick is out for good, `sync` says so (EIO) and the
  console says files are not saved from now on.
- `cmp` reads files as bytes: two 2 MB files take 6 MB. Before, it
  used half the memory and was ended.
- The Atlas opens at a box from a link (`ATLAS.html#flows/f-5`) and
  draws the splits the review proposes.

## 0.0.130 (2026-12-07)

- cp and tar no longer need 8 times a file's size in memory. They pass
  a file's bytes on whole, with Simpler's new writeBytes for Bytes and
  appendBytes. A 3 MB file took 38 MB, and now takes 5 MB; tar writes
  an archive in parts as it goes.

## 0.0.129 (2026-12-07)

- A power cut in the middle of a save no longer tears the saved files.
  A files' place with room for two copies (2050 MiB, a stick of 3 GB
  or more) keeps two regions. A save writes to the one not in use,
  then the first sector, which names it, so a cut before that sector
  leaves the last whole save. A smaller place saves in place, as before.
- Each change is written twice, once to each region, over two saves.

## 0.0.128 (2026-12-07)

- `make homefiles SSHD=DIR` puts an OpenSSH server on your own stick:
  `/etc/rc` starts it at boot, it lets in your keys and never a
  password, and each machine makes its host key once and keeps it.
  Syncthing comes along when your Linux has it.
- `tools/mkstick --update` puts a new SlopOS on a stick and keeps the
  files it saved.
- `ls` takes `-F` and `--color`. A `.barerc` from Linux that makes
  `ls` into `ls --color -F` got "no option named --color" each time.

## 0.0.127 (2026-12-07)

- `shutdown(fd, SHUT_WR)` on a TCP connection sends its end after the
  bytes before it; the other end can still answer. It did nothing, so
  a program waiting for the answer to its end waited for good.
- `sha256sum`, `sha1sum`, `md5sum` and `cksum` read a file where it
  lies instead of copying it into a list 8 times its size: a 34 MB
  file took 35 MB instead of 584 MB, and 0.55 s instead of 1.9 s.
  Before, a big file used half the memory and was ended.
- `sha256sum` with no file reads what comes in, as Linux's does.


## 0.0.126 (2026-12-07)

- A new connection never gets the buffer of one that is still closing.
  It once did: when the old connection went, the new one's reads
  ended early, and a client waited 10 s for its answer.
- A listener keeps 32 waiting connections, up from 8. When its queue
  is full, a new connection is dropped quietly, as on Linux, so the
  client tries again; before, it got a reset and gave up.


## 0.0.125 (2026-12-07)

- A packet with a wrong IP header checksum, or not IPv4, is dropped.
- A reset to a stray ACK no longer tells the first number of the last
  client's SYN.
- A burst of SYNs gets all its answers: the network card has 64
  buffers out, and gives back the sent ones at each interrupt.


## 0.0.124 (2026-12-07)

- openat from a folder fd works inside a chroot jail; a folder opened
  before chroot still reaches nothing outside the jail.


## 0.0.123 (2026-12-07)

- A connection's first sequence number is random, so nobody off the
  network can guess it and forge packets into the connection.


## 0.0.122 (2026-12-07)

- A program's stack runs no code (the CPU's no-execute bit), so code
  an attack writes there faults instead of running.
- The base never runs code from a program's memory (SMEP, where the
  CPU has it).


## 0.0.121 (2026-12-07)

- A socket's own port is random (49152 to 65535) and never one in
  use, so nobody can guess the port a DNS query goes out from.

## 0.0.120 (2026-12-07)

- Netlink lists the network links and their addresses, so Go's
  net.Interfaces and glibc's getifaddrs work. Syncthing's UPnP can
  now find the network to ask the router for a port.

## 0.0.119 (2026-12-07)

- A Unix socket name is a path: one with no leading / starts in the
  program's folder, and a program in a chroot jail reaches only names
  inside the jail. Before, a jailed program could connect to any
  server's socket outside it.

## 0.0.118 (2026-12-07)

- MSG_DONTWAIT works: a send or receive with it gives EAGAIN instead
  of waiting, as on Linux.

## 0.0.117 (2026-12-07)

- A TCP segment or UDP datagram with a wrong checksum is dropped, so
  bytes changed on the way never reach a program.

## 0.0.116 (2026-12-07)

- A SYN keeps nothing until its ACK comes back (SYN cookies). Before,
  SYNs from made-up addresses on the same network filled the accept
  queue and the connection table, so real clients could not get in.

## 0.0.115 (2026-12-07)

- 128 pipes, terminals and sockets can be open at once instead of 32,
  and 64 TCP connections instead of 16, so a desk with Syncthing,
  Claude Code and an ssh login has room.

## 0.0.114 (2026-12-07)

- Connections inside the machine work, by 127.0.0.1 or our own
  address, with or without a network card: ssh logs in to the machine's
  own sshd, and Syncthing's own tools can reach its web page. With no
  card, a connection to anywhere else fails at once instead of waiting.
- lseek on /dev/null says 0, as on Linux.

## 0.0.113 (2026-12-07)

- A program that listens on 127.0.0.1 is reachable from this machine
  only. Before, bind dropped the address, so Syncthing's web page
  (127.0.0.1:8384, no password) was open to anyone on the same wifi.

## 0.0.112 (2026-12-07)

- seccomp filters work: `prctl(PR_SET_SECCOMP)` and `seccomp(2)` take a
  BPF program that sees each system call and may refuse it, fail it
  with an errno, send SIGSYS or end the program. Filters stack, and
  children and `execve` keep them. sshd's pre-login part now runs in
  its sandbox, as on Linux.

## 0.0.111 (2026-12-07)

- Programs land at random addresses (ASLR), as on Linux. At each
  start a PIE goes up to 1 GiB past its usual place, its loader up to
  1 GiB past it, and the stack up to 64 KiB lower; mmap's memory moves
  with them. An attack on sshd can no longer aim at addresses it knows
  in advance.

## 0.0.110 (2026-12-07)

- When the boot disk brings `/etc/rc`, `/bin/sh` runs it at boot,
  beside the first program, as Linux's `rc.local`. A stick starts
  sshd this way. rc ends quietly, and in the desk it does not start
  again when it ends.

## 0.0.109 (2026-12-07)

- Frames to a machine on the same network go straight to it, not by
  the router. SlopOS keeps the network's mask from DHCP, asks such a
  machine for its MAC (ARP), and sends by the router until it answers.
  A machine that asks for SlopOS is learned too, so an ssh login from
  a laptop on the same Wi-Fi gets its replies straight.
- A broadcast (255.255.255.255, or the network's own) goes to every
  machine, as Syncthing's local discovery needs. Before, it went to
  the router alone.
- `/proc/net/arp` lists the router and the machines learned, as Linux
  does.

## 0.0.108 (2026-12-07)

- OpenSSH's server, sshd, runs in SlopOS when the boot disk brings it.
  A key login runs a command and gets its exit code back, and `ssh -t`
  gets bare on a terminal of its own.
- TCP: a server that speaks first lost its first byte (sshd sends its
  version at once). A connection that came in now sends nothing until
  the other end acks its SYN, ACK, and that answer goes again if lost.
- Each program has a user id and a group id. Root (0) may take any; a
  program that gave root up cannot take it back, may signal only
  programs with its own id, and may not restart the machine.
- `chroot` shuts a program in a folder: paths that start with `/`
  start there, and `..` stops there. sshd's pre-login part lives so.
- `ppoll` blocks the signals it is given only while it waits, and a
  child's end runs its parent's SIGCHLD handler. sshd learns this way
  that the command has ended.
- glibc's `openpty` gets the terminal's slave side (`TIOCGPTPEER`);
  before, it got fd 0, the console, and `ttyname` failed.
- Each program has a controlling terminal: `setsid` leaves it none,
  `TIOCSCTTY` sets it, and `/dev/tty` opens it. A program inside an
  ssh login that asks for a password asks there, not on the screen.
- SlopOS starts with no `\files` on its boot disk, or one without
  dash. Before, the linux brick broke at start.

## 0.0.107 (2026-12-07)

- The ssh client is on the boot disk, with `ssh-keygen`. In QEMU it
  reaches GitHub, checks GitHub's host key, and is told "Permission
  denied (publickey)", as it should be with no key there.
- A file made while SlopOS runs keeps its mode: `umask` is kept for
  each program and passed to its children, `open` and `creat` use the
  mode they are given, and `chmod`, `fchmod` and `fchmodat` change it.
  Before, every file was `-rw-r--r--`, and ssh refuses a private key
  that others can read.
- `chmod` is an asm tool now, with digits (`600`) and letters
  (`go-rw,u+x`); the Simpler one only said yes.
- `/etc/passwd` and `/etc/group` name the one user, `slop`, so ssh
  and other programs find a name and a home for uid 0.
- The files a stick brings from your home keep their privacy: a file
  only you could read stays that way in SlopOS.

## 0.0.106 (2026-12-07)

- A UDP packet whose IPv4 header said it was longer than the packet
  made SlopOS copy up to 64 KiB of its own memory into a program's
  socket. One check now comes before UDP and TCP: it drops a header
  under 20 bytes, a length past the frame or shorter than its own
  header, and a piece of a bigger packet (TCP took those as whole).
- TCP reads its header's length without the 2 spare bits after it.
- An RST ends a connection only with the number SlopOS waits for
  next, or as the answer to its SYN. Before, anyone who guessed the
  ports could end a connection.
- A DHCP lease under a minute counts as a minute; one of 0 made
  SlopOS ask to keep its address again and again.
- A test build checks all of this at start.

## 0.0.105 (2026-12-07)

- Syncthing, a Go program, runs: its web page answers from this
  machine through QEMU. When idle, QEMU uses 2 % of one CPU with
  it and 1.25 % without it. It took the rest of this list.
- The `*at` calls (`mkdirat`, `unlinkat`, `renameat`, `faccessat`,
  `readlinkat` and more) work from a folder's fd, not only from the
  working folder.
- `sigaltstack`: a thread's handlers may run on a stack of its own.
- A CPU fault in a program reaches its handler as `SIGSEGV`, `SIGFPE`
  or `SIGILL`, as on Linux. Go makes a nil pointer a panic so, and
  `fmt` recovers from it; before, the program ended.
- The crash line says where: "CPU fault 14 at 0x18 ip 0x242ea6c".
- An `epoll` set takes 128 fds (it took 5), and `EPOLLET` says each
  change once. Without it Go's network code would wake again and
  again for a socket with room to write. A read makes what comes
  next news again: crossterm, in scribe and pointer, reads one key
  and then waits.
- `recvmmsg`, for QUIC, and `setpriority`.
- `/etc/ssl/certs/ca-certificates.crt` has Mozilla's roots, so TLS
  programs can check a server. The build takes them from
  `/usr/share/ca-certificates/mozilla`, never from the machine's own
  bundle, which may hold roots added for one workplace.

## 0.0.104 (2026-12-07)

- The linux brick asks the network for its address, gateway and
  name server (DHCP) when the card first speaks, and asks again to
  keep them when half the lease is gone. An ask with no answer goes
  again after 2 s, then 4, 8 and so on up to 64 s. Before, the
  addresses were QEMU's, fixed in the code.
- `/etc/resolv.conf` is written from the name server DHCP gave.

## 0.0.103 (2026-12-07)

- The wifi brick does WPA2: with a line `password=...` in
  `/etc/wifi` it works out the PMK at start, answers the network's
  four key messages and gives the card the pair's key and the
  group's. A wrong password shows as the network sending the card
  away. The sums (SHA-1, HMAC, PBKDF2, the PTK, AES key unwrap) live
  in `bricks/wpa.asm` and check themselves in test builds.
- `make test` plays a network in Python against the brick's own key
  code (test/wifikeys), 40 good runs and 20 broken ones.
- The card now sleeps after a firmware error or the 20 s limit too;
  before, it stayed awake.

## 0.0.102 (2026-12-07)

- The wifi brick joins a network: a line `name=...` in `/etc/wifi`
  on the boot disk names it. After the scan the brick picks the best
  one by that name (2.4 GHz first, then the strongest), says hello
  (authentication), joins (association) and waits for the network's
  first key message. Then the card sleeps: the password step (WPA2)
  comes next.

## 0.0.101 (2026-12-06)

- The wifi brick scans: after the setup it sends the commands Linux
  sends before a scan, scans all 41 channels once and prints each
  network it hears, with its channel and signal. Then the card
  sleeps, as before.

## 0.0.100 (2026-12-06)

- The wifi brick now sets up the BE201's firmware: it gives the
  firmware the radio's settings (the PNVM), sends the setup commands
  Linux sends, reads the card's settings back and prints the card's
  address. Then the card sleeps, as before.
- tools/wifirig can boot a Linux kernel in the same rig, to see what
  Linux does with the card.

## 0.0.99 (2026-12-06)

- A new wifi brick drives Intel's BE201 card (the family Linux's iwlwifi
  driver calls BZ). It copies the firmware from the boot disk, starts it
  and says "the firmware is alive"; then the card sleeps until scanning
  and joining work. Tested on a real BE201 lent to QEMU.
- quiet no longer puts the BE201 to sleep at start: the wifi brick
  drives it.
- tools/wifirig boots an image in QEMU with a real PCI card lent to it
  by vfio-pci, types commands at bare and saves the serial log.

## 0.0.98 (2026-12-06)

- Your own settings on the stick: `make homefiles` copies your tile,
  frame, glass, bare and pointer settings, and glass's fonts, and
  `mkstick --home` puts them on the stick. tile keeps SlopOS's start
  lines. `CLAUDE=1` adds Claude Code, bash and your Claude login.
- A file from the boot disk now takes the place of a built-in file with
  the same name; before, the built-in one hid it.
- readlink of /proc/self/fd/N gives the name of the file open there.
  Bun's realpath asks it, and Claude Code reads its settings that way.
- mkstick makes the first partition 768 MiB, room for Claude Code.
- madvise no longer empties a program's own file in memory. Linux reads
  it back from the file, and Bun keeps Claude Code's code there; with
  settings in place, Claude Code stopped at "Invalid character".

## 0.0.97 (2026-12-06)

- Claude Code, a Bun program with shared libraries, now starts on
  SlopOS and reaches Anthropic in QEMU. It loads its first part at
  0x200000, so a program may now start there instead of at 0x400000.
- madvise(MADV_DONTNEED) now empties memory, as on Linux: it reads as
  zero after, and whole 2 MiB pieces go back to the machine. Bun's hash
  tables found no empty slot in memory that kept its old bytes, and
  searched forever.
- tgkill reached no thread at all; it now signals the thread it names.
  A signal now ends a futex wait with EINTR, and rt_sigsuspend is new.
  Bun's garbage collector pauses its threads with these three.
- getrusage answers with the CPU time and the most memory held.

## 0.0.96 (2026-12-06)

- SlopOS gets its timer and keyboard through the old 8259 chips, and
  the CPU's local APIC passes those on only if the firmware set it to.
  The base now sets it itself: the APIC on, LINT0 to the 8259, its own
  timer and error line off. A PC whose firmware left that path shut
  would hang at boot. The test build shuts it first, as such firmware
  would.

## 0.0.95 (2026-12-06)

- The quiet brick cuts the power of a laptop's NVIDIA card (D3cold), on
  one laptop only: it first checks that the firmware's DSDT has that
  laptop's length, checksum and maker, and that the firmware names the
  same power and reset pads. Then it runs the firmware's own steps, one
  per 10 ms tick: the root port 00:01.0 to D3hot, its link to L2/L3
  Ready, the card into reset, its clock off, its power off. On any other
  machine it does nothing and says why.

## 0.0.94 (2026-12-06)

- The walls cost almost nothing again. The linux brick's 839 pages now
  start and end on 2 MiB lines, so wall opens and closes them with two
  writes to the page directory, where it wrote 839 page entries before.
  Printing 20,000 lines took 2.76 s on 0.0.91, 2.64 s on 0.0.87 (no
  walls) and 2.66 s now.

## 0.0.93 (2026-12-06)

- Fix: 0.0.92 broke every Simpler tool in a glass window. fstat on a
  window's terminal read the terminal's number from the wrong place, and
  the program ended with a page fault. A new desk check types tty in
  glass and expects /dev/pts/0 on the screen.

## 0.0.92 (2026-12-06)

- New tools: `expr` (sums, compares and `:` matches), `od` (bytes in
  octal, hex or as characters), `cksum` (the POSIX checksum), `tty`
  (the terminal's name) and `stty` (shows and sets the terminal's
  modes: -a, -g and back, raw, sane, -echo, rows and columns).
- `fstat` on a terminal gives its device number, so `tty` can name it:
  /dev/tty for the console, /dev/pts/N for a window's terminal.

## 0.0.91 (2026-12-06)

- The quiet brick turns on RC6 for the Intel graphics of Meteor Lake
  and Arrow Lake (devices 0x7Dxx), in the main GT and the media GT, as
  the xe driver does when the GuC does not. With no driver RC6 stays
  off, so the GPU never rests. Seven seconds later quiet says how far
  the RC6 counter moved; it moves only while the GPU rests.
- QEMU has no such card, so no check runs this; it needs a boot on the
  laptop.

## 0.0.90 (2026-12-06)

- The code of the base and of every brick is read-only after boot, and
  so is the data that never changes. Only the linux brick's data part
  (the list of built-in files, which it changes) stays writable, on
  pages of its own.
- The segment table has its accessed bits set, so the CPU never writes
  it once it is read-only.
- New check: a brick that writes into the base's code breaks there and
  is started again.

## 0.0.89 (2026-12-06)

- The Simpler tools take the options scripts use most:
  - `rm` -r and -f, `cp` -r (and copies several files into a folder),
    `mv` into a folder, `ls` -l and -r.
  - `grep` -q, -l, -w, -x, -F, -e, -h, -H and -s.
  - `sort` -t and -k, `uniq` -d and -u, `head` -c, `tail` -n +N,
    `cat` -n, `seq` -s and -w, `tr` -s, `du` -h.
  - `date` +FORMAT (with %s) and -d @SECONDS.
- Two new checks run most of them.

## 0.0.88 (2026-12-06)

- A wall between bricks: each brick's memory starts on a page of its
  own, and while a brick runs, every other brick's memory is read-only.
  A stray write into another brick is a page fault in the brick that
  made it, so the base unplugs that brick (and starts it again if it
  may), and the other brick's memory stays as it was.
- The test image's keyboard brick writes into the screen brick's memory
  on F11; a new check sees it break with fault 14 and start again.
- The USB brick kept the Shift, Ctrl and 0xE0 state of its keyboards in
  the keyboard brick's memory, which the wall now refuses; it keeps
  them in its own.

## 0.0.87 (2026-12-06)

- New file `/proc/pci`: a line per card on the PCI bus, with its bus,
  slot and function, class, vendor and device, in hex. It reads only
  what each card says about itself, so a sleeping card stays asleep.
- New tool `lspci` (Simpler): the same lines with the type of card and
  its maker, such as "00:02.0 VGA display [0300]: Intel 8086:9a49";
  `lspci -n` prints them as they are.

## 0.0.86 (2026-12-06)

- New system calls: `alarm`, `setitimer` and `getitimer` (ITIMER_REAL,
  the timer that sends SIGALRM, in steps of 1 ms). They used to say
  ENOSYS. The tick looks at one word while no alarm is set.
- New test program test/alarm.asm and a check: a handler runs for each
  SIGALRM and cuts a sleep short with EINTR, getitimer shows the
  interval, and with no handler SIGALRM ends the program (status 142).

## 0.0.85 (2026-12-06)

- New tools in asm: `stat` (with -c and --printf; SlopOS keeps no file
  times, so those are 0), `truncate` (-s with K, M, G, + and -, and -c)
  and `shuf` (-n, -e, -i; the order comes from getrandom, and -i over a
  million numbers keeps only the places it swapped).
- New tool in Simpler: `split`, with -l, -b, -d and -a.
- `wc` takes -l, -w and -c (and -m): it read them as file names, so
  `ls | wc -l` printed zeros. A file that is not there is an error.
- New check: split cuts a file in pieces, truncate sets a size, stat
  reads it back, and shuf mixes the numbers 1 to 5.

## 0.0.84 (2026-12-06)

- New tool in asm: `nohup`. SIGHUP is ignored, and stays ignored in the
  command it runs; output meant for the terminal goes to nohup.out.
  Called `nice`, the same program runs the command as it is: SlopOS
  gives every program the same share of the CPU, so -n N changes
  nothing, and nice alone prints 0.
- New check: a command under nohup sends itself SIGHUP and goes on, and
  nice runs a command.

## 0.0.83 (2026-12-06)

- New tool in asm: `realpath`, with -e and -m; called `readlink`, the
  same program prints where a link points, or works as realpath with
  -f. It lets the kernel clean up the path: chdir to the folder, then
  getcwd gives its whole path.
- New check: realpath and readlink -f drop . and .. and double slashes.

## 0.0.82 (2026-12-06)

- Fixed: open with O_CREAT and O_EXCL opened a file that was already
  there, where Linux says EEXIST. Lock files and safe temporary files
  need that answer: two programs could both think they made the file.
- New tool in asm: `mktemp`, with -d, -p DIR, -t and -q. The X's become
  random letters, and O_EXCL makes sure the file is new.
- New test program test/excl.asm, and a check: O_EXCL refuses a file
  that is there (it fails without the fix), and mktemp makes new files
  and folders.

## 0.0.81 (2026-12-06)

- New tool in asm: `timeout`. It runs a command and stops it with
  SIGTERM when it runs too long (5, 0.5, 2m, 1h, 1d; 0 for no limit).
  Exit status 124 when the time ran out, else the command's own, 127
  when it is not there. A second child sleeps the time, and whichever
  child ends first decides, so nothing wakes up in between to look.
- New check: timeout stops sleep 9 after a second, and passes on the
  status of false and of a command that is not there.

## 0.0.80 (2026-12-06)

- Fixed: getrandom, /dev/urandom and the 16 bytes each new program gets
  (AT_RANDOM, which glibc and musl use to guard the stack) came from the
  clock counter mixed by xorshift. Someone who knew roughly when a key
  was made could guess it, so a TLS key in gaze was weak. They now come
  from the CPU's RDRAND; on a CPU without it the old way stays, and
  the boot log says which.
- New: /dev/zero.
- New check: the boot log names RDRAND, and /dev/zero gives zeros.

## 0.0.79 (2026-12-06)

- New tool in asm: `dd`, with if=, of=, bs= (at most 1M), count=,
  skip= and status=none. It skips by seeking in a file and by reading
  in a pipe. 500 blocks of 1M from /dev/zero take 0.02 s on Linux.
- New check: dd copies blocks from a file and from a pipe.

## 0.0.78 (2026-12-06)

- New tools in Simpler: `id` (user 0, named by USER), `printenv`,
  `factor`, `strings` (-n N; the same lines as GNU's -a), `sha1sum`
  (with -c; 1 MB takes 0.05 s) and `chmod`.
  SlopOS keeps no file modes, so chmod checks the mode and that each
  file is there, and scripts that call it go on.
- New checks for all six.

## 0.0.77 (2026-12-06)

- New tools in Simpler: `cal` (this month, a month, or a year; -m starts
  weeks on Monday), `nproc` (the CPUs in /proc/stat) and `expand` (tabs
  to spaces, -t N).
- New check: cal lays out February 2024, nproc says 1, and expand turns
  a tab into spaces.

## 0.0.76 (2026-12-06)

- New tool in Simpler: `md5sum`, with -c, and - or no name for what
  comes in. It gives the same sums as GNU's; 1 MB takes 0.03 s.
- New check: md5sum sums what comes in, and -c checks a file.

## 0.0.75 (2026-12-06)

- The screen brick is started again when it breaks. START clears the
  screen; then the linux brick hands it the picture a program showed
  and the pointer once more. Every brick but linux and shell restarts now.
- New check: in the test image Ctrl-X breaks the screen brick; the old
  text is gone and new text shows. It fails on 0.0.74.

## 0.0.74 (2026-12-06)

- New tool in Simpler: `base64`, with -d, -i and -w. It gives the same
  text as GNU's. It writes its bytes to /dev/stdout (new in 0.0.73),
  since a Simpler program has no other way to print bytes that are not
  text. A 10 MB file takes a second and 300 MB of memory.
- New check: base64 turns text into base64 and back.

## 0.0.73 (2026-12-06)

- `/dev/stdin`, `/dev/stdout` and `/dev/stderr`: opening one gives a
  copy of fd 0, 1 or 2, so `echo oops > /dev/stderr` in a script works.
  Before, the open made a plain file of that name.
- Fixed: poll on a `/proc` file read an address past the end of a table
  and jumped there, so the program was ended with CPU fault 13. It now
  says the file can be read and written, as Linux does for files.
- New checks: the three names reach the program's own fds, and poll on
  /proc/uptime (the new test program `poll`). The poll check fails on
  0.0.72.
- The table of parts in ATLAS.md had drifted from linux.asm by up to
  400 lines; it gives the right lines again.

## 0.0.72 (2026-12-06)

- New tool in Simpler: `tar`, with c, x, t and v. It writes ustar
  archives that GNU tar unpacks, and unpacks GNU's own (long names and
  pax too). A name with .. in it is left out, and a / in front is cut.
  Files get mode 644 and folders 755. No compression.
- A 10 MB file takes a third of a second and 140 MB of memory.
- Fixed: a path that ends in / named a file too, so `cat file/` read the
  file and tar packed each file as a folder. Now it names a folder only:
  `file/` is not found, and `echo x > new/` says "Is a directory", as on
  Linux.
- New check: tar packs a folder, lists it, and unpacks it in another one.

## 0.0.71 (2026-12-06)

- New tool in Simpler: `awk`. It has patterns and ranges, BEGIN and END,
  fields, variables, arrays (also a[i,j] and `in`), functions, if, while,
  do, for, for-in, next, exit, getline, print and printf (also to a
  file), and the usual built-ins. 60 of 62 programs tried give the same
  text as mawk; in the other two it follows POSIX, as gawk does.
- Not in it yet: getline from a file or a program, print | program,
  system, atan2.
- New check: awk sums by key in an array, and printf formats a number.

## 0.0.70 (2026-12-06)

- The quiet brick is started again when it breaks. START walks the PCI
  cards again and puts the same ones to sleep; a card already asleep
  stays so. Only the screen and linux bricks are not started again now.
- New check: the quiet brick breaks on Ctrl-A in the test image and says
  again which cards sleep. It fails on 0.0.69.

## 0.0.69 (2026-12-06)

- New tools in Simpler: `paste` (with -d, -s, and - named more than once),
  `fold` (with -w and -s) and `comm` (with -1, -2, -3). All 20 tries give
  the same text as GNU's.
- New check: paste, fold and comm on short input.

## 0.0.68 (2026-12-06)

- New tool in Simpler: `sed`. It takes addresses (a line, `$`, a
  /pattern/, a range, `!`) and the commands s (with g, p, I), y, p, d, q,
  =, a, i and c, with -n, -E, -e and -i. 36 of 37 scripts tried give the
  same text as GNU sed; `s/x*/-/g` puts one more `-` after a match.
- New check: s with g, -n with a range, -E groups, y, and -i on a file.

## 0.0.67 (2026-12-06)

- The timer brick is started again when it breaks. It counts from 0
  again, so the linux brick adds the last time it had to each TICK from
  then on (lx_tbase): the clock never runs back, and timers set before
  the break still fire.
- New check: the timer brick breaks on Ctrl-B in the test image, `sleep 1`
  wakes, and /proc/uptime is higher than before the break. It fails on
  0.0.66.

## 0.0.66 (2026-12-06)

- The serial brick is started again when it breaks, so the console on
  COM1 comes back. It keeps no memory of its own; START sets the port up
  again.
- New check: the serial brick breaks on Ctrl-N in the test image, says so
  on the console, and a typed line runs and shows. It fails on 0.0.65,
  where the console stays silent.

## 0.0.65 (2026-12-06)

- The net brick is started again when it breaks. The linux brick forgets
  the frames the old one had, and the new one's SENT gives them all back
  and sends what waited, so new connections work.
- A FRAME from before the restart no longer goes back to the card, which
  has that buffer already; given twice, two frames would share it.
- Broken a fourth time, the net brick stays out and a new socket is
  refused.
- New checks: the net brick breaks on Ctrl-O in the test image, and TCP
  out, UDP and a connection coming in all work again; broken four times,
  `net` fails at its socket. Both fail on 0.0.64.

## 0.0.64 (2026-12-06)

- The sound brick is started again when it breaks, as the disk, keyboard
  and usb bricks are. The linux brick forgets the buffers the old one had,
  and the new one's ROOM gives the whole ring back, so a program playing
  sound goes on.
- Broken a fourth time, the sound brick stays out: /dev/dsp no longer
  opens, a writer that waits for room gets EIO, and poll says POLLERR,
  where before they waited for good.
- Each brick has its number at build time (`sound_id`), so the linux
  brick knows which FAULT is the sound brick's.
- New checks: the sound brick breaks on Ctrl-^ in the test image and the
  card plays a second more; broken four times, `tone` fails at once.
  Both fail on 0.0.63.

## 0.0.63 (2026-12-06)

- Five new tools in Simpler: `tac` (lines last first), `xxd` (a file's
  bytes as hex, as Linux's xxd prints them), `sha256sum` (to check that a
  file came through whole; 3 MB in 0.15 s on the host), `pgrep` (the pids
  of programs by name) and `pkill` (sends them a signal through `kill`).
- New check: `tac`, `xxd` and `sha256sum` print what Linux's do for the
  same file, `pgrep` finds a running `yes` and `pkill` ends it. It fails
  on 0.0.62, which has none of them.

## 0.0.62 (2026-12-06)

- When a brick breaks, the base says so on the console itself: "brick
  linux broke: CPU fault 14 at 0x…". Before, the linux brick (or the
  shell brick) printed that line, so when linux itself broke the screen
  went silent, as a damaged disk showed on 0.0.60.
- The line is made by one helper in the base, `brick_why`, which
  `/proc/bricks` uses too; the copies in the linux and shell bricks are
  gone.
- New check: the test image's linux brick breaks on Ctrl-_, and the
  console says "brick linux broke: CPU fault 6 at 0x…". It fails on
  0.0.61.

## 0.0.61 (2026-12-06)

- A save cut short, as when the power goes, can leave a file's entry on
  the disk that makes no sense. Loading it broke the linux brick, so
  SlopOS never reached bare. Now each entry is checked as it loads: it
  must line up, fit its header and its bytes, and end inside the bytes
  in use. The list ends before the first one that fails; the files saved
  after it are lost, the rest load, and the console says so.
- New check: with `/back.txt`'s entry on the disk overwritten, the next
  boot reaches bare, `/kept.txt` (saved before it) is there and
  `/back.txt` is gone. On 0.0.60 the linux brick breaks, and since it
  is the brick that reports faults, the screen stays silent.

## 0.0.60 (2026-12-06)

- `statfs` and `fstatfs` answer with the room for files: the 2 MiB
  pieces files have, and those they may still take before the last
  32 MiB that programs need.
- New tool `df` (asm, since Simpler has no call for it) prints the size,
  used and free room in MiB.
- New check: with the memory full of a file, `df` says 0 MiB free and
  100% used. It fails on 0.0.59, which has no `statfs`.

## 0.0.59 (2026-12-06)

- The base keeps a log of what it and the bricks print, the last 4 KiB:
  the CPU's sleep, the cards put to sleep, USB devices found, a brick that
  broke or came back. `/proc/log` has it and the new tool `dmesg` shows it.
  On the desktop, where nobody sees the console, it is the one place
  those lines go. What programs print is not kept.
- New check: `dmesg` has the boot line about the CPU's sleep and none of
  bare's prompts. It fails on 0.0.58.

## 0.0.58 (2026-12-06)

- The USB brick is marked `RESTART` too. If it breaks, the base starts it
  again: it resets the xHCI controller, finds the keyboards, mice, hubs
  and the stick anew, and the linux brick saves every file to the stick
  again.
- New check: the test build's USB brick breaks on Ctrl-], comes back
  with its three keyboards, one of them types, and a file saved after
  that is on the stick. It fails on 0.0.57.

## 0.0.57 (2026-12-06)

- The PS/2 keyboard brick is marked `RESTART` too: if it breaks, the
  base starts it again, and it sets up the keyboard and the mouse anew.
- The plain image's shell says ", started again" after the fault, as
  bare does.
- New check: the test build's keyboard brick breaks on F12, comes back,
  and typing works. It fails on 0.0.56.

## 0.0.56 (2026-12-06)

- A brick that breaks or hangs can be started again. A brick marked
  `RESTART` in `bricks.inc` gets its memory back to zeros and a START of
  its own, up to three times; after that it stays unplugged. The FAULT
  message says whether it was started again.
- The disk brick is the first one marked so. When it comes back, the
  linux brick saves every file to the disk again and goes on saving;
  bare says "brick disk broke: ..., started again" and "the disk is
  back", and `/proc/bricks` keeps the last fault.
- New check: the test build's disk brick breaks on Ctrl-\, is started
  again, and a file written after that is still there after a reboot.
  A brick broken a fourth time stays out, and sync does not wait for it.
  The first check fails on 0.0.55.

## 0.0.55 (2026-12-06)

- SlopOS counts the CPU time of each program: each 10 ms timer tick
  that finds a program running goes to it, as time in its own code or
  in its system calls. A thread's ticks go to the program it belongs to.
- `/proc/ps` gains a column with those ticks, and `/proc/N/stat` has them
  in fields 14 and 15, as Linux does. `ps` shows them as TIME.
- New tool `top`, in Simpler: it measures one second and lists the
  programs busiest first, with how much of the CPU each took.
- New check: `top` finds `yes` taking most of the CPU, and `/proc/N/stat`
  of `yes` counts its ticks. It fails on 0.0.54.

## 0.0.54 (2026-12-06)

- A vfork child whose parent was killed runs on in the parent's memory.
  The next program to start could take the parent's free place and wipe
  that memory from under the child, which then died. A free place whose
  memory another program still runs in now waits until it is truly free.
- New test program `orphan` kills its own parent from a vfork child,
  then starts 40 programs and says it still runs. New check: it does.
  It fails on 0.0.53, where the child dies without a word.

## 0.0.53 (2026-12-06)

- Files that fill the memory no longer break the machine. A write that
  would take the last 32 MiB gets ENOSPC, so the program writing sees a
  full disk, and programs can still start. Before, the writer died with
  "CPU fault 14" and no program could start until a restart.
- `rm` gives a deleted file's memory back to programs, and so does the
  last `close` of a file deleted while open; a new file that lands in
  its place gets fresh memory. At start, the room the files left behind
  goes back too.
- A program that finds no free memory is ended with "found no free
  memory and was ended" in place of "broke: CPU fault 14".
- New check: `yes` fills the memory with a file; it gets ENOSPC, `wc`
  on that file is ended for want of memory, `head` still starts, and
  `rm` gives the memory back. It fails on 0.0.52.

## 0.0.52 (2026-12-06)

- A brick that breaks or hangs in `make bare` or `make desk` is no longer
  a silent loss. The linux brick prints "brick disk broke: CPU fault 6 at
  0x…" on the console, and `/proc/bricks` lists every brick with why the
  base unplugged it. The base keeps the fault and the address for it.
- If the unplugged brick had the disk in use, the linux brick treats it
  as a failed disk: a save in flight ends, the saves stop, and `sync`,
  `reboot` and `poweroff` go on. Before, they waited forever for an
  answer that would never come. Each disk brick now names itself in its
  `DRIVE` message, so the linux brick knows whose disk it is.
- New check: in the test image the disk brick breaks on Ctrl-\; bare
  says so, `/proc/bricks` says why, `sync` returns and `poweroff` works.
  It fails on 0.0.51, which says nothing and waits forever.

## 0.0.51 (2026-12-06)

- A watchdog: a brick that runs 10 s without a break, in a loop that
  never ends or waiting on a card that never answers, is unplugged like
  a brick that crashed, and the rest runs on. Before, it froze the whole
  machine. The timer counts each tick a brick spends in its own code;
  a new message or a running program sets the count back to 0.
- The test image's shell says "brick spin hung at 0x…" for it.
- New check: the spin brick loops forever on purpose; after 10 s it is
  unplugged and the shell answers again. It fails on 0.0.50, which
  freezes.

## 0.0.50 (2026-12-06)

- `sync` waits until the disk has every file that changed, for when the
  save each second is not soon enough (before pulling the plug). The
  linux brick answers the `sync` and `syncfs` system calls: they wait for
  the save after the one that runs, which may have missed the last
  writes, and give EIO if the disk fails meanwhile.
- `reboot` and `poweroff` now use the same wait, so the code that made
  them wait in 0.0.49 is gone.
- `fsync` still comes back at once. Waiting for a save at each one would
  make a database such as gluon's write its 2 MiB pieces many times a
  second; the save each second has them within a second anyway.
- New check: the suite's restart after bare made and changed files no
  longer waits 2 s for the save; it runs `sync` instead. It fails on
  0.0.49, which has no `sync`.

## 0.0.49 (2026-12-06)

- `reboot` and `poweroff` start the machine again or switch it off from
  bare or any program. The linux brick now answers the reboot system
  call: it saves the files that changed, waits until the disk has them,
  and only then hands over to the firmware. A file written a moment
  before is kept, where the save each second would have missed it.
- Twelve more tools in `/bin`. In Simpler: `diff`, `cmp`, `du` (`-s`),
  `nl`, `rev` and `whoami`. In asm, since Simpler has no call for them:
  `env`, `uname` (`-snrvma`; called as `hostname` it prints the
  machine's name), `xargs`, `yes` and `clear`. The machine's name is
  now `slopos`, in `uname` and in `/etc/hostname`, so bare's prompt
  reads `slop@slopos`.
- `head` read all its input before it printed, so `yes | head -2` never
  ended. It now reads a line at a time and stops when it has enough.
  `head -2` and `tail -2` are short for `-n 2`, as elsewhere.
- The console said "SlopOS 0.0.35" at start, thirteen releases late.
- New checks: the new tools in pipes; `reboot` right after a file is
  written, with the file there after the restart; `poweroff`; and the
  version the console says against the newest one in this file. Each
  fails on 0.0.48.

## 0.0.48 (2026-12-06)

- Each brick has a manifest: three lines at its top that name the
  message types it hears, the types it sends, and the interrupt lines it
  may open. The base hands a brick only the types it hears, so the
  network brick never sees a typed key.
- A send or an interrupt line that a manifest does not name is refused,
  and the console says so: "refused: crash may not send a message of
  type 1". An interrupt's `IRQ` and the base's own reports skip the
  check, since they come while any brick runs.
- Bricks still run in ring 0, so a brick written to do harm can write
  past its manifest. For now the manifest catches mistakes; it becomes a
  wall once bricks run in ring 3, and then ports and lent memory join it.
- With a USB stick, SlopOS hung at boot under KVM once this release
  moved its code by a few bytes. The CPU's table of segments (the GDT)
  sat at an odd address, so one entry crossed a cache line. When the
  first program started, the CPU's locked write to that entry became a
  split lock, which the host traps, and the trap repeated forever. The
  table now starts on a 16-byte boundary. The USB stick checks caught it.
- New check: the crash brick sends a `KEY` and opens interrupt line 3,
  and its manifest names neither. The base refuses both; 0.0.47 let both
  through.

## 0.0.47 (2026-12-06)

- Fifteen new tools in `/bin`. In Simpler: `sort` (`-r`, `-n`, `-u`),
  `uniq` (`-c`), `cut` (`-f`, `-d`, `-c`), `tr` (`-d`, ranges), `tee`
  (`-a`), `seq`, `find` (`-name`, `-type`), `which`, `basename`,
  `dirname`, `rmdir`, `true` and `false`. In asm, since Simpler has no
  call for them: `mkdir` (`-p`) and `kill` (`-N`, a group by `-pid`).
- `rmdir` did nothing and said it went well, so `rm` of an empty folder
  left it there. Now an empty folder goes; one with names in it gives
  "not empty", and `/` stays.
- Typed keys went missing when many came at once. The base's queue held
  256 messages, and the serial brick sends one per byte it reads, so a
  burst of 300 typed bytes lost the rest. The console also kept only 255
  bytes typed ahead while a command ran. The queue now holds 4,096
  messages, and the console keeps 4,096 bytes, as Linux does.
- New checks: the new tools in pipes, and mkdir, rmdir and kill, with
  260 bytes typed ahead while the pipe runs. Both fail on 0.0.46: keys
  are lost, and the folder stays.

## 0.0.46 (2026-12-06)

- The timer brick checks at start that the PIT chip counts. Newer Intel
  laptops may switch the PIT's clock off; then SlopOS had no ticks, so
  no program could sleep or be timed. Now the HPET ticks instead, 100
  times a second on the PIT's interrupt line, and the console says so.
- The base keeps where ACPI's tables are, which UEFI hands over, so a
  brick can find the HPET (and later other parts of the machine).
- New check: a boot with no PIT finds the HPET ticking, and SlopOS's
  uptime grows as fast as this machine's clock.
- bare 0.2.62. In one test run of three, `q` did not quit show, and
  pointer did not draw. bare set the terminal to line mode after it
  forked; when SlopOS ran the child first, show's raw mode was undone,
  and show waited for Enter. bare now sets it before the fork.
- A failed check keeps that boot's serial output in
  `/tmp/slopos-fail-N.log`.

## 0.0.45 (2026-12-06)

- With nothing to do, the CPU now sleeps by `MWAIT` at the deepest
  C-state it lists, the way Linux's idle loop does, instead of `HLT`,
  which only lets it nap (C1). A CPU without `MWAIT` still uses `HLT`.
  The console says at boot which one runs. On this laptop's CPU it is
  `MWAIT 0x60`. The watts it saves on a real laptop are not measured yet.
- `/proc/stat` counts idle time on both paths.
- New check: the first boot sleeps by `HLT` (QEMU hides `MWAIT`); a boot
  where KVM passes `MWAIT` on sleeps by it, and `/proc/stat` still counts
  idle time.

## 0.0.44 (2026-12-06)

- A new brick, quiet, puts the PCI cards no brick drives to sleep at
  start (D3hot): a display card that does not show the screen (a
  laptop's second GPU), a network card other than QEMU's virtio one
  (wifi), and an NVMe disk. It looks under every bridge, and says on
  the console which cards sleep, which shows the screen, and which have
  no power switch. On a real laptop this should cut the power those
  cards draw for nothing; it is not measured yet.
- New check: a boot with an e1000e network card, an NVMe disk and a
  second display finds the first two asleep, the second display without
  a power switch, and the screen's card awake.

## 0.0.43 (2026-12-06)

- Each program has a share of memory: at most half of the machine. One
  that asks for more is ended with SIGKILL, as Linux ends a program when
  memory runs out. Before, a program that ate memory took it all, and
  then whichever program touched new memory next was ended, frame too.
- `ps` shows the MiB each program uses; `/proc/ps` has it after R, S
  or Z.
- New check: in `bigmem`, a child eats memory until it is ended, and must
  stop at half. Without the share it takes all of it and fails.

## 0.0.42 (2026-12-06)

- gluon, the Fe2O3 app for mail, calendar, tasks and Claude, runs on
  the desk, with Home dressed as an LCARS panel. `make gluon` builds it
  from a gluon checkout beside this one; it is a static glibc build, so
  it stays in `build/`. Open it from the launcher or type `/bin/gluon`.
- Fix: `ftruncate` on a file answered ENOSYS, and `F_GETLK` never said
  "no lock". SQLite needs both for its journal, so kastrup, inside
  gluon, could not open its store.
- glow v0.1.54 picks the kitty protocol in glass with no ImageMagick
  installed; before, gluon's LCARS look stayed off on SlopOS.
- `~/.tasks/todo.hl` starts with a short task list.
- New checks: `churn` cuts and grows a file with `ftruncate` and asks
  `F_GETLK`; the desk opens gluon, when it is built, and counts the
  LCARS arms.

## 0.0.41 (2026-12-06)

- The desk starts with bolt-greet, the CHasm login screen (bolt's
  greeter v0.1.18). Press 1, type the password (`slop`), and
  `greet-session` starts frame and tile. Mod4+Shift+e logs out. When
  bolt-greet ends (Esc), SlopOS starts a new one. Its clock is in UTC,
  as the status bar's.
- `bolt-greet-auth` (in asm) checks the password against
  `/etc/greet-pass`: a salt and a SHA-256 hash repeated 100,000 times,
  0.05 s a try. The password itself is never stored.
- Pictures (`/dev/dri/card0`) belong to the program that made them:
  `DESTROY_DUMB` frees one, and a program that ends gives its pictures
  back. Without this, frame failed at the second login.
- Groups of programs: `setpgid`, `setsid` and `kill` of a group. At log
  out `greet-session` ends its whole session: the bar, astro, each glass.
- Fix: a glass that closed left its bare running for good, asleep in a
  read nobody would answer. Closing a terminal now sends `SIGHUP` to the
  programs on it (bare saves its history and ends), and a read there
  ends with `EIO`, or `EINTR` when a signal waits.
- New checks: `sig` (kill reaches a group; a closed terminal hangs up a
  program asleep in a read); the desk logs in through bolt-greet,
  refuses a wrong password, logs out, ends the session's programs,
  starts a new bolt-greet after Esc, and logs in three times.

## 0.0.40 (2026-12-06)

- The live wallpaper: tile starts `astro --wall`, which draws the sky
  over you, the Moon in its phase and, with a network, the forecast into
  `~/.astro/wall.bgrx` each hour. frame shows it wherever no window is.
- Signals with handlers: `sigaction` with a handler, `rt_sigreturn`,
  `kill`, `tkill` and `tgkill`, and `sigprocmask` to hold a signal back.
  A signal runs its handler when the program comes back from a system
  call, and wakes a program asleep in `poll`, `epoll_wait` or
  `nanosleep` with `EINTR`. astro tells frame a new picture is ready
  this way.
- `/proc` lists a folder for each program, `/proc/N/status` gives its
  name, parent and the signals it catches, and
  `/sys/class/drm/card0-eDP-1` tells the screen's size.
- glass 0.3.110: with astro starting beside it, glass came up with no
  text in 3 boots of 4. An event that came before a reply at its start
  put every later reply one behind.
- New checks: `sig` (a handler keeps every register, a blocked signal
  waits, a signal ends `poll`); the desk counts three starts and finds
  the wallpaper on workspace 2.

## 0.0.39 (2026-12-06)

- Games: Esc, then Funkeys in launch's new Games group, shows funkey's
  game cards; Enter starts one in a glass. bigger is there too. Both are
  static builds of funkey.
- `aplay` (in asm) plays the raw sound funkey's games pipe to it: 16-bit
  mono or stereo at any rate, turned into the card's 48 kHz stereo.
  Without a sound card it reads its input to the end, so the game never
  waits.
- `/dev/shm`, where glow hands glass each picture of a game.
- Fix: a deleted file never gave its room back, so a game that draws each
  frame as a new file used about 3 MB a frame until memory ran out, and
  bigger ended with "CPU fault 14". A new file now takes the smallest
  room a deleted one left. A write past a file's end leaves zeros, never
  what the deleted file had there. Files in `/dev/shm` are dropped at a
  restart, as those in `/tmp` are.
- An image too big for the memory the loader gives it restarted the
  machine at boot with no word why. The loader gives up to 128 MiB now,
  and `make` refuses an image past that.
- Two new checks: `churn` puts 2.4 GiB of files through the 1 GiB the
  files have, then writes past a file's end (each half fails without its
  fix); the sound check plays 1 s more through aplay.

## 0.0.38 (2026-12-06)

- The desk wears the LCARS look: the status bar draws each segment as a
  coloured block with black text, and tile's focused border is orange.
- Esc opens launch, the Fe2O3 launcher, in a glass, and Esc again closes
  it. frame sends the Esc key as F12, which tile binds to `launch`, and
  Caps Lock becomes Esc for the programs. launch lists programs, games
  and the four settings tools in LCARS colours.
- `/bin/sh` is dash when the boot disk brings it, so scripts written for
  Linux run; tile starts every command through it. Without the boot
  disk it is bare, as before.
- `/proc/<pid>/comm`, `stat` and `cmdline`, for a pid or `self`.
  `readlink("/proc/self/exe")` gives a program its own path.
- Fix: a glass whose program had ended spun at full speed and never
  closed. poll told it both "bytes wait" and "hung up"; now it says only
  "hung up", as Linux does.
- `/usr/local/bin/bare` points at bare, where glass looks for a shell.
- The sky planner's sample place is Greenwich.
- Three new checks: dash runs as `sh` and `/proc/self/stat` names `cat`;
  Esc opens launch and Esc closes it (fails without the poll fix); the
  status bar's checks look for the LCARS blocks.

## 0.0.37 (2026-12-06)

- Each thread has a kernel stack of its own (16 KiB), and its system
  calls run there. Before, a call ran on the program's own stack, where
  another thread of the program could change what was saved.
- The linux brick checks every address a program hands it. A system call
  given an address outside the program's 64 GiB, as an argument or inside
  what one points to (iovecs, messages, execve's words, the screen's
  arrays), answers EFAULT. Buffers are checked again after a call waits.
  An argument counts only when the call uses it: futex's timeout only for
  a wait, clone's tid and TLS words only with their flags, and ioctl's
  argument not for the four requests that take none.
- Past its 64 GiB a program's page tables map nothing, and a program
  that touches the top GiB (where files grow) no longer takes memory there.
- The system call table goes by number, so a call is found at once.
- `wall` tests all of it: a thread changing the other's saved registers,
  a touch of the files' memory, the base's addresses in `write`, `writev`
  and `ioctl`, and a futex wake with junk where a wait's timeout goes.

## 0.0.36 (2026-12-06)

- Sixteen tools in `/bin`, written in Simpler: ls, cat, echo, head, tail,
  wc, grep, cp, mv, rm, touch, ps, free, uptime, date and sleep. Their
  sources are in `userland/`, and `make userland` builds them into
  `programs/`. They use the glibc that `\files` brings along for dash.
- `/proc/ps` has a line per program: its pid, its parent's, R, S or Z,
  and its name. ps reads it.
- Two new checks: ps lists itself, and echo, cp and wc pass a file along.
- The stack per thread moves to 0.0.37.

## 0.0.35 (2026-12-06)

- Programs run in user mode (ring 3). They can no longer read or write
  the memory of the base and the bricks, use a port, or turn interrupts
  off; the linux brick ends a program that tries, as on a CPU fault.
- A system call goes back to the program with `sysret`, which always
  lands in user mode, and with the rights to ports taken off its flags.
- A new test program, `wall`, tries all three and checks that each try
  is ended.
- Still open: the linux brick runs a system call on the program's own
  stack, so another thread of the same program could change what is
  saved there. 0.0.36 gives each thread a stack of its own.

## 0.0.34 (2026-12-06)

- The screen brick shows frame's pictures. The linux brick lends each
  flipped picture with `PICTURE` (it replaces `DISPLAY`), and the
  pointer with `POINTER`; the screen brick copies the picture and draws
  the pointer over it, as the linux brick did before.
- A picture's memory is now shared memory in one block of 2 MiB pieces,
  side by side, so the screen brick reads it by one physical address.
  frame maps it as it maps a memfd.
- The linux brick has no driver any more, and no longer writes to the
  screen.

## 0.0.33 (2026-12-06)

- The net brick: QEMU's virtio network card left the linux brick for a
  brick of its own (`bricks/net.asm`). Each frame that comes in goes to
  the linux brick as `FRAME`, lent by its address. The net brick sits
  after linux in `bricks.inc`, so it hears its own `FRAME` last and only
  then gives the memory back to the card.
- The linux brick lends a frame to send with `WIRE`. Once the card has
  all 16, the net brick asks for an interrupt and gives the sent ones
  back with `SENT`. The first `SENT`, at start, says there is a card and
  carries its MAC address.
- `send` now says whether the queue took the message. A frame lost on a
  full queue goes straight back to the card, instead of being lost for
  good.
- The linux brick no longer handles any interrupt. One driver is left
  inside it: the screen copy.

## 0.0.32 (2026-12-06)

- The sound brick: the AC97 card left the linux brick for a brick of its
  own (`bricks/sound.asm`). A full buffer of samples written to
  `/dev/dsp` is lent to it with `SOUND`; it sends `ROOM` as the card
  plays them, and says it is there with `ROOM` at start.
- The linux brick no longer asks the card at every tick while a program
  waits to write; `ROOM` wakes the program.

## 0.0.31 (2026-12-06)

- The disk brick: QEMU's virtio disk left the linux brick for a brick of
  its own (`bricks/disk.asm`). It says it has a disk with `DRIVE`, takes
  a `DISK` message to read or write, and answers `DONE` (was `SAVED`).
  A `DISK` message lends the memory by its address until `DONE`.
- The usb brick answers the same messages for the stick, so the linux
  brick no longer calls into it.
- Saves to QEMU's disk run in the background, as they did on the stick;
  the CPU no longer waits in a loop while the disk writes 2 MiB.
- `ATLAS.html`: the atlas as a map to click through. Tabs: the system,
  inside the linux brick, the proposed bricks, six flows, and where the
  Lego rules bend. Its data block sits in the file; edit it there.

## 0.0.30 (2026-12-06)

- `/proc/stat`, `/proc/meminfo`, `/proc/loadavg` and `/proc/uptime`. The
  linux brick writes each one afresh at every read. At each timer tick
  the base notes whether the CPU was asleep, in a program or in a brick;
  `/proc/stat` and `/proc/uptime` report those counts.
- The load averages are worked out every 5 s, as Linux does.
- The desktop's status bar shows CPU use and load (`bits-cpu`) and memory
  use (`bits-mem`), from chasm-bits. With no `/run` folder, `bits-cpu`
  keeps no sample between runs, so it measures over 0.2 s each time.
- `ATLAS.md`: a map of SlopOS, its parts, a key press step by step, how
  it compares with Linux and BSD, and where each file lives.
- `make test` reads the four files in bare and looks for CPU and memory
  on the bar.

## 0.0.29 (2026-12-05)

- Plug in while SlopOS runs. A keyboard, mouse, hub or stick plugged in
  after boot is set up, straight into the computer or into a hub. A
  device pulled out lets go of the keys and buttons it held. A stick
  pulled out stops the saves; programs go on, with the files in memory.
- The USB controller stays on when nothing is plugged in, so it can say
  when something is. It raises no interrupt until a port changes.
- The desktop's status bar shows the moon, with `bits-moonphase` from
  chasm-bits.
- `make test` plugs a keyboard into the computer and one into a hub
  while SlopOS runs, types on the first, and pulls the stick out.

## 0.0.28 (2026-12-05)

- USB hubs. A keyboard, mouse or stick plugged into a USB 2 hub works,
  also behind a hub on a hub, up to five deep. The usb brick switches
  each hub port on, resets the device there and gives it an address with
  its path through the hubs. A USB 3 hub's USB 3 half is skipped, so a
  USB 3 stick in a USB 3 hub is not found yet.
- Each hub adds about 0.1 s to the boot, the time its devices get to
  wake up. Nothing changes once SlopOS runs.
- `make test` puts the stick and a keyboard behind a hub, and a mouse
  behind a second hub on that one.

## 0.0.27 (2026-12-05)

- A USB stick saves in the background. The usb brick sends each write
  command out whole and goes back to work; the stick's interrupt sends
  the next, and a new `SAVED` message tells the linux brick a piece is
  written. During a 40 MB save in QEMU a typed key waited 102 to 114 ms
  in 0.0.26; now at most 1 ms.
- `make test` writes a 3 MB file, more than one 2 MiB piece, on the stick
  and finds it whole after a restart.

## 0.0.26 (2026-12-05)

- Files kept on a USB stick. The usb brick sets up one USB stick and
  reads and writes its sectors with SCSI commands, the way USB sticks
  take them. The linux brick finds the files' place on the virtio disk
  or, failing that, on the stick: either the disk's first sector, or the
  first partition in its MBR table whose first sector reads SLOPDISK.
- `tools/mkstick /dev/sdX` makes a stick that boots the desktop on a real
  PC, with SlopOS on a FAT32 partition and the files on a second one. It
  refuses a disk that is not removable, mounted or too small.
- `make test` keeps a file on a stick's second partition across a restart.

## 0.0.25 (2026-12-05)

- USB keyboards and mice. The new usb brick drives the xHCI chip that
  PCs have had since about 2012, sets up each keyboard and mouse plugged
  in at boot, and turns their reports into the same scan codes and mouse
  moves the PS/2 brick sends, so bare, frame and everything above them
  take them unchanged. It takes the chip from the firmware and gives it
  the scratch pages it asks for, as real PCs need.
- `make` gives QEMU a USB keyboard and mouse (`USB=` for PS/2 alone).
- `make test` moves the pointer with both mice and types into glass on
  the USB keyboard.

## 0.0.24 (2026-12-05)

- Sound. The linux brick drives QEMU's AC97 card, and programs play
  16-bit stereo samples at 48 kHz by writing them to `/dev/dsp` (OSS).
  The card reads a ring of 32 buffers by itself; a writer that fills it
  waits, and the 100 Hz tick wakes it once a buffer has played.
- `make` gives QEMU the card, played through PulseAudio or PipeWire
  (`AUDIO=none` for silence).
- `tone`, in the bare image, plays 1 s of 440 Hz (`test/tone.asm`), and
  `make test` checks that QEMU heard it.

## 0.0.23 (2026-12-05)

- Line mode in terminals, the console and those glass opens: a typed
  line waits for Enter, and it shows as it is typed. Backspace takes
  back a byte, Ctrl-U the whole line, and Ctrl-D ends the input. dash
  runs on its own in bare. The console starts in line mode, as Linux's
  does; bare switches it off for itself and back on for the programs it
  starts.
- `make test` runs dash in bare, and `test/share.asm` types into a
  terminal from `/dev/ptmx`.

## 0.0.22 (2026-12-05)

- A built-in file that a program deletes or renames stays gone after a
  restart. The linux brick saves a nameless entry with its name (280
  bytes) and hides the built-in again at start; before, it came back.
- `test/share.asm` deletes `/bin/bigmem` and moves `/bin/stripconf`
  to `/tmp`, and `make test` checks that both are gone after a restart.

## 0.0.21 (2026-12-05)

- Programs can wait for others to connect over TCP: `listen` on a bound
  socket, then `accept`, which says who connected. A SYN to a listening
  port gets its answer at once, and the connection waits for `accept`,
  up to 8 at a time. `poll` says when one waits.
- `make test` has a program listen on port 7 and connects to it from
  outside through QEMU; the line it sends comes back.

## 0.0.20 (2026-12-05)

- Files survive a restart. The linux brick drives a second virtio disk
  (`disk.img`, made by `make` and kept by `make clean`) and loads the
  files on it at start. Once a second it writes each 2 MiB piece of the
  file memory that changed; the CPU marks those itself, so no write is
  slower. At start it drops files under `/tmp` and the room deleted
  files left, and a changed built-in file hides the original. `make
  test` restarts bare on its disk and reads the files back.
- The bare image has a `/tmp` folder, as the desktop image had.

## 0.0.19 (2026-12-05)

- gaze loads pages over https: `web.list` brings GLib's TLS module
  (`libgiognutls.so`) and the certificates it trusts. Wikipedia loads in
  full, and astro shows the weather.
- A program that runs through a whole timer tick (10 ms) waits its turn.
  Before, a WebKit thread that spun on a lock kept the CPU, so the thread
  holding the lock never ran and the clock stopped: about every other
  Wikipedia load hung at 10%. `make test` has a thread spin until another
  sets a flag.
- Files programs make get memory 2 MiB at a time as they grow, up to
  1 GiB, in place of a fixed 8 MiB. The newest file grows where it is.
  The image is 8 MiB smaller, and gaze's ad blocker, which writes a
  30 MB file, compiles its list of 80608 domains.

## 0.0.18 (2026-12-05)

- UDP, and names: the linux brick sends and takes UDP datagrams
  (`sendto`, `recvfrom`, `sendmmsg`), and has `/etc/hosts`,
  `/etc/nsswitch.conf` and `/etc/resolv.conf`, which point glibc at
  QEMU's name server. `getent` comes along, for `getent hosts
  example.com`. 113 system calls.
- gaze loads pages over http by name: `gaze http://example.com`.
- Every `make` boot has the network card.
- Connecting to a Unix socket whose folder is missing fails at once.
  glibc asks nscd on every name lookup, and each one waited 10 s for a
  socket that could never appear.
- `make test` echoes two UDP datagrams and checks that a lookup answers
  in under 4 s.
## 0.0.17 (2026-12-05)

- A network. The linux brick drives QEMU's virtio network card and
  speaks TCP: programs connect, write and read through ordinary sockets
  (`socket`, `connect`, `poll`, `getpeername`, `SO_ERROR`). Each side
  tells the other how much room it has, and lost segments go again.
- `make test` sends 256 KiB through `cat` outside the machine and checks
  that it comes back in order (`test/net.asm`).
## 0.0.16 (2026-12-05)

- A mouse. The keyboard brick reads the PS/2 mouse, with its wheel, and
  sends a `MOUSE` message for each move. The linux brick turns them into
  input events on `/dev/input/event0`, so frame moves its pointer, and
  clicks and the wheel reach X programs (`xev` shows them).
- The linux brick draws frame's pointer over the screen; it answers
  DRM's cursor call as a graphics card would.
- `make test` checks that the pointer shows and moves with the mouse.

## 0.0.15 (2026-12-05)

- gaze, a GTK4 browser built on WebKit, runs and shows a page: add its
  binary to `web.list` and run `make web`.
- `pwrite64`, which sqlite writes its files with. 112 system calls.
- `test/share.asm` checks that `pwrite64` leaves the file position alone.

## 0.0.14 (2026-12-05)

- WebKit runs: `make web` adds WebKitGTK's MiniBrowser (`web.list`, 451
  MB; QEMU gets 3 GiB), and it shows a page given in its address
  (`data:text/html,hello`).
- Sockets made with `SOCK_SEQPACKET` keep each message apart, as
  WebKit's programs need.
- `timerfd`, `sysinfo`, `uname`, `/dev/urandom`, and `/proc/self/maps`
  with the stack's place, where glibc finds the size of the first
  thread's stack. 111 system calls.
- A `vfork` child (as `posix_spawn` makes) runs before its parent goes
  on, and threads share their program's open files (`CLONE_FILES`).
- AVX is on, and a program's AVX registers are kept while it waits
  (`XSAVE`).
- The desktop sets `LIBGL_ALWAYS_SOFTWARE=1` and `GIGACAGE_ENABLED=no`.
- `test/share.asm` checks vfork, threads, packets, sysinfo, the maps file
  and timers too.

## 0.0.13 (2026-12-05)

- Programs can share memory: `memfd_create`, `ftruncate`, and `mmap`
  with `MAP_SHARED`. `fork` keeps it shared.
- `sendmsg` and `recvmsg` send open files through a socket
  (`SCM_RIGHTS`); each arrives with the byte sent beside it.
- `eventfd`: a count a program can wait on, with `read` or `poll`.
  107 system calls.
- 128 open files per program, up from 32, and 1024 in all, up from 256.
- `test/share.asm`, in the bare image as `share`, checks them: WebKit's
  helper programs talk this way.

## 0.0.12 (2026-12-05)

- A program has 64 GiB of addresses in place of 1 GiB, and memory comes
  2 MiB at a time the first time it touches a part (a page fault brings
  it). WebKit sets aside 8 GiB at start; that now works on a 256 MiB
  machine. `munmap` hands whole 2 MiB pieces back.
- 128 programs and threads at once, up from 32.
- The base has a page-fault hook a brick can fill (`pf_hook`).
- `test/bigmem.asm`, in the bare image as `bigmem`, checks both.

## 0.0.11 (2026-12-05)

- GTK4 runs: zenity, with 129 shared libraries, shows its dialog on the
  desktop. The desktop sets `GSK_RENDERER=cairo` (no GL here),
  `GDK_BACKEND=x11`, `NO_AT_BRIDGE=1` and `XDG_RUNTIME_DIR=/tmp`, and
  `PATH` now has `/usr/bin`.
- A program starts with `AT_SECURE` (GLib stops without it), and
  `ppoll` waits like `poll`: 103 system calls.

## 0.0.10 (2026-12-05)

- xmessage, a Debian X11 program, opens its window on the desktop. It
  is blank: frame has no X11 core fonts.
- `files.list` names what goes in `\files`, and `tools/mkfiles` copies
  each program with the shared libraries `ldd` lists for it. It replaces
  `files.asm`.
- A folder that is both in the image and in `\files` is listed once.

## 0.0.9 (2026-12-05)

- SlopOS reads `\files` from its boot disk at start, while UEFI still
  runs, and the linux brick adds the files in it to its own. dash, libc
  and the loader moved there out of the image. `files.asm` lists what
  goes in, and `make bare` and `make desk` copy it to the boot disk.

## 0.0.8 (2026-12-05)

- Programs with shared libraries run. The brick loads the loader a
  program names (`ld-linux-x86-64.so.2`) beside it and starts the
  loader, which then puts libc in place with `mmap` at fixed addresses.
  dash, Debian's shell, runs: `dash -c 'echo $((6*7))'`.
- A program built to go anywhere in memory (a PIE) now loads too.
- `openat`, `newfstatat` and `prlimit64`: 102 system calls.
- The build copies dash, libc and the loader from the Linux it runs on
  into `build/host`. They are not in the repo.

## 0.0.7 (2026-12-05)

- Programs can write files. A new or changed file lives in 8 MiB of
  memory until the machine is switched off: `open` with `O_CREAT`,
  `O_TRUNC` and `O_APPEND`, `write`, `mkdir`, `rename` and `unlink`.
  A built-in file moves into that memory the first time it is changed.
  `flock`, `fsync` and `fdatasync` answer at once. 99 system calls.
- tock, the Fe2O3 calendar, runs on the desktop: it keeps its database
  in those files.
- bare's `>` and `>>`, scribe's `:w` and a configurator's `W` now save.
- The image may now be 40 MiB in memory.

## 0.0.6 (2026-12-05)

- More Fe2O3 programs run: pointer (the file manager), the configurators
  bareconf, glassconf, tileconf and stripconf, and astro on the desktop.
- Threads: `clone` starts a thread in its program's memory, `futex` lets
  threads wait for each other, and `exit_group` ends them all. musl's
  `posix_spawn` (a `clone` that shares memory until `execve`) works too.
  96 system calls in all.
- The screen brick gives each UTF-8 character one cell. Before, each of
  its bytes took one, so a line of box drawing ran off the edge and
  scrolled the screen.
- The image may now be 32 MiB.

## 0.0.5 (2026-12-05)

- Fe2O3 runs: scribe, the Rust editor, opens files, takes keys and quits,
  in glass on the desktop and straight in bare (`/bin/scribe`).
- New in the linux brick: `arch_prctl` (each program's FS base, loaded
  when it runs), `epoll`, `getrandom`, `set_tid_address`, `sigaltstack`,
  `brk` (none, so musl takes `mmap`), the terminal settings calls musl
  uses (`TCGETS2`), and `AT_PHDR` and friends on a new program's stack.
  93 system calls in all.
- `/dev/tty` is the terminal on the program's fd 0, so a program in glass
  reads glass's size, not the console's.
- `readlink` says a path is no link (`EINVAL`), as Linux does for files.
- The image may now be 16 MiB.

## 0.0.4 (2026-12-05)

- The CHasm desktop runs: `make desk` boots frame, tile, its status bar
  and glass with bare inside, all unchanged.
- The linux brick runs many programs at once, each in its own memory,
  taking turns whenever one waits. `fork` copies a program and `execve`
  replaces it.
- New in the linux brick: pipes, Unix sockets, terminals (`/dev/ptmx`),
  `poll`, a screen (`/dev/dri/card0`), a keyboard (`/dev/input/event0`),
  word when a child ends (`SIGCHLD`, `signalfd`) and the clock.
- New timer brick: 100 ticks a second (`TICK`).
- The keyboard brick passes raw scan codes on (`SCAN`), and the screen
  brick steps aside while a program draws the screen (`DISPLAY`).
- The base reaches all memory at a second address, gives interrupts
  their own stack, and lets a brick catch its own faults.

## 0.0.3 (2026-12-05)

- bare starts programs: the linux brick has three built-in files
  (`/bin/bare`, `/bin/show`, `/README.md`) and answers `open`, `stat`,
  `getdents64`, `mmap`, `fork`, `execve` and `wait4`. `show README.md`
  pages through the README.
- `fork` copies the program's 8 MiB to a second 8 MiB; the copy runs to
  its end, then the first program gets its memory back.
- The screen keeps its text aside while a full-screen program uses the
  other screen, and wraps a full line only when the next character
  comes, as terminals do.

## 0.0.2 (2026-12-05)

- bare, the CHasm shell, runs unchanged: `make bare` swaps the shell for
  the new linux brick, which answers bare's Linux system calls.
- The screen reads terminal codes: colours, cursor moves, erasing.
- The base has its own segment table and maps the first GiB in 2 MiB
  pages, so a brick can move one.

## 0.0.1 (2026-12-05)

- First version: boots from UEFI, with four bricks (serial, screen,
  keyboard, shell) on a base that hands every message to every brick.
