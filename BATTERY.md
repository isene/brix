# Battery

What Brix OS does to save battery, what each step gained, and what is still open.
All numbers are from one Dell laptop with a Meteor Lake chip, idle, with the
CHasm desktop up. Linux on the same laptop idles at 2.7 W (1.85 W with the backlight off).

## How to measure

- Read the battery, never the chip's own counters alone. The battery's current
  times its voltage is the truth; the PSys counter reads too low on this laptop.
- `watts 20` prints the watts and how deep the chip slept over 20 seconds.
- Start from a full power-off, with no card in the SD slot.
- Wait two minutes after a boot. The first minute reads 7.6 W, then it settles.
- Switch a setting back and forth at least twice. One run can be 0.2 W off.
- A change under 0.3 W is not put in code until it is needed for something else.
- Say the backlight level with every number. 30% costs 0.8 W and 62% costs 1.5 W.
- A key or touchpad touch lights the keyboard for one minute on this laptop: 0.34 W at half
  level, 0.94 W at full. Start a reading 70 seconds after the last touch, on both systems.
- From 0.0.202 Brix OS starts the backlight at 60%, the level Linux is measured at. Numbers
  from before that were taken at 30% unless they say otherwise; add 0.7 W to compare.

## What is in code

Each line is one step, with the version that brought it.

| Version | What Brix OS does | Battery, before and after |
|---|---|---|
| 0.0.45 | An idle core sleeps as deep as it can (`MWAIT`) | not measured |
| 0.0.91 | The graphics part rests when idle (RC6) | not measured |
| 0.0.149 to 0.0.161 | Idle programs stop spinning; the chip picks its own speed | 15 to 17 W became 8 to 9 W |
| 0.0.156 | The other 15 cores are started and put in their deepest sleep | chip 10.6 W before |
| 0.0.166 | Cards no brick drives go to sleep (D3hot) | 0.6 W saved |
| 0.0.167 | The NVMe disk's port sleeps too | 8.1 W became 7.2 W |
| 0.0.168 | The screen may wait while memory sleeps (watermarks) | 7.2 W became 6.5 W |
| 0.0.181 | The timer's period may grow to 100 ms (`echo 100 > /dev/tick`), off at start | 0.13 W saved |
| 0.0.330 | The gpu brick does not look for a batch's end right after its start | 1.5 W saved while gaze scrolls (13.05 to 11.54 W) |
| 0.0.330 | On battery the screen dims after 3 minutes and goes dark after 6 | dark 1.52 W, lit 2.70 W |
| 0.0.332 | The timer's period may grow to 500 ms from the start; taken back in 0.0.333 | 0.11 W saved (2.71 to 2.60 W), but a held key's screen went stale |
| 0.0.335 | The timer sleeps up to 500 ms again; the stale screen was a fault in bare, cured in bare 0.2.63 | 2.58 W lit at 60%, 5 wake-ups a second |
| 0.0.372 | The panel's power is cut while the screen is dark | dark 1.05 W, was 1.50 to 1.59 W |
| 0.0.372 | The touch row goes dark when the screen dims | about 0.07 W (1.77 against 1.84 W) |
| after 0.0.378 | No CPU boost at the start of a scroll (0.0.373 had one) | 12.5 to 13 W while scrolling, 17 W with the boost |
| 0.0.192 | The screen asks for the memory speed it needs | 5.9 W became 5.3 W |
| 0.0.194 | The panel shows a still picture itself (self refresh) | 5.6 W became 4.6 W |
| 0.0.222 | The wifi radio sleeps between a network's beacons | 3.20 W became 2.90 W |
| 0.0.285 | The second USB controller's idle bit | chip 2.23 W became 2.02 to 2.08 W; battery 2.65 W became 2.67 W |

### Watermarks (0.0.168)

The firmware turns on only the first of the screen's six watermark levels. A
watermark says how long the screen can go on showing its picture while memory
sleeps. With one level, the chip never rested below its second sleep state
(package C2). The quiet brick turns on the other five, sized from the screen's
own timing. After that the chip rests in package C6 about 65% of the time.

### Memory speed (0.0.192)

