# Battery

What SlopOS does to save battery, what each step gained, and what is still open.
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

## What is in code

Each line is one step, with the version that brought it.

| Version | What SlopOS does | Battery, before and after |
|---|---|---|
| 0.0.45 | An idle core sleeps as deep as it can (`MWAIT`) | not measured |
| 0.0.91 | The graphics part rests when idle (RC6) | not measured |
| 0.0.149 to 0.0.161 | Idle programs stop spinning; the chip picks its own speed | 15 to 17 W became 8 to 9 W |
| 0.0.156 | The other 15 cores are started and put in their deepest sleep | chip 10.6 W before |
| 0.0.166 | Cards no brick drives go to sleep (D3hot) | 0.6 W saved |
| 0.0.167 | The NVMe disk's port sleeps too | 8.1 W became 7.2 W |
| 0.0.168 | The screen may wait while memory sleeps (watermarks) | 7.2 W became 6.5 W |
| 0.0.181 | The timer's period may grow to 100 ms (`echo 100 > /dev/tick`), off at start | 0.13 W saved |
| 0.0.192 | The screen asks for the memory speed it needs | 5.9 W became 5.3 W |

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

What this says:

- With the backlight off Linux draws 1.85 W. SlopOS draws 4.9 W (5.7 less 0.8),
  so the gap is 3 W.
- The backlight costs Linux 1.4 W at 60%, the same as it costs SlopOS.
- C10 where C8 was saves Linux about 0.3 W. Reaching C8 at all is the big
  step; self refresh is the small one after it.
- Linux's chip counter reads more than its whole battery draw, so compare
  battery numbers between the two systems, never the counters.

## The deepest sleep: found, not built yet

The chip has deeper sleep states than package C6: C8 and C10. Linux is in C10
80% of the time. SlopOS never reached C8.

The running screen signal is what stops it. With the screen's signal switched
off for 20 seconds (plane off, then bit 31 of 0x70008 off), the chip was in
C8 75% of the time and drew 2.5 W, where it draws 3.5 W.

Linux lets the signal rest by self refresh (PSR): the panel shows the last
picture from its own memory while nothing changes. That is the next step to
build. It needs the panel's settings read over the AUX channel, the PSR
control register, and Intel's screen firmware (DMC) with its deep states on.

## Found by hand, not in code yet

These let more parts of the chip switch off. Together they saved under 0.2 W,
so they wait until the deep sleep works, which needs them.

- **Second USB controller (00:14.0).** Sleep (D3hot) alone never switches it
  off. Setting its idle bit does: bit 2 of the register at 0x80AC in its first
  memory range. The config word at 0x9C points to that register.
- **Card reader's port (00:1c.0).** Its part of the chip switches off once the
  port's Link Disable bit is set (Link Control, bit 4). The reader is gone
  until a restart.
- **Sensor hub (00:12.0).** Stays on whatever is written. On Linux its driver
  greets the hub's firmware, and the firmware then switches the hub off itself.

## Traps

- **A card in the SD slot at boot costs 1.2 W.** The reader's link never comes
  up, keeps trying, and the chip stays in its lightest sleep. No brick drives
  the reader. Boot with the slot empty.
- **Never put the USB controller that carries the boot stick to sleep from
  outside its brick.** The usb brick crashes, and files are no longer saved.
- **A plane switched off with the pipe still running is worse than a picture.**
  The chip then stays in package C2 and draws 4.8 W.
- **Before 0.0.193, reading 8 bytes of a device's registers through `/dev/mem`
  gave the low 4 bytes twice.** The brick now reads 4 at a time.

## Tried, with no gain

Each of these was set as Linux has it and measured. None changed the watts or
the sleep depth.

- A timer period 10 times longer, as a cure for the missing deep sleep (it
  saves 0.13 W, no more)
- Intel's screen firmware loaded, with the screen's deep states allowed, while
  the signal runs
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

1. The screen firmware running, so the chip reaches C8: about 1 W. Self refresh
   after it, for C10: about 0.3 W.
2. The 1.3 W outside the chip that has no name yet. The USB stick and the panel
   are the first suspects.
3. Wifi radio sleep between a network's beacons. Written once; it froze the
   machine, so it is tested in a rig first.
4. The usb brick lets the stick's port sleep between saves.
5. The second USB controller's idle bit and the card reader's port, in the
   quiet brick.
