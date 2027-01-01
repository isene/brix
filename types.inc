%define VERSION "0.0.390"      ; Brix OS's version: the shell says it, and uname -v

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
TICK    equ 8   ; the timer ticked: a = milliseconds since boot, b = the same for the last
                ; of the TICKs that come at once after a long period
SCAN    equ 9   ; n = a raw scan code from the PS/2 keyboard (set 1)
PICTURE equ 10  ; show a picture: n = bytes per line, a = where (physical, one block), b =
                ; width, then height (dd each). Lent while shown; the screen draws no text
MOUSE   equ 11  ; the PS/2 mouse: n = buttons held (1 left, 2 right, 4 middle),
                ; a = steps right, b = steps down, c = wheel steps up
                ; With bit 31 of n set, a touchpad's report: see bricks/touchpad.asm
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
DK_STORE   equ 5 ; a store on that disk (\brixstore): an ext4 file system Linux mounts too
DK_NVSAVE  equ 2 ; a files' place on that disk (\brixmap): it takes the second virtio disk's number,
                 ; so it is tried before the stick, and no table grows
NX_AT   equ 0x1010000 ; the next image's room in the files' place (next.asm): its first sector,
                 ; past the files' two copies (DK_SECTORS2 in the linux brick),
NX_LEN  equ 0x40000 ; its sectors (128 MiB),
NX_DATA equ 8    ; and where in it the image starts
NX_PASS equ 56   ; the bytes one image hands the next
SOUND   equ 15  ; play: n = bytes of 16-bit stereo samples at 48 kHz, a = where (physical),
                ; lent until ROOM gives it back
ROOM    equ 16  ; a sound card played n of the buffers SOUND lent, in the order lent. At
                ; START it says it is there, with n = the buffers it takes at once
SD_BUFS equ 32  ; the buffers a sound card takes at once (AC97 lists 32)
FRAME   equ 17  ; a frame came in: n = bytes, a = where (physical), lent until the message
                ; has passed every brick (the net brick hears it last, then takes it back)
WIRE    equ 18  ; send a frame: n = bytes, a = where (physical), lent until SENT gives it back.
                ; With n = 0 a card's brick says SENT as at START, with c's byte 2 = 1 and n =
                ; the frames it takes now: for a tcpip brick that was started again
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
                ; none), a = where they are (physical). The wifi brick starts its card then.
                ; b = 1: wifi is switched off; the card leaves its network and sleeps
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
                ; b = full; it says so at its START too.
                ; n = 3: the linux brick dimmed the screen (a = 1) or lit it again (a = 0)
CORE    equ 31  ; a brick asks the quiet brick for one of the sleeping cores, for good: a = where it
                ; starts (64-bit code, interrupts off), b = its page tables (physical, below 4 GiB,
                ; the first GiB as it lies in memory), c = its stack. No answer: the core runs
GPU     equ 32  ; the linux brick asks the graphics brick to try the chip (/dev/gpu was written):
                ; n = 1. With n = 2 it asks for a program's batch to run: a = which context,
                ; and the run's number in the high half; b = where the batch lies in the
                ; program's graphics space; c = that space's top table (physical).
                ; With n = 4 a is how many times it looks for a batch's end right after
                ; the start; n = 5 puts its counts in the log.
                ; With n = 3 it sets the speed to ask of the chip: a, in steps of 16.67 MHz
GPUDONE equ 33  ; the graphics brick's answer: n = 0 the batch ran, 1 it did not, 2 the engine
                ; stood still; a = as it was asked
SOON    equ 34  ; the timer: a wait under 10 ms that a brick asked for (tick_want) is over, and
                ; no TICK is due. Types go up to 62; 63 is the base's own