From Meteor Lake on, the screen tells the chip's power unit what it needs. It
writes two words at 0x45230 and 0x45234 of the screen chip's registers, and sets
bit 31 of the second word to send them. The top 16 bits of the first word say
how much memory bandwidth the screen needs.

The firmware writes 0xFFFF there, which asks for all of it. Memory then stays
at its fastest speed. The quiet brick writes 0x0200, the value Linux sends with
one screen on. A value of 7 saved the same, so any small number works.

Check: the boot log has the line "quiet: the screen asks for the memory speed
it needs", and `watts 20` reads about 0.6 W less than with 0.0.191.

## Where the watts go now

Measured on 0.0.191 with the memory step set by hand, backlight at 30%.

| Part | Watts | How it was measured |
|---|---|---|
| The whole laptop | 5.7 | battery |
| The CPU chip | 3.3 | the chip's energy counter |
| Backlight at 30% | 0.8 | backlight off and on |
| Wifi radio, on a network | 0.25, plus 0.13 in the chip | card asleep and awake |
| All the rest | 1.3 | what is left: panel, USB stick, memory, board |

### Linux on the same laptop

Measured 2026-12-13 on battery, 20 seconds each, backlight at 60% unless said.

| Linux | Battery | Chip's counter | Deepest sleep |
|---|---|---|---|
| As it is | 2.7 to 3.25 W | 1.7 to 1.9 W | C10 72 to 84% |
| Backlight off | 1.85 W | 1.95 W | C10 69% |
| Wifi radio off | 2.74 W | 1.70 W | C10 82% |
| Self refresh off | 3.32 W | 1.98 W | C8 73%, C10 0% |
| Self refresh and backlight off | 2.16 W | 1.96 W | C8 72%, C10 0% |

A second run the same evening, 7 minutes after Linux started, 30 seconds each, backlight
set to 60% and the keyboard light off. Linux was not at rest: it sat in its shallow sleep
level (C2) 43 to 72% of the time, with Syncthing, the mail search and a browser starting up.

| Linux, just started | Battery | Chip's counter | Deepest sleep |
|---|---|---|---|
| Backlight 60% | 3.61 to 4.05 W | 2.4 to 2.6 W | C10 19 to 29% |
| Backlight off | 2.62 W | 2.42 W | C10 33% |
| Wifi radio off | 3.67 W | 2.43 W | C10 16% |

Brix OS the same evening, backlight 60%, wifi joined, no stick: 4.05 to 4.21 W, chip 2.1 W,
C8 78 to 80%. So a Linux that is still starting up draws what Brix OS draws at rest, and
a Linux at rest draws 1.4 W less. The backlight costs Linux 1.43 W at 60% in this run too.

What this says:

- With the backlight off Linux draws 1.85 W. Brix OS draws 4.9 W (5.7 less 0.8),
  so the gap is 3 W.
- The backlight costs Linux 1.4 W at 60%, the same as it costs Brix OS.
- C10 where C8 was saves Linux about 0.3 W. Reaching C8 at all is the big
  step; self refresh is the small one after it.
- Linux's chip counter reads more than its whole battery draw, so compare
  battery numbers between the two systems, never the counters.

## The deepest sleep: self refresh

The chip has deeper sleep states than package C6: C8 and C10. Linux is in C10
80% of the time. Brix OS in code never reaches C8.

The running screen signal is what stops it. With the screen's signal switched
off for 20 seconds (plane off, then bit 31 of 0x70008 off), the chip was in
C8 75% of the time and drew 2.5 W, where it draws 3.5 W.

Linux lets the signal rest by self refresh (PSR): the panel shows the last
picture from its own memory while nothing changes.

**Done by hand on 0.0.193 (2026-12-13): C10 80% of the time, and the battery
at 4.71 W where it read 5.6 W.** The chip drew 2.67 W where it drew 3.5 W.
Measured twice; switching self refresh off brought 5.6 W back each time.

The steps, in order. All registers are the screen chip's (00:02.0, first
memory range).

1. **Screen firmware (DMC).** Set bits 15 and 14 of 0x46530 first (clock
   gating off for the pipe programs), and leave them set. Then write the
   firmware's programs and their register lists. Without the two bits the
   firmware loads and never runs. A running one shows a value in 0x8F004
   (0x042c0408 here).
   From 0.0.207 quiet first switches off the power sections the boot firmware leaves on
   for a second and a third screen (PW_2, PW_B, PW_C in 0x45404), as i915 does. The deep
   screen states need PW_2 off. Not yet measured on the Dell.
