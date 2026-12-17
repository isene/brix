%define VERSION "0.0.234"      ; SlopOS's version: the shell says it, and uname -v

; The message types. Each brick hears the types its manifest names (at the end of this file).
; A message is 32 bytes: dd type, dd n, then three data words a, b, c.
START   equ 0   ; sent at boot, and to a brick alone when it is started again
KEY     equ 1   ; n = a typed character
TEXT    equ 2   ; n = how many bytes (1 to 24); the bytes fill a, b, c
CLEAR   equ 3   ; wipe the screen
IRQ     equ 4   ; n = the hardware interrupt line (0 to 15) that fired, or 16: a card's own
                ; message (MSI), which a brick switches on with msi_on
FAULT   equ 5   ; a brick broke and was unplugged: n = CPU fault (256: it hung), a = brick, b = address,
                ; c = 1 if the base started it again
RESUME  equ 6   ; the linux brick runs its program a bit further (it sends this to itself)
SIZE    equ 7   ; how much text the screen fits: n = columns, a = rows
TICK    equ 8   ; the timer ticked: a = milliseconds since boot
SCAN    equ 9   ; n = a raw scan code from the PS/2 keyboard (set 1)
PICTURE equ 10  ; show a picture: n = bytes per line, a = where (physical, one block), b =
                ; width, then height (dd each). Lent while shown; the screen draws no text
MOUSE   equ 11  ; the PS/2 mouse: n = buttons held (1 left, 2 right, 4 middle),
                ; a = steps right, b = steps down, c = wheel steps up
DONE    equ 12  ; a disk did what DISK asked: n = 0 if it went well, a = which disk
DISK    equ 13  ; the linux brick asks a disk: n = which disk * 2, plus 1 to write (else read);
                ; a = the first sector, b = the memory (physical), lent until DONE, c = bytes
DRIVE   equ 14  ; a disk brick has a disk: n = which, a = its sectors, c = the brick. With n = 0 the linux
                ; brick tells itself that all the disks found at START have said so
DK_VIRTIO  equ 1 ; the disks: QEMU's virtio disks (the disk brick), its boot disk first,
DK_VIRTIOS equ 2 ; two at most,
DK_STICK   equ 3 ; and the USB stick (the usb brick)
DK_DRIVES  equ 3
DK_NVME    equ 4 ; the laptop's own NVMe disk (the nvme brick): read only, and never the files' place
DK_NVSAVE  equ 2 ; a files' place on that disk (\slopmap): it takes the second virtio disk's number,
                 ; so it is tried before the stick, and no table grows
SOUND   equ 15  ; play: n = bytes of 16-bit stereo samples at 48 kHz, a = where (physical),
                ; lent until ROOM gives it back
ROOM    equ 16  ; a sound card played n of the buffers SOUND lent, in the order lent. At
                ; START it says it is there, with n = the buffers it takes at once
SD_BUFS equ 32  ; the buffers a sound card takes at once (AC97 lists 32)
FRAME   equ 17  ; a frame came in: n = bytes, a = where (physical), lent until the message
                ; has passed every brick (the net brick hears it last, then takes it back)
WIRE    equ 18  ; send a frame: n = bytes, a = where (physical), lent until SENT gives it back
SENT    equ 19  ; a network card sent n of the frames WIRE lent, in the order lent. At START
                ; it says it is there, with n = the frames it takes at once, a = its MAC
NET_BUFS equ 16 ; the frames a network card takes in at once
NET_TXBUFS equ 4 * NET_BUFS     ; and may be lent to send. Frames in are read as they
                                ; come, before any of these comes back, and a SYN from a
                                ; new address on our network takes two: an ARP question
                                ; and a SYN, ACK
POINTER equ 20  ; the pointer over the picture: n = bytes per line, a = its ARGB picture
                ; (physical, 0 hides it), b = x, then y, c = width, then height (dd each)

VAULT   equ 21  ; the linux brick asks the crypt brick, for a ciphered files' place: n = which
                ; disk * 4, plus 0 to read, 1 to write (a, b, c as DISK's), or 2 to open it
                ; (a = the place's first sector, c = the brick whose disk it is)
VDONE   equ 22  ; the crypt brick did what VAULT asked: n = 0 if it went well, a = which disk
NETS    equ 23  ; the linux brick has read the files: n = the bytes of /etc/wifi (0: there is
                ; none), a = where they are (physical). The wifi brick starts its card then
SWAP    equ 24  ; a brick swapped in with its memory kept (tools/swap): it points the base's
                ; hooks (pf_hook, tick_hook, catchers, its MSRs) at its new code
BATTERY equ 25  ; the laptop's brick (dell): the battery, at START and after each LOOK: n = 1, plus
                ; 2 with a charger in, 4 if it loses charge, 8 if it gains; a = mAh
                ; now, mAh when full, mA (with a sign), mV (dw each), c = the brick
LOOK    equ 26  ; the linux brick asks the laptop's brick to read the battery
CLOCK   equ 27  ; the timer brick read the clock chip at its START: a = seconds since 1970
VOLUME  equ 28  ; how loud the sound card plays: a = 0 (silent) to 0x7FFFFFFF (the samples as
                ; they are). It comes after the ROOM a sound card says it is there with, and
                ; when /dev/volume is written
LIGHT   equ 29  ; the screen's backlight: n = 0 sets it to a, in the chip's own steps. The
                ; brick that drives the screen chip answers with n = 1, a = the level now,
                ; b = full; it says so at its START too

; A brick's manifest says which message types it hears and sends, and which interrupt
; lines it may open, a bit for each: bit(KEY) | bit(TEXT). The base hands a brick only
; what it hears, and refuses a send or an interrupt line it did not declare.
%define bit(t) (1 << (t))
IRQ_PCI equ 0xFFFF & ~(bit(0) | bit(1) | bit(2) | bit(4) | bit(8) | bit(12))
                ; the lines a PCI card may get: not the timer's, the keyboard's, the
                ; second 8259's, the serial port's, the clock's or the mouse's