GUEST   equ 35  ; the linux brick asks the vmx brick (/dev/vmx was written): n = 1 switch the
                ; CPU's VT-x on, run a small guest once in memory of its own, and say how it went.
                ; n = 2 (/dev/kvm's KVM_RUN): run the vCPU at a (KV_ below) until it stops
GUESTED equ 36  ; the vmx brick's answer to GUEST n = 2: the vCPU at a stopped, n = a KX_
GP_CTXS equ 128 ; the contexts programs' batches run in: one for each queue a program makes
LINK    equ 30  ; between the linux brick, which has the sockets, and the tcpip brick, which has
                ; the connections: n = one of the LK_ below, a = which socket, or an address

; Linux's sockets and tcpip's connections. Socket i and connection i are one: entry i of
; each brick's table. A brick writes its own table only and reads the other's; LINK says
; "look at this one again". The bytes lie in rings in linux's memory. Each ring has two
; counts that never wrap: bytes put in and bytes taken out, each with the brick that does it.
LK_HI    equ 1                  ; linux: the answer to LK_UP, a = its table of sockets
LK_LOOK  equ 2                  ; linux: socket a changed
LK_DGRAM equ 3                  ; linux: send the datagram at a (DG_), read before this passes
LK_UP    equ 4                  ; tcpip: it started, with no connections: a = its TI_ block
LK_SEE   equ 5                  ; tcpip: connection a changed
LK_ADDR  equ 6                  ; tcpip: our addresses (TI_) changed
LK_LOOP  equ 7                  ; tcpip, to itself: frames inside this machine wait
LK_SOCKS equ 72                 ; entries in each table: 64 sockets, and the spares
LK_SPARE equ 8                  ; rings ready for connections that come in (SW_SPARE)
LK_QMAX  equ 32                 ; connections that may wait for accept on a socket
LK_NB    equ 8                  ; hosts on our own network whose MAC is kept (a power of 2)

SK_WANT  equ 0                  ; linux's entry: dd what the socket is, an SW_ below
SK_GEN   equ 4                  ; dd: each new use of the entry has a new number, never 0
SK_FLAGS equ 8                  ; dd: the SO_ below
SK_RIP   equ 12                 ; dd: the other end's address, dw its port, dw ours,
SK_RPORT equ 16                 ; all as the wire has them
SK_LPORT equ 18
SK_QN    equ 20                 ; dd: a listener's connections that wait for accept
SK_KA    equ 24                 ; 3 dd: seconds of quiet before tcpip asks whether the other
                                ; end is there, the gap and how often; 0 for its own
SK_INN   equ 36                 ; dd: the bytes the ring in has (a power of 2), and
SK_OUTN  equ 40                 ; dd: the ring out
SK_IN    equ 48                 ; dq: where the ring in is, and
SK_OUT   equ 56                 ; dq: the ring out
SK_INC   equ 64                 ; dq: where the count (dd) of bytes linux took from the ring in is,
SK_OUTC  equ 72                 ; dq: and of the bytes it put in the ring out
SK_RX    equ 80                 ; linux's own: dd the channel in, dd the channel out,
SK_TX    equ 84
SK_ST    equ 88                 ; dd the connection's TS_ as last seen, dd why it broke,
SK_ERR   equ 92
SK_LS    equ 96                 ; dd a listener's place in lx_lsn,
SK_ASK   equ 100                ; dd 1 while an LK_LOOK is on its way
SK_SIZE  equ 128
SW_NEW   equ 1                  ; made, and nothing more
SW_DEAD  equ 2                  ; its connection is gone, the program still has it
SW_LSN   equ 3                  ; listens on SK_LPORT
SW_UDP   equ 4
SW_CONN  equ 5                  ; connects to SK_RIP, or is connected
SW_SPARE equ 6                  ; no socket yet: rings for a connection that comes in
SO_END   equ 1                  ; the program writes no more: a FIN goes after the bytes
SO_GONE  equ 2                  ; the program closed it: tcpip ends it and says LK_SEE
SO_LOCAL equ 16                 ; bound to 127.x.x.x: this machine only
SO_ICMP  equ 32                 ; a ping socket

TC_STATE equ 0                  ; tcpip's entry: dd one of the TS_ below, 0 if free
TC_GEN   equ 4                  ; dd: the SK_GEN it is for
TC_ERR   equ 8                  ; dd: why it broke (an errno)
TC_ITAIL equ 12                 ; dd: the bytes put in the ring in
TC_OHEAD equ 16                 ; dd: the bytes of the ring out the other end has
TC_EOF   equ 20                 ; dd: 1: no more bytes come in
TC_RIP   equ 24                 ; dd: the other end's address, dw its port, dw ours
TC_RPORT equ 28
TC_LPORT equ 30
TC_LSN   equ 32                 ; dd: one that came in: the socket that listened
TC_UNA   equ 36                 ; dd: the first byte the other end has not acked
TC_NXT   equ 40                 ; dd: the next byte to send
TC_WND   equ 44                 ; dd: how much it takes past TC_UNA
TC_RCV   equ 48                 ; dd: the next byte we expect
TC_EDGE  equ 52                 ; dd: TC_RCV plus the room we last told it of
TC_FLAGS equ 56                 ; dd: the TF_ in tcpip.asm, then both window scales (db each)
TC_TRIES equ 60                 ; dd: sends again since the last ACK
TC_MSS   equ 64                 ; dd: the most bytes in a segment
TC_CWND  equ 68                 ; dd: how many bytes may be out, not acked
TC_SSTH  equ 72                 ; dd: below this TC_CWND doubles per round, above it grows slowly
TC_DUPS  equ 76                 ; dd: ACKs in a row that acked nothing new; 3 or more: a
TC_REC   equ 80                 ; dd: segment was lost, and all up to TC_REC may be too
TC_KATRY equ 84                 ; dd: how many times a quiet other end was asked, unanswered
TC_DUE   equ 88                 ; dq: when to send again (ms), 0 for no timer
TC_KADUE equ 96                 ; dq: when to ask a quiet other end (ms), 0 never
TC_SK    equ 104                ; dq: linux's entry
TC_TOLD  equ 112                ; dd: 1 while an LK_SEE is on its way
TC_SIZE  equ 128                ; (as SK_SIZE: the code multiplies by it with shl 7)
TS_DEAD  equ 2                  ; refused, reset or timed out
TS_UDP   equ 3                  ; a UDP socket (below TS_SYN, so TCP never finds it)
TS_LSN   equ 4                  ; listening on its port
TS_SYN   equ 5                  ; asked to connect
TS_EST   equ 6                  ; connected

TI_ME    equ 0                  ; what tcpip tells of the network: dd our address, 0 for none yet,
TI_GW    equ 4                  ; dd the gateway's,
TI_MASK  equ 8                  ; dd our network's mask,
TI_DNS   equ 12                 ; dd the name server's
TI_MAC   equ 16                 ; 6 bytes: our MAC address
TI_GWMAC equ 24                 ; 6 bytes: the gateway's, all ones until it answers
TI_ON    equ 32                 ; dd: 1 with a card
TI_NBS   equ 48                 ; LK_NB hosts, 16 bytes each: dd the address, 6 bytes its MAC,
                                ; dw 1 once it answered, dd when it was asked
TI_TCBS  equ 192                ; then the connections

DG_SOCK  equ 0                  ; a datagram to send: dd the socket, dd the address, dw the
DG_IP    equ 4                  ; port, dd the bytes, then those
DG_PORT  equ 8
DG_N     equ 12
DG_DATA  equ 16
DG_SIZE  equ 2048

; A vCPU of /dev/kvm, as the linux and vmx bricks share it (GUEST n = 2, GUESTED).
KV_REGS  equ 0                  ; struct kvm_regs: rax rbx rcx rdx rsi rdi rsp rbp r8 to r15,
                                ; rip, rflags
KV_SREGS equ 144                ; struct kvm_sregs: cs ds es fs gs ss tr ldt (24 bytes each),
                                ; gdt idt (16 each), cr0 cr2 cr3 cr4 cr8 efer apic_base, a bitmap
KV_RUN   equ 456                ; dq: the kvm_run page the program maps, as the bricks reach it
KV_EPTP  equ 464                ; dq: the guest's page tables (EPT): where they are, | 0x1E
KV_GPA   equ 472                ; dq: the guest address with no memory yet (KX_EPT)
KV_IN    equ 480                ; dd: an IN the program answers in kvm_run: its size, 0 for none
KV_STATE equ 484                ; dd: 0 still, 1 GUEST sent, 2 stopped, 3 wants memory at KV_GPA
KV_FLUSH equ 488                ; dd: goes up when pages left the tables: the CPU then forgets what it kept
KV_APIC  equ 492                ; dd: 1: the CPU's own interrupt chip (the local APIC) is kept here
KV_APACC equ 496                ; dq: the page that stands for that chip's place in the guest's memory
KV_FPU   equ 512                ; the guest's x87, SSE and AVX registers, as XSAVE keeps them
                                ; (64-byte aligned): a new vCPU's has FCW 0x37F, MXCSR 0x1F80
KV_XCR0  equ 1536               ; dq: which registers its XSAVE keeps (XCR0)
KV_MSRS  equ 1544               ; KV_NMSR dq: its registers of KV_MSRLIST's numbers, in that order
KV_NMSR  equ 10
KV_MSRT  equ 1624               ; KV_MSRTN times (dd number, dd 1 if in use, dq value): the other
KV_MSRTN equ 48                 ; registers it has written
KV_INTR  equ 2392               ; dd: 0x100 | an interrupt that waits to go in, or 0
KV_NMI   equ 2396               ; dd: 1 an NMI waits to go in
KV_MP    equ 2400               ; dd: what KVM_SET_MP_STATE gave
KV_REINJ equ 2404               ; 3 dd: an event the guest was taking when it stopped, as VT-x
                                ; names it (bit 31 set: there is one), its error code, its length
KV_ISTATE equ 2416              ; dd: what holds interrupts back just now (after STI, MOV SS)
KV_ILEN  equ 2420               ; dd: the length of the instruction that stopped it
KV_QUAL  equ 2424               ; dq: VT-x's own detail on why it stopped
KV_GLA   equ 2432               ; dq: the address a string port instruction reads or writes
KV_INFO  equ 2440               ; dd: VT-x's word on that instruction
KV_WHY   equ 2444               ; dd: the CPU's number for why it stopped (30 a port, 44 the APIC, 48 memory)
KV_DR    equ 2448               ; 6 dq: DR0 to DR3, DR6, DR7 as the program set them
KV_PDPTE equ 2496               ; 4 dq: the top of a 32-bit guest's PAE page tables
KV_BACK  equ 2528               ; up to here the vmx brick's copy comes back at GUESTED
KV_NCPUID equ 2528              ; dd: entries at KV_CPUID
KV_CPUID equ 2536               ; 100 times struct kvm_cpuid_entry2: what CPUID says in the guest
KV_LAPIC equ 6592               ; 1024 bytes: the local APIC's registers, as KVM_GET_LAPIC gives them
KV_SIZE  equ 7616               ; the block's start is 64-byte aligned
KX_DONE  equ 0                  ; it stopped as kvm_run says: the program hears it
KX_INTR  equ 1                  ; an interrupt for this machine came: run it again
KX_EPT   equ 2                  ; it touched guest memory with no page yet, at KV_GPA
KX_APICW equ 4                  ; it wrote a register of the local APIC (KV_QUAL): the linux brick's to do
KX_HLT   equ 5                  ; it waits for an interrupt (HLT), with the local APIC kept here
KX_EMUL  equ 3                  ; an instruction the linux brick does for it: a string port, device memory

; KV_MSRCODE prefix: the routines both bricks use on a vCPU block's registers (MSRs).
;   prefix_msrfind: ecx = number, rbx = the block, edx = 1 to make room for a new one.
;       rax = where its value is, or 0. Changes r8 r9.
;   prefix_msrget: ecx, rbx. rax = its value; CF = 1 (and 0): the guest's CPU has no
;       such register. Changes rdx r8 r9.
;   prefix_msrset: ecx, rax = the value, rbx. Changes rdx r8 r9 r10.
%macro KV_MSRCODE 1
%1_msrfind:
        lea r8, [%1_msrlist]
        xor eax, eax
.f:     cmp ecx, [r8 + rax * 4]
        je .fix
        inc eax
        cmp eax, KV_NMSR
        jb .f
        lea rax, [rbx + KV_MSRT]
        mov r9d, KV_MSRTN
        xor r8d, r8d            ; the first free one
.t:     cmp dword [rax + 4], 0
        je .free
        cmp ecx, [rax]
        je .hit
        jmp .nx
.free:  test r8, r8
        jnz .nx
        mov r8, rax
.nx:    add rax, 16
        dec r9d
        jnz .t
        xor eax, eax
        test edx, edx
        jz .r
        test r8, r8
        jz .r
        mov [r8], ecx
        mov dword [r8 + 4], 1
        lea rax, [r8 + 8]
.r:     ret
.hit:   add rax, 8
        ret
.fix:   lea rax, [rbx + KV_MSRS + rax * 8]
        ret
%1_msrlist:                     ; SYSENTER's three, STAR, LSTAR, CSTAR, SFMASK, the kernel's
        dd 0x174, 0x175, 0x176, 0xC0000081, 0xC0000082, 0xC0000083, 0xC0000084     ; GS, PAT, TSC
        dd 0xC0000102, 0x277, 0x10
%1_msrget:
        mov rax, [rbx + KV_SREGS + 264]
        cmp ecx, 0xC0000080     ; EFER
        je .r
        mov rax, [rbx + KV_SREGS + 72]
        cmp ecx, 0xC0000100     ; where FS points
        je .r
        mov rax, [rbx + KV_SREGS + 96]
        cmp ecx, 0xC0000101     ; and GS
        je .r
        mov rax, [rbx + KV_SREGS + 272]
        cmp ecx, 0x1B           ; the APIC's base
        je .r
        xor edx, edx
        call %1_msrfind
        test rax, rax
        jz .dflt
        mov rax, [rax]
.r:     ret
.dflt:  mov eax, 0x508          ; MTRRs: 8, the fixed ones, write combining
        cmp ecx, 0xFE
        je .r
        mov eax, 1              ; fast strings on; VT-x locked off
        cmp ecx, 0x1A0
        je .r
        cmp ecx, 0x3A
        je .r
        shl rax, 32             ; the microcode's revision
        cmp ecx, 0x8B
        je .r
        xor eax, eax            ; the rest read as 0 where Linux's KVM answers too: the
        cmp ecx, 0x300          ; plain ones, the machine check banks, the timer's
        jb .ok                  ; deadline, the APIC's, the system call ones, KVM's own,
        mov edx, ecx            ; AMD's. Any other the guest's CPU lacks.
        sub edx, 0x400
        cmp edx, 0x80
        jb .ok
        mov edx, ecx
        sub edx, 0x800
        cmp edx, 0x100
        jb .ok
        cmp ecx, 0x6E0
        je .r
        mov edx, ecx
        sub edx, 0xC0000080
        cmp edx, 0x84
        jb .ok
        mov edx, ecx
        sub edx, 0x4B564D00
        cmp edx, 0x100
        jb .ok
        mov edx, ecx
        sub edx, 0xC0010000
        cmp edx, 0x2000
        jb .ok
        stc
        ret
.ok:    clc
        ret
%1_msrset:
        mov r10, rax
        cmp ecx, 0xC0000080
        jne .n1
        and eax, 0xD01          ; SCE, LME, LMA, NXE
        mov [rbx + KV_SREGS + 264], rax
        ret
.n1:    cmp ecx, 0xC0000100
        jne .n2
        mov [rbx + KV_SREGS + 72], rax
        ret
.n2:    cmp ecx, 0xC0000101
        jne .n3
        mov [rbx + KV_SREGS + 96], rax
        ret
.n3:    cmp ecx, 0x1B
        jne .n4
        mov [rbx + KV_SREGS + 272], rax
        ret
.n4:    mov edx, 1
        call %1_msrfind
        test rax, rax
        jz .r
        mov [rax], r10
.r:     ret
%endmacro

; A brick's manifest says which message types it hears and sends, and which interrupt
; lines it may open, a bit for each: bit(KEY) | bit(TEXT). The base hands a brick only
; what it hears, and refuses a send or an interrupt line it did not declare.
%define bit(t) (1 << (t))
IRQ_PCI equ 0xFFFF & ~(bit(0) | bit(1) | bit(2) | bit(4) | bit(8) | bit(12))
                ; the lines a PCI card may get: not the timer's, the keyboard's, the
                ; second 8259's, the serial port's, the clock's or the mouse's