2. **Its sleep states.** 0x45250 = 1 (pipe A's program on), 0x45520 = 3,
   0x45504 = 2 (states up to DC6 allowed).
3. **Power sections and events as Linux has them.** 0x45400 = 0x401,
   0x4540C = 0x401, 0x45404 = 0x0c03, 0x45500 = 3, 0x5F034 to 0x5F040 =
   0x80030100, 0x5F060 = 3, 0x8F03C = 0x30100. Not yet tested which of these
   are needed.
4. **The panel, over the AUX channel.** Read 0x70 (3 on this panel: it can do
   self refresh) and 0x71. Write 0x170 = 4, then 0x170 = 5, then 0x600 = 1.
5. **The chip's self refresh.** 0x60860 = 0x16000000, then 0x60800 with bit 31
   on, bits 24:20 = 0x1f, bit 10, wake-up times (2 << 8, 3 << 6, 2 << 4) and 6
   idle frames. 0x60840 bits 31:29 read 2 once the panel shows its own picture.
6. **Waking for a new picture.** The chip leaves self refresh when a plane
   register is written. A picture drawn into the same buffer is not seen, so
   each draw must write 0 to 0x700AC.
7. **Off.** Clear bit 31 of 0x60800, wait for state 0, write 0x170 = 0.

Steps 1 to 3 alone change nothing: the firmware's counter (0x8F054) stays 0
and the chip stays in C6. The counter only moves once self refresh is on.
Not tested yet: self refresh without the firmware.

**In code since 0.0.194.** The quiet brick does steps 1, 2, 4 and 5 at start
(`qt_dmc`, `qt_psr`, `qt_aux`), and the screen brick does step 6 before each draw
(`sc_wake`). Step 3 is left out until a cold boot shows it is needed. Tested live
on 0.0.193 with the new screen brick swapped in: the panel left and entered self
refresh 45 times in 40 s (a clock on screen ticked), was in it 92% of the time,
and the battery read 4.8 W.

**From a cold boot of 0.0.194 (2026-12-13), with no firmware file on the boot
disk:** self refresh alone gives package C8 73 to 77% of the time and 4.56 to
4.71 W. So the first big step needs no firmware.

Then by hand, one step at a time:

| Added by hand | Battery | Chip | Deepest sleep |
|---|---|---|---|
| Nothing (self refresh alone) | 4.56 to 4.71 W | 2.3 to 2.4 W | C8 75% |
| Firmware loaded, steps 1 and 2 | 4.65 W | 2.4 W | C8 75% |
| Step 3 too | 4.38 to 4.65 W | 2.1 to 2.2 W | C8 86% |

C10 came only when self refresh was switched on after the firmware and step 3
(the night before, on 0.0.193).

**Trap: the Dell locked up** when self refresh was switched off and on again by
hand with the firmware loaded and step 3 in place (fault light, no picture, power
button). Do not repeat that by hand. The firmware file stays off the boot disk
until the lock-up is understood; C10 over C8 saves Linux about 0.3 W.

The lab scripts `dmcgo.py`, `aux.py` and `psr1.py` do these steps by hand. The
firmware file is Intel's and never goes in this repo.

## The very deepest sleep (PC10): the screen's unused power sections

Measured 2026-12-14 on 0.0.208, started from GRUB with no stick, backlight at 60%.

The boot firmware leaves the power on for a second and a third screen that are not there
(the sections PW_2, PW_B and PW_C). With PW_2 on, the screen never reaches its own deep
states, and the chip stops at PC8. Two faults hid this for days:

- The loader refused pipe A's half of Intel's screen firmware: its address check stopped
  at 0x90000, which is where that half goes. Fixed in 0.0.206.
- The sections were never switched off. 0.0.207 and 0.0.208 do it at boot, in the order
  C, B, 2, and print "quiet: screen power sections 0x0000fc0f -> 00000c03 0".

| | Battery | PC8 | PC10 |
|---|---|---|---|
| 0.0.206, firmware whole, sections on | 3.88 and 3.99 W | 77% | 0% |
| 0.0.208, sections off | 3.75, 3.82 and 3.86 W | 1% | 75-76% |

The gain is about 0.1 W. The screen's own counter of deep states (register 0x8F054) stood
at 0 before and counts now.

Trap: changing these registers by hand on a running screen froze the Dell twice
(2026-12-13 and 2026-12-14). They are set at boot by the quiet brick only.

Trap: with the card reader missing at boot the chip stays in PC2 at 4.8 W, whatever the
screen does. The reader was missing on three of six cold boots on 2026-12-14.

## The timer at rest: 13 wake-ups a second, 0.3 W

Measured 2026-12-15 on 0.0.217 with `lab/tickwatts.sh`: no Claude Code running, the
laptop left alone, 60 s a step. The screen may have been dark (lid closed) for all
four steps, so read the difference, not the level.

| Longest timer period | Battery | PC10 | Timer wake-ups in 60 s |
|---|---|---|---|
| 100 ms | 3.30 W | 95% | 900 |
| 10 ms | 3.60 W | 85% | 6002 |
| 100 ms | 3.31 W | 95% | 954 |
| 10 ms | 3.60 W | 85% | 6000 |

With the screen lit at 60% and the lid open, Geir read 3.25 W on 0.0.219 before he
started Claude Code (2026-12-15). Linux's true idle at 60% was 2.7 to 3.25 W.

With Claude Code open and waiting, 0.0.220 reads 3.18 and 3.21 W (60 s each, PC10 94%,
13 timer wake-ups a second). 0.0.219 read 3.75 W and 70 a second in that state: each
short sleep of a program cost three timer wake-ups, and costs one now.

The longest period is 100 ms from the start now (`/dev/tick` still sets it). A brick
that needs a tick sooner asks for one, so nothing waits longer than before.

Why the earlier tests showed nothing: Claude Code ran during them. Two of its threads
sleep about ten times a second each, which kept the timer at 62 wake-ups a second with
the long period allowed. `lab/tickwho.sh` names the programs that do this.

An open deck cost about 0.5 W on 0.0.219: 3.25 W without, 3.75 W with, at 70 wake-ups a
second. Linux pays 0.03 to 0.07 W for an idle Claude Code (its CPU time, October 2026).
0.0.220 takes two causes away, counted in QEMU:

| What | Before | 0.0.220 |
|---|---|---|
| Twenty sleeps of 100 ms, wake-ups in 2 s | 60 | 22 |
| A stopped program (SIGSTOP), wake-ups in 3 s | 299 | 30 |

The deck stops Claude Code after ten idle minutes, so the second one ran for hours.

## The wifi radio asleep between beacons: 0.3 W

Since 0.0.222 the wifi brick sends two more commands once the network's keys
are in. They are the bytes Linux's driver sends to this card with this firmware.

- 0x01D2: the firmware keeps the beacons that say nothing new, so they wake
  nobody.
- 0x01A9: the radio may sleep between beacons. It stays awake 100 ms after a
  frame in or out, and sends a keep-alive each 25 s.

Measured 2026-12-16 on 0.0.221 with `~/.cache/slopw/pmwatts.sh`: on battery, lid
open, 60% backlight, Claude Code open and waiting. Each brick was swapped in
live, then three readings of 30 s.

| Wifi brick | Battery, three readings | PC10 | Ping after the quiet |
|---|---|---|---|
| plain | 3.25, 3.25, 3.17 W | 93% | 4 of 4 |
| sleeping radio | 2.89, 2.92, 2.90 W | 94% | 4 of 4 |
| plain again | 3.20, 3.17, 3.19 W | 94 to 95% | 4 of 4 |

So 3.20 W became 2.90 W. Linux's own idle at 60% read 2.7 to 3.25 W.

A later reading on the same boot, at rest for 60 s twice, with the lid looked
at once a second (0.0.223): 2.76 and 2.72 W, PC10 95 to 96%.

In an office on a guest network (2026-12-17, battery, 60% light, the deck open and waiting): 3.13 W
on 0.0.232 and 3.11 W on 0.0.238, PC10 96%, 16 timer wake-ups a second. The wifi card interrupts
about 4 times a second there, against 1 at home. The sensor hub's greeting (ish), the network as its
own brick (tcpip), the locked hardware files and the probe switched off cost nothing that shows.
Back home on 0.0.244 (CPU from its lowest to its highest speed, energy setting 128): 2.81 and 2.73 W,
PC10 93 to 95%; the bar showed 2.67 W. On 0.0.247 (programs that wait no longer wake on others'
bytes): 2.72 and 2.67 W, PC10 96%, 12 to 15 timer wake-ups a second. Same software, home against office: 0.4 W, so the office network
costs it (its wifi woke the CPU 4 times a second against once at home).
On 0.0.266 (the touchpad on I2C with its own interrupt line, FUSE in the linux brick), backlight
0x1C200, keyboard light on its middle level: 2.67 and 2.65 W, PC10 96%, 13 to 15 timer wake-ups a second. The touchpad brick and
FUSE cost nothing that shows.

A fair comparison, 19 December 2026, on 0.0.268: the same spot (a wifi relay that wakes the card
4 times a second), screen at 60% (0x1C200), keyboard light off, no browser, 75 s quiet and then
the battery read each second for 5 minutes. Brix OS: 3.02 W (2.87 to 3.62), PC10 94%, 16 timer
wake-ups a second on its one core. Linux: 3.01 W, 225 timer wake-ups a second over 16 cores.
A tie. Single low readings off the bar (2.55 W) were moments, not the average.

With the browser open, 20 December 2026, on 0.0.282: another spot (signal -40 dBm), screen at
60%, keyboard light off, gaze open on a page that stands still. Brix OS: 2.62 W over 2 minutes
(lowest 2.55), PC10 96%, 16 timer wake-ups a second. Linux: 3.12 W over 5 minutes (2.77 to
4.36), 326 interrupts a second. Brix OS drew 0.5 W less. One reading each, 25 minutes apart.

Check: `dmesg` has "wifi: joined" and no "card stopped" line after it, and
`ping 9.9.9.9` answers after a quiet minute.

## The USB stick: 1.4 W while its link is awake

Brix OS runs from memory. The stick is read once at boot and written about once
a second while files change. Between the writes its USB 3 link stays awake (U0),
and an idle stick with an awake link draws 1.4 W.

Measured by hand on 0.0.195 (2026-12-13), with `lab/usbu3.py 30`: the link put
to sleep (U3: link state 3 in the port's register, with bit 16 set) for 30 s.

| Stick's link | Battery | Chip |
|---|---|---|
| Awake (U0) | 5.05 W | 2.37 W |
| Asleep (U3) | 3.61 W | 2.15 W |

Linux's 2.4 W was measured with no stick plugged in, so this is most of the gap
that had no name.

**Written, tried live, switched off again.** The usb brick put the link to
sleep after 5 s with nothing to save (the linux brick tells it) and woke it
before the next write. The first rounds worked. Then one wake-up left the stick
stuck: the first write after it got no answer, the brick waited for ever, and a
fresh brick hung at start looking for the stick. Only pulling the stick out and
putting it back cured it. The patch is kept as `lab/usb-rest.patch`, not in the
repo.

What it needs before it comes back:

- A write that gets no answer must time out, and the brick must reset the stick
  (the port) and try again, so a stuck stick never stops saving.
- The wake-up as Linux does it: wait for the port's "link changed" bit, then
  ask the stick how it is, before the first write.
- No long waits inside the brick: a brick that runs 10 s at once counts as hung.
- A rig test that sleeps and wakes a stick some hundred times.

## The laptop's own disk awake: no cost measured

The nvme brick (0.0.196) wakes the disk and its port on the first read and never
puts them to sleep again. On 0.0.198, two minutes after a cold boot:

| Disk and its port | Battery | Chip | PC8 |
|---|---|---|---|
| asleep (D3hot) | 5.16 W | 2.42 W | 77% |
| awake (D0), idle | 5.05 and 5.06 W | 2.43 W | 76% |

The difference is inside the noise, so the disk may stay awake. Saving to it and
pulling the stick would then give the stick's whole 1.4 W.

## Running with no stick: 3.5 W

Since 0.0.199 the saved files can live in a place on the laptop's own disk, and
the stick is only read at boot. On 0.0.200, backlight at 30%:

| Stick | Battery | Chip | PC8 |
|---|---|---|---|
| plugged in, link awake | 4.46 and 4.55 W | 2.4 W | 75 to 77% |
| plugged in, link asleep by hand (30 s) | 3.51 W | 2.16 W | 77% |
| pulled out after boot | 3.51 and 3.52 W (lowest sample 3.19 W) | 2.2 to 2.3 W | 73 to 75% |

The log says "usb: disk gone", and saving goes on to the laptop's own disk.
Until Brix OS boots from that disk (the GRUB entry), pull the stick once the
desktop is up.

## Two more parts of the chip off (0.0.285)

Found by hand on 2026-12-12, when together they saved under 0.2 W. They waited
until the deep sleep worked. Geir asked for them on 2026-12-20.

- **Second USB controller (00:14.0).** Sleep (D3hot) alone never switches it
  off. Setting its idle bit does: bit 2 of the register at 0x80AC in its first
  memory range. The config word at 0x9C points to that register. The quiet
  brick sets it while the card is still awake and halted, then lets it sleep.
- **Card reader's port (00:1c.0).** Its part of the chip switches off once the
  port's Link Disable bit is set (Link Control, bit 4). The reader is gone
  until a restart. 0.0.285 did it at start. 0.0.286 left it out and the chip
  read the same (2.02 W against 2.00 to 2.08 W), so the step saves nothing
  measurable and stays out.

## Found by hand, not in code yet

- **Sensor hub (00:12.0).** Stays on whatever is written. On Linux its driver
  greets the hub's firmware, and the firmware then switches the hub off itself.

## Traps

- **A card in the SD slot at boot costs 1.2 W.** The reader's link never comes
  up, keeps trying, and the chip stays in its lightest sleep. No brick drives
  the reader. Boot with the slot empty.
- **Never switch the card reader's link back on by hand (0.0.285).** Clearing
  Link Disable on its sleeping port (00:1c.0) brought no link back in 1 s: the
  reader stayed gone, the port saw no card, and the chip stopped reaching its
  deepest sleep (PC10 0%, 3.7 W for 2.7 W). Setting Link Disable again did not
  help. Only a restart does.
- **Never put the USB controller that carries the boot stick to sleep from
  outside its brick.** The usb brick crashes, and files are no longer saved.
- **A plane switched off with the pipe still running is worse than a picture.**
  The chip then stays in package C2 and draws 4.8 W.
- **Before 0.0.193, reading 8 bytes of a device's registers through `/dev/mem`
  gave the low 4 bytes twice.** The brick now reads 4 at a time.
- The CPU's energy setting while a page scrolls (2026-12-30, tested with 128, 192, 96, 64 and 32).
  It is a step: 128 and 192 cost 1.4 W in the cores, 96 and lower 4.7 to 5.8 W. The low
  settings lose fewer pictures, but nobody could feel it, so 0.0.373's one-second boost is out.

## Tried, with no gain

Each of these was set as Linux has it and measured. None changed the watts or
the sleep depth.

- A timer period 10 times longer, as a cure for the missing deep sleep (it
  saves 0.13 W, no more)
- Intel's screen firmware loaded and running, with the screen's deep states
  allowed, while the signal runs (it only pays with self refresh on)
- The screen's extra power sections switched off
- Linux's whole demand to the power unit (lower screen clock, fewer clock
  sources); only the memory part matters
- Watermarks at Linux's exact sizes
- Devices told to stop asking for a fast wake-up (LTR)
- USB link sleep (U1 and U2) on the stick's port
- The parked cores restarted with the sleep depth Linux uses
- Deeper link sleep for the card reader (L1 substates)
- All 28 processor settings Linux has: they are the same here

## Open

1. Done in 0.0.208: the chip reaches C10 (95 to 97% of the time on 0.0.286).
   See "The very deepest sleep (PC10)".
2. The USB stick's link asleep between saves: 1.4 W. See the stick's section for
   what the usb brick needs first. The other way is to run from the laptop's own
   disk, so no stick is plugged in.
3. Done in 0.0.222: see "The wifi radio asleep between beacons".
4. Done in 0.0.285: see "Two more parts of the chip off".
