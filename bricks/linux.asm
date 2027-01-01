; linux: runs Linux programs as if Brix OS were Linux. `make bare` runs bare (the CHasm
; shell); `make desk` runs the CHasm desktop: frame (the display server), tile (the
; window manager), its status bar and glass (the terminal), with bare inside glass.
;
; Each program has its own low addresses, from 0x200000 up to 64 GiB, and its own page
; tables. A 2 MiB piece of memory comes the first time the program touches that part,
; so a program may set aside far more room than it uses. A program runs until it waits (for a
; key, a byte from another program, a child, some time); then the next one runs. Its
; system calls land here, on its own stack. Files are built in, come from the boot
; disk, or are made by programs and saved to a disk. Programs talk through pipes, sockets and
; terminals made here, and frame draws through a screen device that copies each
; finished picture to the real screen.
LX_VIRT  equ 0x200000           ; where a program may start: the first 2 MiB stay empty
LX_GIB   equ 64                 ; a program's room, in GiB
LX_TOP   equ LX_GIB << 30
%macro UPTR 2                   ; go to %2 unless address %1 is in the program's room
        cmp %1, [lx_utop]
        jae %2
%endmacro
LX_STK   equ LX_TOP - 0x200000  ; its stack: the last 2 MiB
LX_ASLR  equ 0x40000000         ; execve puts a program that may go anywhere at a random
                                ; place up to this far past LX_VIRT, and its loader up to
                                ; this far past it, so an attack cannot know its addresses
LX_PROCS equ 1024               ; programs and threads at once: gaze with five tabs and
                                ; Claude Code took all of 128. Loops over them stop at
                                ; lx_pend, so slots nobody used cost no time
LX_FDS   equ 128                ; open files per program
LX_FILES equ 1024               ; open files in all
LX_CHANS equ 160                ; byte channels (pipes, sockets, terminals), 64 KiB each;
                                ; 32 to each 2 MiB piece of lx_rings
LX_BIGC  equ 144                ; from this one on a channel has a ring of LX_BIGN bytes,
LX_BIGN  equ 0x200000           ; for a TCP connection this machine opened (lx_bigr)
LX_PTYS  equ 8                  ; terminals programs can make (/dev/ptmx)
LX_SECF  equ 16                 ; seccomp filters at once, in all
LX_SECN  equ 512                ; instructions in one filter, at most (Linux: 4096)
SECF_SIZE equ 16 + LX_SECN * 8  ; a filter: dd its users, dd its length, dq the filter
                                ; before it, then its instructions
LX_LSN   equ 8                  ; sockets listening on a name
LX_DUMBS equ 6                  ; pictures: the greeter keeps 2 while frame draws in 2 or 3
LX_PASS  equ 64                 ; fds on their way through sockets
LX_MEMS  equ 2048               ; pieces of shared memory (memfd_create), and each object
                                ; for the chip has one: gaze's tabs and frame filled 512
LX_DGS   equ 32                 ; datagrams on their way to the tcpip brick, a power of 2
MO_N     equ 32                 ; 2 MiB pieces in each, so 64 MiB at most
LX_KEEP  equ 16                 ; 2 MiB pieces a file may not take: room for programs to start
LX_RAM   equ 0x100000000        ; room for files made while it runs: 4 GiB of addresses
lx_ram   equ 0xFFFFFF0000000000 ; of their own, given memory 2 MiB at a time as they grow.
LX_RAMHI equ lx_ram >> 32       ; An address is in there when its high half is this
LX_PCS   equ LX_RAM >> 21       ; the 2 MiB pieces it has
RAM_HDR  equ 280                ; such a file's entry: 24 bytes, a 256-byte path, then its bytes
RAM_MT   equ 24 + 248           ; its time of change (seconds since 1970) in the path's last
                                ; 8 bytes, while the path leaves them free (lx_stamp)
DK_SECTORS equ (LX_RAM >> 9) + 4096     ; a disk for the files: a 2 MiB head, then all of lx_ram
DK_REG   equ LX_RAM >> 9            ; the sectors of one copy of lx_ram
DK_SECTORS2 equ (LX_RAM >> 8) + 4096    ; room for the head and two copies: saves a cut cannot tear
%if DK_SECTORS2 > NX_AT
  %error "the files reach into the next image's room"
%endif
LX_KB    equ 4096               ; typed keys the console keeps, as Linux's does
LX_ARGS  equ 131072             ; room for the words and settings execve passes on: 128 KiB,
                                ; so `grep x dir/*` works; the 2 MiB stack keeps room to spare
DIR      equ 0x41ED             ; file modes: a folder, a program, a text, a device
EXE      equ 0x81ED
TXT      equ 0x81A4
TOMB     equ 1                  ; in lx_ram, a nameless entry: a built-in file that went
DEV      equ 0x21B6
RUN      equ 1                  ; a program's states (0: the slot is free)
SLEEP    equ 2
ENDED    equ 3                  ; ended; its parent has not asked how yet

; A program
P_STATE  equ 0                  ; dd
P_PID    equ 4
P_PPID   equ 8
P_STATUS equ 12                 ; how it ended, for wait4
P_RSP    equ 16                 ; its kernel stack pointer while it waits
P_PD     equ 24                 ; its table of page directories, one per GiB
P_BRK    equ 32                 ; mmap hands out memory from here up
P_WAKE   equ 40                 ; when to wake it (ms since boot), 0 for no limit
P_FLAGS  equ 48                 ; dd: 1 = it ignores SIGCHLD, 2 = a SIGCHLD waits,
                                ; 4 = its parent waits for its execve (CLONE_VFORK),
                                ; 8 = the desk's first program: it starts again when it ends,
                                ; 16 = /etc/rc: it ends with no message,
                                ; 32 = stopped by SIGSTOP until SIGCONT,
                                ; 64 = it reads /dev/input/event0: first at an event
P_PGID   equ 52
P_FD     equ 56                 ; LX_FDS open files
P_CLOEX  equ P_FD + LX_FDS * 8  ; a byte per fd: close it on execve
P_FILES  equ P_CLOEX + LX_FDS   ; dq: the slot whose P_FD and P_CLOEX it uses; threads
                                ; made with CLONE_FILES use their program's
P_CWD    equ P_FILES + 8        ; 256 bytes: its folder
P_NAME   equ P_CWD + 256        ; 16 bytes: its name, for messages
P_EXE    equ P_NAME + 16        ; 64 bytes: the path of its program, for /proc/self/exe
P_ROOT   equ P_EXE + 64         ; 64 bytes: the folder chroot shut it in, its /; "" for none
P_RLEN   equ P_ROOT + 64        ; dd: that folder's length
P_UID    equ P_RLEN + 4         ; dd: its user id (real, effective and saved are one)
P_GID    equ P_UID + 4          ; dd: its group id, the same way
P_UMASK  equ P_GID + 4          ; dd: its umask, kept XOR 0o22 so that 0 means 022
P_CTTY   equ P_UMASK + 4        ; dd: its terminal, for /dev/tty: N + 1 for /dev/pts/N,
                                ; -1 none (setsid), 0 the old way: fd 0's, else the console
P_HW     equ P_CTTY + 4         ; dd: 1: it may use the hardware files (lx_hwlock), as may
                                ; what it starts; it gave the passphrase to /dev/unlock
P_SIGH   equ P_CTTY + 8         ; 31 x 24 bytes: each signal's handler, flags and
                                ; restorer, as rt_sigaction set them for all its threads
P_SIGM   equ P_SIGH + 31 * 24   ; dq: the signals it blocks
P_FS     equ P_SIGM + 8         ; dq: its FS base, where musl keeps thread-local data
P_FUTEX  equ P_FS + 8           ; dq: the futex word it waits on, 0 once woken
P_CTID   equ P_FUTEX + 8        ; dq: its tid word, zeroed when the thread ends
P_WMASK  equ P_CTID + 8         ; dq: while it sleeps, the channels that wake it, a bit
                                ; each (channel & 63); 0 for any change (lx_wakek)
P_FX     equ (P_CTID + 8 + 63) / 64 * 64       ; FX_SIZE: its SSE and AVX registers while
P_TGID   equ P_FX + FX_SIZE     ; it waits. dd: its program's pid; a thread has its own P_PID
P_HELD   equ P_TGID + 4         ; dd: the 2 MiB pieces its memory holds (kept on the owner)
P_KTOP   equ P_TGID + 8         ; dq: the top of its kernel stack, where its system calls run
P_SIGP   equ P_KTOP + 8         ; dq: signals sent to it whose handler has not run yet
P_UT     equ P_SIGP + 8         ; dq: the timer ticks that found it in its own code,
P_ST     equ P_UT + 8           ; dq: and in its system calls (a thread's go to its owner)
P_ALARM  equ P_ST + 8           ; dq: when its SIGALRM comes (ms since boot), 0 for none
P_AINT   equ P_ALARM + 8        ; dq: and every how many ms after that, 0 for once
P_SIGO   equ P_AINT + 8         ; dq: in rt_sigsuspend, the mask its handler's return
                                ; brings back, with bit 8 (SIGKILL) set; 0 otherwise
P_IMG    equ P_SIGO + 8         ; dq: where its program's own file (and ld.so) ends in
                                ; memory; madvise keeps what is below it
P_SS     equ P_IMG + 8          ; dq: the stack its handlers run on (sigaltstack)
P_SSZ    equ P_SS + 8           ; dq: and its size, 0 for none
P_SECF   equ P_SSZ + 8          ; dq: its newest seccomp filter (in lx_secf), 0 for none
P_CUTS   equ P_SECF + 8         ; dd: the ticks that cut it in its own code since its newest
                                ; system call (lx_wkgive: many, and a small core suits it)
P_SYS    equ P_CUTS + 4         ; dd: the system call it made last (/proc/calls)
P_SYSA   equ P_CUTS + 8         ; dd: and that call's first argument, often an fd
P_ARGA   equ (P_CUTS + 12 + 7) / 8 * 8  ; dq: where the words it was started with lie in its
P_ARGN   equ P_ARGA + 8         ; own memory, dd: and how many bytes, for /proc/N/cmdline
P_START  equ P_ARGN + 4         ; dd: when it was made, in 1/100 s since boot (/proc/N/stat)
P_SIZE   equ (P_START + 4 + 63) / 64 * 64
; A signal's frame on a program's stack, as Linux lays it out (rt_sigframe): the
; restorer's address, the ucontext (its registers at +40, its mask at +296), a siginfo
SF_UC    equ 8
SF_SC    equ SF_UC + 40
SF_MASK  equ SF_UC + 296
SF_INFO  equ SF_UC + 304
SF_SIZE  equ SF_INFO + 128
KST      equ 16384              ; a kernel stack: 16 KiB for each slot
FX_SIZE  equ 1024               ; XSAVE with x87, SSE and AVX takes 832 bytes

; An open file
F_TYPE   equ 0                  ; dd: one of the FT_ below, 0 for a free slot
F_REFS   equ 4                  ; dd: fds pointing at it
F_POS    equ 8                  ; dq: how far it was read
F_A      equ 16                 ; dq: the file's entry, a channel, a terminal...
F_B      equ 24                 ; dq: a second channel, a listener
F_FLAGS  equ 32                 ; dd: O_NONBLOCK
F_PKT    equ 36                 ; dd: 1 for a socket that keeps packets apart
F_MONO   equ 36                 ; dd: 1 for a /dev/dsp its program writes mono to
F_TCB    equ 40                 ; a TCP socket: dd its connection + 1
F_NLG    equ 40                 ; a netlink socket: dd the groups bind asked news of
F_WR     equ 44                 ; a file: db 1 once it was written (close tells inotify)
IN_QS    equ 4                  ; inotify queues at once, IN_QSZ bytes each
IN_QSZ   equ 4096
IW_N     equ 128                ; watched folders at once, over all queues
IW_FILE  equ 0                  ; a watch: dq its inotify's open file, 0 for a free one
IW_WD    equ 8                  ; dd: its number, dd: the IN_ bits asked for
IW_MASK  equ 12
IW_PATH  equ 16                 ; 256 bytes: the folder's whole path
IW_SIZE  equ 272
EP_N     equ 128                ; fds one epoll set watches (fd + 1, events, data)
EP_SETS  equ 32                 ; epoll sets at once, in lx_epool (an epoll's F_A)
F_SIZE   equ 128
FT_TTY   equ 1                  ; the console
FT_FILE  equ 2                  ; a built-in file or folder (F_A: its entry)
FT_PIPER equ 3                  ; F_A: the channel
FT_PIPEW equ 4
FT_SOCK  equ 5                  ; F_A: the channel in, F_B: out (-1 before connect)
FT_LSN   equ 6                  ; a socket listening on a name (F_B: the listener)
FT_PTM   equ 7                  ; a terminal's master side (F_A: the terminal)
FT_PTS   equ 8                  ; its slave side
FT_DRM   equ 9                  ; /dev/dri/card0: the screen
FT_KBD   equ 10                 ; /dev/input/event0: the keyboard
FT_NULL  equ 11                 ; /dev/null, and files opened for writing
FT_SIGFD equ 12                 ; signalfd: hears SIGCHLD
FT_EPOLL equ 13                 ; epoll: a list of fds to watch
FT_EVENT equ 14                 ; eventfd: a count to wait on (F_POS)
FT_MEM   equ 15                 ; memfd: memory programs share (F_A: its MO_ entry)
FT_RAND  equ 16                 ; /dev/urandom and /dev/random
FT_TIMER equ 17                 ; timerfd: F_POS when it fires next (ms, 0 for not set),
                                ; F_B how often after that, F_A its clock
FT_DSP   equ 18                 ; /dev/dsp: the sound card
FT_PROC  equ 19                 ; a /proc file, written at each read (F_A: which one)
FT_FUSED equ 20                 ; /dev/fuse: a program that serves a folder (F_A: its connection)
FT_FUSE  equ 21                 ; a file or folder such a program serves (F_A: its node,
                                ; F_B: the connection)
FT_INO   equ 22                 ; inotify: a queue of what changed in watched folders (F_A)
FT_KVM   equ 23                 ; /dev/kvm, and the VM and vCPU it makes (F_A: -1, 1, 2)
FT_LAST  equ 23
FT_DUP   equ 24                 ; only in the /dev list: /dev/stdin, stdout, stderr (+ 256 * the fd)
SD_BUF   equ 4096               ; a sound buffer: 1024 stereo 16-bit samples, 21 ms at 48 kHz

; FPSAVE / FPLOAD mem: a program's x87, SSE and AVX registers, with XSAVE when the CPU
; has it. Both change eax and edx.
%macro FPSAVE 1
        mov eax, -1
        mov edx, eax
        cmp byte [lx_xsave], 0
        je %%fx
        xsave %1
        jmp %%e
%%fx:   fxsave %1
%%e:
%endmacro
%macro FPLOAD 1
        mov eax, -1
        mov edx, eax
        cmp byte [lx_xsave], 0
        je %%fx
        xrstor %1
        jmp %%e
%%fx:   fxrstor %1
%%e:
%endmacro

MO_REFS  equ 0                  ; shared memory: dd open files plus pieces mapped, 0 if free
MO_SIZE  equ 8                  ; dq: its size, from ftruncate
MO_PC    equ 16                 ; MO_N dq: its pieces (physical), 0 until first mapped
MO_LEN   equ MO_PC + MO_N * 8
SHARED   equ 0x200              ; a page entry bit the CPU leaves alone: a shared piece

PS_CHAN  equ 0                  ; an fd passing through a socket: dd its channel + 1,
PS_POS   equ 4                  ; dd where in the bytes it travels, dd the order it was
PS_SEQ   equ 8                  ; sent in, dq the open file
PS_FILE  equ 16
PS_SIZE  equ 24

CH_HEAD  equ 0                  ; a channel: dd read and write counts that never wrap
CH_TAIL  equ 4                  ; back, then how many read and write ends are open
CH_R     equ 8
CH_W     equ 12

PT_USED  equ 0                  ; a terminal: db in use, db its slave was opened
PT_OPEN  equ 1
PT_M2S   equ 4                  ; dd: the channel from master to slave (typed keys)
PT_S2M   equ 8                  ; dd: from slave to master (what programs write)
PT_WS    equ 12                 ; 8 bytes: its size
PT_TIO   equ 20                 ; 36 bytes: its settings (struct termios)
PT_SIZE  equ 64

LN_LEN   equ 0                  ; a terminal's line being typed: dd its bytes,
LN_EOF   equ 4                  ; dd Ctrl-D on an empty line (the next read gets 0)
LN_BUF   equ 8                  ; 4096 bytes: the line, as long as Linux lets it be
LN_SIZE  equ 4104

LS_USED  equ 0                  ; a listener: dd in use, dd how many wait
LS_N     equ 4
LS_Q     equ 8                  ; LS_MAX queued connections (their server-side files)
LS_MAX   equ LK_QMAX
LS_NAME  equ LS_Q + LS_MAX * 8  ; 108 bytes: the name
LS_SIZE  equ LS_NAME + 112

DB_MO    equ 0                  ; a picture: dq its memory (an MO_ entry, shared with frame),
DB_PHYS  equ 8                  ; dq where that is: one block, physical
DB_PITCH equ 16                 ; dd bytes per line, dd width, dd height, dd in use
DB_W     equ 20
DB_H     equ 24
DB_USED  equ 28
DB_OWN   equ 32                 ; dd the program that made it, dd unused
DB_SIZE  equ 40
LX_CRTC  equ 31                 ; the screen device's parts, as DRM numbers them
LX_ENC   equ 32
LX_CONN  equ 33

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
linux_hears equ bit(START) | bit(KEY) | bit(FAULT) | bit(RESUME) | bit(SIZE) | bit(TICK) \
        | bit(SCAN) | bit(MOUSE) | bit(DONE) | bit(DRIVE) | bit(ROOM) | bit(SENT) | bit(LINK) \
        | bit(VDONE) | bit(BATTERY) | bit(CLOCK) | bit(LIGHT) | bit(GPUDONE) | bit(SOON) \
        | bit(GUESTED)
linux_sends equ bit(TEXT) | bit(RESUME) | bit(DRIVE) | bit(DISK) | bit(SOUND) | bit(LINK) | bit(PICTURE) | bit(POINTER) \
        | bit(VAULT) | bit(NETS) | bit(LOOK) | bit(VOLUME) | bit(LIGHT) | bit(CORE) \
        | bit(GPU) | bit(GUEST)
linux_lines equ 0
linux:  mov eax, [rdi]
        lea rcx, [lx_on]
        jmp [rcx + rax * 8]
.ret:   ret

; lx_swap: a new linux brick took over, with the old one's memory (tools/swap). Point
; the base's hooks, the system call table and the CPU's system call entry at this code.
; A program asleep in a system call finishes it in the old code, which stays.
lx_swap:
        mov eax, [current]
        lea rcx, [lx_caught]
        mov [catchers + rax * 8], rcx
        lea rax, [lx_pf]
        mov [pf_hook], rax
        lea rax, [lx_preempt]
        mov [tick_hook], rax
        call lx_ctfill
        mov ecx, 0xC0000082     ; LSTAR
        lea rax, [lx_syscall]
        mov rdx, rax
        shr rdx, 32
        wrmsr
        ret

; lx_ctfill: the system call table, by number, from lx_calls
lx_ctfill:
        lea rsi, [lx_calls]
.sy:    mov eax, [rsi]
        cmp eax, -1
        je .r
        movzx ecx, ax
        shr eax, 16
        mov [lx_cmask + rcx], al
        mov rdx, [rsi + 4]
        mov [lx_ctab + rcx * 8], rdx
        add rsi, 12
        jmp .sy
.r:     lea rsi, [lx_wklist]    ; the calls that leave a thread on the second core be
.wk:    movzx eax, word [rsi]
        cmp eax, 0xFFFF
        je .wr
        mov byte [lx_wksafe + rax], 1
        add rsi, 2
        jmp .wk
.wr:    ret
lx_on:  dq lx_start, lx_key, linux.ret, linux.ret, linux.ret, lx_fault, lx_run
        dq lx_size, lx_tick, lx_scan, linux.ret, lx_mouse, lx_done, linux.ret, lx_drive
        dq linux.ret, lx_room, linux.ret, linux.ret, lx_sent, linux.ret, linux.ret, lx_vdone
        dq linux.ret, lx_swap, lx_battery, linux.ret, lx_clockis
        dq linux.ret, lx_lightis, lx_link
        times 33 - ($ - lx_on) / 8 dq linux.ret
        dq lx_gdone, lx_soon, linux.ret, lx_kvdone

lx_size:
        mov eax, [rdi + 4]
        mov [lx_cols], ax
        mov eax, [rdi + 8]
        mov [lx_rows], ax
        ret

lx_soon:                        ; a wait under 10 ms is over: the same looks as at a TICK
        call lx_fresh
        jmp lx_tick.p0
lx_tick:                        ; wake the programs whose time has come
        mov rax, [rdi + 8]
        mov rcx, [rdi + 16]     ; after a long period several TICKs come at once: the
        sub rcx, rax            ; time is the last one's, or a wait would look longer
        cmp rcx, 10000          ; than it is (a timer brick from before 0.0.316 says
        ja .one                 ; nothing here)
        add rax, rcx
.one:   add rax, [lx_tbase]
        mov [lx_tlast], rax
        call lx_fresh
        cmp byte [lx_sklost], 0 ; a LINK found the queue full
        je .p0
        call lk_all
        mov rax, [lx_now]
.p0:    mov rcx, [lx_dnext]     ; and once a second, save the files that changed
        test rcx, rcx
        jz .p1
        cmp rax, rcx
        jb .p1
        add rax, 1000
        mov [lx_dnext], rax
        call lx_flush
        mov rax, [lx_now]
.p1:    cmp rax, [lx_lnext]     ; and every 5 s, the load averages
        jb .pl
        call lx_lavg
        call lx_dimchk
        mov rax, [lx_now]
.pl:    mov rcx, [lx_anext]     ; and SIGALRM for each program whose alarm is due
        test rcx, rcx
        jz .p3
        cmp rax, rcx
        jb .p3
        call lx_alarms
        mov rax, [lx_now]
.p3:    lea rcx, [lx_procs]
.p:     cmp dword [rcx + P_STATE], SLEEP
        jne .n
        mov rdx, [rcx + P_WAKE]
        test rdx, rdx
        jz .n
        cmp rdx, rax
        ja .n
        mov dword [rcx + P_STATE], RUN
.n:     add rcx, P_SIZE
        mov rdx, [lx_pend]
        cmp rcx, rdx
        jb .p
        jmp lx_kick

; lx_fresh: rax = lx_now = the time now: the last TICK's and the ms since. A long timer
; period would else leave the programs' clock up to 100 ms behind. It never goes back.
lx_fresh:
        call tick_gone
        add rax, [lx_tlast]
        cmp rax, [lx_now]
        cmovb rax, [lx_now]
        mov [lx_now], rax
        ret

; lx_fine: rax = the ns since boot, from the count of the CPU's own timer (0.4 us a step
; on the Dell); lx_now follows it. The ms are the same as lx_fresh's, so waits and
; clocks agree. QEMU's chips and a program's short measurements need it. With the PIT or
; the HPET it goes on in steps of 10 ms. It never goes back. Keeps rsi, rdi, r8 to r11.
lx_fine:
        cmp byte [tick_apic], 0
        je .step
        pushfq
        cli
        mov ecx, 0x390
        call apic_rd            ; the counts left of the running period
        mov ecx, eax
        push rcx
        mov eax, [tick_step]
        mov ecx, [tick_cnt]     ; its counts in 10 ms
        imul rax, rcx
        xor edx, edx
        mov ecx, 10
        div rcx
        pop rcx
        sub rax, rcx            ; the counts gone, in tenths, with what a cut left over
        ja .g
        xor eax, eax
.g:     imul rax, rax, 10
        mov ecx, [tick_frac]
        add rax, rcx
        imul rax, rax, 1000000
        mov ecx, [tick_cnt]
        xor edx, edx
        div rcx
        mov ecx, [tick_due]     ; the ms that are no TICK yet
        add rcx, [lx_tlast]
        popfq
        imul rcx, rcx, 1000000
        add rax, rcx
        jmp .max
.step:  call lx_fresh
        imul rax, rax, 1000000
.max:   imul rcx, [lx_now], 1000000
        cmp rax, rcx
        cmovb rax, rcx
        cmp rax, [lx_flast]
        cmovb rax, [lx_flast]
        mov [lx_flast], rax
        push rax
        xor edx, edx
        mov ecx, 1000000
        div rcx
        mov [lx_now], rax
        pop rax
        ret

; lx_tneed: no program can run: tell the timer when this brick needs its next TICK, when
; the first sleeper, alarm or resend is due. With nothing due the timer may take its
; longest period. A stopped program needs none. A wait under 10 ms ends with SOON: a
; program that sleeps 2 ms wakes after 2 ms, where the TICKs alone made it 10.
lx_tneed:
        call lx_tdue
        cmp eax, 10
        jb tick_want
        jmp tick_own
; lx_tdue: eax = the ms until the first sleeper, save or alarm is due: 1 when one is due
; already, 10000 at most. Changes rcx.
lx_tdue:
        push rdx
        push r8
        push r9
        call lx_fresh
        lea r8, [rax + 10000]   ; the first thing due
        lea rcx, [lx_procs]
        mov rdx, [lx_pend]
.p:     cmp dword [rcx + P_STATE], SLEEP
        jne .n
        test byte [rcx + P_FLAGS], 32
        jnz .n
        mov r9, [rcx + P_WAKE]
        call .min
.n:     add rcx, P_SIZE
        cmp rcx, rdx
        jb .p
        mov r9, [lx_dnext]
        call .min
        mov r9, [lx_anext]
        call .min
        cmp byte [lx_sklost], 0
        je .s
        lea r8, [rax + 10]
.s:     sub r8, rax
        mov eax, 1              ; due already: at once
        cmovg rax, r8
        pop r9
        pop r8
        pop rdx
        ret
.min:   test r9, r9             ; 0: not set
        jz .m
        cmp r9, r8
        cmovb r8, r9
.m:     ret

lx_key:                         ; a typed key, for whoever reads the console
%ifdef TEST
        cmp dword [rdi + 4], 0x1F       ; test/run.sh breaks this brick with Ctrl-_
        jne .notest
        ud2
.notest:
        cmp dword [rdi + 4], 0x07       ; Ctrl-G holds the saves; again, and the next save
        jne .nocut                      ; stops one piece in, as a power cut would
        inc byte [lx_dhold]
        ret
.nocut: cmp dword [rdi + 4], 0x14       ; Ctrl-T: the next save waits after its first
        jne .noslow                     ; piece; Ctrl-T again lets it end, and no save
        cmp byte [lx_dslow], 2          ; follows it
        je .slowgo
        mov byte [lx_dslow], 1
        ret
.slowgo:
        mov byte [lx_dslow], 3
        xor eax, eax
        jmp lx_fnext
.noslow:
%endif
        cmp byte [lx_dlock], 0  ; the crypt brick asks for the passphrase: it is
        jne linux.ret           ; no program's to read
        test byte [lx_termios + 12], 0x0A       ; ICANON or ECHO: line mode
        jnz .line
        mov eax, [lx_kb_tail]
        lea ecx, [eax + 1]
        and ecx, LX_KB - 1
        cmp ecx, [lx_kb_head]
        je linux.ret            ; full: drop it
        mov dl, [rdi + 4]
        mov [lx_kb + rax], dl
        mov [lx_kb_tail], ecx
        jmp lx_inwake
.line:  push rbx
        push r12
        push r13
        mov al, [rdi + 4]
        lea rbx, [lx_cline]
        xor r12d, r12d
        lea r13, [lx_termios]
        call ld_byte
        pop r13
        pop r12
        pop rbx
        ret

; A raw scan code: an input event for /dev/input/event0, as Linux would make it.
lx_scan:
        cmp byte [lx_dlock], 0
        jne linux.ret
        movzx eax, byte [rdi + 4]
        cmp al, 0xE0
        jne .code
        mov byte [lx_e0], 1
        ret
.code:  mov ecx, eax
        and ecx, 0x7F           ; the key, by its set 1 number
        xor edx, edx
        test al, 0x80
        setz dl                 ; 1: pressed, 0: let go
        cmp byte [lx_e0], 0
        mov byte [lx_e0], 0
        je .plain
        lea rsi, [lx_e0keys]    ; extended keys: arrows, the Windows keys...
.e0:    mov ax, [rsi]
        test al, al
        jz .ret
        add rsi, 2
        cmp al, cl
        jne .e0
        movzx ecx, ah
        jmp .have
.plain: cmp ecx, 0x6E           ; the Copilot key: F23, after the Windows key and Shift
        jne .low
        mov ecx, 193
        jmp .have
.low:   cmp ecx, 88             ; set 1 numbers 1 to 88 are Linux's own key numbers
        ja .ret
        test ecx, ecx
        jz .ret
.have:  lea rsi, [lx_held]
        test edx, edx
        jz .up
        bts [rsi], ecx
        adc edx, 0              ; held down already: 2, a repeat
        jmp .put
.up:    btr [rsi], ecx
.put:   mov eax, 1              ; EV_KEY, then EV_SYN
        call lx_kev
        xor eax, eax
        xor ecx, ecx
        xor edx, edx
        call lx_kev
        jmp lx_inwake
.ret:   ret

; A mouse move: input events for /dev/input/event0 too, as a Linux mouse makes them.
lx_mouse:
        bt dword [rdi + 4], 31  ; the touchpad brick's report
        jc lx_touch
        push rbx
        push r12
        mov rbx, rdi
        movzx r12d, byte [lx_mbtn]
        mov eax, [rbx + 4]
        mov [lx_mbtn], al
        xor r12d, eax           ; the buttons that changed
        xor ecx, ecx
.b:     bt r12d, ecx
        jnc .nb
        push rcx
        mov edx, [rbx + 4]
        shr edx, cl
        and edx, 1              ; 1: pressed, 0: let go
        add ecx, 0x110          ; BTN_LEFT, BTN_RIGHT, BTN_MIDDLE
        mov eax, 1              ; EV_KEY
        call lx_kev
        pop rcx
.nb:    inc ecx
        cmp ecx, 3
        jb .b
        xor ecx, ecx            ; REL_X
        mov edx, [rbx + 8]
        call .rel
        mov ecx, 1              ; REL_Y
        mov edx, [rbx + 16]
        call .rel
        mov ecx, 8              ; REL_WHEEL
        mov edx, [rbx + 24]
        call .rel
        xor eax, eax            ; EV_SYN
        xor ecx, ecx
        xor edx, edx
        call lx_kev
        pop r12
        pop rbx
        jmp lx_inwake
.rel:   test edx, edx
        jz .r
        mov eax, 2              ; EV_REL
        jmp lx_kev
.r:     ret

; A touchpad report (MOUSE with bit 31 of n): the events a Linux touchpad makes, its
; fingers in slots (ABS_MT_*), the oldest finger as ABS_X and ABS_Y, BTN_TOUCH, and a
; key for how many fingers are down. Only what changed is sent, as Linux does.
lx_touch:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rdi
        mov r13d, [rbx + 4]
        xor r14d, r14d          ; a slot whose finger is no longer down lets go
.rel:   movzx eax, byte [lx_tid + r14]
        test eax, eax
        jz .reln
        xor r12d, r12d
.rf:    bt r13d, r12d
        jnc .rfn
        call lx_tget
        movzx eax, byte [lx_tid + r14]
        cmp ecx, eax
        je .reln
.rfn:   inc r12d
        cmp r12d, 5
        jb .rf
        call lx_tslot
        mov eax, 3
        mov ecx, 0x39           ; ABS_MT_TRACKING_ID -1: gone
        mov edx, -1
        call lx_kev
        mov byte [lx_tid + r14], 0
.reln:  inc r14d
        cmp r14d, 5
        jb .rel
        xor r12d, r12d          ; each finger down: its slot, and where it is
.dn:    bt r13d, r12d
        jnc .dnn
        call lx_tget
        xor r14d, r14d
.fs:    movzx eax, byte [lx_tid + r14]
        cmp eax, ecx
        je .have
        inc r14d
        cmp r14d, 5
        jb .fs
        xor r14d, r14d          ; a new finger: the first free slot
.ff:    cmp byte [lx_tid + r14], 0
        je .new
        inc r14d
        cmp r14d, 5
        jb .ff
        jmp .dnn
.new:   mov [lx_tid + r14], cl
        mov dword [lx_tx + r14*4], -1
        mov dword [lx_ty + r14*4], -1
        mov eax, [lx_tnext]
        mov [lx_ttrk + r14*4], eax
        inc dword [lx_tnext]
        call lx_tslot
        mov eax, 3
        mov ecx, 0x39           ; ABS_MT_TRACKING_ID
        movzx edx, word [lx_ttrk + r14*4]
        call lx_kev
.have:  call lx_tget
        cmp eax, [lx_tx + r14*4]
        je .y
        mov [lx_tx + r14*4], eax
        call lx_tslot
        mov eax, 3
        mov ecx, 0x35           ; ABS_MT_POSITION_X
        mov edx, [lx_tx + r14*4]
        call lx_kev
.y:     call lx_tget
        cmp edx, [lx_ty + r14*4]
        je .dnn
        mov [lx_ty + r14*4], edx
        call lx_tslot
        mov eax, 3
        mov ecx, 0x36           ; ABS_MT_POSITION_Y
        mov edx, [lx_ty + r14*4]
        call lx_kev
.dnn:   inc r12d
        cmp r12d, 5
        jb .dn
        mov edx, r13d           ; the button under the pad
        shr edx, 8
        and edx, 1
        cmp dl, [lx_tbtn]
        je .count
        mov [lx_tbtn], dl
        mov eax, 1
        mov ecx, 0x110          ; BTN_LEFT
        call lx_kev
.count: xor r15d, r15d          ; fingers down now
        xor ecx, ecx
.c:     cmp byte [lx_tid + rcx], 0
        je .cn
        inc r15d
.cn:    inc ecx
        cmp ecx, 5
        jb .c
        movzx r12d, byte [lx_tcnt]
        mov [lx_tcnt], r15b
        xor eax, eax
        test r12d, r12d
        setnz al
        xor edx, edx
        test r15d, r15d
        setnz dl
        cmp eax, edx
        je .tools
        mov eax, 1
        mov ecx, 0x14A          ; BTN_TOUCH
        call lx_kev
.tools: mov r14d, 1             ; BTN_TOOL_FINGER, DOUBLETAP .. QUINTTAP: how many
.tk:    xor eax, eax
        cmp r12d, r14d
        sete al
        xor edx, edx
        cmp r15d, r14d
        sete dl
        cmp eax, edx
        je .tkn
        mov eax, 1
        movzx ecx, word [lx_ttools + r14*2 - 2]
        call lx_kev
.tkn:   inc r14d
        cmp r14d, 5
        jbe .tk
        mov r14d, -1            ; the oldest finger moves the pointer (ABS_X, ABS_Y)
        xor ecx, ecx
.o:     cmp byte [lx_tid + rcx], 0
        je .on
        cmp r14d, -1
        je .take
        mov eax, [lx_ttrk + rcx*4]
        sub eax, [lx_ttrk + r14*4]
        jns .on
.take:  mov r14d, ecx
.on:    inc ecx
        cmp ecx, 5
        jb .o
        cmp r14d, -1
        je .syn
        mov edx, [lx_tx + r14*4]
        cmp edx, [lx_tax]
        je .ay
        mov [lx_tax], edx
        mov eax, 3
        xor ecx, ecx            ; ABS_X
        call lx_kev
.ay:    mov edx, [lx_ty + r14*4]
        cmp edx, [lx_tay]
        je .syn
        mov [lx_tay], edx
        mov eax, 3
        mov ecx, 1              ; ABS_Y
        call lx_kev
.syn:   xor eax, eax
        xor ecx, ecx
        xor edx, edx
        call lx_kev
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        jmp lx_inwake

; lx_tget: finger r12d of the touchpad report at rbx: eax = x, edx = y, ecx = its
; contact number + 1. Changes r8.
lx_tget:
        cmp r12d, 4
        jae .five
        mov ecx, r12d
        shl ecx, 4
        mov rax, [rbx + 8]
        shr rax, cl
        movzx eax, ax
        mov rdx, [rbx + 16]
        shr rdx, cl
        movzx edx, dx
        jmp .id
.five:  mov eax, [rbx + 24]
        mov edx, eax
        shr edx, 16
        movzx eax, ax
.id:    lea ecx, [r12 + r12*2]
        lea ecx, [rcx*2 + 32]
        mov r8, [rbx + 24]
        shr r8, cl
        mov ecx, r8d
        and ecx, 63
        inc ecx
        ret

; lx_tslot: slot r14d is the one the next ABS_MT events are about (ABS_MT_SLOT).
lx_tslot:
        cmp [lx_tcur], r14b
        je .r
        mov [lx_tcur], r14b
        mov eax, 3
        mov ecx, 0x2F
        mov edx, r14d
        jmp lx_kev
.r:     ret

lx_ttools: dw 0x145, 0x14D, 0x14E, 0x14F, 0x148

; lx_kev: queue an input event: ax = type, cx = code, edx = value.
lx_kev: mov byte [lx_inev], 1   ; lx_run: the readers first
        mov r8d, [lx_kev_tail]
        lea r9d, [r8d + 1]
        and r9d, 127
        cmp r9d, [lx_kev_head]
        je .full
        imul r8d, r8d, 24
        lea r10, [lx_kevs + r8]
        mov [r10 + 16], ax
        mov [r10 + 18], cx
        mov [r10 + 20], edx
        mov rax, [lx_now]       ; the time since 1970 (CLOCK_REALTIME), as Linux stamps
        imul rcx, [lx_epoch], 1000      ; input events: frame takes X's event times
        add rax, rcx                    ; from them, and its other times from that clock.
        xor edx, edx                    ; With the time since boot here, GTK saw times
        mov ecx, 1000                   ; from two clocks, and its clicks did nothing
        div rcx
        mov [r10], rax          ; seconds
        imul rdx, rdx, 1000
        mov [r10 + 8], rdx      ; microseconds
        mov [lx_kev_tail], r9d
.full:  ret

; ---- Start ----

lx_start:
        call lx_pat
        push rbx                ; random bytes come from the CPU's own maker (RDRAND)
        mov eax, 1              ; when CPUID says it has one
        cpuid
        pop rbx
        bt ecx, 30
        setc byte [lx_hwrand]
        lea rsi, [lx_rdyes]
        mov edx, lx_rdyes_n
        jc .rd
        lea rsi, [lx_rdno]
        mov edx, lx_rdno_n
.rd:    call print
        cmp qword [files_n], 0  ; the files from the boot disk go after the built-in
        je .nof                 ; ones, before the ones programs make
        mov rdx, PHYS
        add rdx, [files_at]
        lea rcx, [lx_fend]
        mov rax, rdx
        sub rax, rcx
        mov [lx_fend], rax
.fw:    cmp qword [rdx], 0
        je .fl
        add rdx, [rdx]
        jmp .fw
.fl:    mov rax, lx_ram
        sub rax, rdx
        mov [rdx], rax
        mov rdx, PHYS           ; a folder the image has too is taken out, so a
        add rdx, [files_at]     ; listing shows it once; a file the image has too
.fd:    mov rax, lx_ram         ; takes the place of the image's one
        cmp rdx, rax
        je .nof
        cmp byte [rdx + 24], 0
        je .fn                  ; gone already
        push rdx
        lea rdi, [rdx + 24]
        call lx_findr
        pop rdx
        cmp rax, rdx
        je .fn
        test rax, rax
        jz .fn
        cmp dword [rdx + 16], DIR
        je .fdir
        mov byte [rax + 24], 0  ; the image's file loses its name, as rm leaves it
        jmp .fn
.fdir:  mov byte [rdx + 24], 0
.fn:    add rdx, [rdx]
        jmp .fd
.nof:   lea rsi, [lx_tio0]      ; the console starts in line mode, as Linux's does
        lea rdi, [lx_termios]
        mov ecx, 36
        rep movsb
        mov eax, [current]      ; a program that breaks is ended, not the brick
        lea rcx, [lx_caught]
        mov [catchers + rax * 8], rcx
        lea rsi, [mm_buf]       ; the memory UEFI left free, in whole 2 MiB pieces
        mov r9, [mm_size]
        add r9, rsi
.md:    cmp rsi, r9
        jae .mdone
        mov eax, [rsi]
        cmp eax, 7              ; free
        je .free
        cmp eax, 3              ; UEFI's own, free once it has handed over
        je .free
        cmp eax, 4
        jne .mnext
.free:  mov rax, [rsi + 8]
        mov rdx, [rsi + 24]
        shl rdx, 12
        add rdx, rax
        add rax, 0x1FFFFF
        shr rax, 21
        shr rdx, 21
        lea rdi, [lx_free]
.mc:    cmp rax, rdx
        jae .mnext
        cmp rax, 32768
        jae .mnext
        test rax, rax           ; never the first 2 MiB: 0 means "none"
        jz .m0
        bts [rdi], rax
        inc qword [lx_total]
.m0:    inc rax
        jmp .mc
.mnext: add rsi, [mm_dsize]
        jmp .md
.mdone:                         ; the channels' bytes, 32 rings to each 2 MiB piece
%assign ri 0
%rep LX_CHANS / 32
        call lx_chunk
        test rax, rax
        jz .noroom
        mov rcx, PHYS
        add rax, rcx
        mov [lx_rings + ri * 8], rax
%assign ri ri + 1
%endrep
        lea rax, [lx_procs + P_SIZE] ; loops look at slot 0 at least
        mov [lx_pend], rax
        lea rdi, [lx_procs]     ; each program slot has its table of page directories;
        lea rsi, [lx_pds]       ; past its room the table is empty, so an address there
        mov ecx, LX_PROCS       ; reaches nothing, not even in a system call
.pd:    mov [rdi + P_PD], rsi
        add rdi, P_SIZE
        add rsi, 4096
        dec ecx
        jnz .pd
        lea rax, [lx_pf]        ; a page fault in a program's room brings memory
        mov [pf_hook], rax
        lea rax, [lx_preempt]   ; and a program that runs through a tick lets others run
        mov [tick_hook], rax
        call lx_ctfill          ; the system calls, by number
        lea rax, [lx_rampd]     ; lx_ram: a page directory for each GiB, under one
        lea rcx, [image]        ; table of its own
        sub rax, rcx
        add rax, [img_phys]
        or rax, 3
        xor ecx, ecx
.rpd:   mov [lx_rampdpt + rcx * 8], rax
        add rax, 4096
        inc ecx
        cmp ecx, LX_RAM >> 30
        jb .rpd
        lea rax, [lx_rampdpt]
        lea rcx, [image]
        sub rax, rcx
        add rax, [img_phys]
        or rax, 3
        mov [pml4 + (lx_ram >> 39 & 511) * 8], rax
        lea rdi, [lx_dashp]     ; /bin/sh is dash when the boot disk brings it, so
        call lx_findr           ; scripts written for Linux run; else it is bare. Not
        test rax, rax           ; before here: a path not found ends in lx_ram
        jz .sh
        lea rcx, [lx_sh]
        sub rax, rcx
        mov [lx_sh + 8], rax
.sh:    push rbx
        mov eax, 1
        cpuid
        pop rbx
        bt ecx, 26              ; XSAVE: switch AVX on, or glibc and libatomic, which
        jnc .fpu                ; read only the CPU's AVX bit, break on its first use
        mov rax, cr4
        bts rax, 18             ; OSXSAVE
        mov cr4, rax
        mov eax, 3              ; x87, SSE
        bt ecx, 28
        jnc .xcr
        or eax, 4               ; AVX
.xcr:   xor ecx, ecx
        xor edx, edx
        xsetbv
        mov byte [lx_xsave], 1
.fpu:   fninit                  ; the SSE registers a new program starts with
        mov dword [lx_mx], 0x1F80
        ldmxcsr [lx_mx]
        FPSAVE [lx_fpu0]
        push rbx
        mov eax, 0x80000001
        cpuid
        bt edx, 20              ; NX: memory can be marked as holding no code. A
        jnc .nonx               ; program's stack gets it (lx_map), so code an attack
        bts qword [lx_nx], 63   ; writes there faults instead of running
        mov ecx, 0xC0000080     ; EFER.NXE
        rdmsr
        bts eax, 11
        wrmsr
.nonx:  xor eax, eax            ; SMEP: the base never runs code from a program's
        cpuid                   ; memory, so a bug that jumps there faults instead of
        cmp eax, 7              ; running what the program put there with the base's
        jb .nosmep              ; rights
        mov eax, 7
        xor ecx, ecx
        cpuid
        bt ebx, 7
        jnc .nosmep
        mov rax, cr4
        bts rax, 20
        mov cr4, rax
.nosmep: pop rbx
        mov ecx, 0xC0000080     ; EFER: let the syscall instruction work
        rdmsr
        or eax, 1
        wrmsr
        mov ecx, 0xC0000082     ; LSTAR: where a system call lands
        lea rax, [lx_syscall]
        mov rdx, rax
        shr rdx, 32
        wrmsr
        mov ecx, 0xC0000081     ; STAR: our code selector (data is the next one), and
        xor eax, eax            ; the programs' selectors sysret goes back to
        mov edx, CODE_SEL | USER_SEL << 16
        wrmsr
        mov ecx, 0xC0000084     ; FMASK: interrupts and the direction flag off on entry
        mov eax, 0x600
        xor edx, edx
        wrmsr
%ifdef CORES_ON
        mov byte [lx_cores], 1  ; a test build: the second core from the start
%endif
        mov byte [lx_last], 10  ; the cursor starts at the left edge
        mov byte [lx_dlist], 1  ; the disks bricks found say so now, with DRIVE; this
        mov edi, DRIVE          ; ends the list, and lx_dpick then loads the files from
        xor esi, esi            ; one of them before the first program starts
        jmp send
.noroom:
        lea rsi, [lx_noroom]
        mov edx, lx_noroom_len
        jmp print

; lx_go: start the first program, once the files are loaded.
lx_go:
%ifdef DESK
        cmp byte [lx_vwait], 0  ; ciphered files the greeter has yet to open: /etc/rc
        jne .boot               ; waits for them (lx_vwrite)
%endif
        call lx_rcgo
.boot:  lea rsi, [lx_boot]
        mov edx, lx_boot_len
        call lx_spawn
        jmp lx_kick

%ifdef DESK
; lx_tzfix: the greeter's "--tz +HHMM" word in lx_args gets the offset /etc/localtime
; (TZif) gives for the time at boot: the newest change at or before it in the file's
; 32-bit table, which lists every summer-time change up to 2037. No file, or one too
; short for its own counts, leaves +0000 (UTC). Says the offset in the log.
lx_tzfix:
        push rbx
        lea rdi, [lx_tzp]
        call lx_findr
        test rax, rax
        jz .say
        mov ecx, [rax + 16]
        and ecx, 0xF000
        cmp ecx, 0x8000         ; a plain file
        jne .say
        mov rcx, [rax + 8]      ; its length
        mov edx, [rax + 20]
        lea rbx, [rax + rdx]    ; rbx = its bytes
        cmp rcx, 44
        jb .say
        cmp dword [rbx], 'TZif'
        jne .say
        mov r8d, [rbx + 32]     ; how many changes, big-endian
        bswap r8d
        mov r9d, [rbx + 36]     ; how many types of time
        bswap r9d
        test r9d, r9d
        jz .say
        cmp r8d, 600
        ja .say
        cmp r9d, 256
        ja .say
        lea r10, [r8 + r8 * 4]  ; 44 + 5 a change + 6 a type must fit, in the first block
        lea r11, [r9 + r9 * 2]
        lea r10, [r10 + r11 * 2 + 44]
        cmp r10, rcx
        ja .say
        cmp r10, 4096
        ja .say
        mov rdi, [lx_epoch]
        xor edx, edx            ; before the first change: type 0
        mov rcx, r8
.scan:  test rcx, rcx           ; the newest change first
        jz .type
        dec rcx
        mov eax, [rbx + 44 + rcx * 4]
        bswap eax
        movsxd rax, eax
        cmp rax, rdi
        jg .scan
        lea rax, [rbx + r8 * 4]
        movzx edx, byte [rax + 44 + rcx]
.type:  cmp rdx, r9
        jae .say
        lea r10, [r8 + r8 * 4]
        lea r11, [rdx + rdx * 2]
        lea r10, [r10 + r11 * 2]
        mov eax, [rbx + 44 + r10]       ; seconds east of UTC, big-endian
        bswap eax
        lea rdi, [lx_args + lx_boot_tz]
        test eax, eax
        jns .east
        mov byte [rdi], '-'
        neg eax
.east:  xor edx, edx
        mov ecx, 60
        div ecx                 ; minutes
        xor edx, edx
        div ecx                 ; eax hours, edx minutes
        mov r8d, edx
        mov ecx, 10
        xor edx, edx
        div ecx
        add al, '0'
        add dl, '0'
        mov [rdi + 1], al
        mov [rdi + 2], dl
        mov eax, r8d
        xor edx, edx
        div ecx
        add al, '0'
        add dl, '0'
        mov [rdi + 3], al
        mov [rdi + 4], dl
.say:   lea rsi, [lx_tzsay]
        lea rdi, [lx_tzline]
        mov ecx, lx_tzsay_len
        cld
        rep movsb
        mov eax, [lx_args + lx_boot_tz]
        mov [rdi], eax
        mov al, [lx_args + lx_boot_tz + 4]
        mov [rdi + 4], al
        mov byte [rdi + 5], 10
        lea rsi, [lx_tzline]
        mov edx, lx_tzsay_len + 6
        call print
        pop rbx
        ret
%endif

; lx_rcgo: /etc/rc, when the files bring one: /bin/sh runs it beside the first program.
lx_rcgo:
        call lx_nets
        call lx_alread
        lea rdi, [lx_rcp]
        call lx_findr
        test rax, rax
        jz .r
        mov byte [lx_side], 1
        lea rsi, [lx_rcboot]
        mov edx, lx_rcboot_len
        call lx_spawn
        mov byte [lx_side], 0
.r:     ret

; lx_nets: the files are read: tell the wifi brick what /etc/wifi holds, with NETS. It
; gets a copy (at most 4096 bytes), since a file's bytes need not lie in one block.
lx_nets:
        lea rdi, [lx_wifip]
        call lx_findr
        xor esi, esi
        xor edx, edx
        test rax, rax
        jz .send
        mov ecx, [rax + 16]
        and ecx, 0xF000
        cmp ecx, 0x8000         ; a plain file
        jne .send
        mov rcx, [rax + 8]
        mov edx, 4096
        cmp rcx, rdx
        cmova rcx, rdx
        mov edx, [rax + 20]
        lea rsi, [rax + rdx]
        lea rdi, [lx_wifib]
        mov edx, ecx
        cld
        rep movsb
        mov esi, edx
        lea rax, [lx_wifib]
        call phys
        mov rdx, rax
.send:  mov edi, NETS
        movzx ecx, byte [lx_woff]       ; b = 1: switched off, join nothing
        xor r8d, r8d
        jmp send

; lx_inwake: a key, a pointer move or a finger came: the screen is in use. Channel 60 is
; theirs: a program that reads the keys, or polls a file that is no pipe or socket, looks
; again. The threads asleep on a lock, a clock or one pipe (some 70 on a desktop) do not,
; where each finger report woke them all, 100 times a second.
lx_inwake:
        call lx_used
        mov eax, 60
        jmp lx_wakek

; lx_used: someone uses the laptop now. A dimmed or dark screen gets its level back.
; Keeps every register.
lx_used:
        push rax
        mov rax, [lx_now]
        mov [lx_inlast], rax
        cmp byte [lx_dimst], 0
        je .r
        mov byte [lx_dimst], 0
        or byte [lx_dimset], 2  ; the status bar hears of it (lx_lightis)
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        push r10
        push r11
        mov edx, [lx_lsave]
        xor esi, esi
        mov edi, LIGHT
        call send
        xor edx, edx            ; and the laptop's touch row
        call lx_row
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
.r:     pop rax
        ret

; lx_row: tell the laptop's brick that the screen was dimmed (edx = 1) or lit again (0).
lx_row: mov esi, 3
        mov edi, LIGHT
        jmp send

; lx_dimchk: every 5 s. On battery, with no key, pointer move, finger or sound for
; lx_dimms, the backlight goes to a tenth; after lx_darkms it goes dark. 0 means never.
; The two times are 3 and 6 minutes until "dN M" (seconds) is written to /dev/backlight.
lx_dimchk:
        cmp byte [lx_dimset], 0
        jne .go
        mov dword [lx_dimms], 180000
        mov dword [lx_darkms], 360000
        mov byte [lx_dimset], 1
.go:    cmp byte [lx_eppman], 0 ; the CPU's energy setting follows the charger: 192 on
        jne .lit                ; battery, 128 with a charger in or with no battery.
        call lx_eppwant         ; Scrolling in gaze drew 0.7 W less at 192, at 60 pictures
                                ; a second both ways (0.0.344 on the Dell).
.ep:    mov eax, [lx_epp]
        test eax, eax
        jnz .ep2
        mov eax, 129            ; what every core has from its start
.ep2:   cmp eax, ecx
        je .lit
        mov [lx_epp], ecx
        lea eax, [rcx - 1]
        call lx_eppset
.lit:   cmp dword [lx_lfull], 0
        je .r                   ; no brick drives a backlight
        test byte [lx_bflag], 2
        jnz .r                  ; a charger is in
        mov rax, [lx_now]
        sub rax, [lx_inlast]
        mov ecx, [lx_darkms]
        test ecx, ecx
        jz .dim
        cmp rax, rcx
        jae .dark
.dim:   mov ecx, [lx_dimms]
        test ecx, ecx
        jz .r
        cmp rax, rcx
        jb .r
        cmp byte [lx_dimst], 0
        jne .r
        mov eax, [lx_lnow]
        mov [lx_lsave], eax
        mov byte [lx_dimst], 1
        mov edx, 1
        call lx_row
        mov eax, [lx_lfull]
        xor edx, edx
        mov ecx, 10
        div ecx
        cmp eax, [lx_lsave]
        jae .r                  ; it is that low already
        or byte [lx_dimset], 2
        mov edx, eax
        jmp .set
.dark:  cmp byte [lx_dimst], 2
        je .r
        cmp byte [lx_dimst], 0
        jne .d2
        mov eax, [lx_lnow]
        mov [lx_lsave], eax
        mov edx, 1
        call lx_row
.d2:    mov byte [lx_dimst], 2
        xor edx, edx
.set:   xor esi, esi
        mov edi, LIGHT
        jmp send
.r:     ret

; lx_lightis: the screen chip's brick said the backlight's level and its full level.
lx_lightis:
        cmp dword [rdi + 4], 1
        jne linux.ret           ; this brick's own question
        mov rax, [rdi + 8]
        mov [lx_lnow], eax
        mov rax, [rdi + 16]
        mov [lx_lfull], eax
        btr dword [lx_dimset], 1
        jnc .r
        lea rax, [lx_procs]     ; dimmed or lit again by itself: tile-strip reads its
.p:     mov ecx, [rax + P_STATE]        ; segments again at SIGURG, as after a brightness
        dec ecx                 ; key, so it shows the level the screen has. One that does
        cmp ecx, 1              ; not wait for the signal ignores it
        ja .n                   ; neither RUN nor SLEEP
        mov rcx, "tile-str"
        cmp [rax + P_NAME], rcx
        jne .n
        mov edi, [rax + P_PID]
        mov esi, 23             ; SIGURG
        jmp lx_kill
.n:     add rax, P_SIZE
        cmp rax, [lx_pend]
        jb .p
.r:     ret

; lx_clockis: the timer brick read the clock chip: a = seconds since 1970, now. Only the
; first one counts, so a timer brick that starts again does not move the clock.
lx_clockis:
        cmp qword [lx_epoch], 0
        jne linux.ret
        mov rax, [lx_now]
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov rcx, [rdi + 8]
        sub rcx, rax
        mov [lx_epoch], rcx
        ret

; lx_spawn: start a program from the console. rsi = its words and settings as
; lx_args keeps them (dd words, dd settings, the strings), edx = their length.
lx_spawn:
        push rbx
        lea rdi, [lx_args]
        mov ecx, edx
        rep movsb
        mov [lx_args_end], rdi
%ifdef DESK
        lea rax, [lx_boot + lx_boot_len]
        cmp rsi, rax
        jne .notz
        call lx_tzfix           ; the greeter: its clock is the local one
.notz:
%endif
        call lx_newproc
        test rax, rax
        jz .r
        mov rbx, rax
        mov eax, FT_TTY         ; fds 0, 1 and 2: the console
        call lx_fnew
        test rax, rax
        jz .r
        mov dword [rax + F_REFS], 3
        mov [rbx + P_FD], rax
        mov [rbx + P_FD + 8], rax
        mov [rbx + P_FD + 16], rax
%ifdef DESK
        mov eax, FT_NULL        ; on the desktop fd 0 reads nothing, as under a login
        call lx_fnew            ; screen, so a program started from a key knows it
        test rax, rax           ; has no terminal (launch opens its own glass then)
        jz .r
        mov [rbx + P_FD], rax
        mov rax, [rbx + P_FD + 8]
        dec dword [rax + F_REFS]
%endif
        mov [lx_cur], rbx
        mov rdi, rbx
        call lx_use
        lea rdi, [lx_args + 8]
        call lx_find
        test rax, rax
        jz .fail
        push rax
        mov rdi, rax
        call lx_check
        pop rsi
        test rax, rax
        jnz .fail
        call lx_load
        test rax, rax
        jz .fail
        mov rdi, [rbx + P_KTOP] ; on its kernel stack, a frame for lx_enter that
        sub rdi, 56             ; "returns" to lx_ustart, with its start in r15, its
        mov [rdi], rax          ; stack in r14, and nothing of ours in the rest
        mov [rdi + 8], rdx
        xor eax, eax
        mov [rdi + 16], rax
        mov [rdi + 24], rax
        mov [rdi + 32], rax
        mov [rdi + 40], rax
        lea rax, [lx_ustart]
        mov [rdi + 48], rax
        mov [rbx + P_RSP], rdi
        lea rsi, [lx_fpu0]
        lea rdi, [rbx + P_FX]
        mov ecx, FX_SIZE / 8
        rep movsq
        cmp byte [lx_side], 0   ; /etc/rc is not the desk's first program, and
        je .first               ; it ends with no message
        or dword [rbx + P_FLAGS], 16
        jmp .nd
.first:
%ifdef DESK
        or dword [rbx + P_FLAGS], 8
        mov rax, [lx_now]
        mov [lx_bootat], rax
%endif
.nd:
        mov dword [rbx + P_STATE], RUN
.r:     mov qword [lx_cur], 0
        pop rbx
        ret
.fail:  lea rsi, [lx_nostart]
        mov edx, lx_nostart_len
        call print
        mov rdi, rbx
        mov esi, 127 << 8
        call lx_end
        jmp .r

; ---- Running programs ----

; RESUME: run each program that can run, once, until it waits or yields. Two things
; keep the pointer moving while a browser works with twenty threads: who reads the
; keyboard and pointer runs first when a key or a move came, and a round stops when a
; program ran through a whole tick, so what waits in the queue (a move, a timer) is
; seen every 10 ms. The next round goes on where this one stopped.
;
; What waits in the queue goes first: a program that a tick cut off asks for its RESUME
; before the timer brick has sent that tick's TICK. The TICK then came a whole turn late,
; and beside a busy program the clock stood still for 10 ms of every 20, and sleepers
; woke 10 ms late. Three times at most: the IRQ may wait behind this RESUME, its TICK
; behind the next, and no flood of messages may keep the programs out.
lx_run: cmp byte [lx_rback], 3
        jae .now
        mov eax, [q_head]
        cmp eax, [q_tail]
        je .now
        inc byte [lx_rback]     ; to the queue's end; lx_rpend stays
        mov edi, RESUME
        xor esi, esi
        jmp send
.now:   mov byte [lx_rback], 0
        push rbx
        mov byte [lx_rpend], 0
        call lx_fresh
        cmp dword [wk_naway], 0
        je .here
        call lx_wkpoll          ; a thread the second core gave back runs here again
.here:  cmp byte [lx_shold], 0  ; a save writes again the pieces that changed under it:
        je .may                 ; no program runs until the disk has the files as they
        call lx_wkhome          ; are at one moment (lx_fnext), on no core
        pop rbx
        ret
.may:
%ifdef DESK
        cmp byte [lx_again], 0
        je .p0
        mov byte [lx_again], 0
        lea rsi, [lx_boot]      ; the greeter ended (Esc, power off): a new one
        mov edx, lx_boot_len
        call lx_spawn
.p0:
%endif
        cmp byte [lx_inev], 0   ; a key or a move came: its readers first
        je .p1
        mov byte [lx_inev], 0
        lea rbx, [lx_procs]
.i:     cmp dword [rbx + P_STATE], RUN
        jne .in
        mov eax, [rbx + P_FLAGS]
        and eax, 64 | 32 | LX_AWAY
        cmp eax, 64
        jne .in
        mov rdi, rbx
        call lx_enter
.in:    add rbx, P_SIZE
        cmp rbx, [lx_pend]
        jb .i
.p1:    mov byte [lx_cut], 0
        lea rbx, [lx_procs]     ; where the last round stopped, else the first
        add rbx, [lx_rnext]
        mov qword [lx_rnext], 0
        cmp rbx, [lx_pend]
        jb .p
        lea rbx, [lx_procs]
.p:     cmp dword [rbx + P_STATE], RUN
        jne .n
        mov eax, [rbx + P_FLAGS]
        test al, 32 | LX_AWAY   ; stopped (SIGSTOP): not until SIGCONT. Or it runs
        jnz .n                  ; on the second core
        test eax, LX_CUT        ; the tick cut it off in its own code: the second
        jz .e                   ; core takes it if another program wants this one
        call lx_wkgive
        test eax, eax
        jnz .n
.e:     mov rdi, rbx
        call lx_enter
.n:     add rbx, P_SIZE
        cmp rbx, [lx_pend]
        jae .end
        cmp byte [lx_cut], 0
        je .p
        lea rax, [lx_procs]     ; a tick ran out: the queue first, then the rest
        sub rbx, rax
        mov [lx_rnext], rbx
.end:   pop rbx
lx_kick:                        ; if a program can run, run them again after the queue;
                                ; if none can, the timer may wait for the next thing due
        cmp byte [lx_rpend], 0
        jne .r
%ifdef DESK
        cmp byte [lx_again], 0
        jne .go
%endif
        cmp dword [wk_naway], 0
        je .f0
        call lx_wkpoll          ; the threads the other cores gave back can run here
.f0:    lea rax, [lx_procs]
        mov rcx, [lx_pend]
.f:     cmp dword [rax + P_STATE], RUN
        jne .fn
        test byte [rax + P_FLAGS], 32 | LX_AWAY ; a stopped one cannot, and one on the
        jz .go                                  ; second core needs nothing here
.fn:    add rax, P_SIZE
        cmp rax, rcx
        jb .f
        cmp dword [wk_naway], 0 ; this core has nothing left to run: a thread on
        je lx_tneed             ; another one comes home, where it also finds its
        call lx_wkone           ; system calls, and that core sleeps
        cmp byte [wk_stay], 0
        je .go
        mov eax, 10             ; all that are away work long on small cores, where they
        jmp tick_own            ; stay: the tick looks every 10 ms for one that came back
.r:     ret
.go:    mov byte [lx_rpend], 1
        mov eax, 10             ; a program runs: the timer ticks every 10 ms
        call tick_own
        call lx_tdue            ; and sooner when a sleeper is due before that: its 8 ms
        cmp eax, 10             ; nap took 10 while another program ran, so a browser
        jae .g1                 ; that draws on such a nap made 100 pictures a second,
        call tick_want          ; not 120
.g1:
        mov edi, RESUME
        xor esi, esi
        jmp send

; lx_wake: every waiting program gets to look again at what it waits for.
lx_wake:
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
.w:     cmp dword [rax + P_STATE], SLEEP
        jne .n
        mov dword [rax + P_STATE], RUN
.n:     add rax, P_SIZE
        cmp rax, rcx
        jb .w
        jmp lx_kick

; lx_wakek: channel eax changed. Only the programs that may wait on it look again: those
; whose mask has its bit, and those that wait for any change. With some 100 threads asleep
; on a desktop, waking them all for each byte through a pipe made a round trip 7 times slower.
lx_wakek:
        and eax, 63
        lea rcx, [lx_procs]
        mov rdx, [lx_pend]
.w:     cmp dword [rcx + P_STATE], SLEEP
        jne .n
        mov r11, [rcx + P_WMASK]
        test r11, r11
        jz .y
        bt r11, rax
        jnc .n
.y:     mov dword [rcx + P_STATE], RUN
.n:     add rcx, P_SIZE
        cmp rcx, rdx
        jb .w
        jmp lx_kick

; lx_sleepch: wait until channel eax changes (lx_wakek), a signal comes, or any lx_wake.
lx_sleepch:
        and eax, 63
        xor edx, edx
        bts rdx, rax
        mov [lx_wmask], rdx
        jmp lx_sleep

; lx_use: rdi = a program. Its page directory becomes the first GiB.
lx_use: mov rax, [rdi + P_PD]
        lea rcx, [image]
        sub rax, rcx
        add rax, [img_phys]
        or rax, 7               ; 4: the program may use it
        mov [pml4], rax
        mov rax, cr3
        mov cr3, rax
        ret

; lx_enter: rdi = a program. Run it until it waits, yields or ends. A forked
; program "returns" 0 from here, as fork must.
lx_enter:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov [lx_host_rsp], rsp
        mov [lx_cur], rdi
        and dword [rdi + P_FLAGS], ~LX_CUT
        call lx_use
        mov rdi, [lx_cur]
        FPLOAD [rdi + P_FX]
        mov rax, [rdi + P_FS]   ; its FS base, only when it differs from the last one
        cmp rax, [lx_fsnow]
        je .fs
        call lx_setfs
.fs:    mov rsp, [rdi + P_RSP]
        xor eax, eax
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; lx_stkclean: zero what the kernel stacks have no use for: a whole one whose slot is
; free, and the part below where its program waits. Return addresses left there would
; look to swap_gap as if a program still slept in an old linux brick. Changes rax rcx rdx
; rsi rdi r8.
lx_stkclean:
        lea rdx, [lx_tstacks + KST]     ; the top of each
        mov r8d, LX_PROCS
.s:     mov rcx, rdx                    ; nobody's: all of it goes
        lea rsi, [lx_procs]
.p:     cmp dword [rsi + P_STATE], 0
        je .n
        cmp [rsi + P_KTOP], rdx
        jne .n
        mov rcx, [rsi + P_RSP]          ; its program's: up to where it waits
        cmp rsi, [lx_cur]
        jne .got
        mov rcx, rsp                    ; or where we are now
        jmp .got
.n:     add rsi, P_SIZE
        mov rax, [lx_pend]
        cmp rsi, rax
        jb .p
.got:   lea rdi, [rdx - KST]
        sub rcx, rdi
        jbe .next
        cmp rcx, KST                    ; it waits on another stack: leave this one be
        ja .next
        shr ecx, 3
        xor eax, eax
        cld
        rep stosq
.next:  add rdx, KST
        dec r8d
        jnz .s
        ret

; lx_leave: from inside a system call, park the program and go back to lx_run.
lx_leave:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov rcx, [lx_cur]
        mov [rcx + P_RSP], rsp
        FPSAVE [rcx + P_FX]
lx_host:                        ; back to lx_run, for good if the program has ended
        mov rsp, [lx_host_rsp]
        mov qword [lx_cur], 0
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

lx_yield equ lx_leave           ; it stays runnable: lx_run comes back to it

; lx_preempt: the base's tick hook, on the interrupt stack with interrupts off. A
; program the tick broke into waits its turn, as if it had called sched_yield, so a
; thread that spins on a lock lets the thread holding it run. What the base saved
; (136 bytes: our way back, nine registers, the line, and the CPU's frame) moves to
; the top of the thread's kernel stack, which is empty while it runs its own code.
lx_preempt:
        mov rdi, [lx_cur]
        test rdi, rdi
        jz .r
        mov rax, [rdi + P_PD]   ; the tick goes to the program that owns the memory
        call lx_pdowner
        call tick_gone          ; a tick of CPU time is 10 ms: an interrupt that ends a
        add rax, [lx_tlast]     ; shorter wait (SOON) counts none, or top showed 103%
        xor esi, esi            ; esi = 1: count this one
        mov rdx, rax
        sub rdx, [lx_utl]
        js .t1                  ; the clock's two halves were out of step: start anew
        cmp rdx, 10
        jb .t0
        inc esi
.t1:    mov [lx_utl], rax
.t0:    test byte [rsp + 104], 3        ; the CPU's frame: broke into ring 3, a program?
        jz .sys
        add [rcx + P_UT], rsi
        or dword [rdi + P_FLAGS], LX_CUT
        inc dword [rdi + P_CUTS]
        mov rdi, [rdi + P_KTOP]
        sub rdi, 136
        lea rsi, [rsp]
        mov rdx, rdi
        mov ecx, 136 / 8
        cld
        rep movsq
        mov rsp, rdx
        mov byte [lx_cut], 1    ; lx_run stops its round here
        call lx_yield
.r:     ret
.sys:   add [rcx + P_ST], rsi
        ret

; ---- A second core ---------------------------------------------------------------
; All of this brick runs on one core: every system call, every fault, every message.
; The other cores (the quiet brick lends them, one at a time: CORE) run only a
; program's own code. One takes a thread the tick cut off in its own code while another
; program wants this core, and runs it until anything at all happens there: a system
; call (the core has the syscall instruction off, so it is a fault), a real fault, or
; the interrupt this core sends to call the thread home. It then saves the thread as
; the tick would have, with the instruction to run again, and sleeps. The thread goes
; on here, and a system call is made here, where all the brick's state is. So nothing
; in the brick is shared between cores but each core's word WK_THR, which only this
; core sets and only that core clears.
; A thread comes home before anything here may change what it stands on: a call of
; its own program that is not on the safe list (lx_wklist), an end (lx_end), a stop
; (lx_halt), freed memory (lx_wipe), a save of the files; and one comes home when this
; core has nothing left to run. A core's memory writes go through PHYS, as the wall
; may have this brick's pages read-only while another brick runs.
; Off until a 1 is written to /dev/cores. No core starts before a thread is cut, and
; one more is asked for only when a thread is cut with all that joined busy.
; A linux brick swapped in leaves those cores in the old code, which stays.
LX_AWAY  equ 128                ; P_FLAGS: it runs on another core now
LX_CUT   equ 256                ; P_FLAGS: the tick parked it in its own code
WK_VEC   equ 0xF0               ; the interrupt that calls a thread home
WK_MAX   equ 15                 ; the cores that may join the first
WK_SZ    equ 16384              ; what each core has here (wk_area): its page table,
WK_THR   equ 4096               ; then, dq: the thread it runs, 0 for none: set here,
                                ; cleared there, alone on its line, which its MONITOR watches
WK_APICB equ 4096 + 64          ; dq: its local APIC: 1 by MSR, else its registers
WK_APIC  equ WK_APICB + 8       ; dd: and that APIC's number, for the interrupt
WK_HINT  equ WK_APICB + 12      ; dd: what its MWAIT is told
WK_LIVE  equ WK_APICB + 16      ; db: 0 not there yet, 1 it takes threads, 3 it broke
WK_KIND  equ WK_APICB + 17      ; db: its sort (lx_kind), 0 where all cores are one sort
WK_EPP   equ WK_APICB + 20      ; dd: the energy setting it last took (lx_epp), 0 for none
WK_SINCE equ WK_APICB + 32      ; dq: when its thread went there (lx_now's ms)
WK_LONG  equ 200                ; ms on a core with no system call: a small core suits it
WK_CUTS  equ 20                 ; and as many ticks at 10 ms, for one that runs here
WK_CR3   equ WK_APICB + 24      ; dq: its page tables
WK_AWAY  equ 4096 + 128         ; dq: the thread that runs there, as the first core knows it
WK_GDTR  equ 4096 + 192         ; its own segment table with a task segment
WK_GDT   equ 4096 + 256
WK_TSS   equ 4096 + 320
WK_STK   equ 8192               ; and in the upper half its stack, for the moments between threads

; lx_wkgive: rbx = a thread the tick cut. eax = 1 if another core took it. Alone, the
; thread stays: this core is as good. With all the cores that joined busy, one more is
; asked for (lx_wkmore), and the thread stays this time. Changes rax rcx rdx rsi rdi r8-r11.
lx_wkgive:
        cmp byte [lx_cores], 0
        je .no
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
.o:     cmp rax, rbx
        je .on
        cmp dword [rax + P_STATE], RUN
        jne .on
        test byte [rax + P_FLAGS], 32 | LX_AWAY
        jz .some
.on:    add rax, P_SIZE
        cmp rax, rcx
        jb .o
        cmp byte [wk_kind0], 0  ; alone here. This core is as good as another big one,
        je .no                  ; but with 2 in /dev/cores one that has only worked for
        cmp byte [lx_cores], 2  ; long goes to a small one all the same, if one is free
        jne .no
        cmp dword [rbx + P_CUTS], WK_CUTS
        jb .no
        mov r9d, 1
        mov r8d, 1              ; r8: 1 = a core of the sort wanted or none
        jmp .scan
.no:    xor eax, eax
        ret
.some:  xor r9d, r9d            ; r9: the sort of core that suits it. 0: the first core's
        cmp byte [lx_cores], 2  ; sort (the laptop's big ones). 1, only with 2 in
        jne .pick               ; /dev/cores: the other sort, for one that has only
        cmp byte [wk_kind0], 0  ; worked for WK_CUTS ticks
        je .pick
        cmp dword [rbx + P_CUTS], WK_CUTS
        setae r9b
.pick:  xor r8d, r8d
.scan:  xor r10d, r10d          ; r10: a free core of the sort not wanted
        lea rax, [wk_area]
        mov ecx, [wk_n]
        test ecx, ecx
        jz .more
.w:     cmp byte [rax + WK_LIVE], 1
        jne .wn
        mov rdx, [rax + WK_AWAY]
        test rdx, rdx
        jz .free
        cmp qword [rax + WK_THR], 0
        jne .wn
        and dword [rdx + P_FLAGS], ~LX_AWAY     ; it gave its thread back: free
        mov qword [rax + WK_AWAY], 0
        dec dword [wk_naway]
.free:  mov dl, [rax + WK_KIND]
        cmp dl, [wk_kind0]
        setne dl
        cmp dl, r9b
        je .give
        test r10, r10
        jnz .wn
        mov r10, rax
.wn:    add rax, WK_SZ
        dec ecx
        jnz .w
        test r10, r10
        jz .more
        test r8d, r8d
        jnz .only
        push r10                ; the other sort takes it now, and a core of the sort
        mov r11d, 1             ; wanted is asked for, if that sort has more
        call lx_wkmore
        pop rax
        jmp .give
.more:  xor r11d, r11d
        test r8d, r8d
        jz .m1
.only:  mov r11d, 1
.m1:    call lx_wkmore
        jmp .no
.give:  mov dl, [rax + WK_KIND]
        cmp dl, [wk_kind0]
        je .g1
        inc dword [wk_runo]
.g1:    and dword [rbx + P_FLAGS], ~LX_CUT
        or dword [rbx + P_FLAGS], LX_AWAY
        mov [rax + WK_AWAY], rbx
        mov rdx, [lx_now]
        mov [rax + WK_SINCE], rdx
        inc dword [wk_naway]
        inc qword [wk_runs]
        mov [rax + WK_THR], rbx ; the line that core watches: this wakes it
        mov eax, 1
        ret

; lx_wklive: eax = the cores that joined and take threads. Changes rcx rdx.
lx_wklive:
        xor eax, eax
        lea rdx, [wk_area]
        mov ecx, [wk_n]
        test ecx, ecx
        jz .r
.w:     cmp byte [rdx + WK_LIVE], 1
        jne .n
        inc eax
.n:     add rdx, WK_SZ
        dec ecx
        jnz .w
.r:     ret

; lx_wkpoll: the threads the other cores gave back are here again. Changes rax.
lx_wkpoll:
        push rcx
        push rdx
        lea rax, [wk_area]
        mov ecx, [wk_n]
        test ecx, ecx
        jz .r
.w:     mov rdx, [rax + WK_AWAY]
        test rdx, rdx
        jz .n
        cmp qword [rax + WK_THR], 0
        je .b
        call lx_wkmove
        cmp qword [rax + WK_AWAY], 0 ; lx_wkmove brought it home and counted it
        je .n
        cmp qword [rax + WK_THR], 0
        jne .n
.b:     and dword [rdx + P_FLAGS], ~LX_AWAY
        mov qword [rax + WK_AWAY], 0
        dec dword [wk_naway]
.n:     add rax, WK_SZ
        dec ecx
        jnz .w
.r:     pop rdx
        pop rcx
        ret

; lx_wkhome: every thread on another core comes home, now. lx_wkone: one of them, when
; this core has nothing to run. lx_wkpd: those of the running program, before a call
; that may change its memory. They change nothing.
lx_wkhome:
        cmp dword [wk_naway], 0
        je .r
        push rdi
        push rcx
        lea rdi, [wk_area]
        mov ecx, [wk_n]
.w:     cmp qword [rdi + WK_AWAY], 0
        je .n
        call lx_wkh1
.n:     add rdi, WK_SZ
        dec ecx
        jnz .w
        pop rcx
        pop rdi
.r:     ret
lx_wkone:
        mov byte [wk_stay], 0
        cmp dword [wk_naway], 0
        je .r
        push rdi
        push rcx
        push rax
        push rdx
        lea rdi, [wk_area]
        mov ecx, [wk_n]
.w:     mov rax, [rdi + WK_AWAY]
        test rax, rax
        jz .n
        cmp byte [wk_kind0], 0
        je .h
        cmp byte [lx_cores], 2
        jne .h
        mov dl, [rdi + WK_KIND]
        cmp dl, [wk_kind0]
        je .h
        cmp dword [rax + P_CUTS], WK_CUTS       ; on a small core, and it has only
        jae .n                                  ; worked for long: it stays there
.h:     call lx_wkh1
        jmp .x
.n:     add rdi, WK_SZ
        dec ecx
        jnz .w
        mov byte [wk_stay], 1
.x:     pop rdx
        pop rax
        pop rcx
        pop rdi
.r:     ret

; lx_wkmove: rax = a core with a thread, rdx = that thread. One that has only worked
; for WK_LONG ms on a core of the first core's sort (2 in /dev/cores) comes home when a core of the other
; sort is free, and the next tick that cuts it sends it there. With none free, one is
; asked for. Changes nothing.
lx_wkmove:
        cmp byte [wk_kind0], 0
        je .r
        cmp byte [lx_cores], 2
        jne .r
        push rcx
        mov cl, [rax + WK_KIND]
        cmp cl, [wk_kind0]
        jne .r1
        mov rcx, [lx_now]
        sub rcx, [rax + WK_SINCE]
        cmp rcx, WK_LONG
        jb .r1
        push rsi
        push rdi
        lea rsi, [wk_area]
        mov ecx, [wk_n]
.f:     cmp byte [rsi + WK_LIVE], 1
        jne .fn
        cmp qword [rsi + WK_AWAY], 0
        jne .fn
        mov dil, [rsi + WK_KIND]
        cmp dil, [wk_kind0]
        jne .home
.fn:    add rsi, WK_SZ
        dec ecx
        jnz .f
        push rax
        push rdx
        push r8
        push r9
        push r10
        push r11
        mov r9d, 1
        mov r11d, 1
        call lx_wkmore
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdx
        pop rax
        jmp .r2
.home:  mov dword [rdx + P_CUTS], WK_CUTS       ; so the next cut sends it there
        mov rdi, rax
        call lx_wkh1
.r2:    pop rdi
        pop rsi
.r1:    pop rcx
.r:     ret
lx_wkpd:
        push rax
        push rdi
        push rcx
        push rdx
        mov rdx, [lx_cur]
        mov rdx, [rdx + P_PD]
        lea rdi, [wk_area]
        mov ecx, [wk_n]
        test ecx, ecx
        jz .r
.w:     mov rax, [rdi + WK_AWAY]
        test rax, rax
        jz .n
        cmp rdx, [rax + P_PD]
        jne .n
        call lx_wkh1
.n:     add rdi, WK_SZ
        dec ecx
        jnz .w
.r:     pop rdx
        pop rcx
        pop rdi
        pop rax
        ret

; lx_wkh1: rdi = a core with a thread: an interrupt there, and a wait of some
; microseconds until that core has saved it. Changes nothing.
lx_wkh1:
        push rax
        push rcx
        push rdx
        cmp qword [rdi + WK_THR], 0
        je .back
        mov rdx, [apic_at]
        cmp rdx, 1
        je .x2
        mov eax, [rdi + WK_APIC]
        shl eax, 24
        mov [rdx + 0x310], eax
        mov dword [rdx + 0x300], 0x4000 | WK_VEC
        jmp .wait
.x2:    mov ecx, 0x830
        mov eax, 0x4000 | WK_VEC
        mov edx, [rdi + WK_APIC]
        wrmsr
.wait:  mov ecx, 100000000      ; some seconds: it answers in microseconds, or broke
.w:     cmp qword [rdi + WK_THR], 0
        je .back
        pause
        dec ecx
        jnz .w
        mov byte [rdi + WK_LIVE], 3     ; no more threads go there; this one goes on
        push rsi                        ; from where the tick cut it
        push rdi
        push r8
        push r9
        push r10
        push r11
        lea rsi, [wk_deadm]
        mov edx, wk_deadm_len
        call print
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
.back:  mov rax, [rdi + WK_AWAY]
        and dword [rax + P_FLAGS], ~LX_AWAY
        mov qword [rdi + WK_AWAY], 0
        dec dword [wk_naway]
        pop rdx
        pop rcx
        pop rax
        ret

; lx_wkmore: r9d = the sort of core wanted (0 the first core's, 1 the other), r11d = 1
; for that sort or none. Ask the quiet brick for one more core, one at a time. A core
; that does not come within a second is asked for once more; then that sort has no
; more, and the next ask is for the other sort. With no more of either, no more are
; asked for. Changes rax rcx rdx rsi rdi r8-r11.
lx_wkmore:
        cmp byte [wk_ex], 0
        je .on
        mov rax, [lx_now]       ; "no more come" is forgotten after 10 s: the cores
        sub rax, [wk_ext]       ; may only have been starting still (the quiet brick
        cmp rax, 10000          ; lends none until then)
        jb .on
        mov al, 2
        cmp byte [wk_kind0], 0
        je .rs
        xor eax, eax
.rs:    mov [wk_ex], al
        mov byte [wk_done], 0
        mov rax, [lx_now]
        mov [wk_ext], rax
.on:    cmp byte [wk_done], 0
        jne .r
        mov eax, [wk_asking]
        test eax, eax
        jz .new
        dec eax
        shl rax, 14             ; WK_SZ
        lea rdi, [wk_area]
        add rdi, rax            ; the one asked for
        cmp byte [rdi + WK_LIVE], 0
        je .wait
        mov dword [wk_asking], 0        ; it is here: the next cut may ask for another
.r:     ret
.wait:  mov rax, [lx_now]
        sub rax, [wk_askt]
        cmp rax, 1000
        jb .r
        inc byte [wk_try]
        cmp byte [wk_try], 2
        jb .ask
        movzx ecx, byte [wk_askk]
        mov al, 1
        shl al, cl
        or [wk_ex], al          ; that sort has no more
        mov rax, [lx_now]
        mov [wk_ext], rax
        dec dword [wk_n]
        mov dword [wk_asking], 0
        cmp byte [wk_ex], 3
        jne .r
.full:  mov byte [wk_done], 1
        ret
.new:   mov eax, [wk_n]
        cmp eax, WK_MAX
        jae .full
        test eax, eax
        jnz .k
        call lx_kind            ; the first ask: what sort is this core?
        mov [wk_kind0], al
        test al, al
        jnz .k
        or byte [wk_ex], 2      ; all of one sort: there is no other to ask for
        mov rax, [lx_now]
        mov [wk_ext], rax
.k:     cmp byte [wk_kind0], 0
        jne .k1
        xor r9d, r9d
.k1:    mov ecx, r9d
        mov al, 1
        shl al, cl
        test [wk_ex], al
        jz .k2
        test r11d, r11d
        jnz .r
        xor r9d, 1
        mov ecx, r9d
        mov al, 1
        shl al, cl
        test [wk_ex], al
        jnz .full
.k2:    mov [wk_askk], r9b
        mov eax, [wk_n]
        inc dword [wk_n]
        lea ecx, [rax + 1]
        mov [wk_asking], ecx
        mov byte [wk_try], 0
        shl rax, 14
        lea rdi, [wk_area]
        add rdi, rax
        call lx_wkinit
.ask:   mov rax, [lx_now]
        mov [wk_askt], rax
        mov rcx, [rdi + WK_CR3]
        lea r8, [rdi + WK_SZ]
        add r8, [wk_delta]
        xor esi, esi            ; 0: a core of this core's sort
        cmp byte [wk_askk], 0
        je .go
        movzx esi, byte [wk_kind0]
        xor esi, 0x60           ; the other sort, by its name (0x20 small, 0x40 big)
.go:    mov edi, CORE
        lea rdx, [wk_go]
        jmp send

; lx_kind: eax = the sort of core this runs on (CPUID 0x1A: 0x40 big, 0x20 small), 0
; where all cores are one sort. Changes rcx rdx.
lx_kind:
        push rbx
%ifdef KINDFAKE                 ; a test machine: its cores 0 and 1 big, the rest small
        mov eax, 1
        cpuid
        shr ebx, 24
        mov eax, 0x40
        cmp ebx, 2
        jb .r
        mov eax, 0x20
%else
        xor eax, eax
        cpuid
        cmp eax, 0x1A
        jb .one
        mov eax, 7
        xor ecx, ecx
        cpuid
        bt edx, 15              ; two sorts of core in this chip
        jnc .one
        mov eax, 0x1A
        xor ecx, ecx
        cpuid
        shr eax, 24
%endif
.r:     pop rbx
        ret
.one:   xor eax, eax
        pop rbx
        ret

; lx_wkinit: rdi = a core's place in wk_area. Its page tables (the first GiB as it
; lies, for its 16-bit start, and all the base maps high), its own segment table with
; a task segment (cores cannot share one), and the interrupt table they all use:
; every interrupt and fault there lands in wk_trap, on that core's own stack.
; Changes rax rcx rdx rsi.
lx_wkinit:
        push rbx
        push r12
        mov r12, rdi
        lea rbx, [image]
        mov rax, PHYS
        add rax, [img_phys]
        sub rax, rbx
        mov [wk_delta], rax
        mov qword [wk_low], 0x83
        lea rax, [wk_low]
        sub rax, rbx
        add rax, [img_phys]
        or rax, 3
        mov [r12], rax
        lea rsi, [pml4 + 256 * 8]
        lea rdi, [r12 + 256 * 8]
        mov ecx, 256
        cld
        rep movsq
        mov rax, r12
        sub rax, rbx
        add rax, [img_phys]
        mov [r12 + WK_CR3], rax
        mov dword [r12 + WK_EPP], 0
        lea rsi, [gdt]
        lea rdi, [r12 + WK_GDT]
        mov ecx, 7
        rep movsq
        lea rax, [r12 + WK_TSS]
        add rax, [wk_delta]
        mov word [r12 + WK_GDT + 0x18], 103
        mov [r12 + WK_GDT + 0x1A], ax
        shr rax, 16
        mov [r12 + WK_GDT + 0x1C], al
        mov byte [r12 + WK_GDT + 0x1D], 0x89
        mov byte [r12 + WK_GDT + 0x1E], 0
        mov rdx, r12            ; (ah needs a register of the first eight)
        mov [rdx + WK_GDT + 0x1F], ah
        shr rax, 16
        mov [r12 + WK_GDT + 0x20], eax
        mov dword [r12 + WK_GDT + 0x24], 0
        mov word [r12 + WK_GDTR], 55
        lea rax, [r12 + WK_GDT]
        add rax, [wk_delta]
        mov [r12 + WK_GDTR + 2], rax
        lea rax, [r12 + WK_SZ]
        add rax, [wk_delta]
        mov [r12 + WK_TSS + 36], rax    ; IST1
        mov word [r12 + WK_TSS + 102], 104
        lea rdi, [wk_idt]
        xor ecx, ecx
.g:     mov eax, ecx
        cmp eax, 32
        jbe .s
        mov eax, 32
.s:     shl eax, 4
        lea rdx, [wk_stubs]
        add rax, rdx
        mov [rdi], ax
        mov word [rdi + 2], CODE_SEL
        mov word [rdi + 4], 0x8E01      ; an interrupt gate, on stack 1
        shr rax, 16
        mov [rdi + 6], ax
        shr rax, 16
        mov [rdi + 8], eax
        mov dword [rdi + 12], 0
        add rdi, 16
        inc ecx
        cmp ecx, 256
        jb .g
        mov word [wk_idtr], 4095
        lea rax, [wk_idt]
        mov [wk_idtr + 2], rax
        cmp byte [lx_xsave], 0
        je .nx
        xor ecx, ecx
        xgetbv
        mov [wk_xcr0], eax
.nx:    mov rdi, r12
        pop r12
        pop rbx
        ret

; wk_go: a core that joins starts here, from quiet's 16-bit code: 64-bit, our page
; tables, its own stack, interrupts off, and they stay off in all it runs of this
; brick. r14 = its place in wk_area, as PHYS shows it, in all of its code here.
wk_go:  lea r14, [rsp - WK_SZ]
        cmp byte [lx_xsave], 0
        je .nx
        xor ecx, ecx
        mov eax, [wk_xcr0]
        xor edx, edx
        xsetbv
.nx:    lgdt [r14 + WK_GDTR]
        mov eax, 0x10
        mov ds, eax
        mov es, eax
        mov ss, eax
        xor eax, eax
        mov fs, eax
        mov gs, eax
        push CODE_SEL
        lea rax, [.cs]
        push rax
        retfq
.cs:    mov eax, 0x18
        ltr ax
        lidt [wk_idtr]
        mov ecx, 0xC0000080     ; no system calls on this core: the instruction is a
        rdmsr                   ; fault, which brings the thread home to make the call
        and eax, ~1
        wrmsr
        fninit
        ldmxcsr [lx_mx]
        call lx_pat
        mov ecx, 0x1B           ; its local APIC on, for the interrupt that calls home
        rdmsr
        bt eax, 10
        jc .x2
        and eax, ~0xFFF
        shl rdx, 32
        or rax, rdx
        mov rdx, PHYS
        add rax, rdx
        mov dword [rax + 0x80], 0
        mov dword [rax + 0xF0], 0x1FF
        mov ecx, [rax + 0x20]
        shr ecx, 24
        jmp .id
.x2:    mov ecx, 0x808
        xor eax, eax
        xor edx, edx
        wrmsr
        mov ecx, 0x80F
        mov eax, 0x1FF
        wrmsr
        mov ecx, 0x802
        rdmsr
        mov ecx, eax
        mov eax, 1
.id:    mov [r14 + WK_APICB], rax       ; 1: by MSR, else where its registers are
        mov [r14 + WK_APIC], ecx
        mov eax, 1
        cpuid
        bt ecx, 3               ; it sleeps in MWAIT, which a write to its line ends
        jnc wk_dead
        mov eax, 5
        cpuid
        shr edx, 4              ; as mw_setup: this core's own deepest C-state
        xor ecx, ecx
        xor esi, esi
.c:     mov eax, edx
        and eax, 15
        jz .n
        dec eax
        mov esi, ecx
        shl esi, 4
        or esi, eax
.n:     shr edx, 4
        inc ecx
        cmp ecx, 7
        jb .c
        mov [r14 + WK_HINT], esi
        call lx_kind
        mov [r14 + WK_KIND], al
        mov byte [r14 + WK_LIVE], 1
wk_idle:
        lea rsp, [r14 + WK_SZ]
.s:     lea rax, [r14 + WK_THR]
        sub rax, [wk_delta]     ; the line where the first core writes it
        xor ecx, ecx
        xor edx, edx
        monitor
        mov rdi, [r14 + WK_THR]
        test rdi, rdi
        jnz .run
        mov eax, [r14 + WK_HINT]
        xor ecx, ecx
        mwait
        jmp .s
.run:   mov eax, [lx_epp]       ; the energy setting changed since this core last looked
        cmp eax, [r14 + WK_EPP]
        je .same
        mov [r14 + WK_EPP], eax
        dec eax
        call lx_eppset          ; keeps rdi and r14
.same:  mov rax, [rdi + P_PD]   ; as lx_use, in this core's own table
        lea rcx, [image]
        sub rax, rcx
        add rax, [img_phys]
        or rax, 7
        mov [r14], rax
        mov rax, [r14 + WK_CR3]
        mov cr3, rax
        mov ecx, 0xC0000100     ; its FS base
        mov eax, [rdi + P_FS]
        mov edx, [rdi + P_FS + 4]
        wrmsr
        FPLOAD [rdi + P_FX]
        mov rsp, [rdi + P_RSP]  ; what lx_preempt left (or wk_trap, the same): six
        pop r15                 ; registers, two ways back, nine registers, the line,
        pop r14                 ; an error code, the CPU's frame. Reads only.
        pop r13
        pop r12
        pop rbp
        pop rbx
        add rsp, 16
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rax
        add rsp, 16
        iretq

; lx_eppset: al = the energy setting (0 speed first, 255 saving first) for the core this
; runs on. A core that picks no speed by itself (QEMU's) is left alone. Keeps rdi, r14.
lx_eppset:
        push rbx
        mov r8d, eax
        mov eax, 6
        cpuid
        bt eax, 7               ; the CPU picks its own speed (HWP)
        jnc .r
        mov ecx, 0x774
        rdmsr
        and eax, 0x00FFFFFF
        shl r8d, 24
        or eax, r8d
        wrmsr
.r:     pop rbx
        ret

; wk_dead: r14 = a core that cannot go on (no MWAIT, or a fault in this code): it
; halts, and lx_wkh1 finds out.
wk_dead:
        mov byte [r14 + WK_LIVE], 3
.h:     hlt
        jmp .h

; wk_trap: anything happened on another core while a thread ran: the number, an
; error code and the CPU's frame are on that core's stack, from its top, which says
; whose it is. Save the thread on its own kernel stack as lx_preempt does, so lx_enter
; runs it on, and with the same instruction to run again: here it is a system call, or
; the fault with all that this brick does about one. After a breakpoint (3) the CPU
; points past it: back by its one byte.
wk_trap:
        test byte [rsp + 24], 3
        jnz .u
        lea r14, [rsp + 56 - WK_SZ]
        jmp wk_dead
.u:     push rax
        push rdi
        lea rax, [rsp + 72 - WK_SZ]
        mov rdi, [rax + WK_THR]
        mov rdi, [rdi + P_KTOP]
        add rdi, [wk_delta]
        mov [rdi - 192], r15
        mov [rdi - 184], r14
        mov [rdi - 176], r13
        mov [rdi - 168], r12
        mov [rdi - 160], rbp
        mov [rdi - 152], rbx
        lea rax, [lx_wkr1]
        mov [rdi - 144], rax
        lea rax, [lx_wkret]
        mov [rdi - 136], rax
        mov [rdi - 128], r11
        mov [rdi - 120], r10
        mov [rdi - 112], r9
        mov [rdi - 104], r8
        mov rax, [rsp]
        mov [rdi - 96], rax
        mov [rdi - 88], rsi
        mov [rdi - 80], rdx
        mov [rdi - 72], rcx
        mov rax, [rsp + 8]
        mov [rdi - 64], rax
        mov rax, [rsp + 16]
        mov [rdi - 56], rax
        mov rcx, [rsp + 32]
        cmp eax, 3
        jne .ip
        dec rcx
.ip:    mov [rdi - 40], rcx
        mov rax, [rsp + 24]
        mov [rdi - 48], rax
        mov rax, [rsp + 40]
        mov [rdi - 32], rax
        mov rax, [rsp + 48]
        mov [rdi - 24], rax
        mov rax, [rsp + 56]
        mov [rdi - 16], rax
        mov rax, [rsp + 64]
        mov [rdi - 8], rax
        lea r14, [rsp + 72 - WK_SZ]
        mov rbx, [r14 + WK_THR]
        mov r12, rbx
        add r12, [wk_delta]
        FPSAVE [r12 + P_FX]
        mov rax, [rbx + P_KTOP]
        sub rax, 192
        mov [r12 + P_RSP], rax
        cmp qword [rsp + 16], 32
        jb .ne
        mov rax, [r14 + WK_APICB]       ; an interrupt: tell the APIC it is dealt with
        cmp rax, 1
        je .xe
        mov dword [rax + 0xB0], 0
        jmp .ne
.xe:    mov ecx, 0x80B
        xor eax, eax
        xor edx, edx
        wrmsr
.ne:    mov qword [r14 + WK_THR], 0     ; it is home
        jmp wk_idle

lx_wkr1: ret                    ; how lx_enter runs on what wk_trap saved: back
lx_wkret:                       ; twice, then the registers and the CPU's frame
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rax
        add rsp, 16
        iretq

        align 16
wk_stubs:                       ; one for each fault, and one for all interrupts
%assign wkv 0
%rep 33
%if wkv = 8 || (wkv >= 10 && wkv <= 14) || wkv = 17 || wkv = 21 || wkv = 29 || wkv = 30
%else
        push 0
%endif
        push wkv
        jmp wk_trap
        align 16
%assign wkv wkv + 1
%endrep

wk_deadm: db "linux: the second core does not answer; programs run on the first", 10
wk_deadm_len equ $ - wk_deadm
lx_wklist:                      ; calls that change no memory map and end no thread
        dw 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 15, 17, 18, 19, 20, 23, 24, 35, 39
        dw 44, 45, 46, 47, 72, 96, 186, 201, 202, 228, 230, 232, 233, 257, 262, 270
        dw 271, 281, 318, 0xFFFF

; lx_pat: on this core a page marked "write through" (bit 3 alone) gathers writes and
; sends them to memory in whole lines, past the cache ("write combining"). No page
; here used that mark before. A program fills a chip object's memory so: fast, and the
; chip, which reads memory itself, sees it. Changes rax rcx rdx.
lx_pat: mov ecx, 0x277
        rdmsr
        mov ah, 1
        wrmsr
        ret

lx_sleep:                       ; wait until something happens
        xor eax, eax
lx_nap: mov rcx, [lx_cur]       ; rax = the latest time to wake (ms), 0 for no limit
        mov [rcx + P_WAKE], rax
        mov rdx, [lx_wmask]     ; what may wake it before then (lx_wakek)
        mov [rcx + P_WMASK], rdx
        mov qword [lx_wmask], 0
        mov dword [rcx + P_STATE], SLEEP
        jmp lx_leave

; A CPU fault while a program ran. One in its own code that its handler catches becomes
; a signal, as on Linux: SIGSEGV for a bad address, SIGFPE for a division by zero,
; SIGILL for an unknown instruction. Go makes a nil pointer a panic so, which fmt
; recovers from. Else the program ends and the console says so.
lx_caught:
        test byte [rsp + 24], 3 ; cs: the program's own code?
        jnz .prog
        cmp qword [lx_msrfix], 0        ; lx_ppower asked for a counter this CPU does
        je .end                 ; not have: go on where it said (.end needs eax as it is)
        mov rax, [lx_msrfix]
        mov qword [lx_msrfix], 0
        mov [rsp + 16], rax
        add rsp, 16
        iretq
.prog:
        cmp byte [lx_over], 0   ; out of memory: it ends
        jne .end
        mov eax, [rsp]          ; the fault
        mov ecx, 11             ; SIGSEGV for 13 and 14
        cmp eax, 14
        je .sig
        cmp eax, 13
        je .sig
        mov ecx, 8              ; SIGFPE for 0
        test eax, eax
        jz .sig
        mov ecx, 4              ; SIGILL for 6
        cmp eax, 6
        jne .end
.sig:   mov rax, cr2            ; before a page of the frame faults anew
        mov [lx_fcr2], rax
        mov rax, rsp            ; off the interrupt stack, which the next fault (a page
        mov rsp, [lx_cur]       ; of the stack the frame goes on) starts again, onto
        mov rsp, [rsp + P_KTOP] ; this thread's own, free while it ran in ring 3
        push qword [rax + 48]   ; the fault's frame: ss, rsp, flags, cs, rip, error, fault
        push qword [rax + 40]
        push qword [rax + 32]
        push qword [rax + 24]
        push qword [rax + 16]
        push qword [rax + 8]
        push qword [rax]
        push qword [rax + 40]   ; then a system call's, as lx_sigone reads it
        push qword [rax + 16]
        push r11
        push rdi
        push rsi
        push rdx
        push r8
        push r9
        push r10
        lea r8d, [rcx - 1]      ; r8 = the signal - 1
        mov rcx, [lx_cur]
        bt qword [rcx + P_SIGM], r8     ; blocked, or no handler: it ends, as on Linux
        jc .back
        imul r9, r8, 24
        lea r9, [rcx + P_SIGH + r9]
        cmp qword [r9], 1
        jbe .back
        mov r10, [fault_rax]
        call lx_sigone
        mov rsi, [rsp + 64]     ; the frame: what lx_sigone could not know
        mov rax, [fault_rcx]
        mov [rsi + SF_SC + 112], rax    ; rcx
        mov rax, [rsp + 104]
        mov [rsi + SF_SC + 136], rax    ; flags
        mov rax, [rsp + 80]
        mov [rsi + SF_SC + 152], rax    ; error code
        mov rax, [rsp + 72]
        mov [rsi + SF_SC + 160], rax    ; trap number
        mov edx, eax
        mov rax, [rsp + 88]     ; si_addr: where it was, for 0 and 6
        mov ecx, 1              ; FPE_INTDIV
        test edx, edx
        jz .info
        mov ecx, 2              ; ILL_ILLOPN
        cmp edx, 6
        je .info
        xor eax, eax
        mov ecx, 0x80           ; SI_KERNEL, for 13
        cmp edx, 13
        je .info
        mov rax, [lx_fcr2]      ; 14: what it touched
        mov [rsi + SF_SC + 176], rax
        mov ecx, [rsp + 80]
        and ecx, 1
        inc ecx                 ; SEGV_MAPERR, or SEGV_ACCERR when the page was there
.info:  mov [rsi + SF_INFO + 8], ecx
        mov [rsi + SF_INFO + 16], rax
        mov rax, [rsp + 56]     ; into the handler, on the frame
        mov [rsp + 88], rax
        mov rax, [rsp + 64]
        mov [rsp + 112], rax
        and qword [rsp + 104], ~0x500   ; no DF, no TF
        pop r10
        pop r9
        pop r8
        pop rdx
        pop rsi
        pop rdi
        pop r11
        add rsp, 32             ; to the rip of the fault's frame
        mov rcx, [fault_rcx]
        xor eax, eax
        iretq
.back:  add rsp, 72             ; to the copy of the fault's frame
.end:   mov rbx, [lx_cur]
        test rbx, rbx
        jz fault_unplug         ; the brick itself broke
        mov esi, [rsp]
        mov r13, [rsp + 16]     ; where it was
        mov r14, cr2            ; and what a page fault touched
        mov r15d, [rsp + 8]     ; and the CPU's code for it: 1 the page was there, 2 a write
        lea rsp, [lx_kstack_top]
        push rsi
        lea rdi, [lx_ftxt]      ; " broke: CPU fault 14 at 0x... ip 0x...", as Linux
        lea rsi, [lx_broke]     ; logs a segfault
        call lx_cat
        mov eax, [rsp]
        call lx_dec
        cmp dword [rsp], 14
        jne .ip
        lea rsi, [lx_fat]
        call lx_cat
        mov rax, r14
        mov ecx, 12
        call lx_hex
.ip:    lea rsi, [lx_fip]
        call lx_cat
        mov rax, r13
        mov ecx, 12
        call lx_hex
        lea rsi, [lx_fcode]
        call lx_cat
        mov eax, r15d
        call lx_dec
        mov byte [rdi], 0
        mov rdi, rbx
        lea rsi, [lx_ftxt]
        mov edx, -1
        mov r12d, 11            ; as if killed by SIGSEGV
        movzx eax, byte [lx_over]
        test eax, eax
        je .say
        mov byte [lx_over], 0   ; it wanted more than its share of memory, or there was
        lea rsi, [lx_greedy]    ; none left: ended as Linux ends a program when memory
        cmp eax, 1              ; runs out
        je .kill
        lea rsi, [lx_nomem]
.kill:  mov edx, -1
        mov r12d, 9             ; SIGKILL
.say:   call lx_note
        pop rsi
        mov rdi, rbx
        mov esi, r12d
        call lx_endgrp
        sti
        jmp lx_host

; lx_full: ecx = a table that is full: 0 the slots for programs and threads (clone and
; fork get EAGAIN), 1 the open files in all (ENFILE), 2 one program's fds (EMFILE), 3
; the pipes and sockets, 4 the pieces of shared memory, 5 the chip's objects. Say so once a boot for each, in the name of the program that
; asked. Keeps every register.
lx_full:
        push rax
        mov al, 1
        shl al, cl
        test [lx_fulled], al
        jnz .r
        cmp qword [lx_cur], 0   ; the first program, at start: nobody asked
        je .r
        or [lx_fulled], al
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        push r10
        push r11
        lea rdx, [lx_fulln]
        mov edx, [rdx + rcx * 4]
        lea rsi, [lx_fullts]
        mov rsi, [rsi + rcx * 8]
        mov rdi, [lx_cur]
        call lx_note
        pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
.r:     pop rax
        ret
lx_fullts: dq lx_fullt, lx_fullf, lx_fulld, lx_fullc, lx_fullm, lx_fullg
lx_fulln:  dd LX_PROCS, LX_FILES, LX_FDS, LX_BIGC, LX_MEMS, LX_GOBJ

; lx_note: say "linux: NAME TEXT N" (rdi = the program, rsi = the text, 0-ended,
; edx = N, or -1 for none).
lx_note:
        push rbx
        push r12
        mov ebx, edx
        mov r12, rsi
        lea rsi, [rdi + P_NAME]
        push rsi
        lea rdi, [lx_line]
        lea rsi, [lx_pre]
        call lx_cat
        pop rsi
        call lx_cat
        mov rsi, r12
        call lx_cat
        mov eax, ebx
        test eax, eax
        js .nl
        call lx_dec
.nl:    mov byte [rdi], 10
        inc rdi
        lea rsi, [lx_line]
        mov rdx, rdi
        sub rdx, rsi
        pop r12
        pop rbx
        jmp print

lx_cat: lodsb                   ; copy the 0-ended rsi to rdi, without the 0
        test al, al
        jz .r
        stosb
        jmp lx_cat
.r:     ret

lx_dec: push rbx                ; write eax in decimal at rdi
        mov ebx, 10
        xor ecx, ecx
.d:     xor edx, edx
        div ebx
        add dl, '0'
        push rdx
        inc ecx
        test eax, eax
        jnz .d
.o:     pop rax
        stosb
        dec ecx
        jnz .o
        pop rbx
        ret

; ---- System calls ----

; The syscall instruction lands here: rax = the call, rdi rsi rdx r10 r8 r9 = its
; arguments, rcx = where to go back, r11 = the program's flags. Interrupts are off
; (FMASK); the call runs on this thread's own kernel stack, out of the program's reach.
lx_syscall:
        mov [lx_ursp], rsp
        mov rsp, [lx_cur]
        mov rsp, [rsp + P_KTOP]
        push qword [lx_ursp]    ; the program's stack pointer
        push rcx
        push r11
        push rdi
        push rsi
        push rdx
        push r8
        push r9
        push r10
        mov rcx, [lx_cur]       ; it asks for something: not one that only works (lx_wkgive)
        mov dword [rcx + P_CUTS], 0
        mov [rcx + P_SYS], eax  ; for /proc/calls: where a sleeping program sleeps
        mov [rcx + P_SYSA], edi
        cmp eax, 9              ; mmap and mprotect keep the note of the last file map
        je .lm                  ; (lx_lmhit); any other call may change a file or the
        cmp eax, 10             ; memory, so it ends the note
        je .lm
        mov qword [lx_lm], 0
.lm:    cmp dword [wk_naway], 0 ; a thread of this program runs on another core:
        jne .wk                 ; it comes home before a call that may change its memory
.wk0:   cmp dword [lx_secn], 0  ; a program has seccomp filters: they see the call first
        jne .sec
.go:
        cmp rax, LX_NSYS
        jae .nosys
        movzx ecx, byte [lx_cmask + rax]
        test ecx, ecx
        jnz .ptrs
.call:  mov r11, [lx_ctab + rax * 8]
        test r11, r11
        jz .nosys
        call r11
        jmp .back
.ptrs:  test cl, 1              ; each argument that is an address must be in the
        jz .p1                  ; program's room, or the call writes or reads ours
        UPTR rdi, .efault
.p1:    test cl, 2
        jz .p2
        UPTR rsi, .efault
.p2:    test cl, 4
        jz .p3
        UPTR rdx, .efault
.p3:    test cl, 8
        jz .p4
        UPTR r10, .efault
.p4:    test cl, 16
        jz .p5
        UPTR r8, .efault
.p5:    test cl, 32
        jz .call
        UPTR r9, .efault
        jmp .call
.efault: mov rax, -14           ; EFAULT
        jmp .back
.nosys: mov rax, -38            ; ENOSYS: not here
.back:  cmp rax, -11            ; EAGAIN: what the fd in rdi has is new again to
        je .again               ; epoll's EPOLLET
.chk:   mov rcx, [lx_cur]       ; a signal waits: its handler may run first
        cmp qword [rcx + P_SIGP], 0
        jne .sig
.ret:   pop r10
        pop r9
        pop r8
        pop rdx
        pop rsi
        pop rdi
        pop r11                 ; the program's flags, with no rights to ports
        and r11d, ~0x3000
        pop rcx                 ; where it goes on
        pop rsp                 ; its own stack
        o64 sysret              ; back to ring 3
.sig:   call lx_sigdo
        jmp .ret
.wk:    cmp rax, LX_NSYS
        jae .wk0
        cmp byte [lx_wksafe + rax], 0
        jne .wk0
        call lx_wkpd
        jmp .wk0
.again: push rax
        mov edi, [rsp + 48]     ; rdi as the call got it
        call lx_fd
        test rax, rax
        jz .ag
        sub rax, lx_ofiles
        shr eax, 7
        mov word [lx_fseen + rax * 2], 0
.ag:    pop rax
        jmp .chk
.sec:   mov rcx, [lx_cur]       ; rdi is the call's first argument still
        mov rcx, [rcx + P_SECF]
        test rcx, rcx
        jz .go
        mov rdi, rcx
        call lx_secchk
        jc .back
        mov r10, [rsp]          ; the call's arguments, as it got them
        mov r9, [rsp + 8]
        mov r8, [rsp + 16]
        mov rdx, [rsp + 24]
        mov rsi, [rsp + 32]
        mov rdi, [rsp + 40]
        jmp .go

; lx_sigdo: on the way back from a system call, a signal waits for this thread. If
; it does not block it, a frame on the program's stack keeps where the call returns
; and every register, in Linux's layout, and the call returns into the handler:
; rdi = the signal, rsi = its siginfo, rdx = its ucontext, the restorer as its
; return address. rax = what the program gets. Changes rcx rdx rsi rdi r8 to r11.
lx_sigdo:
        mov r10, rax            ; r10 = what the call returned
        mov rcx, [lx_cur]
        mov rdx, [rcx + P_SIGM]
        not rdx
        and rdx, [rcx + P_SIGP]
        jz lx_sigone.r          ; blocked: it waits
        bsf r8, rdx             ; r8 = the signal - 1
        btr [rcx + P_SIGP], r8
        imul r9, r8, 24
        lea r9, [rcx + P_SIGH + r9]     ; r9 = its handler

; lx_sigone: the same for one signal: r8 = it - 1, r9 = its handler's slot, rcx = the
; thread, r10 = the program's rax. lx_caught comes in here for a CPU fault.
lx_sigone:
        mov rdx, [r9]
        cmp rdx, 1
        jbe .r                  ; set back to SIG_DFL or SIG_IGN since: dropped
        cmp rdx, [lx_utop]
        jae .bad                ; sysret to it would fault in ring 0
        mov rsi, [rsp + 72]     ; the program's stack
        bt dword [r9 + 8], 27   ; SA_ONSTACK: on the thread's own stack for handlers,
        jnc .stk                ; when it has one and is not on it already
        mov rdx, [rcx + P_SSZ]
        test rdx, rdx
        jz .stk
        lea rax, [rsi - 1]
        sub rax, [rcx + P_SS]
        cmp rax, rdx
        jb .stk
        mov rsi, [rcx + P_SS]
        lea rsi, [rsi + rdx + 128]      ; its top, with no red zone to keep
.stk:   mov rdx, LX_VIRT + 4096 ; the stack pointer is the program's word: outside its
        cmp rsi, rdx            ; room, the sums below would wrap around
        jb .bad
        cmp rsi, [lx_utop]
        ja .bad
        sub rsi, 128 + 512      ; past the red zone, and room for the SSE registers
        and rsi, -64
        mov r11, rsi            ; r11 = where they go
        sub rsi, SF_SIZE
        and rsi, -16
        sub rsi, 8              ; rsi = the frame: the handler starts as if called
        mov rdx, LX_VIRT
        cmp rsi, rdx
        jb .bad
        lea rdx, [r11 + 512]
        cmp rdx, [lx_utop]
        ja .bad
        push rcx
        mov rdi, rsi
        xor eax, eax
        mov ecx, SF_SIZE / 8
        cld
        rep stosq
        pop rcx
        fxsave64 [r11]
        mov rdx, [r9 + 16]
        mov [rsi], rdx          ; the restorer, which calls rt_sigreturn
        mov rdx, [rcx + P_SS]   ; uc_stack: the handlers' stack
        mov [rsi + SF_UC + 16], rdx
        mov rdx, [rcx + P_SSZ]
        mov [rsi + SF_UC + 32], rdx
        test rdx, rdx
        jnz .ss
        mov byte [rsi + SF_UC + 24], 2  ; SS_DISABLE: none
.ss:
        mov rdx, [rsp + 24]
        mov [rsi + SF_SC], rdx          ; r8
        mov rdx, [rsp + 16]
        mov [rsi + SF_SC + 8], rdx      ; r9
        mov rdx, [rsp + 8]
        mov [rsi + SF_SC + 16], rdx     ; r10
        mov rdx, [rsp + 56]
        mov [rsi + SF_SC + 24], rdx     ; r11
        mov [rsi + SF_SC + 136], rdx    ; eflags
        mov [rsi + SF_SC + 32], r12
        mov [rsi + SF_SC + 40], r13
        mov [rsi + SF_SC + 48], r14
        mov [rsi + SF_SC + 56], r15
        mov rdx, [rsp + 48]
        mov [rsi + SF_SC + 64], rdx     ; rdi
        mov rdx, [rsp + 40]
        mov [rsi + SF_SC + 72], rdx     ; rsi
        mov [rsi + SF_SC + 80], rbp
        mov [rsi + SF_SC + 88], rbx
        mov rdx, [rsp + 32]
        mov [rsi + SF_SC + 96], rdx     ; rdx
        mov [rsi + SF_SC + 104], r10    ; rax
        mov rdx, [rsp + 64]
        mov [rsi + SF_SC + 112], rdx    ; rcx, as syscall left it
        mov [rsi + SF_SC + 128], rdx    ; rip
        mov rdx, [rsp + 72]
        mov [rsi + SF_SC + 120], rdx    ; rsp
        mov rdx, 0x002B000000000033     ; cs, gs, fs, ss
        mov [rsi + SF_SC + 144], rdx
        mov rdx, [rcx + P_SIGM]
        call lx_sigold
        mov [rsi + SF_SC + 168], rdx    ; oldmask
        mov [rsi + SF_MASK], rdx
        mov [rsi + SF_SC + 184], r11    ; fpstate
        lea edx, [r8 + 1]
        mov [rsi + SF_INFO], edx        ; si_signo; si_code 0 is SI_USER
        mov [rsp + 48], rdx             ; the handler's rdi
        lea rdx, [rsi + SF_INFO]
        mov [rsp + 40], rdx             ; rsi
        lea rdx, [rsi + SF_UC]
        mov [rsp + 32], rdx             ; rdx
        mov rdx, [r9]
        mov [rsp + 64], rdx             ; where sysret goes
        mov [rsp + 72], rsi             ; on the frame
        and qword [rsp + 56], ~0x500    ; no DF, no TF
        mov rdx, [r9 + 8]               ; its flags
        bt edx, 30                      ; SA_NODEFER
        jc .nd
        bts [rcx + P_SIGM], r8          ; else it is blocked while its handler runs
.nd:    bt edx, 31                      ; SA_RESETHAND: back to SIG_DFL
        jnc .go
        mov qword [r9], 0
.go:    xor eax, eax
        ret
.r:     mov rax, r10            ; no handler ran: rt_sigsuspend's mask goes back too
        mov rdx, [rcx + P_SIGM]
        call lx_sigold
        mov [rcx + P_SIGM], rdx
        ret
.bad:   mov esi, 11             ; no room for a frame: as if killed by SIGSEGV
        jmp lx_die

; lx_sigold: rcx = a thread, rdx = its mask. In rt_sigsuspend, rdx becomes the mask
; from before it, and the thread leaves rt_sigsuspend.
lx_sigold:
        bt qword [rcx + P_SIGO], 8
        jnc .r
        mov rdx, [rcx + P_SIGO]
        btr rdx, 8
        mov qword [rcx + P_SIGO], 0
.r:     ret

; sigaltstack(new, old): the stack this thread's handlers run on when they ask for it
; (SA_ONSTACK). Go gives each thread one and checks that its signals arrive there.
lx_sigstack:
        mov rcx, [lx_cur]
        mov r8, [rsp + 72]      ; the program's stack pointer
        mov r9, [rcx + P_SS]
        mov r10, [rcx + P_SSZ]
        xor r11d, r11d          ; SS_ONSTACK (1) while it runs on it
        lea rax, [r8 - 1]
        sub rax, r9
        cmp rax, r10
        setb r11b
        test rsi, rsi
        jz .new
        mov [rsi], r9
        mov eax, 2              ; SS_DISABLE when there is none
        test r10, r10
        cmovnz eax, r11d
        mov [rsi + 8], rax
        mov [rsi + 16], r10
.new:   test rdi, rdi
        jz lx_zero
        mov rax, -1             ; EPERM: not while on it
        test r11d, r11d
        jnz .r
        test dword [rdi + 8], 2 ; SS_DISABLE
        jnz .off
        mov rdx, [rdi + 16]
        mov rax, -12            ; ENOMEM: smaller than MINSIGSTKSZ
        cmp rdx, 2048
        jb .r
        mov rax, [rdi]
        mov [rcx + P_SS], rax
        mov [rcx + P_SSZ], rdx
        xor eax, eax
        ret
.off:   mov qword [rcx + P_SSZ], 0
        xor eax, eax
.r:     ret

; rt_sigsuspend(set, size): wait with set as the mask until a signal comes that it
; does not block. Its handler runs, then the old mask comes back and the call ends
; with EINTR. A thread that pauses others for a garbage collector waits so.
lx_sigsusp:
        mov rcx, [lx_cur]
        mov rax, [rdi]
.m:     btr rax, 8
        btr rax, 18
        mov rdx, [rcx + P_SIGM]
        bts rdx, 8
        mov [rcx + P_SIGO], rdx
        mov [rcx + P_SIGM], rax
.w:     call lx_sigready
        jnz .i
        call lx_sleep
        jmp .w
.i:     mov rax, -4             ; EINTR
        ret

; pause: wait for a signal, as rt_sigsuspend with the mask the program has. Without
; it a program that waits so would spin.
lx_pause:
        mov rcx, [lx_cur]
        mov rax, [rcx + P_SIGM]
        jmp lx_sigsusp.m

; rt_sigreturn: the restorer calls it as a handler returns, its stack on the
; ucontext lx_sigdo wrote. Every register comes back from there, as the handler may
; have changed them; a frame that points outside the program ends it instead.
lx_sigret:
        mov rsi, [rsp + 72]     ; the ucontext
        mov rdx, LX_VIRT
        cmp rsi, rdx
        jb .bad
        cmp rsi, [lx_utop]
        jae .bad
        lea rdx, [rsi + SF_SIZE]
        cmp rdx, [lx_utop]
        ja .bad
        mov rcx, [lx_cur]
        mov rdx, [rsi + SF_MASK - SF_UC]
        btr rdx, 8              ; SIGKILL and SIGSTOP are never blocked
        btr rdx, 18
        mov [rcx + P_SIGM], rdx
        add rsi, SF_SC - SF_UC  ; the registers
        mov rdx, [rsi + 128]    ; where it goes on
        cmp rdx, [lx_utop]
        jae .bad
        mov [rsp + 64], rdx
        mov rdx, [rsi + 184]    ; the SSE registers
        test rdx, rdx
        jz .nofp
        test dl, 15
        jnz .bad
        mov rcx, LX_VIRT
        cmp rdx, rcx
        jb .bad
        cmp rdx, [lx_utop]
        jae .bad
        lea rcx, [rdx + 512]
        cmp rcx, [lx_utop]
        ja .bad
        test dword [rdx + 24], 0xFFFF0000       ; MXCSR bits fxrstor faults on
        jnz .bad
        fxrstor64 [rdx]
.nofp:  mov rdx, [rsi + 136]
        and edx, 0x40CD5        ; the flags a program may set
        or edx, 0x202
        mov [rsp + 56], rdx
        mov rdx, [rsi + 120]
        mov [rsp + 72], rdx     ; its stack
        mov rdx, [rsi]
        mov [rsp + 24], rdx     ; r8
        mov rdx, [rsi + 8]
        mov [rsp + 16], rdx     ; r9
        mov rdx, [rsi + 16]
        mov [rsp + 8], rdx      ; r10
        mov r12, [rsi + 32]
        mov r13, [rsi + 40]
        mov r14, [rsi + 48]
        mov r15, [rsi + 56]
        mov rdx, [rsi + 64]
        mov [rsp + 48], rdx     ; rdi
        mov rdx, [rsi + 72]
        mov [rsp + 40], rdx     ; rsi
        mov rbp, [rsi + 80]
        mov rbx, [rsi + 88]
        mov rdx, [rsi + 96]
        mov [rsp + 32], rdx     ; rdx
        mov rax, [rsi + 104]
        ret
.bad:   mov esi, 11
        jmp lx_die

; lx_sigready: ZF clear when a signal waits that this thread does not block. A call
; that waits then ends with EINTR, and its handler runs on the way out. Changes rcx.
lx_sigready:
        push rax
        mov rax, [lx_cur]
        mov rcx, [rax + P_SIGM]
        not rcx
        and rcx, [rax + P_SIGP]
        pop rax
        ret

; lx_ustart: a program's first step, from lx_enter or execve: into ring 3 at its start
; (r15) on its stack (r14), with no register holding anything of ours.
lx_ustart:
        mov rax, LX_TOP         ; a start outside its room would fault in sysret,
        cmp r15, rax            ; in ring 0
        jae .bad
        mov rcx, r15
        mov rsp, r14
        xor eax, eax
        xor ebx, ebx
        xor edx, edx            ; Linux starts a program with rdx = 0
        xor esi, esi
        xor edi, edi
        xor ebp, ebp
        xor r8d, r8d
        xor r9d, r9d
        xor r10d, r10d
        xor r12d, r12d
        xor r13d, r13d
        xor r14d, r14d
        xor r15d, r15d
        mov r11d, 0x202         ; and interrupts on
        o64 sysret
.bad:   mov esi, 11             ; as if killed by SIGSEGV
        jmp lx_die

%macro LXCALL 2
        dd %1
        dq %2
%endmacro
; LXSYS number, handler, which arguments are addresses: 1 rdi, 2 rsi, 4 rdx, 8 r10,
; 16 r8, 32 r9. Addresses inside what they point to are checked where they are read.
%macro LXSYS 2-3 0
        dd %1 | (%3 << 16)
        dq %2
%endmacro
LX_NSYS equ 440                 ; calls 0 to 439
lx_calls:                       ; the Linux system calls answered here
        LXSYS 0, lx_read, 2
        LXSYS 1, lx_write, 2
        LXSYS 2, lx_open, 1
        LXSYS 3, lx_close
        LXSYS 4, lx_stat, 3
        LXSYS 5, lx_fstat, 2
        LXSYS 6, lx_stat, 3       ; lstat: there are no links
        LXSYS 7, lx_poll, 1
        LXSYS 8, lx_lseek
        LXSYS 9, lx_mmap
        LXSYS 10, lx_mprot     ; mprotect
        LXSYS 11, lx_munmap
        LXSYS 12, lx_zero      ; brk: none, so musl's malloc takes mmap
        LXSYS 13, lx_sigaction, 6
        LXSYS 14, lx_sigmask, 6
        LXSYS 15, lx_sigret
        LXSYS 16, lx_ioctl
        LXSYS 17, lx_pread, 2
        LXSYS 18, lx_pwrite, 2
        LXSYS 19, lx_readv, 2
        LXSYS 20, lx_writev, 2
        LXSYS 21, lx_access, 1
        LXSYS 22, lx_pipe, 1
        LXSYS 24, lx_yield     ; sched_yield
        LXSYS 25, lx_mremap
        LXSYS 28, lx_madvise
        LXSYS 32, lx_dup
        LXSYS 33, lx_dup2
        LXSYS 34, lx_pause
        LXSYS 35, lx_nanosleep, 3
        LXSYS 36, lx_getitimer, 2
        LXSYS 37, lx_alarm
        LXSYS 38, lx_setitimer, 6
        LXSYS 39, lx_getpid
        LXSYS 41, lx_socket
        LXSYS 42, lx_connect, 2
        LXSYS 43, lx_accept, 6
        LXSYS 44, lx_dwsendto, 18
        LXSYS 45, lx_dwrecvfrom, 50
        LXSYS 46, lx_dwsendmsg, 2
        LXSYS 47, lx_dwrecvmsg, 2
        LXSYS 48, lx_shutdown
        LXSYS 49, lx_bind, 2
        LXSYS 50, lx_listen
        LXSYS 51, lx_sockname, 6
        LXSYS 52, lx_peername, 6
        LXSYS 53, lx_socketpair, 8
        LXSYS 54, lx_setsockopt, 8
        LXSYS 55, lx_getsockopt, 24
        LXSYS 56, lx_clone
        LXSYS 57, lx_fork
        LXSYS 58, lx_fork      ; vfork
        LXSYS 59, lx_execve, 7
        LXSYS 60, lx_exit
        LXSYS 61, lx_wait4, 10
        LXSYS 247, lx_waitid, 4
        LXSYS 62, lx_skill
        LXSYS 200, lx_tkill    ; tkill(tid, signal)
        LXSYS 234, lx_tgkill
        LXSYS 72, lx_fcntl
        LXSYS 79, lx_getcwd, 1
        LXSYS 73, lx_zero      ; flock: one program at a time anyway
        LXSYS 74, lx_fsync     ; fsync: on the disk within a second; waiting for each
        LXSYS 75, lx_fsync     ; fdatasync: would make gluon's database write it all again
        LXSYS 162, lx_sync     ; sync
        LXSYS 165, lx_mount, 2 ; mount: a FUSE program's folder
        LXSYS 166, lx_umount, 1        ; umount2
        LXSYS 306, lx_sync     ; syncfs
        LXSYS 80, lx_chdir, 1
        LXSYS 81, lx_zero      ; fchdir
        LXSYS 82, lx_rename, 3
        LXSYS 133, lx_mknod, 1  ; a named pipe, or an empty file
        LXSYS 259, lx_mknodat, 2
        LXSYS 191, lx_noattr    ; getxattr, lgetxattr, fgetxattr: no file has extra
        LXSYS 192, lx_noattr    ; attributes,
        LXSYS 193, lx_noattr
        LXSYS 194, lx_zero      ; so the lists are empty (mke2fs -d asks)
        LXSYS 195, lx_zero
        LXSYS 196, lx_zero
        LXSYS 83, lx_mkdir, 1
        LXSYS 84, lx_rmdir, 1
        LXSYS 85, lx_creat, 1
        LXSYS 87, lx_unlink, 1
        LXSYS 89, lx_readlink, 3
        LXSYS 90, lx_chmod, 1
        LXSYS 91, lx_fchmod
        LXSYS 92, lx_zero       ; chown, fchown, lchown: one user, as with fchownat
        LXSYS 93, lx_zero
        LXSYS 94, lx_zero
        LXSYS 95, lx_umask
        LXSYS 96, lx_gettimeofday, 3
        LXSYS 98, lx_rusage, 2
        LXSYS 99, lx_sysinfo, 1
        LXSYS 102, lx_getuid
        LXSYS 104, lx_getgid
        LXSYS 105, lx_setuid
        LXSYS 106, lx_setgid
        LXSYS 107, lx_getuid   ; geteuid
        LXSYS 108, lx_getgid   ; getegid
        LXSYS 113, lx_setreuid
        LXSYS 114, lx_setregid
        LXSYS 115, lx_zero     ; getgroups: no groups but its own
        LXSYS 116, lx_setgroups
        LXSYS 117, lx_setresuid
        LXSYS 118, lx_getresuid, 7
        LXSYS 119, lx_setresgid
        LXSYS 120, lx_getresgid, 7
        LXSYS 161, lx_chroot, 1
        LXSYS 109, lx_setpgid
        LXSYS 110, lx_getppid
        LXSYS 111, lx_getpgid  ; getpgrp
        LXSYS 112, lx_setsid
        LXSYS 121, lx_getpgid
        LXSYS 124, lx_getpgid  ; getsid
        LXSYS 130, lx_sigsusp, 1
        LXSYS 131, lx_sigstack, 3
        LXSYS 141, lx_zero     ; setpriority: one priority for all
        LXSYS 137, lx_statfs, 3
        LXSYS 138, lx_statfs, 2 ; fstatfs
        LXSYS 157, lx_prctl
        LXSYS 158, lx_archprctl, 2
        LXSYS 201, lx_time, 1
        LXSYS 186, lx_gettid
        LXSYS 202, lx_futex, 1
        LXSYS 204, lx_getaff, 4 ; sched_getaffinity
        LXSYS 213, lx_epcreate ; epoll_create
        LXSYS 217, lx_getdents, 2
        LXSYS 218, lx_gettid   ; set_tid_address
        LXSYS 228, lx_clock, 2
        LXSYS 230, lx_clocksleep, 12
        LXSYS 231, lx_exitgrp
        LXSYS 232, lx_epwait, 2   ; epoll_wait
        LXSYS 233, lx_epctl, 8
        LXSYS 273, lx_zero     ; set_robust_list
        LXSYS 281, lx_epwait, 2   ; epoll_pwait
        LXSYS 282, lx_signalfd, 2
        LXSYS 288, lx_accept4, 6
        LXSYS 289, lx_signalfd4, 2
        LXSYS 291, lx_epcreate ; epoll_create1
        LXSYS 292, lx_dup2     ; dup3
        LXSYS 293, lx_pipe2, 1
        LXSYS 318, lx_random, 1   ; getrandom
        LXSYS 317, lx_seccomp
        LXSYS 77, lx_ftruncate
        LXSYS 63, lx_uname, 1
        LXSYS 169, lx_reboot
        LXSYS 253, lx_inotify_init
        LXSYS 254, lx_inotify_add, 2
        LXSYS 255, lx_inotify_rm
        LXSYS 294, lx_inotify_init1
        LXSYS 284, lx_eventfd
        LXSYS 290, lx_eventfd2
        LXSYS 283, lx_timerfd
        LXSYS 286, lx_timerset, 12
        LXSYS 319, lx_memfd, 1    ; memfd_create
        LXSYS 299, lx_dwrecvmmsg, 2
        LXSYS 307, lx_dwsendmmsg, 2
        LXSYS 257, lx_openat, 2
        LXSYS 258, lx_mkdirat, 2
        LXSYS 260, lx_zero     ; fchownat
        LXSYS 262, lx_fstatat, 6
        LXSYS 263, lx_unlinkat, 2
        LXSYS 264, lx_renameat, 10
        LXSYS 267, lx_readlinkat, 6
        LXSYS 268, lx_fchmodat, 2
        LXSYS 269, lx_faccessat, 2
        LXSYS 132, lx_utime, 1  ; utime
        LXSYS 235, lx_utime, 1  ; utimes
        LXSYS 280, lx_utimensat, 2
        LXSYS 316, lx_renameat2, 10
        LXSYS 302, lx_prlimit, 12
        LXSYS 271, lx_ppoll, 13
        LXSYS 23, lx_select, 30
        LXSYS 270, lx_pselect, 62
        LXSYS 251, lx_zero     ; ioprio_set: one priority for all, as setpriority
        LXSYS 252, lx_zero     ; ioprio_get
        LXSYS 436, lx_crange      ; close_range
        dd -1

lx_zero:
        xor eax, eax
        ret
lx_efault:
        mov rax, -14
        ret
lx_utop: dq LX_TOP              ; the end of a program's room, for UPTR
lx_eperm:
        mov rax, -1
        ret
lx_enoent:
        mov rax, -2
        ret
lx_ebadf:
        mov rax, -9
        ret
lx_enodev:
        mov rax, -19
        ret
lx_eagain:
        mov rax, -11
        ret
lx_enotdir:
        mov rax, -20
        ret
lx_einval:
        mov rax, -22
        ret
lx_enfile:
        mov rax, -23
        ret
lx_enxio:
        mov rax, -6
        ret

; ---- Memory ----

; lx_chunk: rax = a free 2 MiB of memory, zeroed (its physical address), or 0.
lx_chunk:
        push rdi
        push rcx
        push rdx
        lea rdi, [lx_free]
        xor ecx, ecx
.f:     mov rax, [rdi + rcx * 8]
        test rax, rax
        jnz .got
        inc ecx
        cmp ecx, 32768 / 64
        jb .f
        xor eax, eax
        jmp .r
.got:   bsf rdx, rax
        btr [rdi + rcx * 8], rdx
        shl rcx, 6
        add rcx, rdx
        shl rcx, 21
        push rcx
        mov rdi, PHYS
        add rdi, rcx
        mov ecx, 0x200000 / 8
        xor eax, eax
        rep stosq
        pop rax
.r:     pop rdx
        pop rcx
        pop rdi
        ret

; lx_block: ecx = a number of 2 MiB pieces. rax = the first of that many free pieces side
; by side, zeroed (its physical address), or 0. A picture lives in one, so the screen
; brick reads it as one block. Changes rax rcx rdx.
lx_block:
        push rdi
        push rsi
        mov esi, ecx            ; how many
        xor edx, edx            ; the first one tried
.try:   xor ecx, ecx            ; how many are free from there
.c:     lea eax, [rdx + rcx]
        cmp eax, 32768
        jae .no
        bt [lx_free], eax
        jnc .skip
        inc ecx
        cmp ecx, esi
        jb .c
        mov eax, edx            ; enough: take them
.t:     btr [lx_free], eax
        inc eax
        dec ecx
        jnz .t
        mov rdi, rdx
        shl rdi, 21
        push rdi
        mov rax, PHYS
        add rdi, rax
        mov ecx, esi
        shl rcx, 21 - 3
        xor eax, eax
        rep stosq
        pop rax
        jmp .r
.skip:  lea edx, [rax + 1]
        jmp .try
.no:    xor eax, eax
.r:     pop rsi
        pop rdi
        ret

; lx_slot: rdi = an address in the current program's room. rax = where the page entry
; of its 2 MiB piece is, or 0 if that GiB has no page directory. Changes rax rcx.
lx_slot:
        mov rax, [lx_cur]
        mov rax, [rax + P_PD]
        mov rcx, rdi
        shr rcx, 30
        mov rax, [rax + rcx * 8]
        test rax, rax
        jz .r
        and rax, -4096
        mov rcx, PHYS
        add rax, rcx
        mov rcx, rdi
        shr rcx, 21
        and ecx, 511
        lea rax, [rax + rcx * 8]
.r:     ret

; lx_phys: rax = a program's table of page directories (a P_PD), rdi = an address in
; its room. rax = where that byte is in the machine's memory, or 0 if it has none.
; Changes rcx.
lx_phys:
        mov rcx, rdi
        shr rcx, 30
        cmp rcx, 512
        jae .z
        mov rax, [rax + rcx * 8]
        test rax, rax
        jz .r
        and rax, -4096
        mov rcx, PHYS
        add rax, rcx
        mov rcx, rdi
        shr rcx, 21
        and ecx, 511
        mov rax, [rax + rcx * 8]
        test al, 1
        jz .z
        mov rcx, 0x000FFFFFFFE00000
        and rax, rcx
        mov rcx, rdi
        and ecx, 0x1FFFFF
        add rax, rcx
        ret
.z:     xor eax, eax
.r:     ret

; lx_map: rdi = an address in the current program's room. Give its 2 MiB piece memory
; if it has none. rax = 0 if the machine has no memory left, or the program has its
; whole share. Changes rax rcx rdx.
lx_map:
        call lx_pdfor
        test rax, rax
        jz .none
        cmp qword [rax], 0
        jne .ok
        push rax
        call lx_owner           ; rcx = whose memory it is
        pop rdx
        mov rax, [lx_total]
        shr rax, 1              ; its share: half the machine, so one program that
        cmp [rcx + P_HELD], eax ; eats memory never leaves the others none
        jae .over
        call lx_chunk           ; it keeps rcx and rdx
        test rax, rax
        jz .none
        inc dword [rcx + P_HELD]
        or rax, 0x87            ; present, writable, the program's, 2 MiB
        mov rcx, LX_STK         ; its stack holds no code
        cmp rdi, rcx
        jb .set
        or rax, [lx_nx]
.set:   mov [rdx], rax
.ok:    mov eax, 1
.r:     ret
.over:  mov byte [lx_over], 1   ; lx_caught says why it ends
        xor eax, eax
        ret
.none:  mov byte [lx_over], 2   ; or the machine had none left
        ret

; lx_pdfor: rdi = an address in the current program's room. rax = where the page entry
; of its 2 MiB piece is, making a page directory for that GiB if need be, or 0 if the
; machine has no memory left. Changes rax rcx rdx.
lx_pdfor:
        mov rdx, [lx_cur]
        mov rdx, [rdx + P_PD]
        mov rcx, rdi
        shr rcx, 30
        cmp qword [rdx + rcx * 8], 0
        jne lx_slot
        call lx_pdpage
        test rax, rax
        jz .r
        or rax, 7
        mov [rdx + rcx * 8], rax
        jmp lx_slot
.r:     ret

; lx_pdpage: rax = a zeroed 4 KiB page for a page directory (its physical address), or
; 0. They come 512 at a time from a 2 MiB piece; lx_wipe hands them back. Changes rax.
lx_pdpage:
        push rdx
        mov rax, [lx_pdfree]
        test rax, rax
        jnz .pop
        call lx_chunk
        test rax, rax
        jz .r
        mov rdx, PHYS
        add rax, rdx
        push rcx
        push rax
        mov ecx, 511            ; keep the first, put the rest on the list
.l:     add rax, 4096
        mov rdx, [lx_pdfree]
        mov [rax], rdx
        mov [lx_pdfree], rax
        dec ecx
        jnz .l
        pop rax
        pop rcx
        jmp .ph
.pop:   mov rdx, [rax]
        mov [lx_pdfree], rdx
        mov qword [rax], 0
.ph:    mov rdx, PHYS
        sub rax, rdx
.r:     pop rdx
        ret

; lx_pf: the base's page-fault hook. A program touched room it set aside (below its
; break, or its stack) that has no memory yet: that 2 MiB piece gets memory and the
; program goes on. So does lx_ram, where the files programs make grow. Any other
; fault goes on to the base, which ends the program.
lx_pf:  push rax
        push rcx
        push rdx
        push rdi
        test byte [rsp + 40], 1 ; the error code: 1 = the page was there
        jnz .no
        mov rdi, cr2
        mov rax, rdi
        shr rax, 32
        cmp eax, LX_RAMHI
        je .ram
        cmp qword [lx_cur], 0
        je .no
        cmp rdi, LX_VIRT
        jb .no
        mov rax, LX_STK
        cmp rdi, rax
        jae .stk
        call lx_owner           ; it changes rax rcx rdx
        cmp rdi, [rcx + P_BRK]
        jb .map
        jmp .no
.stk:   mov rax, LX_TOP
        cmp rdi, rax
        jae .no
.map:   cld                     ; the program may have had it set; iretq gives it back
        call lx_map
        test rax, rax
        jz .no
.on:    pop rdi
        pop rdx
        pop rcx
        pop rax
        add rsp, 16             ; the fault number and error code
        iretq
.ram:   test byte [rsp + 40], 4 ; 4 = a program touched it: the files are the base's
        jnz .no
        shr edi, 21             ; its place in lx_rampd
        and edi, LX_PCS - 1
        lea rdx, [lx_rampd + rdi * 8]
        cld
        call lx_chunk
        test rax, rax
        jz .no
        or rax, 0x83            ; present, writable, 2 MiB
        mov [rdx], rax
        jmp .on
.no:    pop rdi
        pop rdx
        pop rcx
        pop rax
        jmp fault_go

; lx_clear: rdi = an address, rsi = a length, both in whole pages. Zero the parts that
; have memory; the rest is zero when first touched. Changes rax rcx rdx r11.
lx_clear:
        push rdi
        lea r11, [rdi + rsi]
.c:     cmp rdi, r11
        jae .r
        mov rdx, rdi
        or rdx, 0x1FFFFF
        inc rdx                 ; the end of this 2 MiB piece
        cmp rdx, r11
        cmova rdx, r11
        call lx_slot
        test rax, rax
        jz .n
        cmp qword [rax], 0
        je .n
        mov rcx, rdx
        sub rcx, rdi
        xor eax, eax
        rep stosb
.n:     mov rdi, rdx
        jmp .c
.r:     pop rdi
        ret

; madvise(addr, n, advice): after MADV_DONTNEED or MADV_REMOVE the room reads as zero,
; as on Linux. Allocators count on that: a table they empty this way and use again
; must come back empty. Whole 2 MiB pieces go back to the machine; a shared piece
; keeps what it has. Other advice changes nothing.
lx_madvise:
        cmp edx, 4              ; MADV_DONTNEED
        je .go
        cmp edx, 9              ; MADV_REMOVE
        jne lx_zero
.go:    test edi, 0xFFF
        jnz lx_einval
        lea rsi, [rsi + 0xFFF]
        and rsi, -0x1000
        lea r11, [rdi + rsi]    ; r11 = the end
        cmp rdi, LX_VIRT
        jb lx_einval
        cmp r11, rdi
        jb lx_einval
        mov rax, LX_TOP
        cmp r11, rax
        ja lx_einval
        call lx_kvlose          ; a guest's tables never keep a piece that goes
        push rdi
        call lx_owner           ; it changes rax rcx rdx
        pop rdi
        mov rax, [rcx + P_IMG]  ; the program's own file stays: Linux reads it back
        cmp rdi, rax            ; from the file, and Bun keeps Claude Code's code
        cmovb rdi, rax          ; there and gives it back this way
        cld
.p:     cmp rdi, r11
        jae lx_zero
        mov rdx, rdi
        or rdx, 0x1FFFFF
        inc rdx                 ; the end of this 2 MiB piece
        cmp rdx, r11
        cmova rdx, r11
        call lx_slot
        test rax, rax
        jz .n
        mov rcx, [rax]
        test rcx, rcx
        jz .n
        test ecx, SHARED
        jnz .n
        test edi, 0x1FFFFF      ; all of the piece: it goes back
        jnz .z
        test edx, 0x1FFFFF
        jnz .z
        mov qword [rax], 0
        invlpg [rdi]
        shr rcx, 21
        and ecx, 0x7FFFFFF
        bts [lx_free], rcx
        push rdx
        call lx_owner           ; one piece less in its share
        dec dword [rcx + P_HELD]
        pop rdx
        jmp .n
.z:     mov rcx, rdx            ; part of it: zeroed
        sub rcx, rdi
        xor eax, eax
        rep stosb
.n:     mov rdi, rdx
        jmp .p

; lx_drop: rdi = an address, rsi = a length. The 2 MiB pieces wholly inside go back to
; the machine; a shared piece it touches is let go. Changes rax rcx rdx r8 r11.
lx_drop:
        call lx_kvlose          ; a guest's tables never keep a piece that goes
        push rdi
        mov r8, rdi
        lea r11, [rdi + rsi]
        and rdi, -0x200000
.d:     cmp rdi, r11
        jae .r
        lea rdx, [rdi + 0x200000]
        call lx_slot
        test rax, rax
        jz .n
        mov rcx, [rax]
        test rcx, rcx
        jz .n
        test ecx, SHARED        ; mapped whole, so any part of it means all of it
        jnz .go
        cmp rdi, r8
        jb .n
        cmp rdx, r11
        ja .n
.go:    mov qword [rax], 0
        invlpg [rdi]
        mov rax, rcx
        test ecx, SHARED
        jnz .sh
        shr rcx, 21
        and ecx, 0x7FFFFFF
        bts [lx_free], rcx
        push rdx
        call lx_owner           ; one piece less in its share
        dec dword [rcx + P_HELD]
        pop rdx
        jmp .n
.sh:    call lx_shput
.n:     mov rdi, rdx
        jmp .d
.r:     pop rdi
        ret

; lx_wipe: rdi = a program. Hand all its memory back.
lx_wipe:
        call lx_wkhome          ; no thread runs on the second core in memory that goes
        mov rsi, [rdi + P_PD]
        mov rax, rsi            ; nor does a guest's tables keep any of it
        call lx_kvlosepd
        lea rax, [lx_procs]     ; another thread still runs in it: it stays
        mov rcx, [lx_pend]
.o:     cmp rax, rdi
        je .on
        mov edx, [rax + P_STATE]
        dec edx
        cmp edx, 1              ; RUN or SLEEP
        ja .on
        cmp [rax + P_PD], rsi
        je .keep
.on:    add rax, P_SIZE
        cmp rax, rcx
        jb .o
        lea r8, [lx_free]
        xor ecx, ecx            ; each GiB's page directory
.g:     mov r9, [rsi + rcx * 8]
        test r9, r9
        jz .gn
        mov qword [rsi + rcx * 8], 0
        and r9, -4096
        mov rax, PHYS
        add r9, rax
        xor edx, edx
.s:     mov rax, [r9 + rdx * 8]
        test rax, rax
        jz .n
        mov qword [r9 + rdx * 8], 0
        test eax, SHARED
        jnz .sh
        shr rax, 21
        and eax, 0x7FFFFFF
        bts [r8], rax
        jmp .n
.sh:    call lx_shput
.n:     inc edx
        cmp edx, 512
        jb .s
        mov rax, [lx_pdfree]    ; the page directory goes back on the list
        mov [r9], rax
        mov [lx_pdfree], r9
.gn:    inc ecx
        cmp ecx, LX_GIB
        jb .g
        mov rax, rsi            ; its owner holds no memory now
        call lx_pdowner
        mov dword [rcx + P_HELD], 0
        call ho_none
        mov rax, cr3
        mov cr3, rax
        mov qword [rdi + P_BRK], 0
        mov qword [rdi + P_IMG], 0
.keep:  ret

lx_mmap:                        ; mmap(addr, n, prot, flags, fd, offset)
        mov rax, LX_TOP
        cmp rsi, rax
        ja lx_take.no
        lea rsi, [rsi + 0xFFF]
        and rsi, -0x1000        ; whole pages
        test r10d, 0x10         ; MAP_FIXED: just there
        jnz lx_mfixed
        test r10d, 0x20         ; MAP_ANONYMOUS
        jnz lx_take
        push rsi
        push r9
        mov edi, r8d
        call lx_fd
        pop r9
        pop rsi
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_DRM
        je .dumb
        cmp dword [rax + F_TYPE], FT_MEM
        je lx_shmap
        cmp dword [rax + F_TYPE], FT_FUSE
        je fuse_map
        cmp dword [rax + F_TYPE], FT_KVM
        je lx_kvmmap
        cmp dword [rax + F_TYPE], FT_FILE
        jne lx_einval
        test r10d, 1            ; MAP_SHARED that may run code: EPERM, as on a disk mounted
        jz .cp                  ; noexec. Each map of a file is its own copy here, so code
        test edx, 4             ; written through a second map (ORC, GStreamer's compiler)
        jnz lx_eperm            ; would never show in this one; ORC then takes anonymous room
.cp:    mov [lx_lmprot], edx
        push rax
        push rsi
        push r9
        call lx_take
        pop r9
        pop rcx
        pop rdx                 ; the file
        cmp rax, -4096
        ja .r
        mov rdx, [rdx + F_A]
        mov qword [lx_lm], 0
        test byte [lx_lmprot], 2        ; room that may be written gets no note
        jnz .nl
        mov [lx_lm], rax                ; the note: from, to, which file, from which
        lea r8, [rax + rcx]             ; byte of it, in whose memory
        mov [lx_lm + 8], r8
        mov [lx_lm + 16], rdx
        mov [lx_lm + 24], r9
        mov r8, [lx_cur]
        mov r8, [r8 + P_PD]
        mov [lx_lm + 32], r8
.nl:    mov r8, [rdx + 8]
        sub r8, r9              ; what the file has past the offset
        jbe .r
        cmp rcx, r8
        cmova rcx, r8
        mov esi, [rdx + 20]
        add rsi, rdx
        add rsi, r9
        mov rdi, rax
        rep movsb
.r:     ret
.dumb:  shr r9, 28              ; a picture frame draws in: offset = its number << 28
        cmp r9, 0x100           ; above the pictures: an object made for the chip
        ja .gobj
        cmp r9, LX_DUMBS
        ja lx_einval
        imul r9, r9, DB_SIZE
        lea rdx, [lx_dumb + r9]
        cmp dword [rdx + DB_USED], 0
        je lx_einval
        mov r8, [rdx + DB_MO]
        xor r9d, r9d
        jmp lx_shmo
.gobj:  lea eax, [r9 - 0x100]   ; the chip reads memory itself, past this CPU's cache: so
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gget
        jz lx_einval
        mov r8, [rdi + G_A]
        mov rax, [r8 + MO_SIZE]
        add rax, 0x1FFFFF
        and rax, -0x200000
        cmp rsi, rax
        ja lx_einval
        xor r9d, r9d
        mov byte [lx_shuc], 1   ; the program's view of it goes around the cache too:
        cmp dword [rdi + G_B], 2        ; not cached at all, or, when Mesa asked for it,
        jne .view                       ; gathering its writes (it only fills such a one)
        mov byte [lx_shuc], 3
.view:  call lx_shmo
        mov byte [lx_shuc], 0
        ret

; lx_mfixed: mmap at a given address. A loader for shared libraries takes room for a
; whole library first, then puts each piece over it this way.
lx_mfixed:
        test edi, 0xFFF
        jnz lx_einval
        cmp rdi, LX_VIRT
        jb lx_einval
        mov r11, rdi            ; r11 = the end
        add r11, rsi
        jc lx_einval
        mov rax, LX_STK
        cmp r11, rax
        ja lx_einval
        test r10d, 0x20         ; a file: is the fd one? Before anything is zeroed, or
        jnz .ok                 ; a bad fd cost the old bytes
        push rdi
        mov edi, r8d
        call lx_fd
        pop rdi
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FILE
        jne lx_ebadf
        mov rax, [rax + F_A]
        call lx_lmhit           ; the same bytes of the same file are there already:
        jne .ok                 ; nothing to copy
        mov rax, rdi
        ret
.ok:    mov qword [lx_lm], 0    ; what was noted is written over
        push rdi
        call lx_owner           ; it changes rax rcx rdx
        cmp [rcx + P_BRK], r11
        jae .in
        mov [rcx + P_BRK], r11  ; later mmaps go past it
.in:    call ho_cut             ; a hole there is one no more
        push r8
        call lx_drop            ; a shared piece there is let go: zeroing it would zero
        pop r8                  ; it for every program that shares it
        call lx_clear           ; zeroed, as mmap gives it
        test r10d, 0x20         ; MAP_ANONYMOUS: done
        jnz .r
        mov edi, r8d
        call lx_fd
        test rax, rax
        jz .bad
        cmp dword [rax + F_TYPE], FT_FILE
        jne .bad
        mov rdx, [rax + F_A]
        mov rcx, [rdx + 8]
        sub rcx, r9             ; what the file has past the offset
        jbe .r
        cmp rcx, rsi
        cmova rcx, rsi
        mov eax, [rdx + 20]
        lea rsi, [rdx + rax]
        add rsi, r9
        mov rdi, [rsp]
        rep movsb
.r:     pop rax
        ret
.bad:   pop rax
        jmp lx_ebadf

; The note of the last file map. A loader maps a whole library first, then maps each
; piece of it again at its place in that room (MAP_FIXED). Most pieces ask for the very
; bytes that are there already, and copying them twice was half of a large program's
; start (gaze: 240 MB of libraries). The note says what the last mmap of a file copied;
; a fixed map inside it, of the same file at the matching byte, returns at once.
; The note ends at any call but mmap and mprotect, at a fixed map that copies, and at
; an mprotect that lets the room be written. Room mapped for writing gets no note.

; lx_lmhit: rax = a file's entry, rdi to r11 = the room, r9 = the file offset, edx = the
; protection. ZF set: the note says these bytes are there. Changes rcx.
lx_lmhit:
        test edx, 2             ; to be written: it gets bytes of its own
        jnz .r
        mov rcx, [lx_lm]
        test rcx, rcx
        jz .no
        cmp rax, [lx_lm + 16]
        jne .r
        cmp rdi, rcx
        jb .no
        cmp r11, [lx_lm + 8]
        ja .no
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_PD]
        cmp rcx, [lx_lm + 32]
        jne .r
        mov rcx, rdi
        sub rcx, [lx_lm]
        add rcx, [lx_lm + 24]
        cmp rcx, r9
.r:     ret
.no:    or rcx, -1              ; ZF clear
        ret

; mprotect: protection is not kept here, so it only ends the note when the room may
; be written from now on
lx_mprot:
        test edx, 2
        jz lx_zero
        mov qword [lx_lm], 0
        jmp lx_zero

; lx_take: rsi = whole pages. rax = fresh zeroed room for the current program; memory
; comes as it is touched.
lx_take:
        call lx_owner           ; threads share one break
        mov edi, 0xFFF
        call ho_get             ; room a munmap gave back comes first
        test rax, rax
        jnz .hr
        mov rax, [rcx + P_BRK]
        mov rdx, LX_STK
        cmp rsi, rdx            ; more than a program's room: the sum below would wrap
        ja .no
        lea rdi, [rax + rsi]
        cmp rdi, rdx
        ja .no
        mov [rcx + P_BRK], rdi
.hr:    ret
.no:    mov rax, -12            ; ENOMEM
        ret

; Holes: room a program gave back with munmap, for mmap to hand out again.
; mmap hands out room upward from P_BRK. Without this list only the top room came back,
; so a program that maps and unmaps for hours (a browser playing video) ran out of its
; 64 GiB of addresses. Each program that owns memory has HO_N holes: start and end, a
; start of 0 for none. Holes that touch are joined; one that ends at P_BRK lowers it.
HO_N     equ 64
HO_SZ    equ HO_N * 16          ; 1024: ho_tab shifts by 10

; ho_tab: rcx = a program. rdx = the holes of the memory it runs in. Changes rax.
ho_tab: mov rax, [rcx + P_PD]
        lea rdx, [lx_pds]
        sub rax, rdx
        shr rax, 12
        shl rax, 10
        lea rdx, [lx_holes]
        add rdx, rax
        ret

; ho_none: rcx = a program whose memory starts anew: no holes. Changes rax rdx.
ho_none:
        push rdi
        push rcx
        call ho_tab
        mov rdi, rdx
        mov ecx, HO_SZ / 8
        xor eax, eax
        cld
        rep stosq
        pop rcx
        pop rdi
        ret

; ho_copy: fork: rbx, the child, gets the holes of rcx. Changes rax rdx.
ho_copy:
        push rsi
        push rdi
        push rcx
        call ho_tab
        mov rsi, rdx
        mov rcx, rbx
        call ho_tab
        mov rdi, rdx
        mov ecx, HO_SZ / 8
        cld
        rep movsq
        pop rcx
        pop rdi
        pop rsi
        ret

; ho_cut: rcx = a program, rdi to r11 = room now in use: no hole may cover it. A hole
; cut in two needs a second place; with none free its upper part is lost. Changes rax rdx.
ho_cut: push rbx
        push r8
        push r9
        push r10
        call ho_tab
        mov rbx, rdx
        xor r10d, r10d
.e:     mov r8, [rbx + r10]
        test r8, r8
        jz .n
        mov r9, [rbx + r10 + 8]
        cmp r9, rdi
        jbe .n
        cmp r8, r11
        jae .n
        cmp r8, rdi
        jae .low
        mov [rbx + r10 + 8], rdi        ; its lower part stays
        cmp r9, r11
        jbe .n
        xor eax, eax                    ; and its upper part, in a place of its own
.f:     cmp qword [rbx + rax], 0
        je .put
        add eax, 16
        cmp eax, HO_SZ
        jb .f
        jmp .n
.put:   mov [rbx + rax], r11
        mov [rbx + rax + 8], r9
        jmp .n
.low:   cmp r9, r11
        jbe .all
        mov [rbx + r10], r11            ; only its upper part stays
        jmp .n
.all:   mov qword [rbx + r10], 0
.n:     add r10d, 16
        cmp r10d, HO_SZ
        jb .e
        pop r10
        pop r9
        pop r8
        pop rbx
        ret

; ho_add: rcx = a program, rdi = room it gave back, rsi = its length, zeroed already.
; Room past P_BRK was never mmap's. With no place free the smallest hole is lost.
; Changes rax rdx.
ho_add: push rbx
        push r8
        push r9
        push r10
        push r11
        push rdi
        lea r11, [rdi + rsi]
        cmp r11, [rcx + P_BRK]
        ja .r
        cmp rdi, r11
        jae .r
        call ho_cut             ; given back twice: counted once
        call ho_tab
        mov rbx, rdx
        xor r10d, r10d
.m:     mov r8, [rbx + r10]
        test r8, r8
        jz .mn
        mov r9, [rbx + r10 + 8]
        cmp r9, rdi
        jne .m2
        mov rdi, r8             ; it joins the hole below it
        mov qword [rbx + r10], 0
        jmp .mn
.m2:    cmp r8, r11
        jne .mn
        mov r11, r9             ; and the one above
        mov qword [rbx + r10], 0
.mn:    add r10d, 16
        cmp r10d, HO_SZ
        jb .m
        cmp r11, [rcx + P_BRK]
        jne .ins
        mov [rcx + P_BRK], rdi  ; the top room: mmap starts lower again
        jmp .r
.ins:   xor r10d, r10d
        mov r9, -1              ; the smallest hole's length, r8d = its place
        xor r8d, r8d
.i:     mov rax, [rbx + r10]
        test rax, rax
        jz .put
        mov rdx, [rbx + r10 + 8]
        sub rdx, rax
        cmp rdx, r9
        jae .in
        mov r9, rdx
        mov r8d, r10d
.in:    add r10d, 16
        cmp r10d, HO_SZ
        jb .i
        mov rax, r11
        sub rax, rdi
        cmp rax, r9
        jbe .r
        mov r10d, r8d
.put:   mov [rbx + r10], rdi
        mov [rbx + r10 + 8], r11
.r:     pop rdi
        pop r11
        pop r10
        pop r9
        pop r8
        pop rbx
        ret

; ho_get: rcx = a program, rsi = a length in whole pages, rdi = 0xFFF, or 0x1FFFFF for
; room that starts on a 2 MiB line. rax = room from the smallest hole that fits, or 0.
; Changes rdx.
ho_get: push rbx
        push r8
        push r9
        push r10
        push r11
        push r12
        push r13
        call ho_tab
        mov rbx, rdx
        xor r10d, r10d
        mov r12, -1             ; the best hole's length
        xor r13d, r13d          ; and where the room would start in it
.e:     mov r8, [rbx + r10]
        test r8, r8
        jz .n
        mov r9, [rbx + r10 + 8]
        lea rax, [r8 + rdi]
        mov rdx, rdi
        not rdx
        and rax, rdx
        lea rdx, [rax + rsi]
        cmp rdx, r9
        ja .n
        mov rdx, r9
        sub rdx, r8
        cmp rdx, r12
        jae .n
        mov r12, rdx
        mov r13, rax
.n:     add r10d, 16
        cmp r10d, HO_SZ
        jb .e
        test r13, r13
        jz .r
        push rdi
        mov rdi, r13
        lea r11, [r13 + rsi]
        call ho_cut
        pop rdi
.r:     mov rax, r13
        pop r13
        pop r12
        pop r11
        pop r10
        pop r9
        pop r8
        pop rbx
        ret

lx_munmap:                      ; munmap(addr, n): whole 2 MiB pieces go back to the
        lea rsi, [rsi + 0xFFF]  ; machine, and mmap hands the room out again (ho_add)
        and rsi, -0x1000
        cmp rdi, LX_VIRT
        jb lx_zero
        mov rax, rdi
        add rax, rsi
        jc lx_zero
        mov rdx, LX_STK
        cmp rax, rdx
        ja lx_zero
        call lx_drop            ; a thread's own stack too: this runs on a kernel stack
        call lx_owner
        lea rax, [rdi + rsi]
        cmp rax, [rcx + P_BRK]
        ja lx_zero              ; past what mmap handed out
        push rcx
        call lx_clear           ; zeroed again, as the next mmap expects it
        pop rcx
        call ho_add             ; a hole, or the top room: mmap hands it out again
        jmp lx_zero

; lx_mremap: mremap(old, old n, new n, flags, new address). Memory moves by a copy to
; fresh room: at the address given (MREMAP_FIXED), else where mmap would put it. The
; old room's whole 2 MiB pieces go back to the machine. Room that does not grow stays
; where it is, unless the call names a place (MREMAP_FIXED) or asks for a move
; (MREMAP_DONTUNMAP). Room that grows but may not move (no MREMAP_MAYMOVE) gets ENOMEM.
; Bun moves its compiled code this way before it runs it.
lx_mremap:
        test edi, 0xFFF
        jnz lx_einval
        lea rsi, [rsi + 0xFFF]
        and rsi, -0x1000        ; whole pages
        lea rdx, [rdx + 0xFFF]
        and rdx, -0x1000
        jz lx_einval
        mov [lx_mrf], r10d
        test r10d, 2 | 4        ; MREMAP_FIXED, MREMAP_DONTUNMAP: it moves
        jnz .move
        mov rax, rdi
        cmp rdx, rsi
        jbe .stay               ; no larger: it stays
.move:  test r10d, 1            ; MREMAP_MAYMOVE
        jz lx_take.no
        mov rax, LX_TOP
        cmp rdx, rax
        ja lx_take.no
        cmp rdi, LX_VIRT        ; the old room lies in the program's own
        jb lx_einval
        mov rax, rdi
        add rax, rsi
        jc lx_einval
        mov rcx, LX_STK
        cmp rax, rcx
        ja lx_einval
        push rdi                ; [rsp + 16] the old address
        push rsi                ; [rsp + 8] its length
        push rdx                ; [rsp] the new length
        test r10d, 2            ; MREMAP_FIXED
        jz .any
        mov rcx, r8             ; the two rooms may not overlap
        add rcx, rdx
        jc .inv
        cmp r8, rax
        jae .fix
        cmp rcx, rdi
        ja .inv
.fix:   mov rdi, r8
        mov rsi, rdx
        mov r10d, 0x32          ; MAP_FIXED | MAP_ANONYMOUS | MAP_PRIVATE
        call lx_mfixed
        jmp .got
.any:   mov rsi, rdx
        call lx_take
.got:   cmp rax, -4096
        ja .r
        mov rcx, [rsp]
        cmp rcx, [rsp + 8]
        cmova rcx, [rsp + 8]    ; the shorter of the two lengths
        mov rsi, [rsp + 16]
        mov rdi, rax
        rep movsb
        push rax
        mov rdi, [rsp + 24]
        mov rsi, [rsp + 16]
        call lx_drop
        test byte [lx_mrf], 4   ; MREMAP_DONTUNMAP: the old room stays the program's
        jnz .kept
        test edi, 0xFFF
        jnz .kept
        call lx_owner
        push rcx
        call lx_clear
        pop rcx
        call ho_add             ; the old room: mmap hands it out again
.kept:  pop rax
.r:     add rsp, 24
.stay:  ret
.inv:   add rsp, 24
        jmp lx_einval

; ---- Programs ----

; lx_fdcopy: rsi = the slot holding an fd table, rdi = a new slot. The new one gets the
; same files, one more reference each, and the close-on-exec marks. Changes rax rcx rsi
; rdi.
lx_fdcopy:
        add rsi, P_FD
        add rdi, P_FD
        mov ecx, LX_FDS
.f:     lodsq
        stosq
        test rax, rax
        jz .n
        inc dword [rax + F_REFS]
.n:     dec ecx
        jnz .f
        mov ecx, LX_FDS         ; P_CLOEX comes right after P_FD
        rep movsb
        ret

; lx_newproc: rax = a free program slot, cleared, with a new pid, or 0.
lx_newproc:
        push rdi
        lea rdi, [lx_procs]
.f:     cmp dword [rdi + P_STATE], 0
        jne .n
        call lx_ownpd           ; a thread's slot may point at another's memory
        lea rcx, [lx_procs]     ; a free place whose memory another program still
.u:     mov edx, [rcx + P_STATE] ; runs in (a vfork child whose parent was killed)
        dec edx                 ; is not free yet: its page tables would be wiped
        cmp edx, 1              ; RUN or SLEEP
        ja .un
        cmp [rcx + P_PD], rax
        je .n
        cmp [rcx + P_FILES], rdi ; nor one whose fd table a program still uses (a
        je .n                   ; CLONE_FILES child whose parent ended)
.un:    add rcx, P_SIZE
        mov rdx, [lx_pend]
        cmp rcx, rdx
        jb .u
        jmp .got
.n:     add rdi, P_SIZE
        lea rcx, [lx_procs + LX_PROCS * P_SIZE]         ; all of them: a free one may lie past lx_pend
        cmp rdi, rcx
        jb .f
        pop rdi
        xor ecx, ecx
        call lx_full
        xor eax, eax
        ret
.got:   lea rcx, [rdi + P_SIZE] ; the slots in use now reach at least this far
        cmp rcx, [lx_pend]
        jbe .hw
        mov [lx_pend], rcx
.hw:    mov rdx, rdi
        push rax
        mov ecx, P_FX / 8
        xor eax, eax
        rep stosq
        pop rdi
        mov [rdx + P_PD], rdi
        mov ecx, LX_GIB         ; no page directories yet; past them, the base's
        rep stosq
        mov rax, [rdx + P_PD]   ; its kernel stack: 16 KiB for its 4 KiB page directory
        lea rcx, [lx_pds]
        sub rax, rcx
        lea rcx, [lx_tstacks + KST]
        lea rax, [rcx + rax * 4]
        mov [rdx + P_KTOP], rax
        mov qword [rdx + P_SIGP], 0
        mov qword [rdx + P_UT], 0
        mov qword [rdx + P_ST], 0
        mov qword [rdx + P_ALARM], 0    ; a child starts with no alarm
        mov qword [rdx + P_SSZ], 0      ; and no stack for its handlers
        mov qword [rdx + P_AINT], 0
        mov qword [rdx + P_SIGO], 0     ; past P_FX: a program killed in rt_sigsuspend
        mov dword [rdx + P_HELD], 0     ; left its mask to the next one in this place
        mov dword [rdx + P_ARGN], 0
        push rdx                ; when it was made: fleet tells a new program from an
        mov rax, [lx_now]       ; ended one with the same pid by this
        xor edx, edx
        mov ecx, 10
        div rcx
        pop rdx
        mov [rdx + P_START], eax
        inc dword [lx_nextpid]
        mov eax, [lx_nextpid]
        mov [rdx + P_PID], eax
        mov [rdx + P_PGID], eax
        mov [rdx + P_TGID], eax
        mov [rdx + P_FILES], rdx
        mov word [rdx + P_CWD], "/"
        mov qword [rdx + P_SECF], 0
        mov rcx, [lx_cur]
        test rcx, rcx
        jz .top
        mov eax, [rcx + P_TGID]
        mov [rdx + P_PPID], eax
        mov rax, [rcx + P_SECF] ; and the seccomp filters of the one that starts it
        mov [rdx + P_SECF], rax
        test rax, rax
        jz .top
        inc dword [rax]
.top:   mov rax, rdx
        pop rdi
        ret

; lx_ownpd: rdi = a program slot. rax = the page directory that slot owns.
lx_ownpd:
        lea rcx, [lx_procs]
        mov rax, rdi
        sub rax, rcx
        xor edx, edx
        mov ecx, P_SIZE
        div rcx
        shl rax, 12
        lea rcx, [lx_pds]
        add rax, rcx
        ret

; lx_owner: rcx = the program that owns the current program's memory: itself,
; or for a thread, the program that started it. Keeps rdi and rsi.
lx_owner:
        mov rcx, [lx_cur]
        mov rax, [rcx + P_PD]
; lx_pdowner: rax = a table of page directories (a P_PD). rcx = the slot that owns
; it. Changes rax rdx.
lx_pdowner:
        lea rdx, [lx_pds]
        sub rax, rdx
        shr rax, 12
        imul rax, rax, P_SIZE
        lea rcx, [lx_procs + rax]
        ret

; lx_proc: edi = a pid. rax = that program while it runs or waits, or 0.
lx_proc:
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
.f:     cmp dword [rax + P_STATE], RUN
        je .st
        cmp dword [rax + P_STATE], SLEEP
        jne .n
.st:    cmp [rax + P_PID], edi
        je .r
.n:     add rax, P_SIZE
        cmp rax, rcx
        jb .f
        xor eax, eax
.r:     ret

; lx_sigfor: rax = a program's slot, ecx = a signal - 1 (below 31) sent to the program
; as a whole. rax = the thread that gets it: the same one, unless it blocks the signal
; and another thread of the program does not, as on Linux. Bun's main thread blocks
; SIGCHLD and a thread of its own waits for it; the end of a command never reached it.
lx_sigfor:
        bt qword [rax + P_SIGM], rcx
        jnc .r
        push rdx
        push r8
        mov r8d, [rax + P_TGID]
        lea rdx, [lx_procs]
.t:     cmp dword [rdx + P_STATE], RUN
        je .st
        cmp dword [rdx + P_STATE], SLEEP
        jne .n
.st:    cmp [rdx + P_TGID], r8d
        jne .n
        bt qword [rdx + P_SIGM], rcx
        jc .n
        mov rax, rdx
        jmp .f
.n:     add rdx, P_SIZE
        cmp rdx, [lx_pend]
        jb .t
.f:     pop r8
        pop rdx
.r:     ret

; lx_end: rdi = a program that has ended, esi = how (for wait4). Not on its own
; stack: its memory goes now.
lx_end: call lx_wkhome          ; not while it runs on the second core
        push rbx
        push r12
        push r13
        mov rbx, rdi
        mov r12d, esi
        cmp [lx_fbown], rbx     ; it held the disk (lx_fbset): let go for it
        jne .nofb
        mov qword [lx_fbown], 0
        cmp byte [lx_fbusy], 0  ; it let go itself long ago
        je .nofb
        cmp byte [lx_bout], 0   ; the disk still works on lx_bbk for it (/dev/boot,
        jne .fbw                ; /dev/nvme, /dev/store, /dev/stick)
        mov byte [lx_fbusy], 0
        jmp .nofb
.fbw:   mov byte [lx_fbgone], 1 ; when the disk has answered (lx_bdone)
.nofb:
        push qword [lx_ending]  ; its files close now, and lx_hup leaves it be
        mov [lx_ending], rbx
        xor r13d, r13d          ; its files
.f:     mov rdi, [rbx + P_FD + r13 * 8]
        test rdi, rdi
        jz .fn
        mov qword [rbx + P_FD + r13 * 8], 0
        call lx_fput
.fn:    inc r13d
        cmp r13d, LX_FDS
        jb .f
        pop qword [lx_ending]
        cmp dword [lx_fusen], 0
        je .nofu
        call fuse_gone          ; a question it had out with a FUSE program
.nofu:  mov eax, [lx_fuses + FC_SRV]
        or eax, [lx_fuses + FC_SIZE + FC_SRV]   ; LX_FUSES is 2
        jz .nosrv
        call fuse_left          ; a program that served a folder has ended
.nosrv: mov rdi, rbx
        call lx_wipe
        mov rdi, [rbx + P_SECF] ; its seccomp filters
        mov qword [rbx + P_SECF], 0
        call lx_secput
        lea rax, [lx_procs]     ; programs it started lose their parent
        mov rcx, [lx_pend]
        mov edx, [rbx + P_PID]
.c:     cmp dword [rax + P_STATE], 0
        je .cn
        cmp [rax + P_PPID], edx
        jne .cn
        mov dword [rax + P_PPID], 0
        cmp dword [rax + P_STATE], ENDED
        jne .cn
        mov dword [rax + P_STATE], 0
.cn:    add rax, P_SIZE
        cmp rax, rcx
        jb .c
        mov dword [rbx + P_STATE], 0
        mov eax, [rbx + P_TGID]
        cmp eax, [rbx + P_PID]
        jne .gone               ; a thread: nobody waits for it
        mov edi, [rbx + P_PPID]
        call lx_proc
        test rax, rax
        jz .top
        test dword [rax + P_FLAGS], 1
        jnz .gone               ; it ignores SIGCHLD: nobody asks
        or dword [rax + P_FLAGS], 2
        cmp qword [rax + P_SIGH + 16 * 24], 1   ; its handler for SIGCHLD runs (sshd
        jbe .sc                                 ; learns so that a command ended)
        mov ecx, 16
        call lx_sigfor          ; a thread that does not block it runs the handler
        bts qword [rax + P_SIGP], 16
.sc:    mov [rbx + P_STATUS], r12d
        mov dword [rbx + P_STATE], ENDED
        jmp .gone
.top:   test dword [rbx + P_FLAGS], 16
        jnz .gone               ; /etc/rc: quiet
%ifdef DESK
        test dword [rbx + P_FLAGS], 8
        jz .say
        mov rax, [lx_now]
        sub rax, [lx_bootat]
        cmp rax, 2000
        jb .say
        mov byte [lx_again], 1
.say:
%endif
        lea rdi, [lx_line]      ; a program started at boot: say it ended
        mov word [rdi], 0x5B0A  ; newline, [
        add rdi, 2
        lea rsi, [rbx + P_NAME]
        call lx_cat
        lea rsi, [lx_ended]
        call lx_cat
        lea rsi, [lx_line]
        mov rdx, rdi
        sub rdx, rsi
        call print
.gone:  call lx_wake
        pop r13
        pop r12
        pop rbx
        ret

lx_getpid:                      ; the program's pid, the same in all its threads
        mov rax, [lx_cur]
        mov eax, [rax + P_TGID]
        ret
lx_gettid:
        mov rax, [lx_cur]
        mov eax, [rax + P_PID]
        ret
lx_getppid:
        mov rax, [lx_cur]
        mov eax, [rax + P_PPID]
        ret
lx_getpgid:
        mov rax, [lx_cur]
        mov eax, [rax + P_PGID]
        ret
lx_setpgid:                     ; setpgid(program, group): 0 names the caller, and
        mov rax, [lx_cur]       ; a group of the program's own number
        test edi, edi
        jz .me
        push rsi
        call lx_proc
        pop rsi
        test rax, rax
        jz .srch
.me:    test esi, esi
        jnz .set
        mov esi, [rax + P_TGID]
.set:   mov [rax + P_PGID], esi
        xor eax, eax
        ret
.srch:  mov rax, -3             ; ESRCH
        ret
lx_setsid:                      ; setsid: the caller leads a group of its own, with
        mov rax, [lx_cur]       ; no terminal
        mov dword [rax + P_CTTY], -1
        mov ecx, [rax + P_TGID]
        mov [rax + P_PGID], ecx
        mov eax, ecx
        ret
lx_umask:                       ; umask(mask): the old one
        mov rcx, [lx_cur]
        mov eax, [rcx + P_UMASK]
        xor eax, 0o22
        and edi, 0o777
        xor edi, 0o22
        mov [rcx + P_UMASK], edi
        ret

; User ids: one a program for real, effective and saved alike, and a group id the same
; way. Root (0) may take any id; another id may only keep its own.
lx_getuid:
        mov rax, [lx_cur]
        mov eax, [rax + P_UID]
        ret
lx_getgid:
        mov rax, [lx_cur]
        mov eax, [rax + P_GID]
        ret
lx_setreuid:                    ; setreuid(r, e)
        mov edx, -1
lx_setresuid:                   ; setresuid(r, e, s): -1 keeps one, the rest must agree
        call lx_oneid
        jc lx_einval
        mov edi, eax
        cmp edi, -1
        je lx_zero
lx_setuid:                      ; setuid(id)
        mov ecx, P_UID
lx_setid:                       ; edi = the id, ecx = its field in the slot
        mov rax, [lx_cur]
        cmp dword [rax + P_UID], 0
        je .set
        cmp edi, [rax + rcx]
        jne lx_eperm
.set:   mov [rax + rcx], edi
        jmp lx_zero
lx_setregid:                    ; setregid(r, e)
        mov edx, -1
lx_setresgid:                   ; setresgid(r, e, s)
        call lx_oneid
        jc lx_einval
        mov edi, eax
        cmp edi, -1
        je lx_zero
lx_setgid:                      ; setgid(id)
        mov ecx, P_GID
        jmp lx_setid
lx_getresuid:                   ; getresuid(&r, &e, &s)
        mov ecx, P_UID
lx_getres:
        mov rax, [lx_cur]
        mov eax, [rax + rcx]
        mov [rdi], eax
        mov [rsi], eax
        mov [rdx], eax
        jmp lx_zero
lx_getresgid:                   ; getresgid(&r, &e, &s)
        mov ecx, P_GID
        jmp lx_getres
lx_setgroups:                   ; setgroups(n, list): root only, and a program keeps no
        mov rax, [lx_cur]       ; groups besides its own
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        jmp lx_zero

; lx_oneid: edi, esi, edx = ids, -1 to keep one. eax = the one id they give (-1 for
; none); CF when two of them differ.
lx_oneid:
        mov eax, edi
        cmp eax, -1
        jne .s
        mov eax, esi
.s:     cmp esi, -1
        je .d
        cmp esi, eax
        jne .bad
.d:     cmp edx, -1
        je .ok
        cmp eax, -1
        jne .c
        mov eax, edx
.c:     cmp edx, eax
        jne .bad
.ok:    clc
        ret
.bad:   stc
        ret

; chroot(path): root only. Its paths starting with / start in that folder, .. stops
; there, and its own folder moves there, so no path leads out.
lx_chroot:
        mov rax, [lx_cur]
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        call lx_find            ; in the folder it may be shut in already
        test rax, rax
        jz lx_enoent
        cmp dword [rax + 16], DIR
        jne lx_enotdir
        lea rsi, [lx_pbuf]
        xor ecx, ecx
.n:     cmp byte [rsi + rcx], 0
        je .len
        inc ecx
        jmp .n
.len:   cmp ecx, 64
        jae .long
        mov rdx, [lx_cur]
        cmp ecx, 1
        jne .cp
        mov byte [rdx + P_ROOT], 0      ; "/": no folder
        mov dword [rdx + P_RLEN], 0
        jmp lx_zero
.cp:    mov [rdx + P_RLEN], ecx
        inc ecx
        lea rdi, [rdx + P_ROOT]
        push rcx
        rep movsb
        pop rcx
        lea rsi, [lx_pbuf]
        lea rdi, [rdx + P_CWD]
        rep movsb
        jmp lx_zero
.long:  mov rax, -36            ; ENAMETOOLONG
        ret

lx_prctl:                       ; prctl(option, ...)
        cmp edi, 22             ; PR_SET_SECCOMP: a filter (strict mode is not here)
        je .set
        cmp edi, 21             ; PR_GET_SECCOMP: 2 with a filter, else 0
        je .get
        cmp edi, 39             ; PR_GET_NO_NEW_PRIVS: always 1, as no program here can
        jne lx_zero             ; raise its rights (there are no setuid files)
        mov eax, 1
        ret
.set:   cmp esi, 2              ; SECCOMP_MODE_FILTER
        jne lx_einval
        jmp lx_secset
.get:   mov rax, [lx_cur]
        mov rcx, [rax + P_SECF]
        xor eax, eax
        test rcx, rcx
        jz .r
        mov eax, 2
.r:     ret

lx_seccomp:                     ; seccomp(op, flags, args)
        cmp edi, 1              ; SECCOMP_SET_MODE_FILTER; of its flags only LOG and
        jne .avail              ; SPEC_ALLOW, which change nothing here
        test esi, ~6
        jnz lx_einval
        jmp lx_secset
.avail: cmp edi, 2              ; SECCOMP_GET_ACTION_AVAIL: 0 for an action done here
        jne lx_einval
        UPTR rdx, lx_efault
        mov eax, [rdx]
        lea rcx, [lx_secacts]
.a:     cmp [rcx], eax
        je lx_zero
        add rcx, 4
        cmp dword [rcx], 1      ; the end
        jne .a
        mov rax, -95            ; EOPNOTSUPP: USER_NOTIF and TRACE are not here
        ret
lx_secacts:                     ; KILL_PROCESS, KILL_THREAD, TRAP, ERRNO, LOG, ALLOW
        dd 0x80000000, 0, 0x00030000, 0x00050000, 0x7FFC0000, 0x7FFF0000, 1

; lx_secset: rdx = a sock_fprog (dw its length, dq where its instructions are). The
; current program gets it as its newest seccomp filter, on top of those it has. Each
; instruction is checked, and its code becomes an lx_secrun step (bit 7: X instead of
; k), so lx_secrun need not check anything. A filter must end in a RET.
lx_secset:
        UPTR rdx, lx_efault
        movzx ecx, word [rdx]
        mov rsi, [rdx + 8]
        dec ecx
        cmp ecx, LX_SECN        ; 1 to LX_SECN instructions
        jae lx_einval
        inc ecx
        UPTR rsi, lx_efault
        lea rdi, [lx_secf]      ; a free filter
        mov eax, LX_SECF
.f:     cmp dword [rdi], 0
        je .got
        add rdi, SECF_SIZE
        dec eax
        jnz .f
        mov rax, -12            ; ENOMEM
        ret
.got:   push rbx
        push r12
        mov rbx, rdi
        mov [rbx + 4], ecx
        lea rdi, [rbx + 16]
        xor r12d, r12d          ; r12 = the instruction
.i:     mov rax, [rsi + r12 * 8]
        mov [rdi + r12 * 8], rax
        lea r8, [lx_seccodes]
.c:     movzx edx, word [r8]
        cmp edx, 0xFFFF
        je .bad
        cmp dx, ax
        je .found
        add r8, 4
        jmp .c
.found: movzx edx, byte [r8 + 2]
        mov [rdi + r12 * 8], dx ; its step
        mov r9, rax
        shr r9, 32              ; k
        lea r10d, [rcx - 1]
        sub r10d, r12d          ; r10 = the instructions after it
        movzx edx, byte [r8 + 3]        ; what to check
        cmp dl, 1
        je .abs
        cmp dl, 2
        je .mem
        cmp dl, 3
        je .jc
        cmp dl, 4
        je .ja
        cmp dl, 5
        je .sh
        cmp dl, 6
        jne .ok
        test r9d, r9d           ; divide by k: not 0
        jz .bad
        jmp .ok
.abs:   cmp r9d, 64             ; a word of seccomp_data
        jae .bad
        test r9d, 3
        jnz .bad
        jmp .ok
.mem:   cmp r9d, 16             ; one of the 16 scratch words
        jae .bad
        jmp .ok
.jc:    movzx edx, byte [rdi + r12 * 8 + 2]     ; both ways stay in the filter
        cmp edx, r10d
        jae .bad
        movzx edx, byte [rdi + r12 * 8 + 3]
        cmp edx, r10d
        jae .bad
        jmp .ok
.ja:    cmp r9d, r10d
        jae .bad
        jmp .ok
.sh:    cmp r9d, 32
        jae .bad
.ok:    inc r12d
        cmp r12d, ecx
        jb .i
        movzx eax, byte [rdi + r12 * 8 - 8]     ; the last: a RET
        sub eax, 25
        cmp eax, 1
        ja .bad
        mov dword [rbx], 1      ; one user: this program
        mov rax, [lx_cur]
        mov rcx, [rax + P_SECF] ; the filter before it: this one takes over the
        mov [rbx + 8], rcx      ; program's reference to it
        mov [rax + P_SECF], rbx
        inc dword [lx_secn]
        xor eax, eax
        jmp .r
.bad:   mov rax, -22            ; EINVAL
.r:     pop r12
        pop rbx
        ret

%macro SECC 3                   ; a BPF code, its lx_secrun step, what lx_secset checks:
        dw %1                   ; 1 a word of seccomp_data, 2 a scratch word, 3 jt and jf,
        db %2, %3               ; 4 a jump of k, 5 a shift of k, 6 a divide by k
%endmacro
lx_seccodes:                    ; the codes a seccomp filter may use, as on Linux
        SECC 0x20, 0, 1         ; ld [k]
        SECC 0x80, 1, 0         ; ld len
        SECC 0x81, 2, 0         ; ldx len
        SECC 0x00, 3, 0         ; ld #k
        SECC 0x01, 4, 0         ; ldx #k
        SECC 0x60, 5, 2         ; ld M[k]
        SECC 0x61, 6, 2         ; ldx M[k]
        SECC 0x02, 7, 2         ; st M[k]
        SECC 0x03, 8, 2         ; stx M[k]
        SECC 0x04, 9, 0         ; add, sub, mul, div, or, and, lsh, rsh, neg, mod, xor k
        SECC 0x14, 10, 0
        SECC 0x24, 11, 0
        SECC 0x34, 12, 6
        SECC 0x44, 13, 0
        SECC 0x54, 14, 0
        SECC 0x64, 15, 5
        SECC 0x74, 16, 5
        SECC 0x84, 17, 0
        SECC 0x94, 18, 6
        SECC 0xA4, 19, 0
        SECC 0x0C, 9 + 128, 0   ; the same with X
        SECC 0x1C, 10 + 128, 0
        SECC 0x2C, 11 + 128, 0
        SECC 0x3C, 12 + 128, 0
        SECC 0x4C, 13 + 128, 0
        SECC 0x5C, 14 + 128, 0
        SECC 0x6C, 15 + 128, 0
        SECC 0x7C, 16 + 128, 0
        SECC 0x9C, 18 + 128, 0
        SECC 0xAC, 19 + 128, 0
        SECC 0x05, 20, 4        ; ja k
        SECC 0x15, 21, 3        ; jeq, jgt, jge, jset k
        SECC 0x25, 22, 3
        SECC 0x35, 23, 3
        SECC 0x45, 24, 3
        SECC 0x1D, 21 + 128, 3  ; the same with X
        SECC 0x2D, 22 + 128, 3
        SECC 0x3D, 23 + 128, 3
        SECC 0x4D, 24 + 128, 3
        SECC 0x06, 25, 0        ; ret k
        SECC 0x16, 26, 0        ; ret a
        SECC 0x07, 27, 0        ; tax
        SECC 0x87, 28, 0        ; txa
        dw 0xFFFF

; lx_secput: rdi = a seccomp filter, or 0. It has one user less; one with none is free,
; and gives up its reference to the filter before it. Changes rdi.
lx_secput:
        test rdi, rdi
        jz .r
        dec dword [rdi]
        jnz .r
        dec dword [lx_secn]
        mov rdi, [rdi + 8]
        jmp lx_secput
.r:     ret

; lx_secchk: rdi = the current program's newest seccomp filter, rax = its call, with
; lx_syscall's frame above the return address. CF clear: the call goes on, rax kept.
; CF set: rax = what the call gives back instead. A kill does not come back.
lx_secchk:
        push rax
        sub rsp, 64             ; seccomp_data, as Linux lays it out
        mov [rsp], eax          ; the call
        mov dword [rsp + 4], 0xC000003E ; AUDIT_ARCH_X86_64
        mov rcx, [rsp + 136]    ; where it was called from
        mov [rsp + 8], rcx
        mov rcx, [rsp + 120]    ; its arguments: rdi rsi rdx r10 r8 r9
        mov [rsp + 16], rcx
        mov rcx, [rsp + 112]
        mov [rsp + 24], rcx
        mov rcx, [rsp + 104]
        mov [rsp + 32], rcx
        mov rcx, [rsp + 80]
        mov [rsp + 40], rcx
        mov rcx, [rsp + 96]
        mov [rsp + 48], rcx
        mov rcx, [rsp + 88]
        mov [rsp + 56], rcx
        mov r8, rsp
        call lx_secrun
        add rsp, 64
        pop rcx                 ; the call
        mov edx, eax
        and edx, 0xFFFF0000
        cmp edx, 0x7FFF0000     ; ALLOW and LOG: it goes on
        je .go
        cmp edx, 0x7FFC0000
        je .go
        cmp edx, 0x00050000     ; ERRNO: it fails with the errno the filter gave
        je .err
        cmp edx, 0x00030000     ; TRAP: SIGSYS, and rax keeps the call, as on Linux
        je .trap
        cmp edx, 0x7FF00000     ; TRACE and USER_NOTIF: nobody listens, ENOSYS
        je .nosys
        cmp edx, 0x7FC00000
        je .nosys
        mov esi, 31             ; KILL_PROCESS, KILL_THREAD and the rest: SIGSYS ends
        jmp lx_die              ; the program
.go:    mov rax, rcx
        clc
        ret
.err:   movzx eax, ax
        cmp eax, 4095
        jbe .e
        mov eax, 4095
.e:     neg rax
        stc
        ret
.trap:  mov rax, [lx_cur]
        bts qword [rax + P_SIGP], 30
        mov rax, rcx
        stc
        ret
.nosys: mov rax, -38
        stc
        ret

; lx_secrun: rdi = a program's newest seccomp filter, r8 = a seccomp_data. eax = what
; its filters say: of their answers, the one Linux ranks first (the lowest action as a
; signed number, the newest filter's on a tie). Changes rcx rdx rsi rdi r9 r10.
lx_secrun:
        push r12
        mov r12d, 0x7FFF0000    ; ALLOW, until a filter says otherwise
        sub rsp, 64             ; the 16 scratch words
.flt:   lea rsi, [rdi + 16]
        xor eax, eax            ; A
        xor r9d, r9d            ; X
        mov ecx, 8
.z:     mov [rsp + rcx * 8 - 8], rax
        dec ecx
        jnz .z
.step:  movzx ecx, byte [rsi]
        mov r10d, [rsi + 4]     ; k
        btr ecx, 7              ; bit 7: X instead of k
        jnc .k
        mov r10d, r9d
.k:     jmp [.tab + rcx * 8]
.tab:   dq .b_ldabs, .b_ldlen, .b_ldxlen, .b_ldimm, .b_ldximm, .b_ldmem, .b_ldxmem
        dq .b_st, .b_stx, .b_add, .b_sub, .b_mul, .b_div, .b_or, .b_and, .b_lsh
        dq .b_rsh, .b_neg, .b_mod, .b_xor, .b_ja, .b_jeq, .b_jgt, .b_jge, .b_jset
        dq .b_retk, .done, .b_tax, .b_txa
.b_ldabs: mov eax, [r8 + r10]
        jmp .next
.b_ldlen: mov eax, 64
        jmp .next
.b_ldxlen: mov r9d, 64
        jmp .next
.b_ldimm: mov eax, r10d
        jmp .next
.b_ldximm: mov r9d, r10d
        jmp .next
.b_ldmem: mov eax, [rsp + r10 * 4]
        jmp .next
.b_ldxmem: mov r9d, [rsp + r10 * 4]
        jmp .next
.b_st:  mov [rsp + r10 * 4], eax
        jmp .next
.b_stx: mov [rsp + r10 * 4], r9d
        jmp .next
.b_add: add eax, r10d
        jmp .next
.b_sub: sub eax, r10d
        jmp .next
.b_mul: imul eax, r10d
        jmp .next
.b_div: test r10d, r10d         ; by X = 0: the filter says 0, as on Linux
        jz .zero
        xor edx, edx
        div r10d
        jmp .next
.b_or:  or eax, r10d
        jmp .next
.b_and: and eax, r10d
        jmp .next
.b_lsh: mov ecx, r10d
        shl eax, cl
        jmp .next
.b_rsh: mov ecx, r10d
        shr eax, cl
        jmp .next
.b_neg: neg eax
        jmp .next
.b_mod: test r10d, r10d
        jz .zero
        xor edx, edx
        div r10d
        mov eax, edx
        jmp .next
.b_xor: xor eax, r10d
        jmp .next
.b_ja:  lea rsi, [rsi + r10 * 8]
        jmp .next
.b_jeq: cmp eax, r10d
        je .jt
        jmp .jf
.b_jgt: cmp eax, r10d
        ja .jt
        jmp .jf
.b_jge: cmp eax, r10d
        jae .jt
        jmp .jf
.b_jset: test eax, r10d
        jnz .jt
.jf:    movzx ecx, byte [rsi + 3]
        lea rsi, [rsi + rcx * 8]
        jmp .next
.jt:    movzx ecx, byte [rsi + 2]
        lea rsi, [rsi + rcx * 8]
        jmp .next
.b_tax: mov r9d, eax
        jmp .next
.b_txa: mov eax, r9d
.next:  add rsi, 8
        jmp .step
.zero:  xor eax, eax
        jmp .done
.b_retk: mov eax, r10d
.done:  mov ecx, eax            ; keep the answer Linux ranks first
        and ecx, 0xFFFF0000
        mov edx, r12d
        and edx, 0xFFFF0000
        cmp ecx, edx
        jge .keep
        mov r12d, eax
.keep:  mov rdi, [rdi + 8]      ; the filter before it
        test rdi, rdi
        jnz .flt
        mov eax, r12d
        add rsp, 64
        pop r12
        ret

lx_archprctl:                   ; arch_prctl(code, addr): ARCH_SET_FS only
        cmp edi, 0x1002
        jne lx_einval
        mov rax, [lx_cur]
        mov [rax + P_FS], rsi
        mov rax, rsi
        call lx_setfs
        xor eax, eax
        ret

; lx_setfs: rax = the FS base to load. Keeps rdi and rsi.
lx_setfs:
        mov [lx_fsnow], rax
        mov rdx, rax
        shr rdx, 32
        mov ecx, 0xC0000100     ; MSR_FS_BASE
        wrmsr
        ret

lx_random:                      ; getrandom(buf, n, flags): bytes from RDRAND, or on a CPU
        mov eax, 1 << 25        ; 32 MiB a call at most, as on Linux: no interrupt
        cmp rsi, rax            ; comes in while it fills
        cmova rsi, rax
        mov rcx, rsi            ; without it xorshift bytes from the clock, which a
        cmp byte [lx_hwrand], 0 ; watcher could guess
        jne lx_hwrandom
        rdtsc
        shl rdx, 32
        or rax, rdx
        xor rax, [lx_seed]
.b:     test rcx, rcx
        jz .d
        mov rdx, rax
        shl rdx, 13
        xor rax, rdx
        mov rdx, rax
        shr rdx, 7
        xor rax, rdx
        mov rdx, rax
        shl rdx, 17
        xor rax, rdx
        stosb
        dec rcx
        jmp .b
.d:     mov [lx_seed], rax
        mov rax, rsi
        ret

lx_hwrandom:                    ; rcx bytes from RDRAND to rdi, 8 at a time
        cmp rcx, 8
        jb .tail
        call lx_rdrand
        stosq
        sub rcx, 8
        jmp lx_hwrandom
.tail:  test rcx, rcx
        jz .done
        call lx_rdrand
.b:     stosb
        shr rax, 8
        dec rcx
        jnz .b
.done:  mov rax, rsi
        ret

lx_rdrand:                      ; rax = 8 bytes from RDRAND. It may say "none yet" for a
        cmp byte [lx_hwrand], 0 ; (a CPU without it would fault on the instruction)
        je .clk
        mov edx, 10             ; moment, so ask up to 10 times, as Intel says
.a:     rdrand rax
        jc .r
        dec edx
        jnz .a
.clk:   rdtsc                   ; still none: the clock, mixed with the last state
        shl rdx, 32
        or rax, rdx
        xor rax, [lx_seed]
        mov [lx_seed], rax
.r:     ret

lx_rmdir:                       ; rmdir(path): an empty folder goes, as unlink
        call lx_findf
        test rax, rax
        jz lx_enoent
        cmp rax, lx_fent
        je fuse_rmdir           ; a FUSE program's
        cmp dword [rax + 16], DIR
        jne lx_enotdir
        cmp word [rax + 24], "/"
        je .busy                ; / itself stays
        lea rdx, [lx_files]
.walk:  cmp qword [rdx], 0
        je .gone
        lea rsi, [rax + 24]     ; does a name start with the folder's path, then /?
        lea rdi, [rdx + 24]
.c:     mov cl, [rsi]
        test cl, cl
        jz .end
        cmp cl, [rdi]
        jne .next
        inc rsi
        inc rdi
        jmp .c
.end:   cmp byte [rdi], '/'
        je .full
.next:  add rdx, [rdx]
        jmp .walk
.gone:  mov byte [rax + 24], 0
        lea rsi, [lx_pbuf]
        call lx_tomb
        lea rsi, [lx_pbuf]
        mov edx, 0x40000200     ; inotify: IN_DELETE of a folder, and its own watches end
        xor ecx, ecx
        call lx_inoev
        call lx_inself
        jmp lx_zero
.full:  mov rax, -39            ; ENOTEMPTY
        ret
.busy:  mov rax, -16            ; EBUSY
        ret

lx_uname:                       ; uname(buf): six names of 65 bytes each
        mov rdx, rdi
        mov ecx, 6 * 65
        xor eax, eax
        rep stosb
        lea rsi, [lx_uts]
        mov rdi, rdx
        mov ecx, 6
.f:     push rdi
.c:     lodsb
        stosb
        test al, al
        jnz .c
        pop rdi
        add rdi, 65
        dec ecx
        jnz .f
        xor eax, eax
        ret
lx_rusage:                      ; getrusage(who, usage): the CPU time of the program
        mov r9d, edi            ; that owns this one's memory, in its code and in its
        mov rdi, rsi            ; system calls, and the memory it holds as its most.
        mov ecx, 144 / 8        ; Its children count nothing.
        xor eax, eax
        rep stosq
        cmp r9d, -1             ; RUSAGE_CHILDREN
        je .r
        call lx_owner
        mov rax, [rcx + P_UT]
        call .tv
        add rsi, 16
        mov rax, [rcx + P_ST]
        call .tv
        mov eax, [rcx + P_HELD]
        shl rax, 11             ; 2 MiB pieces, in KiB
        mov [rsi + 16], rax     ; ru_maxrss
        xor eax, eax
.r:     ret
.tv:    imul rax, rax, 10000    ; ticks of 10 ms, as seconds and us
        xor edx, edx
        mov r8d, 1000000
        div r8
        mov [rsi], rax
        mov [rsi + 8], rdx
        ret

lx_getaff:                      ; sched_getaffinity(pid, len, mask): one CPU, as nproc says
        lea eax, [rsi - 1]      ; len: 8 bytes or more, in whole eights
        and eax, 7
        cmp eax, 7
        jne lx_einval
        test esi, esi
        jz lx_einval
        mov qword [rdx], 1
        mov eax, 8              ; the bytes written
        ret

lx_sysinfo:                     ; sysinfo(info): time since boot, memory in bytes
        mov r8, rdi
        mov ecx, 112 / 8
        xor eax, eax
        rep stosq
        mov rax, [lx_now]
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov [r8], rax           ; uptime
        mov rax, [lx_total]
        shl rax, 21
        mov [r8 + 32], rax      ; totalram
        call lx_freepcs
        shl rax, 21
        mov [r8 + 40], rax      ; freeram: the pieces not handed out
        mov dword [r8 + 104], 1 ; mem_unit
        xor eax, eax
        ret
lx_freepcs:                     ; eax = the 2 MiB pieces not handed out
        xor eax, eax
        xor ecx, ecx
.f:     popcnt rdx, [lx_free + rcx * 8]
        add eax, edx
        inc ecx
        cmp ecx, 32768 / 64
        jb .f
        ret

; lx_statfs: statfs(path, buf) and fstatfs(fd, buf): the room for files, in 4 KiB blocks.
; Files live in lx_ram (4 GiB at most) and may not take the last LX_KEEP pieces, so free
; is what lx_mem would still give. Every path gets the same answer: there is one store.
lx_statfs:
        mov r8, rsi
        mov rdi, rsi
        mov ecx, 120 / 8
        xor eax, eax
        rep stosq
        xor ecx, ecx            ; ecx = the pieces files have
        xor edx, edx
.c:     mov eax, [lx_rampd + rdx * 8]
        and eax, 1
        add ecx, eax
        inc edx
        cmp edx, LX_PCS
        jb .c
        push rcx
        call lx_freepcs
        pop rcx
        sub eax, LX_KEEP
        jns .k
        xor eax, eax
.k:     mov edx, LX_PCS
        sub edx, ecx            ; the pieces lx_ram still has room for
        cmp eax, edx
        jbe .f
        mov eax, edx
.f:     shl rax, 9              ; a 2 MiB piece is 512 blocks
        mov [r8 + 24], rax      ; free blocks
        mov [r8 + 32], rax      ; and those a program may take
        shl rcx, 9
        add rax, rcx
        mov [r8 + 16], rax      ; all blocks
        mov qword [r8], 0x01021994      ; the type: tmpfs
        mov qword [r8 + 8], 4096        ; the block size
        mov qword [r8 + 64], 255        ; the longest name
        mov qword [r8 + 72], 4096
        xor eax, eax
        ret

lx_uts: db "Linux", 0, "brix", 0, "6.1.0", 0, "#1 Brix OS ", VERSION, 0, "x86_64", 0, "(none)", 0

; lx_reboot: reboot(magic, magic2, what): save the files that changed, wait until the
; disk has them, then start the machine again or switch it off.
lx_reboot:
        mov rax, [lx_cur]       ; root only
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        cmp edi, 0xfee1dead
        jne lx_einval
        cmp esi, 672274793      ; the second magic: one of four dates
        je .m
        cmp esi, 85072278
        je .m
        cmp esi, 369367448
        je .m
        cmp esi, 537993216
        jne lx_einval
.m:     xor eax, eax            ; 0: start again
        cmp edx, 0x01234567     ; RESTART
        je .go
        mov al, 2               ; 2: switch off
        cmp edx, 0x4321FEDC     ; POWER_OFF
        je .go
        cmp edx, 0xCDEF0123     ; HALT: off as well
        je .go
        cmp edx, 0x89ABCDEF     ; Ctrl-Alt-Del on or off: nothing to do
        je lx_zero
        test edx, edx
        jz lx_zero
        jmp lx_einval
.go:    push rax
        call fuse_stop          ; programs that serve folders write their last and end
        call lx_sync            ; a disk that fails meanwhile takes no more anyway
.b:     cmp byte [lx_fbusy], 0  ; a timed save may have begun since: the power goes
        je .off                 ; between two saves, never inside one
        mov rax, [lx_now]
        add rax, 10             ; look again in 10 ms
        call lx_nap
        jmp .b
.off:   pop rdi
        jmp power

; lx_sync: sync, syncfs. Wait until the disk has every change made
; before the call: the save after the one that runs now, which may have missed some.
lx_sync:
        cmp qword [lx_dnext], 0
        jne .disk
        cmp byte [lx_dfail], 0
        je lx_zero              ; no disk: the files live in memory only
        mov rax, -5             ; the disk failed: EIO, each time
        ret
.disk:
        push rbx
        mov ebx, [lx_saves]
        inc ebx                 ; ebx = the save this call waits for
        cmp byte [lx_fbusy], 0
        je .want
        inc ebx
.want:  cmp ebx, [lx_swant]
        jbe .go
        mov [lx_swant], ebx
.go:    cmp byte [lx_fbusy], 0
        jne .w                  ; the save that runs starts the next when it ends
        call lx_flush           ; with nothing to save, it ends here and now
.w:     cmp [lx_saves], ebx
        jae .ok
        cmp qword [lx_dnext], 0
        je .eio                 ; the disk failed
        call lx_sleep
        jmp .w
.ok:    pop rbx
        xor eax, eax
        ret
.eio:   pop rbx
        mov rax, -5             ; EIO
        ret

lx_randread:                    ; read /dev/urandom: the same bytes as getrandom
        mov rdi, rsi
        mov rsi, rdx
        cmp qword [rax + F_A], 1
        jne lx_random
        mov rcx, rsi            ; /dev/zero: zeros
        xor eax, eax
        cld
        rep stosb
        mov rax, rsi
        ret

lx_fork:                        ; fork: a copy of the program, which gets 0
        call lx_newproc
        test rax, rax
        jz lx_eagain
        mov rcx, [lx_cur]       ; the copy's kernel stack: this one, from here to its
        mov rdx, [rcx + P_KTOP] ; top (lx_syscall's registers), then a frame for
        sub rdx, rsp            ; lx_enter: where it goes on, six registers
        mov rdi, [rax + P_KTOP]
        sub rdi, rdx
        push rdi
        mov rsi, rsp
        add rsi, 8
        mov rcx, rdx
        shr rcx, 3
        cld
        rep movsq
        pop rdi
        lea rcx, [.child]
        mov [rdi - 8], rcx
        mov [rdi - 16], rbx
        mov [rdi - 24], rbp
        mov [rdi - 32], r12
        mov [rdi - 40], r13
        mov [rdi - 48], r14
        mov [rdi - 56], r15
        sub rdi, 56
        mov [rax + P_RSP], rdi
        mov rdi, rax
        FPSAVE [rdi + P_FX]
        jmp lx_copy
.child: xor eax, eax
        ret

lx_clone:                       ; clone(flags, stack, ptid, ctid, tls)
        test edi, 0x100         ; CLONE_VM: it runs in this memory; else a copy, as fork
        jz lx_fork
        test rsi, rsi
        jz lx_fork
        test edi, 0x80000       ; CLONE_SETTLS: the FS base, which must be the program's
        jz .ck1
        UPTR r8, lx_efault
.ck1:   test edi, 0x200000      ; CLONE_CHILD_CLEARTID: zeroed when the thread ends
        jz .ck2
        UPTR r10, lx_efault
.ck2:   test edi, 0x100000      ; CLONE_PARENT_SETTID: written now
        jz .ck3
        UPTR rdx, lx_efault
        mov eax, [rdx]          ; touched now: a bad address ends the caller before the
.ck3:   push rbx                ; new thread holds a slot and files
        push r12
        push r13
        lea r12, [rsp + 32]     ; what lx_syscall saved: r10 r9 r8 rdx rsi rdi r11 rcx
        call lx_newproc
        test rax, rax
        jz .full
        mov rbx, rax
        mov r13, [lx_cur]
        mov rax, [r13 + P_PD]
        mov [rbx + P_PD], rax
        mov rsi, [r13 + P_FILES]
        test dword [r12 + 40], 0x400    ; CLONE_FILES: one fd table for both
        jz .own
        mov [rbx + P_FILES], rsi
        jmp .cwd
.own:   mov rdi, rbx
        call lx_fdcopy
.cwd:   lea rsi, [r13 + P_CWD]  ; folder, name, FS base
        lea rdi, [rbx + P_CWD]
        mov ecx, P_FUTEX - P_CWD
        rep movsb
        mov rax, [r13 + P_ARGA]
        mov [rbx + P_ARGA], rax
        mov eax, [r13 + P_ARGN]
        mov [rbx + P_ARGN], eax
        mov eax, [r13 + P_PGID]
        mov [rbx + P_PGID], eax
        mov eax, [r13 + P_FLAGS]
        and eax, 1
        mov [rbx + P_FLAGS], eax
        mov edi, [r12 + 40]     ; the flags
        test edi, 0x10000       ; CLONE_THREAD: one more thread of this program
        jz .tls
        mov eax, [r13 + P_TGID]
        mov [rbx + P_TGID], eax
        mov eax, [r13 + P_PPID]
        mov [rbx + P_PPID], eax
.tls:   test edi, 0x80000       ; CLONE_SETTLS
        jz .ctid
        mov rax, [r12 + 16]
        mov [rbx + P_FS], rax
.ctid:  test edi, 0x200000      ; CLONE_CHILD_CLEARTID
        jz .ptid
        mov rax, [r12]
        mov [rbx + P_CTID], rax
.ptid:  mov eax, [rbx + P_PID]
        test edi, 0x100000      ; CLONE_PARENT_SETTID
        jz .stack
        mov rcx, [r12 + 24]
        mov [rcx], eax
.stack: mov rdi, [rbx + P_KTOP] ; on its kernel stack: its own stack pointer, this
        mov rax, [r12 + 32]     ; call's saved registers, then a frame for lx_enter
        mov [rdi - 8], rax
        sub rdi, 80
        lea rsi, [r12 - 8]
        mov ecx, 9
        rep movsq
        sub rdi, 128
        lea rax, [lx_fork.child]
        mov [rdi + 48], rax
        mov rax, [rsp + 16]     ; the program's rbx, r12 and r13, pushed above
        mov [rdi + 40], rax
        mov [rdi + 32], rbp
        mov rax, [rsp + 8]
        mov [rdi + 24], rax
        mov rax, [rsp]
        mov [rdi + 16], rax
        mov [rdi + 8], r14
        mov [rdi], r15
        mov [rbx + P_RSP], rdi
        FPSAVE [rbx + P_FX]
        mov dword [rbx + P_STATE], RUN
        mov eax, [rbx + P_PID]
        test dword [r12 + 40], 0x4000   ; CLONE_VFORK: wait until it runs execve or ends,
        jz .r                   ; since it runs on a stack the caller frees after
        or dword [rbx + P_FLAGS], 4
        mov r13d, eax
.vw:    cmp [rbx + P_PID], r13d
        jne .vd
        mov ecx, [rbx + P_STATE]
        dec ecx
        cmp ecx, 1              ; RUN or SLEEP
        ja .vd
        test dword [rbx + P_FLAGS], 4
        jz .vd
        call lx_sleep
        jmp .vw
.vd:    mov eax, r13d
        jmp .r
.full:  mov rax, -11            ; EAGAIN
.r:     pop r13
        pop r12
        pop rbx
        ret

lx_futex:                       ; futex(addr, op, val, timeout): wait on a word, or wake
        mov eax, esi
        and eax, 0x7F           ; without FUTEX_PRIVATE_FLAG and FUTEX_CLOCK_REALTIME
        cmp eax, 1              ; FUTEX_WAKE
        je lx_fwakeu
        cmp eax, 10             ; FUTEX_WAKE_BITSET
        je lx_fwakeu
        cmp eax, 3              ; FUTEX_REQUEUE and CMP_REQUEUE: all that wait on the
        je .req                 ; word wake, and look again. musl's
        cmp eax, 4              ; pthread_cond_broadcast has no other way: with ENOSYS
        jne .nreq               ; the later waiters could sleep for ever
        UPTR rdi, lx_efault
        cmp [rdi], r9d          ; CMP_REQUEUE: only if the word still says so
        jne lx_eagain
.req:   mov edx, 0x7FFFFFFF
        jmp lx_fwakeu
.nreq:
        test eax, eax           ; FUTEX_WAIT: the timeout counts from now
        je .wait
        cmp eax, 9              ; FUTEX_WAIT_BITSET: the timeout is a clock time
        jne .nosys
.wait:  test r10, r10           ; a timeout, if any, must be in the program's room
        jz .wt
        UPTR r10, lx_efault
.wt:    cmp [rdi], edx
        jne lx_eagain
        push rbx
        push r12
        xor ebx, ebx            ; rbx = when to give up (ms since boot), 0 for never
        test r10, r10
        jz .go
        mov r12d, esi
        call lx_fresh
        mov rax, [r10 + 8]
        add rax, 999999         ; rounded up, or it gives up too soon and asks again
        xor edx, edx
        mov ecx, 1000000
        div rcx
        imul rbx, [r10], 1000
        add rbx, rax
        test r12d, 0x7F
        jnz .abs
        add rbx, [lx_now]
        jmp .lim
.abs:   test r12d, 256          ; FUTEX_CLOCK_REALTIME: a time since 1970
        jz .lim
        imul rax, [lx_epoch], 1000
        sub rbx, rax
        jg .lim
        mov ebx, 1              ; a time before the boot: past already, not "never"
.lim:   or rbx, 1               ; never 0, which means no limit
.go:    mov rax, [lx_cur]
        mov [rax + P_FUTEX], rdi
.nap:   call lx_sigready        ; a signal ends the wait, as on Linux
        jnz .intr
        mov rax, 1 << 63        ; no channel wakes it: lx_fwake, a signal or its time
        mov [lx_wmask], rax
        mov rax, rbx
        call lx_nap
        mov rax, [lx_cur]
        cmp qword [rax + P_FUTEX], 0
        je .woke
        test rbx, rbx
        jz .nap
        cmp [lx_now], rbx
        jb .nap
        mov qword [rax + P_FUTEX], 0
        mov rax, -110           ; ETIMEDOUT
        jmp .out
.intr:  mov rax, [lx_cur]
        mov qword [rax + P_FUTEX], 0
        mov rax, -4             ; EINTR
        jmp .out
.woke:  xor eax, eax
.out:   pop r12
        pop rbx
        ret
.nosys: mov rax, -38
        ret

; lx_fwake: rdi = a futex word, edx = how many may wake. rax = how many did.
; lx_fwakeu: the same from the futex call, esi = its op. Without FUTEX_PRIVATE_FLAG the
; word may lie in memory two programs share: there the waiter's word is the same when
; it is the same byte of the machine's memory. Before, such a waiter never woke.
lx_fwakeu:
        xor r10d, r10d
        test esi, 128
        jnz lx_fwake.in
        mov rax, [lx_cur]
        mov rax, [rax + P_PD]
        call lx_phys
        mov r10, rax
        jmp lx_fwake.in
lx_fwake:
        xor r10d, r10d          ; r10 = the word's place in the machine's memory, or 0
.in:    mov r8, [lx_cur]
        mov r8, [r8 + P_PD]
        xor eax, eax
        lea rcx, [lx_procs]
        mov r9, [lx_pend]
.f:     cmp eax, edx
        jae .d
        cmp dword [rcx + P_STATE], 0
        je .n
        cmp [rcx + P_PD], r8
        jne .oth
        cmp [rcx + P_FUTEX], rdi
        jne .n
        jmp .hit
.oth:   test r10, r10           ; another program's thread: only for a shared word
        jz .n
        cmp qword [rcx + P_FUTEX], 0
        je .n
        push rax
        push rcx
        push rdi
        mov rdi, [rcx + P_FUTEX]
        mov rax, [rcx + P_PD]
        call lx_phys
        cmp rax, r10
        pop rdi
        pop rcx
        pop rax
        jne .n
.hit:   mov qword [rcx + P_FUTEX], 0
        inc eax
        cmp dword [rcx + P_STATE], SLEEP        ; only the threads it wakes run
        jne .n
        mov dword [rcx + P_STATE], RUN
.n:     add rcx, P_SIZE
        cmp rcx, r9
        jb .f
.d:     test eax, eax
        jz .r
        push rax
        call lx_kick
        pop rax
.r:     ret

; lx_copy: rdi = a new program. Copy the current one into it. rax = its pid, or
; -ENOMEM.
lx_copy:
        push rbx
        push r12
        push r13
        mov rbx, rdi
        mov r12, [lx_cur]
        mov r8, [r12 + P_PD]
        mov r9, [rbx + P_PD]
        xor r13d, r13d          ; each GiB that has a page directory
.g:     mov r10, [r8 + r13 * 8]
        test r10, r10
        jz .gn
        call lx_pdpage
        test rax, rax
        jz .nomem
        mov r11, rax
        or rax, 7
        mov [r9 + r13 * 8], rax
        mov rax, PHYS
        add r11, rax
        and r10, -4096
        add r10, rax
        xor edx, edx            ; each 2 MiB piece with memory: a copy
.s:     mov rsi, [r10 + rdx * 8]
        test rsi, rsi
        jz .sn
        test esi, SHARED        ; shared memory stays shared
        jnz .sh
        call lx_chunk
        test rax, rax
        jz .nomem
        inc dword [rbx + P_HELD]
        mov rdi, rax
        or rax, 0x87
        test rsi, rsi           ; no code in it (the stack): nor in the copy
        jns .keepnx
        bts rax, 63
.keepnx: mov [r11 + rdx * 8], rax
        btr rsi, 63
        and rsi, -0x200000
        mov rcx, PHYS
        add rsi, rcx
        add rdi, rcx
        mov ecx, 0x200000 / 8
        rep movsq
.sn:    inc edx
        cmp edx, 512
        jb .s
        jmp .gn
.sh:    mov [r11 + rdx * 8], rsi
        mov rax, rsi
        call lx_shfind
        test rax, rax
        jz .sn
        inc dword [rax + MO_REFS]
        jmp .sn
.gn:    inc r13d
        cmp r13d, LX_GIB
        jb .g
        call lx_owner
        call ho_copy
        mov rax, [rcx + P_BRK]
        mov [rbx + P_BRK], rax
        mov rax, [rcx + P_IMG]
        mov [rbx + P_IMG], rax
        mov rax, [r12 + P_ARGA]
        mov [rbx + P_ARGA], rax
        mov eax, [r12 + P_ARGN]
        mov [rbx + P_ARGN], eax
        mov eax, [r12 + P_FLAGS]
        and eax, 1
        mov [rbx + P_FLAGS], eax
        mov eax, [r12 + P_PGID]
        mov [rbx + P_PGID], eax
        mov rsi, [r12 + P_FILES]        ; its files: the same ones, shared
        mov rdi, rbx
        call lx_fdcopy
        lea rsi, [r12 + P_CWD]  ; folder and name
        lea rdi, [rbx + P_CWD]
        mov ecx, P_FX - P_CWD
        rep movsb
        mov dword [rbx + P_STATE], RUN
        mov eax, [rbx + P_PID]
        jmp .r
.nomem: mov rdi, rbx
        call lx_wipe
        mov rdi, [rbx + P_SECF]
        call lx_secput
        mov dword [rbx + P_STATE], 0
        mov rax, -12
.r:     pop r13
        pop r12
        pop rbx
        ret

lx_wait4:                       ; wait4(pid, status, options)
        push rbx
        push r12
        push r13
        mov ebx, edi
        mov r12, rsi
        mov r13d, edx
.look:  mov rdx, [lx_cur]
        mov edx, [rdx + P_TGID]
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
        xor r8d, r8d            ; r8 = it has children
.p:     cmp dword [rax + P_STATE], 0
        je .n
        cmp [rax + P_PPID], edx
        jne .n
        test ebx, ebx
        jle .any
        cmp [rax + P_PID], ebx
        jne .n
.any:   inc r8d
        cmp dword [rax + P_STATE], ENDED
        je .got
.n:     add rax, P_SIZE
        cmp rax, rcx
        jb .p
        test r8d, r8d
        jz .none
        xor eax, eax
        test r13d, 1            ; WNOHANG
        jnz .out
        call lx_sleep
        jmp .look
.got:   mov dword [rax + P_STATE], 0
        test r12, r12
        jz .ns
        mov ecx, [rax + P_STATUS]
        mov [r12], ecx
.ns:    mov eax, [rax + P_PID]
        jmp .out
.none:  mov rax, -10            ; ECHILD
.out:   pop r13
        pop r12
        pop rbx
        ret

lx_waitid:                      ; waitid(idtype, id, info, options): info may be 0. glibc's
        push rbx                ; posix_spawn collects a child that could not start this way
        push r12
        push r13
        push r14
        mov ebx, esi
        mov r12, rdx
        mov r13d, r10d
        mov r14d, edi           ; 0 any, 1 one program, 2 a group; 3, a pidfd, is not here
        cmp edi, 2
        ja .bad
        test r13d, 4            ; WEXITED: programs here only end, they never stop
        jz .bad
        cmp edi, 2
        jne .look
        test ebx, ebx
        jnz .look
        mov rax, [lx_cur]
        mov ebx, [rax + P_PGID] ; group 0: the caller's
.look:  mov rdx, [lx_cur]
        mov edx, [rdx + P_TGID]
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
        xor r8d, r8d            ; r8 = it has such children
.p:     cmp dword [rax + P_STATE], 0
        je .n
        cmp [rax + P_PPID], edx
        jne .n
        cmp r14d, 1
        jb .any
        mov r9d, [rax + P_PID]
        je .id
        mov r9d, [rax + P_PGID]
.id:    cmp r9d, ebx
        jne .n
.any:   inc r8d
        cmp dword [rax + P_STATE], ENDED
        je .got
.n:     add rax, P_SIZE
        cmp rax, rcx
        jb .p
        test r8d, r8d
        mov eax, -10            ; ECHILD
        jz .err
        test r13d, 1            ; WNOHANG: none has ended, so signal and pid read 0
        jnz .hang
        call lx_sleep
        jmp .look
.hang:  xor eax, eax
        test r12, r12
        jz .out
        mov [r12], eax
        mov [r12 + 16], rax
        jmp .out
.got:   test r12, r12
        jz .free
        mov qword [r12], 17     ; SIGCHLD, no error
        mov edx, [rax + P_STATUS]
        mov ecx, 1              ; CLD_EXITED, with its code
        mov r8d, edx
        shr r8d, 8
        and r8d, 0xFF
        test dl, 0x7F
        jz .st
        mov ecx, 2              ; CLD_KILLED, with the signal
        mov r8d, edx
        and r8d, 0x7F
.st:    mov [r12 + 8], rcx
        mov ecx, [rax + P_PID]
        mov [r12 + 16], ecx
        mov ecx, [rax + P_UID]
        mov [r12 + 20], ecx
        mov [r12 + 24], r8
.free:  test r13d, 1 << 24      ; WNOWAIT: it stays to be collected
        jnz .ok
        mov dword [rax + P_STATE], 0
.ok:    xor eax, eax
        jmp .out
.bad:   mov eax, -22
.err:   cdqe
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_exit:                        ; exit(code): a thread ends alone, a program with its threads
        movzx esi, dil
        shl esi, 8
        mov rax, [lx_cur]
        mov ecx, [rax + P_TGID]
        cmp ecx, [rax + P_PID]
        je lx_die
        mov rdi, [rax + P_CTID] ; its tid word goes to 0, and whoever waits on it wakes
        test rdi, rdi
        jz .end
        mov dword [rdi], 0
        push rsi
        mov edx, -1
        call lx_fwake
        pop rsi
.end:   lea rsp, [lx_kstack_top]
        mov rdi, [lx_cur]
        call lx_end
        jmp lx_host
lx_exitgrp:                     ; exit_group(code)
        movzx esi, dil
        shl esi, 8
lx_die: lea rsp, [lx_kstack_top]        ; esi = how it ended; off its stack, which goes
        mov rdi, [lx_cur]
        call lx_endgrp
        jmp lx_host

; lx_endgrp: rdi = a program, esi = how it ended. Its other threads end, then it.
lx_endgrp:
        push rbx
        push r12
        push r13
        mov rbx, rdi
        mov r12d, esi
        lea r13, [lx_procs]
.k:     cmp r13, rbx
        je .n
        mov eax, [r13 + P_STATE]
        dec eax
        cmp eax, 1              ; RUN or SLEEP
        ja .n
        mov eax, [r13 + P_TGID]
        cmp eax, [rbx + P_TGID]
        jne .n
        mov rdi, r13
        mov esi, r12d
        call lx_end
.n:     add r13, P_SIZE
        mov rax, [lx_pend]
        cmp r13, rax
        jb .k
        mov rdi, rbx
        mov esi, r12d
        mov r13d, [rbx + P_TGID]
        call lx_end
        mov edi, r13d
        call lx_dreap
        mov edi, r13d
        call lx_greap
        pop r13
        pop r12
        pop rbx
        ret

lx_tgkill:                      ; tgkill(program, thread, signal): that one thread
        test esi, esi
        jle lx_einval
        mov edi, esi
        mov esi, edx
lx_tkill:                       ; tkill(thread, signal). Bit 31 of the signal tells
        bts esi, 31             ; lx_kill that one thread is meant
        jmp lx_skill            ; with kill's rule for a program that gave root up

; lx_killgrp: kill(0 or -group, signal), esi checked. Each program in the group gets
; the signal as from kill, the caller last, as its own may end it. kill(-1): ignored.
lx_killgrp:
        cmp edi, -1
        je lx_zero
        mov rax, [lx_cur]
        neg edi
        jnz .g
        mov edi, [rax + P_PGID] ; 0: the caller's group
.g:     push rbx
        push r12
        push r13
        push r14
        mov r12d, edi           ; r12 = the group
        mov r13d, esi           ; r13 = the signal
        mov r14d, [rax + P_TGID]        ; r14 = the caller
        lea rbx, [lx_procs]
.p:     mov eax, [rbx + P_STATE]
        dec eax
        cmp eax, 1              ; RUN or SLEEP
        ja .n
        mov eax, [rbx + P_PID]
        cmp eax, [rbx + P_TGID]
        jne .n                  ; a thread: its program gets it
        cmp eax, r14d
        je .n
        cmp [rbx + P_PGID], r12d
        jne .n
        mov edi, eax
        mov esi, r13d
        call lx_kill
.n:     add rbx, P_SIZE
        mov rax, [lx_pend]
        cmp rbx, rax
        jb .p
        mov edi, r14d
        mov esi, r13d
        mov rax, [lx_cur]
        cmp [rax + P_PGID], r12d
        pop r14
        pop r13
        pop r12
        pop rbx
        jne lx_zero
        jmp lx_kill             ; the caller is in it too

lx_skill:                       ; kill(pid, signal) from a program: one that gave root
        mov rax, [lx_cur]       ; up may signal only programs with its own id, and no
        mov ecx, [rax + P_UID]  ; group
        test ecx, ecx
        jz lx_kill
        test edi, edi
        jle lx_eperm
        push rcx
        call lx_proc
        pop rcx
        test rax, rax
        jz lx_kill              ; none: lx_kill says so
        cmp [rax + P_UID], ecx
        jne lx_eperm
        jmp lx_kill

lx_noattr:
        mov rax, -61            ; ENODATA
        ret

; lx_there: kill(pid, 0) only asks whether pid is there: running, waiting, or ended and
; not yet waited for. A shell's `kill -0` finds out this way that a program has ended.
lx_there:
        test edi, edi
        jle lx_zero             ; a group
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
.p:     cmp dword [rax + P_STATE], 0
        je .n
        cmp [rax + P_PID], edi
        je lx_zero
.n:     add rax, P_SIZE
        cmp rax, rcx
        jb .p
        mov rax, -3             ; ESRCH
        ret

lx_kill:                        ; kill(pid, signal): the handler the program set runs at
        btr esi, 31             ; (from tkill: for that one thread)
        setc [lx_kthr]
        test esi, esi           ; its next system call; with none, the four below are
        jz lx_there             ; ignored and any other ends it
        cmp esi, 64
        ja lx_einval
        test edi, edi
        jle lx_killgrp          ; 0 or -N: a group of programs
        push rsi
        call lx_proc
        pop rsi
        test rax, rax
        jz .srch
        cmp esi, 18             ; SIGCONT: a stopped program goes on, whatever its
        jne .nc                 ; handler says
        push rax
        push rsi
        xor edx, edx
        call lx_halt
        call lx_kick
        pop rsi
        pop rax
.nc:    lea ecx, [rsi - 1]
        cmp ecx, 31
        jae .dfl                ; past 31 no handler is kept
        imul edx, ecx, 24
        mov rdx, [rax + P_SIGH + rdx]
        cmp rdx, 1
        je lx_zero              ; SIG_IGN
        ja .catch
.dfl:   cmp esi, 17             ; SIGCHLD, SIGCONT, SIGURG, SIGWINCH: ignored
        je lx_zero
        cmp esi, 18
        je lx_zero
        cmp esi, 23
        je lx_zero
        cmp esi, 28
        je lx_zero
        lea edx, [rsi - 19]     ; SIGSTOP, SIGTSTP, SIGTTIN, SIGTTOU: it stops
        cmp edx, 3
        ja .end
        mov edx, 32
        call lx_halt
        jmp lx_zero
.end:   cmp esi, 15             ; a signal ends it: say so, as a fault's end is said.
        je .quiet               ; SIGTERM is the plain way to stop a program
        push rax
        push rsi
        mov rdi, rax
        mov edx, esi
        lea rsi, [lx_sigend]
        call lx_note
        pop rsi
        pop rax
.quiet: cmp rax, [lx_cur]
        je lx_die
        mov rdx, [lx_cur]       ; a thread of the caller's own program: the caller ends
        test rdx, rdx           ; with it, and must not run on (no caller: a timer's signal)
        jz .oth
        mov edx, [rdx + P_TGID]
        cmp edx, [rax + P_TGID]
        je lx_die
.oth:
        mov rdi, rax
        call lx_endgrp
        xor eax, eax
        ret
.catch: cmp byte [lx_kthr], 0
        jne .one
        call lx_sigfor          ; for the program: a thread that does not block it
.one:   bts [rax + P_SIGP], rcx
        cmp dword [rax + P_STATE], SLEEP        ; asleep: it wakes, and the wait it
        jne lx_zero                             ; was in ends with EINTR
        mov dword [rax + P_STATE], RUN
        call lx_kick
        jmp lx_zero
.srch:  mov rax, -3             ; ESRCH
        ret

; lx_halt: rax = a program. edx = 32: none of its threads runs again until SIGCONT
; (one that runs now stops at its next wait or tick); edx = 0: they go on.
; Changes rax, rcx, rdi.
lx_halt:
        call lx_wkhome          ; one on the second core stops now, as at a tick here
        mov ecx, [rax + P_TGID]
        lea rax, [lx_procs]
        mov rdi, [lx_pend]
.p:     cmp dword [rax + P_STATE], 0
        je .n
        cmp [rax + P_TGID], ecx
        jne .n
        and dword [rax + P_FLAGS], ~32
        or [rax + P_FLAGS], edx
.n:     add rax, P_SIZE
        cmp rax, rdi
        jb .p
        ret

lx_sigaction:                   ; rt_sigaction(signal, new, old): the handler, set for
        lea eax, [rdi - 1]      ; every thread of the program. Past 31 none is kept
        cmp eax, 63
        ja lx_einval
        test rsi, rsi
        jz .ok
        cmp edi, 9              ; SIGKILL and SIGSTOP cannot be caught
        je lx_einval
        cmp edi, 19
        je lx_einval
.ok:    mov rcx, [lx_cur]
        cmp eax, 31
        jb .kept
        test rdx, rdx           ; musl and glibc set 32 and 33 for themselves
        jz lx_zero
        xor eax, eax
        mov [rdx], rax
        mov [rdx + 8], rax
        mov [rdx + 16], rax
        mov [rdx + 24], rax
        ret
.kept:  imul eax, eax, 24
        add eax, P_SIGH         ; rax = where in a slot
        test rsi, rsi
        jz .old
        mov r8, [rsi]           ; read the new one first: old may be the same place
        mov r9, [rsi + 8]
        mov r10, [rsi + 16]
.old:   test rdx, rdx
        jz .new
        mov r11, [rcx + rax]
        mov [rdx], r11
        mov r11, [rcx + rax + 8]
        mov [rdx + 8], r11
        mov r11, [rcx + rax + 16]
        mov [rdx + 16], r11
        mov qword [rdx + 24], 0
.new:   test rsi, rsi
        jz lx_zero
        mov r11d, [rcx + P_TGID]
        lea rdx, [lx_procs]
.t:     cmp dword [rdx + P_STATE], 0
        je .tn
        cmp [rdx + P_TGID], r11d
        jne .tn
        mov [rdx + rax], r8
        mov [rdx + rax + 8], r9
        mov [rdx + rax + 16], r10
.tn:    add rdx, P_SIZE
        mov rsi, [lx_pend]
        cmp rdx, rsi
        jb .t
        cmp edi, 17             ; SIGCHLD set to SIG_IGN: its children leave no zombie
        jne lx_zero
        and dword [rcx + P_FLAGS], ~1
        cmp r8, 1
        jne lx_zero
        or dword [rcx + P_FLAGS], 1
        jmp lx_zero

lx_sigmask:                     ; rt_sigprocmask(how, set, old): the signals this thread
        mov rcx, [lx_cur]       ; blocks; SIGKILL and SIGSTOP never are
        mov rax, [rcx + P_SIGM]
        test rsi, rsi
        jz .old
        mov r8, [rsi]
        cmp edi, 1
        jb .blk
        je .unb
        cmp edi, 2
        jne lx_einval
        mov r9, r8              ; SIG_SETMASK
        jmp .put
.blk:   mov r9, rax             ; SIG_BLOCK
        or r9, r8
        jmp .put
.unb:   mov r9, r8              ; SIG_UNBLOCK
        not r9
        and r9, rax
.put:   btr r9, 8
        btr r9, 18
        mov [rcx + P_SIGM], r9
.old:   test rdx, rdx
        jz lx_zero
        mov [rdx], rax
        jmp lx_zero

lx_signalfd:
        xor r10d, r10d
lx_signalfd4:                   ; signalfd4(-1, mask, size, flags): a file that hears SIGCHLD
        cmp edi, -1
        jne .old
        mov eax, FT_SIGFD
        call lx_fnew
        mov esi, r10d
        jmp lx_install
.old:   mov eax, edi
        ret

lx_execve:                      ; execve(path, words, settings): replace the program
        push rdi
        push rsi
        push rdx
        call lx_find
        pop rdx
        pop rsi
        pop rdi
        test rax, rax
        jz lx_enoent
        call lx_script
        jc .err
        push rax
        mov rdi, rax
        call lx_check
        test rax, rax
        jnz .fail
        call lx_gather
        test rax, rax
        jnz .fail
        pop rsi                 ; from here on the old program is gone
        lea rsp, [lx_kstack_top]
        push rsi
        mov rbx, [lx_cur]
        mov eax, [rbx + P_PID]  ; the program's other threads end, as on Linux: they
        cmp eax, [rbx + P_TGID] ; ran on in the memory the new program is loaded into
        jne .solo
        push r13
        lea r13, [lx_procs]
.kt:    cmp r13, rbx
        je .kn
        mov eax, [r13 + P_STATE]
        dec eax
        cmp eax, 1              ; RUN or SLEEP
        ja .kn
        mov eax, [r13 + P_TGID]
        cmp eax, [rbx + P_TGID]
        jne .kn
        mov rdi, r13
        xor esi, esi
        call lx_end
.kn:    add r13, P_SIZE
        cmp r13, [lx_pend]
        jb .kt
        pop r13
.solo:  mov rsi, [rbx + P_FILES] ; an fd table shared with another slot (CLONE_FILES):
        cmp rsi, rbx            ; the new program gets its own copy, as on Linux. Before,
        je .mine                ; nothing marked close-on-exec closed, and the two went
        mov rdi, rbx            ; on sharing
        call lx_fdcopy
        mov [rbx + P_FILES], rbx
.mine:  xor r12d, r12d          ; files marked close-on-exec close
.cx:    cmp byte [rbx + P_CLOEX + r12], 0
        je .cn
        mov byte [rbx + P_CLOEX + r12], 0
        mov rdi, [rbx + P_FD + r12 * 8]
        mov qword [rbx + P_FD + r12 * 8], 0
        test rdi, rdi
        jz .cn
        call lx_fput
.cn:    inc r12d
        cmp r12d, LX_FDS
        jb .cx
        mov rdi, rbx
        call lx_wipe
        mov rdi, rbx            ; a child that shared its parent's memory: its own now
        call lx_ownpd
        cmp rax, [rbx + P_PD]
        je .own
        mov [rbx + P_PD], rax
        mov eax, [rbx + P_PID]
        mov [rbx + P_TGID], eax
        mov rdi, rbx
        call lx_use
.own:   test dword [rbx + P_FLAGS], 4       ; a parent waits for this (CLONE_VFORK)
        jz .go
        and dword [rbx + P_FLAGS], ~4
        call lx_wake
.go:    pop rsi
        call lx_load
        test rax, rax
        jz .nomem
        mov r15, rax
        mov r14, rdx
        jmp lx_ustart
.nomem: mov esi, 127 << 8
        jmp lx_die
.fail:  pop rcx
.err:   ret

; lx_script: rax = a file's entry, rdi = its path as execve got it. If the file starts
; with "#!", its first line names the program that reads it, and may give that program
; one word. Those, then the path, go first in lx_args, and rax = that program's entry.
; Else rax stays. CF = 1 and rax = the error if the line or the program is no good.
; Keeps rsi and rdx. A script named by a script's first line is not followed.
lx_script:
        mov dword [lx_scn], 0
        mov ecx, [rax + 16]
        mov r8d, ecx
        and r8d, 0xF000
        cmp r8d, 0x8000         ; a plain file
        jne .not
        test ecx, 0x49          ; that may run
        jz .not
        mov r9, [rax + 8]
        cmp r9, 2
        jb .not
        mov r8d, [rax + 20]
        add r8, rax
        cmp word [r8], 0x2123   ; "#!"
        jne .not
        cmp r9, 255             ; the line is read this far, as on Linux
        jbe .len
        mov r9d, 255
.len:   add r9, r8
        add r8, 2
        push rsi
        push rdx
        push rdi
        lea rdi, [lx_args + 8]
.sp:    cmp r8, r9              ; blanks, then the program's path
        jae .bad
        mov al, [r8]
        cmp al, ' '
        je .s1
        cmp al, 9
        jne .c1
.s1:    inc r8
        jmp .sp
.c1:    cmp r8, r9
        jae .e1
        mov al, [r8]
        cmp al, ' '
        jbe .e1
        mov [rdi], al
        inc rdi
        inc r8
        jmp .c1
.e1:    lea rcx, [lx_args + 8]
        cmp rdi, rcx
        je .bad
        mov byte [rdi], 0
        inc rdi
        mov dword [lx_scn], 1
.sp2:   cmp r8, r9              ; blanks, then the rest of the line as one word
        jae .a0
        mov al, [r8]
        cmp al, ' '
        je .s2
        cmp al, 9
        jne .a1
.s2:    inc r8
        jmp .sp2
.a1:    mov rcx, rdi
.c2:    cmp r8, r9
        jae .tr
        mov al, [r8]
        cmp al, 10
        je .tr
        test al, al
        jz .tr
        mov [rdi], al
        inc rdi
        inc r8
        jmp .c2
.tr:    cmp rdi, rcx            ; with the blanks at its end cut
        je .a0
        cmp byte [rdi - 1], ' '
        ja .t2
        dec rdi
        jmp .tr
.t2:    mov byte [rdi], 0
        inc rdi
        inc dword [lx_scn]
.a0:    pop r8                  ; the script's path, as it was given
        lea r9, [lx_args + LX_ARGS]
.c3:    cmp rdi, r9
        jae .big
        UPTR r8, .out
        mov al, [r8]
        mov [rdi], al
        inc r8
        inc rdi
        test al, al
        jnz .c3
        inc dword [lx_scn]
        mov [lx_scp], rdi
        lea rdi, [lx_args + 8]
        call lx_find
        pop rdx
        pop rsi
        test rax, rax
        jz .gone
.not:   clc
        ret
.gone:  mov rax, -2             ; ENOENT
        stc
        ret
.bad:   pop rdi
        mov rax, -8             ; ENOEXEC
        jmp .err
.out:   mov rax, -14
        jmp .err
.big:   mov rax, -7             ; E2BIG
.err:   mov dword [lx_scn], 0
        pop rdx
        pop rsi
        stc
        ret

; lx_elfok: rax = an ELF file, r11 = its length. CF = 1 unless all it says lies inside the
; file and inside a program's room: the list of pieces, each piece's bytes in the file, the
; room each piece asks for (with no sum that wraps around), and the name of its loader. A
; file is whatever a program wrote, so nothing in it is taken on trust. Keeps rax rsi rdx r11.
lx_elfok:
        push rdx
        cmp r11, 64
        jb .bad
        cmp dword [rax], 0x464C457F     ; 0x7F "ELF"
        jne .bad
        cmp word [rax + 18], 0x3E       ; for x86-64
        jne .bad
        xor r10d, r10d          ; a program with fixed addresses
        cmp word [rax + 16], 2
        je .ty
        mov r10d, LX_VIRT + LX_ASLR     ; one that may go anywhere: up to LX_ASLR past
        cmp word [rax + 16], 3
        jne .bad
.ty:    movzx edi, word [rax + 54]      ; the list: each line whole, all inside the file
        cmp edi, 56
        jb .bad
        movzx ecx, word [rax + 56]
        mov r8, [rax + 32]
        cmp r8, r11
        ja .bad
        mov r9, r11
        sub r9, r8
        mov edx, ecx
        imul rdx, rdi
        cmp rdx, r9
        ja .bad
        add r8, rax
.ph:    test ecx, ecx
        jz .ok
        mov r9, [r8 + 8]        ; where a piece's bytes are in the file, and how many
        mov rdx, [r8 + 32]
        cmp dword [r8], 1
        je .in
        cmp dword [r8], 3
        jne .next
        test rdx, rdx
        jz .bad
.in:    cmp r9, r11
        ja .bad
        push r11
        sub r11, r9
        cmp rdx, r11
        pop r11
        ja .bad
        cmp dword [r8], 3
        jne .mem
        add r9, rax             ; the loader's name ends in a 0, inside the file
        cmp byte [r9 + rdx - 1], 0
        jne .bad
        jmp .next
.mem:   cmp rdx, [r8 + 40]      ; no more bytes than the room it asks for,
        ja .bad
        mov r9, [r8 + 16]       ; and that room lies in a program's
        add r9, r10
        jc .bad
        cmp r9, LX_VIRT
        jb .bad
        mov rdx, LX_STK
        cmp r9, rdx
        jae .bad
        sub rdx, r9
        cmp [r8 + 40], rdx
        ja .bad
.next:  add r8, rdi
        dec ecx
        jmp .ph
.ok:    clc
        pop rdx
        ret
.bad:   stc
        pop rdx
        ret

; lx_check: rdi = a file's entry. rax = 0 if it is a program that fits here, else the
; error. Keeps rsi and rdx.
lx_check:
        test dword [rdi + 16], 0x49     ; may it run?
        jz .acc
        cmp dword [rdi + 16], DEV
        je .acc
        mov eax, [rdi + 20]
        add rax, rdi            ; the file,
        mov r11, [rdi + 8]      ; and how long it is
        call lx_elfok
        jc .no
        mov r8, [rax + 32]
        add r8, rax             ; its pieces
        movzx ecx, word [rax + 56]
.ph:    test ecx, ecx
        jz .ok
        cmp dword [r8], 3       ; the loader for shared libraries it names must be here,
        jne .next               ; and pass the same checks: execve places it too
        push rsi                ; execve still needs rsi and rdx
        push rdx
        push rax
        push rcx
        push r8
        mov rdi, [r8 + 8]
        add rdi, rax
        call lx_find
        test rax, rax
        jz .gone
        mov r11, [rax + 8]
        mov edi, [rax + 20]
        add rax, rdi
        call lx_elfok
        jc .lbad
        cmp word [rax + 16], 3  ; a loader goes where execve puts it
        jne .lbad
        pop r8
        pop rcx
        pop rax
        pop rdx
        pop rsi
.next:  movzx r9d, word [rax + 54]
        add r8, r9
        dec ecx
        jmp .ph
.ok:    xor eax, eax
        ret
.gone:  add rsp, 16
        pop rax
        pop rdx
        pop rsi
        jmp .noent
.lbad:  add rsp, 16
        pop rax
        pop rdx
        pop rsi
        jmp .no
.acc:   mov rax, -13            ; EACCES
        ret
.no:    mov rax, -8             ; ENOEXEC
        ret
.noent: mov rax, -2             ; ENOENT
        ret

; lx_gather: copy the words (rsi) and settings (rdx) passed to execve into lx_args,
; before the memory they are in is replaced. rax = 0, or -7 (E2BIG) if they do not fit.
lx_gather:
        lea rdi, [lx_args + 8]
        lea r9, [lx_args + LX_ARGS]
        mov r10, rsi
        cmp dword [lx_scn], 0   ; lx_script put words there: they take the place of
        je .go                  ; the first word
        mov rdi, [lx_scp]
        test r10, r10
        jz .go
        cmp qword [r10], 0
        je .go
        add r10, 8
.go:    call .list
        jc .big
        add ecx, [lx_scn]
        mov dword [lx_scn], 0
        mov [lx_args], ecx
        mov r10, rdx
        call .list
        jc .big
        mov [lx_args + 4], ecx
        mov [lx_args_end], rdi
        xor eax, eax
        ret
.big:   ret
.list:  xor ecx, ecx            ; r10 = strings, ended by a 0 pointer; ecx = how many;
        test r10, r10           ; CF = 1 and rax = the error if they do not fit
        jz .done
.item:  mov r8, [r10 + rcx * 8]
        test r8, r8
        jz .done
        UPTR r8, .out
.ch:    cmp rdi, r9
        jae .full
        mov al, [r8]
        mov [rdi], al
        inc r8
        inc rdi
        test al, al
        jnz .ch
        inc ecx
        jmp .item
.done:  clc
        ret
.full:  mov rax, -7             ; E2BIG
        stc
        ret
.out:   mov rax, -14            ; one that is not in the program's room
        stc
        ret

; lx_load: rsi = a checked program's entry. Put it in the current program's empty
; memory, with the words and settings from lx_args on its stack. rax = where it
; starts and rdx = its stack pointer; rax = 0 if memory ran out.
lx_load:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov eax, [rsi + 20]
        lea rbx, [rsi + rax]    ; the ELF file
        lea rsi, [rsi + 24]     ; its path, kept whole for /proc/self/exe
        mov rdi, [lx_cur]       ; handlers pointed into the old program: SIG_DFL
        mov qword [rdi + P_SSZ], 0      ; and so did their stack
        lea rdi, [rdi + P_SIGH] ; again, but SIG_IGN stays, as on Linux
        mov ecx, 31
.sr:    cmp qword [rdi], 1
        jbe .sk
        mov qword [rdi], 0
.sk:    add rdi, 24
        dec ecx
        jnz .sr
        push rsi
        mov rdi, [lx_cur]
        add rdi, P_EXE
        mov ecx, 63
.ec:    lodsb
        stosb
        test al, al
        jz .ece
        dec ecx
        jnz .ec
        mov byte [rdi], 0
.ece:   pop rsi                 ; its name: the last part of the path
        mov rdi, rsi
.nm:    lodsb
        test al, al
        jz .nmd
        cmp al, '/'
        jne .nm
        mov rdi, rsi
        jmp .nm
.nmd:   mov rsi, rdi
        mov rdi, [lx_cur]
        add rdi, P_NAME
        mov ecx, 15
.nc:    lodsb
        stosb
        test al, al
        jz .nme
        dec ecx
        jnz .nc
        mov byte [rdi], 0
.nme:   sub rsp, 8              ; where things go is random, as on Linux (ASLR)
        mov rdi, rsp
        mov esi, 8
        call lx_random
        pop rax
        mov [lx_aslr], rax
        xor r14d, r14d          ; r14 = where it goes: 0 for fixed addresses, else a
        cmp word [rbx + 16], 3  ; random 2 MiB step in LX_ASLR past LX_VIRT
        jne .fx
        mov r14, rax
        and r14d, (LX_ASLR - 1) & -0x200000
        add r14, LX_VIRT
.fx:    mov r10, r14
        mov r9d, LX_VIRT
        call lx_span            ; r9 = where its pieces end
        xor r15d, r15d          ; r15 = the loader for shared libraries it names, or 0
        mov r12, [rbx + 32]
        add r12, rbx
        movzx r13d, word [rbx + 56]
.it:    test r13d, r13d
        jz .end
        cmp dword [r12], 3
        je .itf
        movzx eax, word [rbx + 54]
        add r12, rax
        dec r13d
        jmp .it
.itf:   mov rdi, [r12 + 8]
        add rdi, rbx
        push r9
        call lx_find
        pop r9
        test rax, rax
        jz .no
        mov r15d, [rax + 20]
        add r15, rax            ; its ELF file
        add r9, 0x1FFFFF        ; it goes a random 2 MiB step in LX_ASLR past the
        and r9, -0x200000       ; program
        mov rax, [lx_aslr]
        shr rax, 32
        and eax, (LX_ASLR - 1) & -0x200000
        add r9, rax
        mov [lx_ib], r9
        push rbx
        mov rbx, r15
        mov r10, r9
        call lx_span
        pop rbx
        mov rax, LX_STK         ; the loader must end under the stack
        cmp r9, rax
        ja .no
.end:   add r9, 0xFFF           ; memory for it and its stack comes as it is touched
        and r9, -0x1000
        mov rcx, [lx_cur]
        mov [rcx + P_BRK], r9   ; mmap starts past the program
        call ho_none
        mov [rcx + P_IMG], r9
        mov r10, r14            ; copy each loadable piece into place
        call lx_place
        test r15, r15
        jz .stack
        push rbx
        mov rbx, r15
        mov r10, [lx_ib]
        call lx_place
        pop rbx
.stack: lea rsi, [lx_args + 8]  ; the strings go at the top of the stack
        mov rcx, [lx_args_end]
        sub rcx, rsi
        mov rdx, LX_TOP
        movzx eax, word [lx_aslr]       ; up to 64 KiB lower, at random
        and eax, -16
        sub rdx, rax
        sub rdx, rcx
        and rdx, -16
        mov rdi, rdx
        rep movsb
        mov r8, rdx             ; r8 = the strings
        sub rdx, 16             ; 16 random bytes below them, for AT_RANDOM
        mov rdi, rdx
        mov esi, 16
        push rdx
        call lx_random
        pop rdx
        mov r11, rdx
        mov eax, [lx_args]
        mov ecx, [lx_args + 4]
        lea r9, [rax + rcx + 23]        ; argc, the words, 0, the settings, 0, auxv
        shl r9, 3
        sub rdx, r9
        and rdx, -16            ; the stack pointer, at argc
        mov rdi, rdx
        stosq
        mov rsi, r8
        mov r9d, eax
        call .ptrs
        mov r9, [lx_cur]        ; where its words lie, for /proc/N/cmdline: fleet finds
        mov [r9 + P_ARGA], r8   ; a session's program by the --resume word
        mov rax, rsi
        sub rax, r8
        mov [r9 + P_ARGN], eax
        mov r9d, [lx_args + 4]
        call .ptrs
        mov r12, [rbx + 32]     ; auxv: where the headers are, for musl's thread-local data
        add r12, rbx
        movzx r13d, word [rbx + 56]
        xor r9d, r9d            ; r9 = the headers in memory: in the piece at file offset 0
.ah:    test r13d, r13d
        jz .ahd
        cmp dword [r12], 1
        jne .ahn
        cmp qword [r12 + 8], 0
        jne .ahn
        mov r9, [r12 + 16]
        add r9, [rbx + 32]
        add r9, r14
        jmp .ahd
.ahn:   movzx eax, word [rbx + 54]
        add r12, rax
        dec r13d
        jmp .ah
.ahd:   movzx ecx, word [rbx + 56]
        test r9, r9
        cmovz ecx, r9d          ; not in memory: say there are none
        mov eax, 3              ; AT_PHDR
        stosq
        mov rax, r9
        stosq
        mov eax, 4              ; AT_PHENT
        stosq
        movzx eax, word [rbx + 54]
        stosq
        mov eax, 5              ; AT_PHNUM
        stosq
        mov eax, ecx
        stosq
        mov eax, 6              ; AT_PAGESZ
        stosq
        mov eax, 4096
        stosq
        mov eax, 7              ; AT_BASE: where the loader is
        stosq
        xor eax, eax
        test r15, r15
        cmovnz rax, [lx_ib]
        stosq
        mov eax, 9              ; AT_ENTRY: where the program starts
        stosq
        mov rax, [rbx + 24]
        add rax, r14
        stosq
        mov eax, 25             ; AT_RANDOM
        stosq
        mov rax, r11
        stosq
        mov eax, 23             ; AT_SECURE: 0, no raised rights (GLib asks)
        stosq
        xor eax, eax
        stosq
        mov eax, 31             ; AT_EXECFN: the program's name, here its first word (the
        stosq                   ; Rust coreutils read it, and crash when it is missing)
        mov rax, r8
        stosq
        xor eax, eax            ; AT_NULL
        stosq
        stosq
        mov rax, [rbx + 24]     ; start in the program, or in its loader
        add rax, r14
        test r15, r15
        jz .out
        mov rax, [r15 + 24]
        add rax, [lx_ib]
        jmp .out
.no:    xor eax, eax
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.ptrs:  test r9d, r9d           ; a pointer to each of r9d strings from rsi, then 0
        jz .pend
        mov [rdi], rsi
        add rdi, 8
.skip:  lodsb
        test al, al
        jnz .skip
        dec r9d
        jmp .ptrs
.pend:  mov qword [rdi], 0
        add rdi, 8
        ret

; lx_span: rbx = an ELF file, r10 = where it goes. r9 = the higher of r9 and its end.
lx_span:
        mov r8, [rbx + 32]
        add r8, rbx
        movzx ecx, word [rbx + 56]
.e:     test ecx, ecx
        jz .r
        cmp dword [r8], 1
        jne .n
        mov rax, [r8 + 16]
        add rax, [r8 + 40]
        add rax, r10
        cmp rax, r9
        cmova r9, rax
.n:     movzx eax, word [rbx + 54]
        add r8, rax
        dec ecx
        jmp .e
.r:     ret

; lx_place: rbx = an ELF file, r10 = where it goes. Copy its loadable pieces there.
lx_place:
        mov r8, [rbx + 32]
        add r8, rbx
        movzx edx, word [rbx + 56]
.p:     test edx, edx
        jz .r
        cmp dword [r8], 1
        jne .n
        mov rdi, [r8 + 16]
        add rdi, r10
        mov rsi, [r8 + 8]
        add rsi, rbx
        mov rcx, [r8 + 32]
        rep movsb
.n:     movzx eax, word [rbx + 54]
        add r8, rax
        dec edx
        jmp .p
.r:     ret

; ---- Time ----

lx_clock:                       ; clock_gettime(clock, ts)
        call lx_ns
        mov [rsi], rax
        mov [rsi + 8], rdx
        xor eax, eax
        ret

; lx_ms: edi = a clock. rax = its time in ms: since boot, or since 1970 for the
; real-time clocks (0, 5, 8, 11). Keeps rsi.
lx_ms:  call lx_fresh
        cmp edi, 0
        je .real
        cmp edi, 5
        je .real
        cmp edi, 8
        je .real
        cmp edi, 11
        jne .r
.real:  imul rcx, [lx_epoch], 1000
        add rax, rcx
.r:     ret

; lx_ns: the same to the ns: rax = seconds, rdx = ns. Keeps rsi, rdi.
lx_ns:  call lx_fine
        xor edx, edx
        mov ecx, 1000000000
        div rcx
        cmp edi, 0
        je .real
        cmp edi, 5
        je .real
        cmp edi, 8
        je .real
        cmp edi, 11
        jne .r
.real:  add rax, [lx_epoch]
.r:     ret

lx_gettimeofday:                ; gettimeofday(tv)
        test rdi, rdi
        jz lx_zero
        mov rsi, rdi
        xor edi, edi
        call lx_ns
        mov [rsi], rax
        mov rax, rdx
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov [rsi + 8], rax
        xor eax, eax
        ret

lx_time:                        ; time(t)
        mov rsi, rdi
        xor edi, edi
        call lx_ms
        xor edx, edx
        mov ecx, 1000
        div rcx
        test rsi, rsi
        jz .r
        mov [rsi], rax
.r:     ret

lx_clocksleep:                  ; clock_nanosleep(clock, flags, req, rem)
        mov r8, rdx
        xor r9d, r9d
        test esi, 1             ; TIMER_ABSTIME: req is the time to wake
        jz .rel
        call lx_ms
        mov r9, rax
.rel:   mov rdi, r8
        jmp lx_sleepfor
lx_nanosleep:                   ; nanosleep(req, rem)
        xor r9d, r9d
lx_sleepfor:                    ; rdi = a timespec, r9 = ms to take off it
        mov rax, [rdi + 8]
        add rax, 999999         ; rounded up: a nap under 1 ms sleeps 1 ms, where it
        xor edx, edx            ; came back at once and kept the CPU awake in a loop
        mov ecx, 1000000
        div rcx
        imul rcx, [rdi], 1000
        add rax, rcx
        sub rax, r9             ; how long, in ms
        jle lx_yield
        push rbx
        mov rbx, rax
        call lx_fresh           ; a program that worked for a while sleeps from now
        add rbx, rax
.w:     cmp [lx_now], rbx
        jae .done
        mov rax, 1 << 63        ; no channel wakes it, only its time or a signal
        mov [lx_wmask], rax
        mov rax, rbx
        call lx_nap
        call lx_sigready
        jz .w
        pop rbx
        mov rax, -4             ; EINTR: a signal came
        ret
.done:  pop rbx
        xor eax, eax
        ret

; alarm(seconds): SIGALRM comes that many seconds from now, 0 for none. It gives the
; seconds the last alarm had left, rounded, and 1 for less than half a second.
lx_alarm:
        mov eax, edi
        imul rax, rax, 1000
        xor edx, edx
        call lx_aset
        test rax, rax
        jz .r
        add rax, 500
        xor edx, edx
        mov ecx, 1000
        div rcx
        test rax, rax
        jnz .r
        inc eax
.r:     ret

; setitimer(which, new, old) and getitimer(which, now): only ITIMER_REAL, the timer
; that sends SIGALRM; Brix OS counts no CPU time for the other two. It keeps ms.
lx_setitimer:
        test edi, edi
        jnz lx_einval
        push rbx
        mov rbx, rdx            ; where the old one goes, or 0
        mov rcx, [lx_cur]
        push qword [rcx + P_AINT]       ; the old interval
        test rsi, rsi
        jz .keep
        lea rdi, [rsi + 16]     ; it_value
        call lx_tvms
        push rax
        mov rdi, rsi            ; it_interval
        call lx_tvms
        mov rdx, rax
        pop rax
        call lx_aset            ; rax = what the old one had left
        jmp .old
.keep:  call lx_aleft
.old:   pop rdx
        test rbx, rbx
        jz .r
        mov rdi, rbx
        call lx_itput
.r:     pop rbx
        xor eax, eax
        ret
lx_getitimer:
        test edi, edi
        jnz lx_einval
        test rsi, rsi
        jz lx_efault
        mov rcx, [lx_cur]
        mov rdx, [rcx + P_AINT]
        call lx_aleft
        mov rdi, rsi
        call lx_itput
        xor eax, eax
        ret

; lx_aleft: rax = the ms the alarm of lx_cur has left, 0 for none, 1 when it is due.
lx_aleft:
        mov rcx, [lx_cur]
        mov rax, [rcx + P_ALARM]
        test rax, rax
        jz .r
        sub rax, [lx_now]
        ja .r
        mov eax, 1
.r:     ret

; lx_aset: the alarm of lx_cur comes rax ms from now (0 for none), then every rdx ms (0
; for once). rax = what the last one had left. lx_anext stays the first one due.
lx_aset:
        push rax
        call lx_aleft
        mov r8, rax
        pop rax
        mov rcx, [lx_cur]
        mov [rcx + P_AINT], rdx
        test rax, rax
        jz .put
        add rax, [lx_now]
        mov rdx, [lx_anext]
        test rdx, rdx
        jz .first
        cmp rax, rdx
        jae .put
.first: mov [lx_anext], rax
.put:   mov [rcx + P_ALARM], rax
        mov rax, r8
        ret

; lx_itput: rdi = an itimerval; rdx = its interval and rax = the time left, in ms.
lx_itput:
        push rax
        mov rax, rdx
        call lx_tvput           ; it_interval
        pop rax
        add rdi, 16             ; it_value
lx_tvput:                       ; rdi = a timeval, rax = ms
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov [rdi], rax
        imul rdx, rdx, 1000
        mov [rdi + 8], rdx
        ret

; lx_tvms: rdi = a timeval. rax = it in ms; a part of one counts as a whole one.
lx_tvms:
        mov rax, [rdi + 8]
        add rax, 999
        xor edx, edx
        mov ecx, 1000
        div rcx
        imul rcx, [rdi], 1000
        add rax, rcx
        ret

; lx_alarms: from the tick, SIGALRM to each program whose alarm is due; one set to
; come again gets its next time. lx_anext becomes the first alarm still to come, so
; the tick does no more than one compare while no alarm is set.
lx_alarms:
        push rbx
        push r12
        xor r12d, r12d          ; the first one still to come
        lea rbx, [lx_procs]
.p:     mov eax, [rbx + P_STATE]
        dec eax
        cmp eax, 1              ; RUN or SLEEP
        ja .n
        mov rax, [rbx + P_ALARM]
        test rax, rax
        jz .n
        cmp rax, [lx_now]
        ja .min
        mov rcx, [rbx + P_AINT] ; due: again after the interval, or never
        xor edx, edx
        test rcx, rcx
        jz .set
        lea rdx, [rax + rcx]
        cmp rdx, [lx_now]
        ja .set
        mov rdx, [lx_now]       ; it fell behind: from now
        add rdx, rcx
.set:   mov [rbx + P_ALARM], rdx
        mov edi, [rbx + P_TGID]
        mov esi, 14             ; SIGALRM
        call lx_kill
        mov eax, [rbx + P_STATE]        ; it may have ended
        dec eax
        cmp eax, 1
        ja .n
        mov rax, [rbx + P_ALARM]
        test rax, rax
        jz .n
.min:   test r12, r12
        jz .take
        cmp rax, r12
        jae .n
.take:  mov r12, rax
.n:     add rbx, P_SIZE
        mov rax, [lx_pend]
        cmp rbx, rax
        jb .p
        mov [lx_anext], r12
        pop r12
        pop rbx
        ret

; ---- Open files ----

; lx_fd: edi = an fd. rax = the file open on it, or 0.
lx_fd:  xor eax, eax
        cmp edi, LX_FDS
        jae .r
        mov eax, edi
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_FILES]
        mov rax, [rcx + P_FD + rax * 8]
.r:     ret

; lx_fnew: eax = a type. rax = a new open file of that type (1 reference), or 0.
lx_fnew:
        push rdi
        push rcx
        lea rdi, [lx_ofiles]
        mov ecx, LX_FILES
.f:     cmp dword [rdi + F_TYPE], 0
        je .got
        add rdi, F_SIZE
        dec ecx
        jnz .f
        mov ecx, 1
        call lx_full
        xor eax, eax
        jmp .r
.got:   push rax
        push rdi
        mov ecx, F_SIZE / 8
        xor eax, eax
        rep stosq
        pop rax
        pop rcx
        mov [rax + F_TYPE], ecx
        mov dword [rax + F_REFS], 1
        mov qword [rax + F_A], -1
        mov qword [rax + F_B], -1
.r:     pop rcx
        pop rdi
        ret

; lx_install: rax = a new open file (or 0), esi = O_NONBLOCK and O_CLOEXEC as asked.
; Give it the lowest free fd: eax = the fd, or an error.
lx_install:
        test rax, rax
        jz lx_enfile
        mov ecx, esi
        and ecx, 0xC00          ; O_NONBLOCK, O_APPEND
        mov [rax + F_FLAGS], ecx
        mov rdx, [lx_cur]
        mov rdx, [rdx + P_FILES]
        xor ecx, ecx
.f:     cmp qword [rdx + P_FD + rcx * 8], 0
        je .got
        inc ecx
        cmp ecx, LX_FDS
        jb .f
        mov rdi, rax
        call lx_fput
        mov ecx, 2
        call lx_full
        mov rax, -24            ; EMFILE
        ret
.got:   mov [rdx + P_FD + rcx * 8], rax
        shr esi, 19             ; O_CLOEXEC
        and esi, 1
        mov [rdx + P_CLOEX + rcx], sil
        mov eax, ecx
        ret

; lx_fput: rdi = an open file. One reference fewer; at none it closes.
lx_fput:
        dec dword [rdi + F_REFS]
        jnz .r
        mov eax, [rdi + F_TYPE]
        mov dword [rdi + F_TYPE], 0
        mov rcx, [rdi + F_A]
        mov rdx, [rdi + F_B]
        cmp eax, FT_FILE
        je .file
        cmp eax, FT_PIPER
        je .pr
        cmp eax, FT_PIPEW
        je .pw
        cmp eax, FT_SOCK
        je .sock
        cmp eax, FT_LSN
        je .lsn
        cmp eax, FT_PTM
        je .ptm
        cmp eax, FT_PTS
        je .pts
        cmp eax, FT_MEM
        je .mem
        cmp eax, FT_DSP
        je sd_queue             ; what is left plays
        cmp eax, FT_EPOLL
        je .ep
        cmp eax, FT_FUSE
        je fuse_fclose
        cmp eax, FT_FUSED
        je fuse_dclose
        cmp eax, FT_INO
        je .ino
        cmp eax, FT_KVM
        je lx_kvclose
.r:     ret
.ep:    mov byte [lx_epuse + rcx], 0    ; its set is free again
        ret
.ino:   mov byte [lx_inquse + rcx], 0   ; its queue is free again, and so are its watches
        lea rdx, [lx_inw]
        mov ecx, IW_N
.iw:    cmp [rdx + IW_FILE], rdi
        jne .inx
        mov qword [rdx + IW_FILE], 0
        dec dword [lx_inwn]
.inx:   add rdx, IW_SIZE
        dec ecx
        jnz .iw
        ret
.file:  cmp byte [rdi + F_WR], 0        ; written and still named: IN_CLOSE_WRITE
        je .fg
        cmp byte [rcx + 24], 0
        je .fg
        push rcx
        push rsi
        lea rsi, [rcx + 24]
        mov edx, 8
        xor ecx, ecx
        call lx_inoev
        pop rsi
        pop rcx
.fg:    mov rax, rcx            ; a file deleted while open goes now
        jmp lx_gone
.mem:   mov rax, rcx
        jmp mo_unref
.pr:    shl ecx, 4
        dec dword [lx_chans + rcx + CH_R]
        jmp lx_wake
.pw:    shl ecx, 4
        dec dword [lx_chans + rcx + CH_W]
        jmp lx_wake
.sock:  mov eax, [rdi + F_TCB]
        test eax, eax
        jnz tcp_drop
        test ecx, ecx
        js .r
        shl ecx, 4
        dec dword [lx_chans + rcx + CH_R]
        shl edx, 4
        dec dword [lx_chans + rdx + CH_W]
        cmp dword [lx_chans + rcx + CH_R], 0
        jne lx_wake
        shr ecx, 4
        call lx_passdrop        ; fds nobody can read now
        jmp lx_wake
.lsn:   mov eax, [rdi + F_TCB]  ; a TCP port: nobody connects to it any more
        test eax, eax
        jz .lsn2
        push rdx
        call tcp_drop
        pop rdx
.lsn2:  push rbx
        push r12
        imul ebx, edx, LS_SIZE
        add rbx, lx_lsn
        mov dword [rbx + LS_USED], 0
        mov r12d, [rbx + LS_N]  ; connections nobody took: closed
.lq:    test r12d, r12d
        jz .ld
        dec r12d
        mov rdi, [rbx + LS_Q + r12 * 8]
        call lx_fput
        jmp .lq
.ld:    pop r12
        pop rbx
        jmp lx_wake
.ptm:   push rcx                ; the terminal
        imul ecx, ecx, PT_SIZE
        lea rsi, [lx_ptys + rcx]
        mov eax, [rsi + PT_M2S]
        shl eax, 4
        dec dword [lx_chans + rax + CH_W]
        mov edx, [lx_chans + rax + CH_R]
        mov eax, [rsi + PT_S2M]
        shl eax, 4
        dec dword [lx_chans + rax + CH_R]
        pop rcx
        push rsi
        push rdx
        call lx_hup
        pop rdx
        pop rsi
        jmp .ptfree
.pts:   imul ecx, ecx, PT_SIZE
        lea rsi, [lx_ptys + rcx]
        mov eax, [rsi + PT_S2M]
        shl eax, 4
        dec dword [lx_chans + rax + CH_W]
        mov eax, [rsi + PT_M2S]
        shl eax, 4
        dec dword [lx_chans + rax + CH_R]
        mov edx, [lx_chans + rax + CH_R]
        or edx, [lx_chans + rax + CH_W]
.ptfree:
        test edx, edx           ; neither side open: the terminal is free
        jnz lx_wake
        mov byte [rsi + PT_USED], 0
        jmp lx_wake

; lx_hup: rcx = a terminal whose master side (glass) closed. Each program with its
; slave side open gets SIGHUP, as Linux sends it to the terminal's session: bare saves
; its history and ends, where it was left running with nobody to type to it.
lx_hup: push rbx
        push r12
        push r13
        push r14
        push r15
        mov r12, rcx
        lea rbx, [lx_procs]
.p:     mov eax, [rbx + P_STATE]
        dec eax
        cmp eax, 1              ; RUN or SLEEP
        ja .n
        mov eax, [rbx + P_PID]
        cmp eax, [rbx + P_TGID]
        jne .n                  ; a thread: its program has the files
        cmp rbx, [lx_ending]
        je .n                   ; the one whose files close now
        mov rax, [lx_cur]
        test rax, rax
        jz .t
        mov ecx, [rax + P_TGID]
        cmp ecx, [rbx + P_TGID]
        je .n                   ; the one that closed it
.t:     xor r13d, r13d
.f:     mov rax, [rbx + P_FD + r13 * 8]
        test rax, rax
        jz .fn
        cmp dword [rax + F_TYPE], FT_PTS
        jne .fn
        cmp [rax + F_A], r12
        jne .fn
        mov edi, [rbx + P_TGID]
        mov esi, 1              ; SIGHUP
        call lx_kill
        jmp .n
.fn:    inc r13d
        cmp r13d, LX_FDS
        jb .f
.n:     add rbx, P_SIZE
        mov rax, [lx_pend]
        cmp rbx, rax
        jb .p
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_close:                       ; close(fd)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_FILES]
        mov edx, edi
        mov qword [rcx + P_FD + rdx * 8], 0
        cmp dword [rax + F_REFS], 1
        jne .put
        call lx_epgone          ; the file goes: no epoll set watches its fd any more
.put:   mov rdi, rax
        call lx_fput
        xor eax, eax
        ret

; lx_epgone: rcx = a table of fds, edx = an fd whose file closes. The program's epoll
; sets forget it. Before, the next file on that number got EEXIST from EPOLL_CTL_ADD,
; and the set reported it with the old file's data. Keeps all registers.
lx_epgone:
        push rax
        push rsi
        push rdi
        push r8
        inc edx                 ; kept as fd + 1 in a set
        xor esi, esi
.f:     mov rdi, [rcx + P_FD + rsi * 8]
        test rdi, rdi
        jz .n
        cmp dword [rdi + F_TYPE], FT_EPOLL
        jne .n
        mov rdi, [rdi + F_A]
        imul rdi, rdi, EP_N * 16
        add rdi, lx_epool
        mov r8d, EP_N
.e:     cmp [rdi], edx
        jne .en
        mov dword [rdi], 0
.en:    add rdi, 16
        dec r8d
        jnz .e
.n:     inc esi
        cmp esi, LX_FDS
        jb .f
        dec edx
        pop r8
        pop rdi
        pop rsi
        pop rax
        ret

lx_crange:                      ; close_range(first, last, flags): close fds first to
        cmp edi, esi            ; last, or mark them to close on execve (CLOSE_RANGE_
        ja lx_einval            ; CLOEXEC, 4). UNSHARE (2) has nothing to do here. Python's
        test edx, ~6            ; subprocess needs it: glibc's way round it reads
        jnz lx_einval           ; /proc/self/fd, which Brix OS has not
        cmp esi, LX_FDS - 1
        jbe .last
        mov esi, LX_FDS - 1
.last:  push rdx                ; [rsp + 16]: the flags
        push rsi                ; [rsp + 8]: the last fd
        push rdi                ; [rsp]: this fd
.fd:    mov edx, [rsp]
        cmp edx, [rsp + 8]
        ja .done
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_FILES]
        mov rax, [rcx + P_FD + rdx * 8]
        test rax, rax
        jz .next
        test byte [rsp + 16], 4
        jz .close
        mov byte [rcx + P_CLOEX + rdx], 1
        jmp .next
.close: mov qword [rcx + P_FD + rdx * 8], 0
        mov rdi, rax
        call lx_fput
.next:  inc dword [rsp]
        jmp .fd
.done:  add rsp, 24
        xor eax, eax
        ret

lx_dup:                         ; dup(fd)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        inc dword [rax + F_REFS]
        mov esi, [rax + F_FLAGS]
        jmp lx_install

lx_dup2:                        ; dup2(old, new)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp esi, LX_FDS
        jae lx_ebadf
        cmp esi, edi
        je .same
        push rax
        push rsi
        mov edi, esi
        call lx_fd
        test rax, rax
        jz .free
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_FILES]
        mov edx, [rsp]
        mov qword [rcx + P_FD + rdx * 8], 0
        mov rdi, rax
        call lx_fput
.free:  pop rsi
        pop rax
        inc dword [rax + F_REFS]
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_FILES]
        mov edx, esi
        mov [rcx + P_FD + rdx * 8], rax
        mov byte [rcx + P_CLOEX + rdx], 0
.same:  mov eax, esi
        ret

lx_fcntl:                       ; fcntl(fd, cmd, arg)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        mov edi, edi            ; lx_fd left rcx at the fd table
        cmp esi, 1              ; F_GETFD
        je .getfd
        cmp esi, 2              ; F_SETFD
        je .setfd
        cmp esi, 3              ; F_GETFL
        je .getfl
        cmp esi, 4              ; F_SETFL
        je .setfl
        test esi, esi           ; F_DUPFD
        jz .dupfd
        cmp esi, 1030           ; F_DUPFD_CLOEXEC
        je .dupfd
        cmp esi, 5              ; F_GETLK
        je .getlk
        cmp esi, 36             ; F_OFD_GETLK: QEMU asks before it opens a disk
        jne lx_zero             ; F_SETLK and the rest: every lock is granted
.getlk: UPTR rdx, lx_efault
        mov word [rdx], 2       ; F_UNLCK: nobody holds one (SQLite asks before
        jmp lx_zero             ; it shares memory between its connections)
.getfd: movzx eax, byte [rcx + P_CLOEX + rdi]
        ret
.setfd: and edx, 1
        mov [rcx + P_CLOEX + rdi], dl
        jmp lx_zero
.getfl: mov eax, [rax + F_FLAGS]
        or eax, 2               ; O_RDWR
        ret
.setfl: and edx, 0xC00          ; O_NONBLOCK and O_APPEND (0x800 alone dropped O_APPEND,
                                ; and the next write went over old bytes)
        mov [rax + F_FLAGS], edx
        jmp lx_zero
.dupfd: mov edx, edx            ; the number is 32 bits: the rest of rdx is the program's
        cmp edx, LX_FDS
        jae lx_einval
.df:    cmp qword [rcx + P_FD + rdx * 8], 0
        je .dgot
        inc edx
        cmp edx, LX_FDS
        jb .df
        mov rax, -24
        ret
.dgot:  inc dword [rax + F_REFS]
        mov [rcx + P_FD + rdx * 8], rax
        cmp esi, 1030
        sete [rcx + P_CLOEX + rdx]
        mov eax, edx
        ret

; ---- Built-in files ----

; lx_find: rdi = a path. rax = its entry in lx_files, or 0. The whole path, from the
; folder the program is in and with . and .. taken out, is left in lx_pbuf.
lx_findr:                       ; the same for a whole path lx_find made: no chroot
        lea rdx, [lx_nul]
        xor eax, eax
        jmp lx_find.in
lx_find:
        mov rax, [lx_cur]       ; a program chroot shut in a folder starts a path
        lea rdx, [rax + P_ROOT] ; with / there, and .. stops there
        mov eax, [rax + P_RLEN]
.in:    push rbx
        mov word [lx_slash], 0  ; and lx_notdir
        mov byte [lx_toolong], 0
        mov rsi, rdi
        lea rbx, [lx_pbuf]      ; rbx: where the path built so far ends
        add rax, rbx
        mov [lx_floor], rax
        mov rdi, rdx
        cmp byte [rsi], '/'
        je .cwd
        mov rdi, [lx_cur]       ; a path not starting with / starts from the folder
        add rdi, P_CWD
        cmp word [rdi], "/"
        je .part
.cwd:   mov al, [rdi]
        test al, al
        jz .part
        mov [rbx], al
        inc rbx
        inc rdi
        jmp .cwd
.part:  cmp byte [rsi], '/'     ; skip slashes
        jne .word
        mov byte [lx_slash], 1
        inc rsi
        jmp .part
.word:  cmp byte [rsi], 0
        je .whole
        mov byte [lx_slash], 0
        xor ecx, ecx            ; ecx = the length of this part
.len:   mov al, [rsi + rcx]
        test al, al
        jz .got
        cmp al, '/'
        je .got
        inc ecx
        jmp .len
.got:   cmp ecx, 1              ; "." stays here
        jne .dots
        cmp byte [rsi], '.'
        je .skip
.dots:  cmp ecx, 2              ; ".." goes up one
        jne .add
        cmp word [rsi], ".."
        jne .add
        mov rax, [lx_floor]
.up:    cmp rbx, rax
        jbe .skip
        dec rbx
        cmp byte [rbx], '/'
        jne .up
.skip:  add rsi, rcx
        jmp .part
.add:   lea rax, [rbx + rcx + 2]
        lea rdx, [lx_pbuf + 256]
        cmp rax, rdx
        ja .long                ; too long
        mov byte [rbx], '/'
        lea rdi, [rbx + 1]
        rep movsb
        mov rbx, rdi
        jmp .part
.whole: lea rax, [lx_pbuf]
        cmp rbx, rax
        jne .end
        mov byte [rbx], '/'     ; nothing left: the top folder
        inc rbx
.end:   mov byte [rbx], 0
        mov rax, "/proc/se"
        cmp [lx_pbuf], rax
        jne .nofd
        call lx_fdpath
.nofd:  cmp dword [lx_aln], 0
        je .noal
        call lx_alias
.noal:  mov rax, "/home/sl"     ; the home's name before 0.0.341, in a saved line, a
        cmp [lx_pbuf], rax      ; config or an old /etc/alias: it reaches /home/brix
        jne .nold
        cmp word [lx_pbuf + 8], "op"
        jne .nold
        mov al, [lx_pbuf + 10]
        test al, al
        jz .old
        cmp al, '/'
        jne .nold
.old:   mov dword [lx_pbuf + 6], "brix"
.nold:  cmp dword [lx_fusen], 0 ; a FUSE program's folder is asked of that program
        je .mem
        call fuse_find
        jnc .mem
        pop rbx
        ret
.mem:   lea rsi, [lx_pbuf]      ; a search walks all entries (0.3 ms for 17000), so the
        mov eax, 0x811C9DC5     ; last answers are kept: rdx = this path's slot
.h:     movzx ecx, byte [rsi]
        inc rsi
        xor eax, ecx
        imul eax, eax, 16777619
        test ecx, ecx
        jnz .h
        mov ecx, eax
        shr ecx, 16
        xor eax, ecx
        and eax, FM_N - 1
        imul eax, eax, FM_SIZE
        lea rdx, [lx_fmemo]
        add rdx, rax
        mov rbx, [rdx + FM_ENT]
        test rbx, rbx
        jz .notd
        mov rax, [lx_fmoved]    ; it was found there: right while no entry went away and
        cmp [rdx + FM_GEN], rax ; it still has the name (one that goes loses it first)
        jne .walk
        lea rdi, [rbx + 24]
        call .same
        jne .walk
        mov rax, rbx
        jmp .is
.notd:  mov rax, [lx_fnamed]    ; it was not there: right while no entry got a name
        cmp [rdx + FM_GEN], rax
        jne .walk
        lea rdi, [rdx + FM_PATH]
        call .same
        je .none2
.walk:  lea rbx, [lx_files]
.look:  cmp qword [rbx], 0
        je .none
        lea rsi, [lx_pbuf]
        lea rdi, [rbx + 24]
.cmp:   mov al, [rsi]
        cmp al, [rdi]
        jne .next
        inc rsi
        inc rdi
        test al, al
        jnz .cmp
        mov rax, [lx_fmoved]
        mov [rdx + FM_GEN], rax
        mov [rdx + FM_ENT], rbx
        mov rax, rbx
.is:    cmp dword [rax + 16], 0
        jne .hit
        add rax, [rax + 8]      ; another name for an entry further up
.hit:   pop rbx
        cmp byte [lx_slash], 0  ; a path ending in / names a folder only
        je .isdir
        cmp dword [rax + 16], DIR
        je .isdir
        mov byte [lx_notdir], 1
        xor eax, eax
.isdir: ret
.next:  add rbx, [rbx]
        jmp .look
.none:  mov rax, [lx_fnamed]
        mov [rdx + FM_GEN], rax
        mov qword [rdx + FM_ENT], 0
        lea rdi, [rdx + FM_PATH]
        lea rsi, [lx_pbuf]
.keep:  lodsb
        stosb
        test al, al
        jnz .keep
.none2: cmp dword [lx_pbuf], "/pro"
        jne .no
        cmp word [lx_pbuf + 4], "c/"
        jne .no
        call lx_ppfind
        pop rbx
        ret
.no:    xor eax, eax
        pop rbx
        ret
.long:  mov byte [lx_toolong], 1 ; lx_pbuf has half a path: nothing may be made by
        xor eax, eax            ; that name (lx_mkent, rename say ENAMETOOLONG)
        pop rbx
        ret
.same:  lea rsi, [lx_pbuf]      ; ZF = 1: the string at rdi is lx_pbuf's
.sc:    mov al, [rsi]
        cmp al, [rdi]
        jne .sr
        inc rsi
        inc rdi
        test al, al
        jnz .sc
.sr:    ret
; what lx_find keeps of one search. An entry that gets a name, by lx_move, rename or a
; load, adds one to lx_fnamed; places that become one (lx_hole) or a load to lx_fmoved.
FM_ENT   equ 0                  ; dq: the entry, 0 when there was none
FM_GEN   equ 8                  ; dq: lx_fmoved then, or lx_fnamed when there was none
FM_PATH  equ 16                 ; 256 bytes: the path, only when there was none
FM_SIZE  equ 272
FM_N     equ 256
lx_etoolong:
        mov rax, -36
        ret

; lx_fdpath: the whole path in lx_pbuf is /proc/self/fd/N/more, and fd N is an open file
; or folder: its path takes the place of /proc/self/fd/N, since Linux follows that
; link (Claude Code opens a folder, then names the files in it this way). Any other
; path stays. Changes rax rcx rdx rsi rdi.
lx_fdpath:
        cmp dword [lx_pbuf + 8], "lf/f"
        jne .r
        cmp word [lx_pbuf + 12], "d/"
        jne .r
        lea rsi, [lx_pbuf + 14]
        xor edi, edi
.dig:   movzx ecx, byte [rsi]
        cmp ecx, '/'
        je .fd
        sub ecx, '0'
        cmp ecx, 9
        ja .r                   ; no number, or nothing after it
        imul edi, edi, 10
        add edi, ecx
        cmp edi, LX_FDS
        jae .r
        inc rsi
        jmp .dig
.fd:    lea rax, [lx_pbuf + 14]
        cmp rsi, rax
        je .r
        call lx_fd
        test rax, rax
        jz .r
        cmp dword [rax + F_TYPE], FT_FILE
        jne .r
        mov rdx, [rax + F_A]
        add rdx, 24             ; rdx = its path, eax = how long
        xor eax, eax
.pl:    cmp byte [rdx + rax], 0
        je .pe
        inc eax
        jmp .pl
.pe:    cmp eax, 1              ; the top folder: more starts with the / already
        jne .pm
        xor eax, eax
.pm:    xor ecx, ecx            ; ecx = how long more is, with its 0
.ml:    inc ecx
        cmp byte [rsi + rcx - 1], 0
        jne .ml
        lea edi, [rax + rcx]
        cmp edi, 256
        ja .r                   ; too long: it stays, and is not found
        lea rdi, [lx_pbuf + rax]
        cmp rdi, rsi
        jbe .fw
        push rbx
.bk:    mov bl, [rsi + rcx - 1] ; more moves up: its last byte first
        mov [rdi + rcx - 1], bl
        dec ecx
        jnz .bk
        pop rbx
        jmp .put
.fw:    rep movsb
.put:   mov ecx, eax
        mov rsi, rdx
        lea rdi, [lx_pbuf]
        rep movsb
.r:     ret

; lx_fdname: CF clear and edi = N when lx_pbuf is /dev/fd/N or /proc/self/fd/N and
; nothing more. Changes rax rcx.
lx_fdname:
        mov rax, "/dev/fd/"
        lea rcx, [lx_pbuf + 8]
        cmp [lx_pbuf], rax
        je .num
        mov rax, "/proc/se"
        cmp [lx_pbuf], rax
        jne .no
        cmp dword [lx_pbuf + 8], "lf/f"
        jne .no
        cmp word [lx_pbuf + 12], "d/"
        jne .no
        lea rcx, [lx_pbuf + 14]
.num:   cmp byte [rcx], 0
        je .no
        xor edi, edi
.dig:   movzx eax, byte [rcx]
        sub eax, '0'
        cmp eax, 9
        ja .no
        imul edi, edi, 10
        add edi, eax
        cmp edi, LX_FDS
        jae .no
        inc rcx
        cmp byte [rcx], 0
        jne .dig
        clc
        ret
.no:    stc
        ret

; lx_alias: /etc/alias gave a folder another name ("/home/you /home/brix"), so paths
; written for another machine work here. If the whole path in lx_pbuf starts with that
; name, the folder's own name takes its place. Changes rax rcx rsi rdi.
lx_alias:
        cld
        mov ecx, [lx_aln]
        lea rsi, [lx_pbuf]
        lea rdi, [lx_alfrom]
        repe cmpsb
        jne .r
        mov al, [rsi]           ; the name ends there: the folder, or a path into it
        test al, al
        jz .is
        cmp al, '/'
        jne .r
.is:    mov rdi, rsi
        xor ecx, ecx
.len:   inc ecx                 ; ecx = the bytes after the name, with the 0
        cmp byte [rdi + rcx - 1], 0
        jne .len
        mov eax, [lx_alm]
        lea rdi, [rax + rcx]
        cmp edi, 256
        ja .r                   ; too long with the other name: left as it is
        lea rdi, [lx_pbuf + rax]
        cmp rdi, rsi
        jbe .mv
        lea rsi, [rsi + rcx - 1]        ; it grows: from the end
        lea rdi, [rdi + rcx - 1]
        std
.mv:    rep movsb
        cld
        mov ecx, eax
        lea rsi, [lx_alto]
        lea rdi, [lx_pbuf]
        rep movsb
.r:     ret

; lx_alread: read /etc/alias, one line "/another/name /a/folder", when the files are
; there. A line that makes no sense means no other name.
lx_alread:
        mov dword [lx_aln], 0
        lea rdi, [lx_alp]
        call lx_findr
        test rax, rax
        jz .r
        mov ecx, [rax + 16]
        and ecx, 0xF000
        cmp ecx, 0x8000         ; a plain file
        jne .r
        mov rcx, [rax + 8]      ; rcx = its bytes left
        mov edx, [rax + 20]
        lea rsi, [rax + rdx]
        lea rdi, [lx_alfrom]
        call .word
        cmp al, ' '
        jne .r
        mov r8d, edx
        lea rdi, [lx_alto]
        call .word
        test edx, edx
        jz .r
        mov [lx_alm], edx
        mov [lx_aln], r8d
.r:     ret
.word:  xor edx, edx            ; a name of 2 to 100 bytes that starts with /, to rdi:
        test rcx, rcx           ; edx = its length (0: none), al = the byte that ended it
        jz .none
        cmp byte [rsi], '/'
        jne .none
.w:     xor eax, eax
        test rcx, rcx
        jz .we
        lodsb
        dec rcx
        cmp al, ' '
        jbe .we
        cmp edx, 100
        jae .none
        mov [rdi + rdx], al
        inc edx
        jmp .w
.we:    cmp edx, 2
        jae .wr
.none:  xor edx, edx
        mov al, 1
.wr:    ret

lx_open:                        ; open(path, flags, mode)
        mov [lx_omode], edx
        push rsi
        call lx_findf
        pop rsi
        test rax, rax
        jz .none
        cmp rax, lx_fent
        je fuse_open
        mov ecx, esi            ; O_CREAT with O_EXCL: the file must not be there yet
        and ecx, 0xC0
        cmp ecx, 0xC0
        je .exist
        cmp dword [rax + 16], DEV
        je .dev
        call fifo_find
        jnz fifo_open           ; a named pipe
        test esi, 3             ; for writing
        jz .rd
        cmp dword [rax + 16], DIR
        je lx_eisdir
        test esi, 0x200         ; O_TRUNC: drop the old file, make a new one
        jz .file
        mov byte [rax + 24], 0
        push rax
        push rcx
        push rdx
        push rdi
        push r9
        call lx_gone            ; its memory goes back, unless it is still open
        pop r9
        pop rdi
        pop rdx
        pop rcx
        pop rax
        mov eax, [rax + 16]     ; with the old one's mode
        jmp .mkm
.rd:    test esi, 0x10000       ; O_DIRECTORY
        jz .file
        cmp dword [rax + 16], DIR
        jne lx_enotdir
.file:  mov rcx, rax
        mov eax, FT_FILE
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], rcx
        jmp lx_install
.none:  call lx_fdname          ; /dev/fd/N: a copy of fd N (bash's <(...))
        jnc lx_dup
.new:   test esi, 0x40          ; O_CREAT
        jz .pts
.make:  cmp dword [lx_fusen], 0
        jne fuse_creat          ; in a FUSE program's folder that program makes it
.own:   mov rcx, [lx_cur]       ; a file, with the mode asked for less the umask
        mov eax, [rcx + P_UMASK]
        xor eax, 0o22
        not eax
        and eax, [lx_omode]
        and eax, 0o777
        or eax, 0x8000
.mkm:   push rsi
        call lx_mkent
        pop rsi
        test rax, rax
        jz lx_enoent
        cmp rax, -4096          ; an error, not an entry
        ja .r
        jmp .file
.pts:   cmp dword [lx_pbuf], "/dev"
        jne lx_enoent
        cmp dword [lx_pbuf + 4], "/pts"
        jne lx_enoent
        cmp byte [lx_pbuf + 8], '/'
        jne lx_enoent
        movzx ecx, byte [lx_pbuf + 9]
        sub ecx, '0'
        cmp ecx, LX_PTYS
        jae lx_enoent
        cmp byte [lx_pbuf + 10], 0
        jne lx_enoent
        jmp lx_ptsopen
.exist: mov rax, -17            ; EEXIST
.r:     ret
.dev:   mov eax, [rax + 8]      ; what the device is
        cmp al, FT_DUP          ; /dev/stdin, stdout, stderr: a copy of fd 0, 1 or 2
        jne .dev2
        shr eax, 8
        mov edi, eax
        jmp lx_dup
.dev2:  cmp eax, FT_PTM
        je lx_ptmx
        cmp eax, FT_TTY         ; /dev/tty: the program's terminal
        jne .mk
        mov rcx, [lx_cur]
        mov ecx, [rcx + P_CTTY]
        test ecx, ecx
        js lx_enxio             ; none since setsid
        jz .fd0
        dec ecx
        jmp lx_ptsopen
.fd0:   xor edi, edi            ; the old way: the terminal on fd 0, when ptmx made it
        call lx_fd
        test rax, rax
        jz .con
        cmp dword [rax + F_TYPE], FT_PTS
        jne .con
        mov ecx, [rax + F_A]
        jmp lx_ptsopen
.con:   mov eax, FT_TTY
.mk:    cmp eax, FT_DSP
        jne .mk2
        cmp byte [lx_sdon], 0
        je lx_enodev            ; no sound card
.mk2:   cmp eax, FT_FUSED
        je fuse_dopen
        cmp eax, FT_KVM
        je lx_kvopen
        cmp al, FT_PROC
        je .proc
        cmp eax, 256            ; /dev/zero: FT_RAND + 256
        jae .proc
        call lx_fnew
        jmp lx_install
.proc:  mov ecx, eax            ; FT_PROC + 256 * which /proc file
        shr ecx, 8
        cmp al, FT_PROC
        jne .pk
        cmp ecx, 22             ; /dev/vault is there while a ciphered place is in use
        jne .bq
        cmp dword [lx_ddrive], 0
        je lx_enoent
        cmp byte [lx_dcr], 0
        je lx_enoent
        jmp .pk
.bq:    cmp ecx, 16             ; the battery's files are there only on a laptop
        jb .pk                  ; whose battery a brick reads
        cmp ecx, 23             ; /proc/power and the hardware files are there always
        jae .pk
        test byte [lx_bflag], 1
        jz lx_enoent
.pk:
        movzx eax, al
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], rcx
        mov rdx, [lx_pppid]     ; for /proc/N/...: N, as lx_find just saw it
        mov [rax + F_B], rdx
        jmp lx_install

; chmod(path, mode): the mode bits of a file made while Brix OS runs. A folder, a
; device, and the built-in files and those from the boot disk keep theirs.
lx_chmod:
        push rsi
        call lx_findf
        pop rsi
        test rax, rax
        jz lx_enoent
        cmp rax, lx_fent
        je fuse_chmod
.set:   mov rcx, rax            ; made while it runs: in lx_ram
        shr rcx, 32
        cmp ecx, LX_RAMHI
        jne lx_zero
        test byte [rax + 17], 0x80      ; a file (0x8000); folders and devices keep the
        jz lx_zero                      ; modes the code compares with
        and esi, 0o777
        or esi, 0x8000
        mov [rax + 16], esi
        jmp lx_zero

lx_fchmod:                      ; fchmod(fd, mode)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FILE
        jne lx_zero
        mov rax, [rax + F_A]
        jmp lx_chmod.set

lx_fchmodat:                    ; fchmodat(folder, path, mode)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        jmp lx_chmod
.r:     ret

lx_creat:                       ; creat(path, mode)
        mov edx, esi
        mov esi, 0x241          ; O_CREAT, O_TRUNC, O_WRONLY
        jmp lx_open

lx_mkdir:                       ; mkdir(path)
        call lx_findf           ; a FUSE program is asked only for what is not there:
                                ; fuse2fs marks its disk as broken at an "is there"
        test rax, rax
        jnz .have
        mov eax, DIR
        call lx_mkent
        test rax, rax
        jz lx_enoent
        cmp rax, -4096
        ja .r
        jmp lx_zero
.have:  mov rax, -17            ; EEXIST
.r:     ret

lx_unlink:                      ; unlink(path): the name goes; open files keep the bytes
        call lx_findf
        test rax, rax
        jz lx_enoent
        cmp rax, lx_fent
        je fuse_unlink          ; a FUSE program's
        cmp dword [rax + 16], DIR
        je lx_eisdir
        mov byte [rax + 24], 0
        call lx_gone
        lea rsi, [lx_pbuf]
        call lx_tomb
        lea rsi, [lx_pbuf]
        mov edx, 0x200          ; inotify: IN_DELETE
        xor ecx, ecx
        call lx_inoev
        jmp lx_zero

; lx_gone: rax = a file's entry, which just lost its name or its last open file. Once it
; has neither, the 2 MiB pieces wholly inside its bytes go back to the machine, so
; programs can have them; a new file that lands there gets fresh ones. Changes rax rcx
; rdx rdi r9.
lx_gone:
        mov rcx, rax
        shr rcx, 32
        cmp ecx, LX_RAMHI
        jne .r                  ; a built-in file
        cmp byte [rax + 24], 0
        jne .r                  ; it has a name
        push r8
        call fifo_find          ; a named pipe's name went: its slot is free
        jz .nof
        mov qword [r8 + FI_ENT], 0
        dec dword [lx_fifon]
.nof:   pop r8
        lea rdi, [lx_ofiles]
        mov r9d, LX_FILES
.o:     cmp dword [rdi + F_TYPE], FT_FILE
        jne .on
        cmp [rdi + F_A], rax
        je .r                   ; still open
.on:    add rdi, F_SIZE
        dec r9d
        jnz .o
        lea rdi, [rax + RAM_HDR]
        mov rcx, rax
        add rcx, [rax]
        jmp lx_give
.r:     ret

; lx_give: rdi = an address in lx_ram, rcx = where that part ends. The 2 MiB pieces
; wholly in between go back to the machine. Changes rax rcx rdx rdi.
lx_give:
        add rdi, 0x1FFFFF
        and rdi, -0x200000      ; the first whole piece
        and rcx, -0x200000      ; past the last
.g:     cmp rdi, rcx
        jae .r
        mov eax, edi
        shr eax, 21
        and eax, LX_PCS - 1
        mov rdx, [lx_rampd + rax * 8]
        test rdx, rdx
        jz .n
        mov qword [lx_rampd + rax * 8], 0
        invlpg [rdi]
        shr rdx, 21
        and edx, 0x7FFFFFF
        bts [lx_free], rdx
.n:     add rdi, 0x200000
        jmp .g
.r:     ret

; lx_tomb: the file named at rsi went. If a built-in file had that name, an entry in
; lx_ram keeps it, nameless so nothing finds it, and the built-in stays gone after a
; restart (lx_dtidy). A built-in that lost its name kept all but the first '/'.
lx_tomb:
        push rsi
        lea rdx, [lx_files]
.b:     mov rax, lx_ram
        cmp rdx, rax
        je .r                   ; no built-in had it
        mov rsi, [rsp]
        inc rsi
        lea rdi, [rdx + 25]
.c:     mov al, [rsi]
        cmp al, [rdi]
        jne .n
        inc rsi
        inc rdi
        test al, al
        jnz .c
        mov dword [lx_nent + 16], TOMB
        mov rsi, [rsp]
        lea rdi, [lx_nent + 24]
.p:     lodsb
        stosb
        test al, al
        jnz .p
        lea rcx, [lx_nent]
        xor edx, edx
        call lx_move
        test rax, rax
        jz .r                   ; no room: it comes back at a restart
        mov byte [rax + 24], 0
        jmp .r
.n:     add rdx, [rdx]
        jmp .b
.r:     pop rsi
        ret

lx_rename:                      ; rename(old, new)
        push rsi
        call lx_findf
        pop rdi
        test rax, rax
        jz lx_enoent
        cmp rax, lx_fent
        je fuse_rename          ; a FUSE program's
        cmp dword [rax + 16], DIR
        je lx_rndir
        push rax
        call lx_find            ; lx_pbuf: the new name
        pop rcx
        cmp dword [lx_fusen], 0
        je .nf
        push rax                ; into a FUSE program's folder: EXDEV, so mv copies
        push rcx
        call fuse_under
        test rax, rax
        pop rcx
        pop rax
        jnz .dir
.nf:    cmp byte [lx_toolong], 0
        jne lx_etoolong
        cmp rax, rcx
        je lx_zero              ; the same file
        test rax, rax
        jz .move
        cmp rax, lx_fent
        je .move
        cmp dword [rax + 16], DIR       ; onto a folder's name: EISDIR, as on Linux (the
        je lx_eisdir                    ; folder lost its name, its files their folder)
        mov byte [rax + 24], 0  ; the file it replaces goes, and its memory with it
        push rcx
        call lx_gone
        pop rcx
.move:  mov rax, rcx             ; a built-in file moves to memory first
        shr rax, 32
        cmp eax, LX_RAMHI
        je .name
        mov rdx, [rcx + 8]
        call lx_move
        test rax, rax
        jz lx_enospc
        mov rcx, rax
.name:  push rcx
        inc qword [lx_fnamed]
        inc dword [lx_incook]   ; inotify: IN_MOVED_FROM and IN_MOVED_TO share a number
        lea rsi, [rcx + 24]
        mov edx, 0x40
        mov ecx, [lx_incook]
        call lx_inoev
        mov rcx, [rsp]
        lea rsi, [rcx + 24]     ; the old name went
        call lx_tomb
        pop rcx
        lea rsi, [lx_pbuf]
        lea rdi, [rcx + 24]
.c:     lodsb
        stosb
        test al, al
        jnz .c
        lea rsi, [rcx + 24]
        mov edx, 0x80
        mov ecx, [lx_incook]
        call lx_inoev
        jmp lx_zero
.dir:   mov rax, -18            ; EXDEV
        ret

; lx_rndir: rename a folder, for lx_rename: rax = its entry, rdi = the new path. Each
; name under it changes, and so does the folder of each program in it; the bytes stay. A
; folder with built-in files under it, and one that a FUSE program serves, has such a
; folder in it or goes into one, answers EXDEV, so mv copies it.
RD_NEW   equ 0                  ; its frame, at rbp: the new path,
RD_OLD   equ 256                ; the old one,
RD_TMP   equ 512                ; and a name being made
RD_SIZE  equ 768
lx_rndir:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        sub rsp, RD_SIZE
        mov rbp, rsp
        cld
        mov rbx, rax            ; rbx = the folder
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .xdev               ; built in
        call lx_find            ; lx_pbuf = the new path, r14 = what has that name now
        mov r14, rax
        cmp dword [lx_fusen], 0
        je .own
        call fuse_under
        test rax, rax
        jnz .xdev               ; into a FUSE program's folder
.own:
        mov rax, -36            ; ENAMETOOLONG
        cmp byte [lx_toolong], 0
        jne .out
        mov rax, -20            ; ENOTDIR: "file/"
        cmp byte [lx_notdir], 0
        jne .out
        xor eax, eax
        cmp r14, rbx
        je .out                 ; the same folder
        lea rsi, [rbx + 24]
        lea rdi, [rbp + RD_OLD]
        call .copy
        mov r12d, ecx           ; r12d = the old path's length
        cmp dword [lx_fusen], 0
        je .nof
        lea rdx, [lx_fuses]
        mov r8d, LX_FUSES
.fw:    mov eax, [rdx + FC_STATE]
        sub eax, 2
        cmp eax, 1
        ja .fn
        lea rsi, [rdx + FC_PATH]
        call .under
        je .xdev                ; a FUSE program serves it, or a folder in it
.fn:    add rdx, FC_SIZE
        dec r8d
        jnz .fw
.nof:
        lea rsi, [lx_pbuf]
        lea rdi, [rbp + RD_NEW]
        call .copy
        mov r13d, ecx           ; r13d = the new one's
        lea rsi, [rbp + RD_NEW]
        call .under
        mov rax, -22            ; EINVAL: into itself
        je .out
        test r14, r14
        jz .par
        mov rax, -20            ; ENOTDIR: onto a file
        cmp dword [r14 + 16], DIR
        jne .out
        mov rax, r14
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .xdev
        lea rdx, [lx_files]     ; onto a folder: only when nothing is in it
.ew:    cmp qword [rdx], 0
        je .walk0
        lea rsi, [rbp + RD_NEW]
        lea rdi, [rdx + 24]
        mov ecx, r13d
        repe cmpsb
        jne .en
        cmp byte [rdi], '/'
        mov rax, -39            ; ENOTEMPTY
        je .out
.en:    add rdx, [rdx]
        jmp .ew
.par:   lea rdi, [rbp + RD_NEW] ; the folder it goes in must be there
        mov ecx, r13d
.ps:    dec ecx
        jz .walk0               ; in /
        cmp byte [rdi + rcx], '/'
        jne .ps
        mov byte [rdi + rcx], 0
        lea r15, [rdi + rcx]
        call lx_findr
        mov byte [r15], '/'
        mov rcx, -2             ; ENOENT
        test rax, rax
        jz .err
        mov rcx, -20            ; ENOTDIR
        cmp dword [rax + 16], DIR
        jne .err
.walk0: lea rdx, [lx_files]     ; before a name changes: can they all?
.w0:    cmp qword [rdx], 0
        je .go
        lea rsi, [rdx + 24]
        call .under
        jne .n0
        mov rax, rdx
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .xdev
        xor ecx, ecx
.l0:    inc ecx
        cmp byte [rdx + 24 + rcx], 0
        jne .l0
        sub ecx, r12d
        add ecx, r13d
        cmp ecx, 255
        mov rax, -36            ; ENAMETOOLONG
        ja .out
.n0:    add rdx, [rdx]
        jmp .w0
.go:    test r14, r14
        jz .ev
        mov byte [r14 + 24], 0  ; the empty folder it replaces goes
        mov rax, r14
        call lx_gone
.ev:    inc dword [lx_incook]
        lea rsi, [rbp + RD_OLD]
        mov edx, 0x40000040     ; inotify: IN_MOVED_FROM of a folder
        mov ecx, [lx_incook]
        call lx_inoev
        mov rbx, lx_ram         ; the names; all of them are in lx_ram
.w1:    cmp qword [rbx], 0
        je .cwd
        lea rsi, [rbx + 24]
        call .under
        jne .n1
        call lx_tomb            ; a built-in file of the old name stays gone
        xor r15d, r15d          ; r15 = its time of change, if it keeps one
        cmp byte [rbx + RAM_MT - 1], 0
        jne .nt
        mov r15, [rbx + RAM_MT]
.nt:    lea rsi, [rbx + 24]
        call .make
        cmp byte [rbp + RD_TMP + RAM_MT - 24 - 1], 0
        jne .put
        mov [rbp + RD_TMP + RAM_MT - 24], r15
.put:   lea rsi, [rbp + RD_TMP]
        lea rdi, [rbx + 24]
        mov ecx, 256 / 8
        rep movsq
.n1:    add rbx, [rbx]
        jmp .w1
.cwd:   inc qword [lx_fnamed]
        lea rbx, [lx_procs]     ; the programs in it
.w2:    cmp dword [rbx + P_STATE], 0
        je .n2
        lea rsi, [rbx + P_CWD]
        call .under
        jne .n2
        xor ecx, ecx
.l2:    inc ecx
        cmp byte [rbx + P_CWD + rcx], 0
        jne .l2
        sub ecx, r12d
        add ecx, r13d
        cmp ecx, 255
        ja .n2
        lea rsi, [rbx + P_CWD]
        call .make
        lea rsi, [rbp + RD_TMP]
        lea rdi, [rbx + P_CWD]
        mov ecx, 256 / 8
        rep movsq
.n2:    add rbx, P_SIZE
        cmp rbx, [lx_pend]
        jb .w2
        lea rsi, [rbp + RD_NEW]
        mov edx, 0x40000080     ; IN_MOVED_TO
        mov ecx, [lx_incook]
        call lx_inoev
        xor eax, eax
.out:   add rsp, RD_SIZE
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret
.err:   mov rax, rcx
        jmp .out
.xdev:  mov rax, -18            ; EXDEV
        jmp .out
; .copy: the string at rsi to rdi, at most 256 bytes with its 0. ecx = its length
.copy:  xor ecx, ecx
.cc:    mov al, [rsi + rcx]
        mov [rdi + rcx], al
        inc ecx
        test al, al
        jnz .cc
        dec ecx
        ret
; .under: ZF = 1: the path at rsi is the old folder or lies in it. Keeps rsi, changes rdi rcx
.under: push rsi
        lea rdi, [rbp + RD_OLD]
        mov ecx, r12d
        repe cmpsb
        jne .ur
        cmp byte [rsi], 0
        je .ur
        cmp byte [rsi], '/'
.ur:    pop rsi
        ret
; .make: RD_TMP = the path at rsi, with the new folder for the old, then zeros
.make:  push rsi
        lea rdi, [rbp + RD_TMP]
        xor eax, eax
        mov ecx, 256 / 8
        rep stosq
        lea rsi, [rbp + RD_NEW]
        lea rdi, [rbp + RD_TMP]
        mov ecx, r13d
        rep movsb
        pop rsi
        add rsi, r12
.mk:    lodsb
        stosb
        test al, al
        jnz .mk
        ret

; lx_mkent: a new file or folder (mode eax) named lx_pbuf, in a folder that
; exists. rax = its entry, 0 when the folder is missing, -28 when memory is full.
lx_mkent:
        cmp byte [lx_toolong], 0
        jne lx_etoolong
        cmp dword [lx_fusen], 0
        je .own
        push rax
        call fuse_under         ; in a FUSE program's folder only a folder is made
        test rax, rax
        pop rax
        jnz fuse_mk
.own:   cmp byte [lx_notdir], 0 ; "file/": that file is no folder
        jne lx_enotdir
        cmp byte [lx_slash], 0  ; "new/" can only be a new folder
        je .mk
        cmp eax, DIR
        jne lx_eisdir
.mk:    mov [lx_nent + 16], eax
        lea rsi, [lx_pbuf]
        lea rdi, [lx_nent + 24]
.c:     lodsb
        stosb
        cmp al, '/'
        jne .nc
        lea rdx, [rdi - 1]      ; the last /
.nc:    test al, al
        jnz .c
        lea rdi, [lx_nent + 24]
        cmp rdx, rdi
        je .top                 ; in /
        mov byte [rdx], 0
        push rdx
        call lx_findr           ; its folder
        pop rdx
        mov byte [rdx], '/'
        test rax, rax
        jz .r
        cmp dword [rax + 16], DIR
        jne .no
        mov rcx, rax            ; the folder changed now
        call lx_stamp
.top:   lea rcx, [lx_nent]
        xor edx, edx
        call lx_move
        test rax, rax
        jz .nsp
        lea rsi, [rax + 24]     ; inotify: IN_CREATE, with IN_ISDIR for a folder
        mov edx, 0x100
        cmp dword [rax + 16], DIR
        jne .ev
        or edx, 0x40000000
.ev:    xor ecx, ecx
        jmp lx_inoev             ; it keeps rax
.nsp:   mov rax, -28            ; ENOSPC
.r:     ret
.no:    xor eax, eax
        ret

; lx_move: a new place for file rcx, with room for rdx bytes, twice over: the room
; of a deleted file when one is big enough, else the end of lx_ram. With no such place
; the spare room shrinks, to none at last. Its old place loses its name, and open files
; follow. rax = the new entry, 0 when lx_ram is full.
lx_move:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rcx
        mov rax, [rbx + 8]
        cmp rdx, rax
        cmovb rdx, rax          ; at least what it has
        mov rax, LX_RAM
        cmp rdx, rax
        ja .full                ; more than all the room: doubled, it would wrap
        lea rdx, [rdx * 2 + 4095]
        and rdx, -4096
        mov r13, rdx
        shr r13, 1              ; r13 = what was asked for, before it was doubled
        mov r12, [lx_ram_used]
        mov rax, rbx            ; the last file made grows where it is
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .new
        mov rax, lx_ram
        add rax, r12
        mov rcx, rbx
        add rcx, [rbx]
        cmp rcx, rax
        jne .new
        sub r12, [rbx]
        lea rax, [r12 + rdx + RAM_HDR + 8]
        mov rcx, LX_RAM
        cmp rax, rcx
        jbe .grow
        sub rcx, r12            ; not twice over: what is left after what was asked for
        sub rcx, RAM_HDR + 8    ; is shared, so other files find room there too
        sub rcx, r13
        jb .nogr
        shr rcx, 1
        lea rax, [r13 + rcx]
        and rax, -8
        cmp rax, r13
        jb .nogr
        mov rdx, rax
        jmp .grow
.nogr:  add r12, [rbx]          ; no room after it: a free place, as for any other file.
        jmp .new                ; It once got ENOSPC here with 1.2 GiB free
.grow:  lea rax, [rdx + RAM_HDR]
        mov [rbx], rax
        add rax, r12
        mov [lx_ram_used], rax
        mov rax, rbx
        jmp .out
.new:   mov rax, rbx            ; free places right after it: it grows into them, and no
        shr rax, 32             ; byte is copied
        cmp eax, LX_RAMHI
        jne .away
        mov rcx, [rbx]          ; rcx = its room with theirs
.nx:    lea rdi, [rbx + rcx]
        cmp qword [rdi], 0
        je .nxd
        call lx_hole.gone
        jne .nxd
        mov r8, [rdi]
        call lx_hole.open       ; an open file still reads this one
        je .nxd
        add rcx, r8
        jmp .nx
.nxd:   cmp rcx, [rbx]
        je .away
        lea rax, [rcx - RAM_HDR]
        cmp rax, r13
        jb .away
        cmp rdx, rax
        cmova rdx, rax
        mov [rbx], rcx
        inc qword [lx_fmoved]   ; entries went
        mov rdi, rbx
        call .split
        mov rax, rbx
        jmp .out
.away:  xor r14d, r14d
.try:   call lx_hole
        mov rdi, rax
        test rax, rax
        jnz .hole               ; it keeps the distance to the next entry
        lea rax, [r12 + rdx + RAM_HDR + 8]      ; 8: the 0 that ends the list stays
        mov rdi, LX_RAM
        cmp rax, rdi
        jbe .end
        inc r14d                ; no place has room for it twice over: half of that spare,
        mov ecx, r14d           ; a quarter, none. A 93 MB file once got ENOSPC with 594
        and ecx, 0x7F           ; MiB free
        cmp ecx, 3
        ja .full
        jb .less
        test r14d, 0x80         ; but before none, once: the other files' spare room
        jnz .bare
        mov r14d, 0x80
        call .take
        lea rdx, [r13 * 2]
        jnz .try                ; some gave: from twice over again
        mov r14d, 0x83
.bare:  xor edx, edx
        jmp .none
.less:  mov rdx, r13
        shr rdx, cl
.none:  lea rdx, [rdx + r13 + 7]
        and rdx, -8
        jmp .try
.end:   mov rdi, lx_ram
        add rdi, r12
        call .room
        jc .full
        lea rax, [rdx + RAM_HDR]
        add [lx_ram_used], rax
        mov [rdi], rax          ; the distance to the next entry
        jmp .fill
.hole:  call .room
        jc .full
        call .split
        jmp .fill

; .take: each file with over 2 MiB to spare keeps 1 MiB of it, and the rest is a free
; place. ZF = 0 when one gave some. Without it a log of 291 MB kept 290 MB more to
; itself, and new files got ENOSPC while df showed 388 MB. Changes rax rcx rdx r8 r9.
.take:  push rdi
        push rsi
        push r12
        push r13
        xor r12d, r12d
        mov rdi, lx_ram
.tk:    mov rsi, [rdi]
        test rsi, rsi
        jz .tkd
        cmp byte [rdi + 24], 0
        je .tkn
        mov r13, [rdi + 8]
        lea rdx, [r13 + 0x100000 + 7]
        and rdx, -8
        lea rax, [rdx + RAM_HDR + 0x100000]
        cmp rsi, rax
        jbe .tkn
        call .split
        cmp rsi, [rdi]
        je .tkn                 ; no memory for the free place's header
        inc r12d
.tkn:   add rdi, [rdi]
        jmp .tk
.tkd:   test r12d, r12d
        jz .tkr
        inc qword [lx_fmoved]   ; never 0 again: ZF = 0
.tkr:   pop r13
        pop r12
        pop rsi
        pop rdi
        ret

; .split: the place at rdi gets room for rdx bytes. What is left of it stays a free
; place of its own: an empty folder once took 82 MiB. Changes rax rcx rdx r8 r9.
.split: mov rcx, [rdi]
        sub rcx, rdx
        sub rcx, RAM_HDR
        cmp rcx, RAM_HDR
        jb .sr
        lea rax, [rdi + rdx + RAM_HDR]
        cmp rdx, 0x800000       ; a file of 4 MiB or less: the free place's header goes in
        ja .far                 ; the piece where the file's bytes end. Further on, the
                                ; header alone took a piece of its own. (A bigger file
                                ; keeps all its room, or each append could move it.)
        lea r8, [rdi + r13 + RAM_HDR + 8]       ; where the bytes end
        mov r9, r8
        or r9, 0x1FFFFF
        sub r9, RAM_HDR - 1     ; the last place for a header in that piece
        cmp r9, r8
        jb .far
        cmp rax, r9
        jbe .far
        mov rax, r9
        lea rdx, [r9 - RAM_HDR]
        sub rdx, rdi
        mov rcx, [rdi]
        sub rcx, rdx
        sub rcx, RAM_HDR
.far:   push rdi
        push rcx
        mov rdi, rax
        lea rcx, [rax + RAM_HDR]
        call lx_mem             ; memory for its header, or it stays one place
        pop rcx
        pop rdi
        jc .sr
        mov [rax], rcx
        mov qword [rax + 8], 0
        mov dword [rax + 16], 0
        mov dword [rax + 20], RAM_HDR
        mov byte [rax + 24], 0
        lea rcx, [rdx + RAM_HDR]
        mov [rdi], rcx
.sr:    ret
.fill:  inc qword [lx_fnamed]
        mov rax, [rbx + 8]
        mov [rdi + 8], rax
        mov eax, [rbx + 16]
        mov [rdi + 16], eax
        mov dword [rdi + 20], RAM_HDR
        mov r12, rdi
        add rdi, 24             ; the path's room, zeroed first: a deleted file's long
        mov ecx, 256 / 8        ; name could be left past the new one's end, where the
        xor eax, eax            ; time goes
        rep stosq
        lea rdi, [r12 + 24]
        lea rsi, [rbx + 24]
.p:     lodsb
        stosb
        test al, al
        jnz .p
        mov rcx, [rbx + 8]      ; the bytes
        mov esi, [rbx + 20]
        add rsi, rbx
        lea rdi, [r12 + RAM_HDR]
        rep movsb
        mov rcx, r12            ; made or grown: it changed now
        call lx_stamp
        mov byte [rbx + 24], 0
        lea rax, [lx_ofiles]
        mov ecx, LX_FILES
.f:     cmp dword [rax + F_TYPE], FT_FILE
        jne .fn
        cmp [rax + F_A], rbx
        jne .fn
        mov [rax + F_A], r12
.fn:    add rax, F_SIZE
        dec ecx
        jnz .f
        mov rax, rbx
        push r8
        call fifo_find          ; a named pipe's slot follows too
        jz .nof
        mov [r8 + FI_ENT], r12
.nof:   pop r8
        mov rax, rbx            ; the old place has no name and no open file now: its
        call lx_gone            ; memory goes back
        mov rax, r12
        jmp .out
.full:  xor eax, eax
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; .room: memory for the header and the bytes at the new place (rdi), or CF = 1
.room:  mov rcx, [rbx + 8]
        lea rcx, [rdi + rcx + RAM_HDR + 8]
        jmp lx_mem

; lx_mem: rdi = where a write into lx_ram starts, rcx = where it ends. Give memory now
; to each 2 MiB piece in between that has none, unless that would leave fewer than
; LX_KEEP pieces for programs to start: then CF = 1, nothing is given, and the write gets
; ENOSPC where it would have broken with a page fault. Keeps every register.
lx_mem:
        push rax
        push rcx
        push rdx
        push rsi
        push r8
        cmp rdi, rcx
        jae .ok                 ; nothing to write: CF = 0
        mov rsi, rdi
        shr rsi, 21             ; the first piece
        dec rcx
        shr rcx, 21             ; and the last
        xor r8d, r8d            ; r8 = the pieces with no memory
        mov rdx, rsi
.c:     mov eax, edx
        and eax, LX_PCS - 1
        cmp qword [lx_rampd + rax * 8], 1
        adc r8d, 0
        inc rdx
        cmp rdx, rcx
        jbe .c
        test r8d, r8d
        jz .ok
        push rcx
        call lx_freepcs
        pop rcx
        add r8d, LX_KEEP
        cmp eax, r8d
        jb .ok                  ; CF = 1: too few
.g:     mov eax, esi
        and eax, LX_PCS - 1
        lea rdx, [lx_rampd + rax * 8]
        cmp qword [rdx], 0
        jne .n
        call lx_chunk
        or rax, 0x83            ; present, writable, 2 MiB
        mov [rdx], rax
.n:     inc rsi
        cmp rsi, rcx
        jbe .g
        clc
.ok:    pop r8
        pop rsi
        pop rdx
        pop rcx
        pop rax
        ret

; lx_hole: rax = the smallest place in lx_ram deleted files left, with room for rdx
; bytes, or 0. Free places next to each other become one on the way, and their memory
; goes back. A place a deleted built-in keeps (TOMB) stays, and so does one an open
; file still reads. It changes rcx rsi rdi r8 r9.
lx_hole:
        push r10
        push r11
        xor eax, eax
        mov r8, -1              ; r8 = the smallest room found
        mov rsi, lx_ram
.e:     mov rcx, [rsi]
        test rcx, rcx
        jz .r
        mov rdi, rsi
        call .gone
        jne .n
        lea r10, [rsi + rcx]    ; r10 = the entry after it
        xor r11d, r11d          ; r11d = 1: they became one
.j:     cmp qword [r10], 0
        je .jd
        mov rdi, r10
        call .gone
        jne .jd
        call .open              ; an open file reads the next one
        je .jd
        test r11d, r11d
        jnz .add
        mov rdi, rsi
        call .open              ; or this one
        je .jd
        inc r11d
        inc qword [lx_fmoved]
.add:   add rcx, [r10]
        add r10, [r10]
        jmp .j
.jd:    test r11d, r11d
        jz .one
        mov [rsi], rcx
        push rax
        push rcx
        push rdx
        lea rdi, [rsi + RAM_HDR]
        mov rcx, r10
        call lx_give
        pop rdx
        pop rcx
        pop rax
.one:   sub rcx, RAM_HDR        ; its room
        cmp rcx, rdx
        jb .n
        cmp rcx, r8
        jae .n
        mov rdi, rsi
        call .open
        je .n
        mov r8, rcx
        mov rax, rsi
.n:     add rsi, [rsi]
        jmp .e
.r:     pop r11
        pop r10
        ret
; .gone: ZF = 1: the entry at rdi is a place a deleted file left
.gone:  cmp byte [rdi + 24], 0
        jne .gr
        cmp dword [rdi + 16], TOMB
        setne r9b
        cmp r9b, 1
.gr:    ret
; .open: ZF = 1: an open file reads the entry at rdi. Changes rdi r9
.open:  push rcx
        lea r9, [lx_ofiles]
        mov ecx, LX_FILES
.o:     cmp [r9 + F_A], rdi
        je .or
        add r9, F_SIZE
        dec ecx
        jnz .o
        or ecx, 1               ; ZF = 0
.or:    pop rcx
        ret

lx_fwrite:                      ; a file: rax = it, rsi = buf, rdx = n
        push rbx
        mov rbx, rax
        mov byte [rax + F_WR], 1
        mov rcx, [rax + F_A]
        cmp dword [rcx + 16], DIR
        je .dir
        test dword [rbx + F_FLAGS], 0x400       ; O_APPEND
        jz .at
        mov rax, [rcx + 8]
        mov [rbx + F_POS], rax
.at:    mov r8, [rbx + F_POS]
        mov rax, LX_RAM         ; a write that starts, is longer or ends past all the
        cmp r8, rax             ; room files have: no room. The sum once wrapped, and
        ja .full                ; the file's room came out tiny or negative
        cmp rdx, rax
        ja .full
        add r8, rdx             ; where the write ends
        cmp r8, rax
        ja .full
        mov rax, rcx
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .move               ; built in: it moves to memory
        mov rax, [rcx]
        sub rax, RAM_HDR        ; the room it has
        cmp r8, rax
        jbe .copy
.move:  push rsi
        push rdx
        mov rdx, r8
        call lx_move
        pop rdx
        pop rsi
        test rax, rax
        jz .full
        mov rcx, rax
.copy:  mov r9, rcx
        mov eax, [rcx + 20]
        lea rdi, [rcx + rax]
        mov rcx, [rbx + F_POS]  ; memory for what it writes, from the end or where it
        mov r8, [r9 + 8]        ; starts, whichever comes first, up to where it ends
        cmp rcx, r8
        cmova rcx, r8
        push rdi
        add rdi, rcx
        mov rcx, [rsp]
        add rcx, [rbx + F_POS]
        add rcx, rdx
        call lx_mem
        pop rdi
        jc .full
        mov rcx, [rbx + F_POS]
        mov r8, [r9 + 8]
        sub rcx, r8             ; a write past the end leaves zeros between, as on
        jbe .put                ; Linux, never the bytes a deleted file left there
        push rdi
        add rdi, r8
        xor eax, eax
        rep stosb
        pop rdi
.put:   add rdi, [rbx + F_POS]
        mov rcx, rdx
        mov rax, rdx
        rep movsb
        add [rbx + F_POS], rax
        mov rcx, [rbx + F_POS]
        cmp rcx, [r9 + 8]
        jbe .out
        mov [r9 + 8], rcx       ; it grew
.out:   mov rcx, r9
        call lx_stamp
        pop rbx
        ret
.dir:   pop rbx
        jmp lx_eisdir
.full:  pop rbx
lx_enospc:
        mov rax, -28            ; ENOSPC
        ret
lx_eisdir:
        mov rax, -21            ; EISDIR
        ret

; The *at calls name a path from a folder fd. Go's os package makes them all, and
; glibc's open and stat are openat and newfstatat.

; lx_atpath: edi = an *at call's folder fd, rsi = its path. rsi = the path to use: the
; same when it starts with / or the folder is the working one (AT_FDCWD), else the
; folder's path, a /, and it, in the 256 bytes at r11. CF and rax = -errno when edi is
; no open folder or the whole is too long. Changes rax, rcx, rdi, r9. In a chroot jail
; the folder's path starts with the jail's folder, which lx_find puts in front again:
; that part is left out.
lx_atpath:
        cmp rsi, 4096           ; no path: Rust's library asks so whether statx is
        jb .fault               ; there, and glibc turns that into newfstatat
        cmp edi, -100           ; AT_FDCWD
        je .as
        cmp byte [rsi], '/'
        je .as
        call lx_fd
        test rax, rax
        jz .badf
        cmp dword [rax + F_TYPE], FT_FUSE
        jne .mem
        mov rcx, [rax + F_FPATH]        ; a FUSE folder kept its path
        test rcx, rcx
        jz .notdir
        jmp .have
.mem:   cmp dword [rax + F_TYPE], FT_FILE
        jne .notdir
        mov rcx, [rax + F_A]
        cmp dword [rcx + 16], DIR
        jne .notdir
        add rcx, 24             ; the folder's path
.have:
        mov rax, [lx_cur]
        mov r9d, [rax + P_RLEN]
        test r9d, r9d
        jz .cp                  ; not in a jail
        push rdx
        lea rdi, [rax + P_ROOT]
        mov rax, rcx            ; rax = the folder's path, whole
.rp:    mov dl, [rdi]
        cmp dl, [rcx]
        jne .rno
        inc rdi
        inc rcx
        dec r9d
        jnz .rp
        mov dl, [rcx]           ; the jail's folder itself, or one in it
        test dl, dl
        jz .rok
        cmp dl, '/'
        je .rok
.rno:   mov rcx, rax            ; a folder outside (opened before chroot): kept whole,
.rok:   pop rdx                 ; so lx_find looks for it inside the jail, and fails
.cp:    mov rdi, r11
        lea r9, [r11 + 255]     ; the last byte, kept for the 0
.f:     mov al, [rcx]
        test al, al
        jz .sl
        cmp rdi, r9
        jae .long
        stosb
        inc rcx
        jmp .f
.sl:    cmp rdi, r9
        jae .long
        mov al, '/'
        stosb
.p:     lodsb
        test al, al
        jz .end
        cmp rdi, r9
        jae .long
        stosb
        jmp .p
.end:   stosb
        mov rsi, r11
.as:    clc
        ret
.fault: mov rax, -14            ; EFAULT
        stc
        ret
.badf:  mov rax, -9             ; EBADF
        stc
        ret
.notdir: mov rax, -20           ; ENOTDIR
        stc
        ret
.long:  mov rax, -36            ; ENAMETOOLONG
        stc
        ret

lx_openat:                      ; openat(folder, path, flags, mode)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        mov edx, r10d
        jmp lx_open
.r:     ret

lx_fstatat:                     ; newfstatat(folder, path, buf, flags)
        test r10d, 0x1000       ; AT_EMPTY_PATH with no path: the folder's own file
        jz .path
        cmp byte [rsi], 0
        jne .path
        mov rsi, rdx
        jmp lx_fstat
.path:  lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        jmp lx_stat
.r:     ret

lx_mkdirat:                     ; mkdirat(folder, path, mode)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        jmp lx_mkdir
.r:     ret

lx_unlinkat:                    ; unlinkat(folder, path, flags): AT_REMOVEDIR for a folder
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        test edx, 0x200
        jnz lx_rmdir
        jmp lx_unlink
.r:     ret

lx_renameat2:                   ; renameat2(folder, old, folder, new, flags): no flags
        test r8d, r8d
        jnz lx_einval
lx_renameat:                    ; renameat(folder, old, folder, new)
        push rdx
        lea r11, [lx_atb]
        call lx_atpath
        pop rdi
        jc .r
        push rsi                ; the old path
        mov rsi, r10
        lea r11, [lx_atb2]
        call lx_atpath
        pop rdi
        jc .r
        jmp lx_rename
.r:     ret

lx_readlinkat:                  ; readlinkat(folder, path, buf, size)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        mov rdx, r10
        jmp lx_readlink
.r:     ret

; A file keeps no times here, so setting them changes nothing; the call still says
; whether the file is there (Claude Code's lock files give up on an error).
lx_utime:                       ; utime(path, times), utimes(path, times): now, whatever
        xor esi, esi            ; times says
lx_utimeat:                     ; rdi = a path, rsi = struct timespec[2] or 0 for now
        push rsi
        call lx_findf
        pop rsi
        test rax, rax
        jz lx_enoent
        cmp rax, lx_fent        ; a FUSE program's file: that program sets them
        je fuse_utime
lx_utimes:                      ; rax = a file's entry: its time of change from rsi
        mov rcx, rax
        test rsi, rsi
        jz .now
        mov rax, [rsi + 24]     ; the change time's nanoseconds
        cmp rax, 0x3FFFFFFE     ; UTIME_OMIT
        je lx_zero
        cmp rax, 0x3FFFFFFF     ; UTIME_NOW
        je .now
        mov rax, [rsi + 16]
        call lx_stampat
        jmp lx_zero
.now:   call lx_stamp
        jmp lx_zero
lx_utimensat:                   ; utimensat(folder, path, times, flags)
        test rdx, rdx
        jz .tok
        UPTR rdx, lx_efault
.tok:   test rsi, rsi
        jz .fd                  ; no path: the file open on the fd
        push rdx
        lea r11, [lx_atb]
        call lx_atpath
        pop rdx
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        jmp lx_utimeat
.fd:    call lx_fd
        test rax, rax
        jz lx_ebadf
        mov rsi, rdx
        cmp dword [rax + F_TYPE], FT_FUSE
        je .fu
        cmp dword [rax + F_TYPE], FT_FILE
        jne lx_zero
        mov rax, [rax + F_A]
        jmp lx_utimes
.fu:    mov rcx, [rax + F_B]
        mov edx, [rax + F_FGEN]
        mov rax, [rax + F_A]
        jmp fuse_times
.r:     ret

; lx_stamp: file entry rcx changed now. lx_stampat: its time of change is rax, seconds
; since 1970. Only a file made while SO runs keeps one (RAM_MT). Keep all registers.
lx_stamp:
        push rax
        push rdx
        push rcx
        mov rax, [lx_now]
        xor edx, edx
        mov ecx, 1000
        div rcx
        add rax, [lx_epoch]
        pop rcx
        pop rdx
        call lx_stampat
        pop rax
        ret
lx_stampat:
        push rdx
        mov rdx, rcx
        shr rdx, 32
        cmp edx, LX_RAMHI
        jne .r
        cmp byte [rcx + RAM_MT - 1], 0
        jne .r
        mov [rcx + RAM_MT], rax
.r:     pop rdx
        ret

lx_faccessat:                   ; faccessat(folder, path, mode)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov rsi, rdx
        jmp lx_access
.r:     ret

lx_prlimit:                     ; prlimit64(pid, what, new, old): no limits but these
        test r10, r10
        jz lx_zero
        mov rax, -1             ; RLIM_INFINITY
        mov rcx, rax
        cmp esi, 7              ; RLIMIT_NOFILE: the open-file table
        jne .st
        mov eax, LX_FDS
        mov ecx, eax
.st:    cmp esi, 3              ; RLIMIT_STACK: the 2 MiB a program gets
        jne .put
        mov eax, 0x200000
.put:   mov [r10], rax
        mov [r10 + 8], rcx
        xor eax, eax
        ret

lx_stat:                        ; stat(path, buf)
        push rsi
        call lx_findf
        pop rsi
        test rax, rax
        jz .pts
        mov rdx, rax
        jmp lx_fill
.pts:   call lx_fdname          ; /dev/fd/N, /proc/self/fd/N: the file open there
        jnc lx_fstat
        cmp dword [lx_pbuf], "/dev"     ; /dev/pts/N while that terminal is open, as
        jne lx_enoent                   ; fstat on it says: ttyname compares the two
        cmp dword [lx_pbuf + 4], "/pts" ; (sshd's openpty asks it)
        jne lx_enoent
        cmp byte [lx_pbuf + 8], '/'
        jne lx_enoent
        movzx ecx, byte [lx_pbuf + 9]
        sub ecx, '0'
        cmp ecx, LX_PTYS
        jae lx_enoent
        cmp byte [lx_pbuf + 10], 0
        jne lx_enoent
        imul eax, ecx, PT_SIZE
        lea rdx, [lx_ptys + rax]
        cmp byte [rdx + PT_USED], 0
        je lx_enoent
        xor edx, edx
        or ecx, 0x8800
        jmp lx_fstat.rdpt
lx_fstat:                       ; fstat(fd, buf)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        xor edx, edx
        mov ecx, [rax + F_TYPE]
        cmp ecx, FT_FUSE
        je fuse_fstat
        cmp ecx, FT_FILE
        jne .dev
        mov rdx, [rax + F_A]
        jmp lx_fill
.dev:   cmp ecx, FT_MEM
        jne .pipe
        mov rcx, [rax + F_A]
        push qword [rcx + MO_SIZE]
        mov eax, TXT
        call lx_fill
        pop qword [rsi + 48]    ; its size
        ret
.pipe:  cmp ecx, FT_TTY          ; terminals first, while rax is still the file
        je .tty
        cmp ecx, FT_PTS
        je .pts
        mov eax, 0x1180         ; a pipe
        cmp ecx, FT_PIPER
        je lx_fill
        cmp ecx, FT_PIPEW
        je lx_fill
        mov eax, 0xC1FF         ; a socket
        cmp ecx, FT_SOCK
        je lx_fill
        cmp ecx, FT_LSN
        je lx_fill
        cmp ecx, FT_DRM         ; the graphics chip: device 226, 128
        jne .rest
        mov ecx, 0xE280
        jmp .rdev
.rest:  mov eax, 0x21B6         ; the rest: devices
        jmp lx_fill
.pts:   mov ecx, [rax + F_A]
        or ecx, 0x8800          ; /dev/pts/N: device 136, N, its owner's alone
.rdpt:  push rcx                ; (sshd makes it so, unless it is so)
        mov eax, 0x2180
        jmp .rdf
.tty:   mov ecx, 0x500          ; /dev/tty: device 5, 0
.rdev:  push rcx
        mov eax, 0x21B6
.rdf:   call lx_fill
        pop qword [rsi + 40]    ; st_rdev: which terminal, for tty
        ret
lx_fill:                        ; rdx = the entry (0: eax = the mode), rsi = struct stat
        cmp rdx, lx_fent        ; a FUSE program's file: all it said is in lx_fattr
        jne .own
        lea rdx, [lx_fattr]
        jmp fuse_stat
.own:   mov rdi, rsi
        mov ecx, 144 / 8
        mov r8d, eax
        xor eax, eax
        rep stosq
        mov qword [rsi + 16], 1         ; links
        mov qword [rsi + 56], 4096      ; block size
        mov eax, r8d
        test rdx, rdx
        jz .mode
        mov [rsi + 8], rdx              ; the inode number: where the entry is
        mov eax, [rdx + 16]
        cmp eax, DEV
        jne .plain
        cmp byte [rdx + 8], FT_DRM      ; the graphics nodes: device 226, 0 and 226, 128
        jne .mode
        mov qword [rsi + 40], 0xE280
        cmp byte [rdx + 24 + 9], 'c'    ; /dev/dri/card0
        jne .mode
        mov qword [rsi + 40], 0xE200
        jmp .mode
.plain: mov rcx, [rdx + 8]
        mov [rsi + 48], rcx             ; size
        add rcx, 511
        shr rcx, 9
        mov [rsi + 64], rcx             ; 512-byte blocks
        mov rcx, rdx                    ; a file made while SO runs has its time
        shr rcx, 32
        cmp ecx, LX_RAMHI
        jne .mode
        cmp byte [rdx + RAM_MT - 1], 0
        jne .mode
        mov rcx, [rdx + RAM_MT]
        mov [rsi + 72], rcx             ; read, changed, its entry changed: all one
        mov [rsi + 88], rcx
        mov [rsi + 104], rcx
.mode:  test rdx, rdx
        jz .nof
        push r8
        push rax
        mov rax, rdx
        call fifo_find
        pop rax
        pop r8
        jz .nof
        and eax, 0o777          ; a named pipe
        or eax, 0x1000
.nof:   mov [rsi + 24], eax
        xor eax, eax
        ret

lx_access:                      ; access(path, mode)
        push rsi
        call lx_findf
        pop rsi
        test rax, rax
        jz lx_enoent
        test esi, 1             ; X_OK: may it run?
        jz lx_zero
        test dword [rax + 16], 0x49
        jnz lx_zero
        mov rax, -13            ; EACCES
        ret

lx_lseek:                       ; lseek(fd, offset, whence)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FUSE
        je .fuse
        cmp dword [rax + F_TYPE], FT_MEM
        je .mem
        cmp dword [rax + F_TYPE], FT_FILE
        jne .pipe
        mov rcx, [rax + F_A]
        cmp edx, 1
        jb .set
        je .cur
        cmp edx, 2
        jne lx_einval
        add rsi, [rcx + 8]
        jmp .set
.fuse:  cmp edx, 1
        jb .set
        je .cur
        cmp edx, 2
        jne lx_einval
        push rax                ; from its end: the serving program knows where that is
        push rsi
        call fuse_size
        pop rsi
        pop rcx
        test rax, rax
        js .fr
        add rsi, rax
        mov rax, rcx
        jmp .set
.fr:    ret
.cur:   add rsi, [rax + F_POS]
.set:   test rsi, rsi
        js lx_einval
        mov [rax + F_POS], rsi
        mov rax, rsi
        ret
.mem:   cmp edx, 2              ; shared memory keeps no place: the end is its size
        ja lx_einval
        jb .m0
        mov rcx, [rax + F_A]
        mov rax, [rcx + MO_SIZE]
        add rax, rsi
        ret
.m0:    xor eax, eax
        test edx, edx
        cmovz rax, rsi
        ret
.pipe:  cmp dword [rax + F_TYPE], FT_PROC
        jne .null
        cmp dword [rax + F_A], HW_MEM
        jb .null
        cmp edx, 1              ; a hardware file: its place is an address
        jb .set
        je .cur
        cmp dword [rax + F_A], HW_STORE
        jne lx_einval
        cmp edx, 2              ; the store has an end
        jne lx_einval
        mov rcx, [lx_stsize]
        shl rcx, 9
        add rsi, rcx
        jmp .set
.null:  cmp dword [rax + F_TYPE], FT_NULL
        je lx_zero              ; /dev/null stays at 0, as on Linux
        mov rax, -29            ; ESPIPE
        ret

; getdents64(fd, buf, n): the folder's entries. The place in the folder is a number that
; only grows along the list: the count for a built-in file, GD_RAM and where it lies for
; one in lx_ram, and GD_PID and the count for /proc's programs. So places that become one
; (lx_hole) or two (lx_move) while a program lists and deletes make it skip nothing.
GD_RAM   equ 1 << 40
GD_PID   equ 1 << 41
lx_getdents:
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FUSE
        je fuse_dents
        cmp dword [rax + F_TYPE], FT_FILE
        jne lx_enotdir
        mov rcx, [rax + F_A]
        cmp dword [rcx + 16], DIR
        jne lx_enotdir
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov r15, rax            ; the open file
        mov r12, rcx            ; the folder
        mov r13, rsi            ; where the next record goes
        lea r14, [rsi + rdx]    ; the end of the buffer
        mov r9, rsi             ; where the buffer starts
        xor r8d, r8d            ; the folder's path length, 0 for /
        cmp word [r12 + 24], "/"
        je .start
.dl:    cmp byte [r12 + 24 + r8], 0
        je .start
        inc r8d
        jmp .dl
.start: xor ebx, ebx            ; the entry's number
        lea rbp, [lx_files]
.walk:  cmp qword [rbp], 0
        je .end
        mov rax, rbp
        shr rax, 32
        cmp eax, LX_RAMHI
        jne .bi
        mov ebx, ebp
        mov rax, GD_RAM
        or rbx, rax
.bi:    cmp rbx, [r15 + F_POS]
        jb .skip
        xor ecx, ecx            ; is it in the folder? the folder's path, then /
.pre:   cmp ecx, r8d
        je .slash
        mov al, [r12 + 24 + rcx]
        cmp al, [rbp + 24 + rcx]
        jne .skip
        inc ecx
        jmp .pre
.slash: cmp byte [rbp + 24 + rcx], '/'
        jne .skip
        lea rsi, [rbp + 25 + rcx]       ; its name in the folder
        xor edx, edx
.nm:    mov al, [rsi + rdx]
        test al, al
        jz .fits
        cmp al, '/'
        je .skip                ; deeper down
        inc edx
        jmp .nm
.fits:  test edx, edx
        jz .skip                ; the folder itself
        lea eax, [edx + 20 + 7] ; the record: 19 bytes, the name, a 0, up to 8
        and eax, -8
        lea rdi, [r13 + rax]
        cmp rdi, r14
        ja .full
        mov [r13], rbp          ; d_ino
        lea rdi, [rbx + 1]
        mov [r13 + 8], rdi      ; d_off
        mov [r13 + 16], ax      ; d_reclen
        mov byte [r13 + 18], 8  ; DT_REG
        cmp dword [rbp + 16], DIR
        jne .name
        mov byte [r13 + 18], 4  ; DT_DIR
.name:  lea rdi, [r13 + 19]
        lea ecx, [edx + 1]
        rep movsb
        add r13, rax
.skip:  inc rbx
        add rbp, [rbp]
        jmp .walk
.full:  cmp r13, r9
        jne .done
        mov rax, -22            ; EINVAL: not even one name fits
        jmp .out
.end:   mov rbx, GD_PID
        cmp r8d, 5              ; /proc: a folder for each program too, named by its pid
        jne .done
        cmp dword [r12 + 24], "/pro"
        jne .done
        cmp byte [r12 + 28], "c"
        jne .done
        lea rbp, [lx_procs]
.pp:    cmp rbx, [r15 + F_POS]
        jb .pn
        cmp dword [rbp + P_STATE], 0
        je .pn
        mov eax, [rbp + P_PID]
        cmp eax, [rbp + P_TGID]
        jne .pn                 ; a thread
        lea rdi, [lx_dname]
        call lx_dec
        mov byte [rdi], 0
        lea rsi, [lx_dname]
        mov rdx, rdi
        sub rdx, rsi            ; the name's length
        lea eax, [edx + 20 + 7]
        and eax, -8
        lea rdi, [r13 + rax]
        cmp rdi, r14
        ja .full
        mov [r13], rbp          ; d_ino
        lea rdi, [rbx + 1]
        mov [r13 + 8], rdi      ; d_off
        mov [r13 + 16], ax      ; d_reclen
        mov byte [r13 + 18], 4  ; DT_DIR
        lea rdi, [r13 + 19]
        lea ecx, [edx + 1]
        rep movsb
        add r13, rax
.pn:    inc rbx
        add rbp, P_SIZE
        mov rax, [lx_pend]
        cmp rbp, rax
        jb .pp
.done:  mov [r15 + F_POS], rbx
        mov rax, r13
        sub rax, r9
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

lx_readlink:                    ; readlink(path, buf, size): the links are
        push rsi                ; /proc/self/exe, the program's own file (launch
        push rdx                ; hands it to glass to open its window),
        call lx_find            ; /proc/self/fd/N, the name of the file open on fd N
        pop rdx                 ; (Bun's realpath opens a file and asks this), and
        pop rdi                 ; /proc/N/cwd, a program's folder (tile's exec-here)
        push rdi
        call lx_fdname
        mov eax, edi
        pop rdi
        jnc .fd
        cmp dword [lx_pbuf], "/pro"
        jne .sys
        cmp word [lx_pbuf + 4], "c/"
        jne lx_einval
        push rdi
        call lx_ppnum
        jne .nocwd
        cmp dword [rsi], "cwd"  ; with its 0
        jne .nocwd
        call lx_proc
        pop rdi
        test rax, rax
        jz lx_enoent
        lea rsi, [rax + P_CWD]
        jmp .len
.nocwd: pop rdi
        mov rax, "/proc/se"
        cmp [lx_pbuf], rax
        jne lx_einval
        mov rax, "elf/exe"      ; with its 0
        cmp [lx_pbuf + 7], rax
        je .exe
        cmp dword [lx_pbuf + 8], "lf/f"
        jne lx_einval
        cmp word [lx_pbuf + 12], "d/"
        jne lx_einval
        cmp byte [lx_pbuf + 14], 0
        je lx_einval
        jmp lx_enoent           ; no number: "pipe:[1]", or a number too large
.fd:    push rdi
        mov edi, eax
        call lx_fd
        pop rdi
        test rax, rax
        jz lx_enoent
        cmp dword [rax + F_TYPE], FT_FILE
        je .file
        cmp dword [rax + F_TYPE], FT_PIPER
        je .pipe
        cmp dword [rax + F_TYPE], FT_PIPEW
        je .pipe
        cmp dword [rax + F_TYPE], FT_PTS        ; a terminal's slave side: /dev/pts/N,
        jne lx_einval                           ; for ttyname
        mov ecx, [rax + F_A]
        add ecx, '0'
        mov rsi, "/dev/pts"
        mov [lx_ptn], rsi
        mov byte [lx_ptn + 8], '/'
        mov [lx_ptn + 9], cl
        mov byte [lx_ptn + 10], 0
        lea rsi, [lx_ptn]
        jmp .len
.pipe:  lea rsi, [lx_pipen]     ; a name that leads to no file, as on Linux, so realpath
        jmp .len                ; fails and GNU tail reads the pipe itself
.file:  mov rsi, [rax + F_A]
        add rsi, 24
        jmp .len
.sys:   mov rax, "/dev/fd/"
        cmp [lx_pbuf], rax
        jne .sysl
        cmp byte [lx_pbuf + 8], 0
        jne lx_enoent
.sysl:  lea rsi, [lx_gsysl]     ; the graphics chip is a PCI card: Mesa asks its
        call .sc                ; bus through this one link, under either node
        je .sy
        lea rsi, [lx_gsysl0]
        call .sc
        jne lx_einval
        jmp .sy
.sc:    xor ecx, ecx
.s1:    mov al, [rsi + rcx]
        cmp al, [lx_pbuf + rcx]
        jne .s2
        inc ecx
        test al, al
        jnz .s1
.s2:    ret
.sy:
        lea rsi, [lx_gsyst]
        jmp .len
.exe:   mov rsi, [lx_cur]
        add rsi, P_EXE
.len:   xor ecx, ecx
.n:     cmp byte [rsi + rcx], 0
        je .l
        inc ecx
        jmp .n
.l:     test ecx, ecx
        jz lx_einval
        cmp rcx, rdx
        jbe .c
        mov rcx, rdx
.c:     mov rax, rcx
        rep movsb
        ret

lx_getcwd:                      ; getcwd(buf, size): past the chroot folder, if any
        mov r8, [lx_cur]
        mov eax, [r8 + P_RLEN]
        lea r8, [r8 + rax + P_CWD]
        cmp byte [r8], 0
        jne .h
        lea r8, [lx_root]       ; that folder itself: /
.h:     xor ecx, ecx
.n:     inc ecx
        cmp byte [r8 + rcx - 1], 0
        jne .n                  ; ecx = the length, with the 0
        xor edx, edx            ; edx = the bytes of another name that go first
        mov r9d, [lx_aln]
        test r9d, r9d
        jz .plain
        test eax, eax
        jnz .plain              ; shut in a folder: its paths are its own
        mov eax, [lx_alm]       ; in the folder /etc/alias names: say its other name,
        cmp ecx, eax            ; so a program finds what it kept under that one
        jbe .plain
        push rsi
        push rdi
        push rcx
        mov ecx, eax
        mov rsi, r8
        lea rdi, [lx_alto]
        repe cmpsb
        pop rcx
        pop rdi
        pop rsi
        jne .plain
        mov al, [r8 + rax]
        test al, al
        jz .other
        cmp al, '/'
        jne .plain
.other: mov eax, [lx_alm]
        add r8, rax
        sub ecx, eax
        mov edx, r9d
.plain: lea rax, [rcx + rdx]
        cmp rsi, rax
        jb .small
        push rcx
        mov ecx, edx
        lea rsi, [lx_alfrom]
        rep movsb
        pop rcx
        mov rsi, r8
        rep movsb
        ret
.small: mov rax, -34            ; ERANGE
        ret

lx_chdir:                       ; chdir(path)
        call lx_findf
        test rax, rax
        jz lx_enoent
        cmp dword [rax + 16], DIR
        jne lx_enotdir
        lea rsi, [lx_pbuf]      ; lx_find left the whole path there
        mov rdi, [lx_cur]
        add rdi, P_CWD
        mov ecx, 256
        rep movsb
        xor eax, eax
        ret

; ---- Reading and writing ----

lx_read:                        ; read(fd, buf, n)
        xor r8d, r8d
        xor r10d, r10d
.from:  call lx_fd              ; recvfrom(fd, buf, n, flags, addr, len) comes in here
        test rax, rax
        jz lx_ebadf
        mov rcx, rax            ; for EPOLLET, what is there after a read is news
        sub rcx, lx_ofiles      ; (crossterm reads one key, then waits again)
        shr ecx, 7
        and byte [lx_fseen + rcx * 2], ~0x41 & 0xFF     ; POLLIN, POLLRDNORM
        mov ecx, [rax + F_TYPE]
        lea rdi, [lx_rtab]
        jmp [rdi + rcx * 8]
lx_rtab: dq lx_ebadf, lx_ttyread, lx_fread, lx_piperead, lx_ebadf, lx_sockread
        dq lx_einval, lx_ptmread, lx_ptsread, lx_drmread, lx_kbdread, lx_zero, lx_sigread, lx_einval
        dq lx_evread, lx_einval, lx_randread, lx_timread, lx_einval, lx_procread
        dq lx_fusedread, lx_fuseread, lx_inread, lx_einval

lx_write:                       ; write(fd, buf, n)
        xor r8d, r8d
.from:  call lx_fd              ; sendto(fd, buf, n, flags, addr, len) comes in here
        test rax, rax
        jz lx_ebadf
        mov ecx, [rax + F_TYPE]
        lea rdi, [lx_wtab]
        jmp [rdi + rcx * 8]
lx_wtab: dq lx_ebadf, lx_ttywrite, lx_fwrite, lx_ebadf, lx_pipewrite, lx_sockwrite
        dq lx_einval, lx_ptywrite, lx_ptywrite, lx_einval, lx_count, lx_count, lx_einval, lx_einval
        dq lx_evwrite, lx_einval, lx_count, lx_einval, lx_dspwrite, lx_procwrite
        dq lx_fusedwrite, lx_fusewrite, lx_einval, lx_einval
lx_count:
        mov rax, rdx
        ret

lx_pread:                       ; pread(fd, buf, n, offset): files and hardware files
        lea r11, [lx_rtab]
        jmp lx_pio
lx_pwrite:                      ; pwrite(fd, buf, n, offset)
        lea r11, [lx_wtab]
lx_pio: call lx_fd
        test rax, rax
        jz lx_ebadf
        mov ecx, [rax + F_TYPE]
        cmp ecx, FT_FUSE
        je fuse_pio
        cmp ecx, FT_FILE
        je .ok
        cmp ecx, FT_PROC
        jne lx_einval
        cmp dword [rax + F_A], HW_MEM
        jb lx_einval
.ok:    test r10, r10           ; a place before the file's start read the brick's own
        js lx_einval            ; memory, from before the file
        push qword [rax + F_POS]
        push rax
        mov [rax + F_POS], r10
        call [r11 + rcx * 8]
        pop rcx
        pop qword [rcx + F_POS]
        ret

lx_writev:                      ; writev(fd, iov, count)
        xor r8d, r8d
.from:  UPTR rsi, lx_efault
        call lx_iovok
        jc lx_efault
        call lx_fd              ; a packet socket sends the buffers as one packet
        test rax, rax
        jz .v0
        cmp dword [rax + F_TYPE], FT_FUSED
        je lx_fusedwv           ; and a FUSE program its answer as one
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .v0
        cmp dword [rax + F_PKT], 0
        jne lx_sockv
.v0:    push rbx
        push r12
        push r13
        push r14
        mov r14d, edi
        mov rbx, rsi
        mov r12, rdx
        xor r13d, r13d
.v:     test r12, r12
        jz .done
        mov edi, r14d
        mov rsi, [rbx]
        mov rdx, [rbx + 8]
        test rdx, rdx
        jz .n
        UPTR rsi, .fault        ; again: the write before may have waited, and another
        push rdx                ; thread changed it
        call lx_write
        pop rdx
        test rax, rax
        js .err
        add r13, rax
        cmp rax, rdx
        jb .done                ; a short write ends it
.n:     add rbx, 16
        dec r12
        jmp .v
.fault: mov rax, -14
.err:   test r13, r13
        jz .out
.done:  mov rax, r13
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_iovok: rsi = iovecs, rdx = how many. CF = 1 unless there are at most 1024, each
; buffer starts in the program's room, and the sizes add up to less than 2^63; r11 =
; that sum. Changes rax rcx r11.
lx_iovok:
        cmp rdx, 1024
        ja .bad
        xor ecx, ecx
        xor r11d, r11d
.i:     cmp rcx, rdx
        jae .r                  ; with CF = 0
        mov rax, rcx
        shl rax, 4
        add r11, [rsi + rax + 8]
        jc .bad
        js .bad
        mov rax, [rsi + rax]
        inc rcx
        UPTR rax, .bad
        jmp .i
.bad:   stc
.r:     ret

lx_readv:                       ; readv(fd, iov, count): into the first buffer that has room
        xor r8d, r8d
        xor r10d, r10d
.from:  UPTR rsi, lx_efault
        call lx_iovok
        jc lx_efault
.v:     test rdx, rdx
        jz lx_zero
        cmp qword [rsi + 8], 0
        jne .go
        add rsi, 16
        dec rdx
        jmp .v
.go:    mov rdx, [rsi + 8]
        mov rsi, [rsi]
        jmp lx_read.from

; MSG_DONTWAIT (0x40) in the flags of sendto, recvfrom, sendmsg, recvmsg, sendmmsg or
; recvmmsg: that one call acts as if its file had O_NONBLOCK. The file is as before
; after it.
lx_dwsendto:
        lea rax, [lx_write.from]
        jmp lx_dw10
lx_dwrecvfrom:
        lea rax, [lx_read.from]
        jmp lx_dw10
lx_dwsendmmsg:
        lea rax, [lx_sendmmsg]
        jmp lx_dw10
lx_dwrecvmmsg:
        lea rax, [lx_recvmmsg]
        jmp lx_dw10
lx_dwsendmsg:
        lea rax, [lx_sendmsg]
        jmp lx_dwdx
lx_dwrecvmsg:
        lea rax, [lx_recvmsg]
lx_dwdx:                        ; sendmsg and recvmsg have the flags in edx
        test edx, 0x40
        jnz lx_dw
        jmp rax
lx_dw10:                        ; the others in r10
        test r10d, 0x40
        jnz lx_dw
        jmp rax
lx_dw:  push rax                ; rax = the call, edi = its fd
        call lx_fd
        pop rcx
        test rax, rax
        jz .go                  ; no such fd: the call says EBADF
        bts dword [rax + F_FLAGS], 11   ; O_NONBLOCK
        jc .go                  ; it has it already
        push rax
        call rcx
        pop rcx
        btr dword [rcx + F_FLAGS], 11
        ret
.go:    jmp rcx

lx_sendmsg:                     ; sendmsg(fd, msg, flags): its buffers, and the fds it
        push rbx                ; passes (SCM_RIGHTS), which travel with its first byte
        push r12
        push r13
        push r14
        push r15
        mov r12d, edi
        mov r13, rsi
        call lx_fd
        test rax, rax
        jz .bad
        mov rbx, [r13 + 32]     ; msg_control
        test rbx, rbx
        jz .data
        UPTR rbx, .fault
        cmp qword [r13 + 40], 16
        jb .data
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .data
        cmp dword [rbx + 8], 1  ; SOL_SOCKET
        jne .data
        cmp dword [rbx + 12], 1 ; SCM_RIGHTS
        jne .data
        mov r14, [rax + F_B]    ; the channel out
        test r14, r14
        js .data
        mov r15, [rbx]
        cmp r15, 16             ; its length: the header at least, and inside the
        jb .data                ; control bytes the call names. 253 fds at most, as
        cmp r15, [r13 + 40]     ; Linux: a length under 16 once came out as 2^62 fds
        ja .data
        sub r15, 16
        shr r15, 2              ; how many fds
        mov eax, 253
        cmp r15, rax
        cmova r15, rax
        add rbx, 16
        mov eax, [lx_passseq]
        push rax                ; the last fd queued before this call's
.fd:    test r15, r15
        jz .datap
        mov edi, [rbx]
        call lx_fd
        test rax, rax
        jz .nfd
        mov rdi, rax
        mov esi, r14d
        call lx_passput
.nfd:   add rbx, 4
        dec r15
        jmp .fd
.datap: mov edi, r12d           ; the bytes, with fds queued: when the write fails
        mov rsi, [r13 + 16]     ; (EAGAIN on a full socket) the fds come off the queue
        mov rdx, [r13 + 24]     ; again, or the program's next try sent them twice
        mov r8, [r13]
        UPTR r8, .fp
        call lx_writev.from
        jmp .wd
.fp:    mov rax, -14
.wd:    pop rcx
        test rax, rax
        jns .out
        push rax
        lea rbx, [lx_pass]
        lea r15d, [r14 + 1]
        mov r12d, ecx
.u:     cmp [rbx + PS_CHAN], r15d
        jne .un
        mov eax, [rbx + PS_SEQ]
        sub eax, r12d
        jle .un                 ; queued before this call
        mov dword [rbx + PS_CHAN], 0
        mov rdi, [rbx + PS_FILE]
        call lx_fput
.un:    add rbx, PS_SIZE
        lea rax, [lx_pass + LX_PASS * PS_SIZE]
        cmp rbx, rax
        jb .u
        pop rax
        jmp .out
.data:  mov edi, r12d
        mov rsi, [r13 + 16]
        mov rdx, [r13 + 24]
        mov r8, [r13]           ; msg_name: where a datagram goes
        UPTR r8, .fault
        call lx_writev.from
        jmp .out
.fault: mov rax, -14
        jmp .out
.bad:   mov rax, -9
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_sendmmsg:                    ; sendmmsg(fd, msgs, count, flags): sendmsg for each
        push rbx
        push r12
        push r13
        push r14
        mov r12d, edi
        mov rbx, rsi
        mov r13d, edx
        mov eax, 1024           ; as Linux: no more in one call
        cmp r13d, eax
        cmova r13d, eax
        xor r14d, r14d          ; sent
.m:     cmp r14d, r13d
        jae .done
        mov edi, r12d
        mov rsi, rbx
        call lx_sendmsg
        test rax, rax
        js .err
        mov [rbx + 56], eax     ; msg_len
        add rbx, 64
        inc r14d
        jmp .m
.err:   test r14d, r14d
        jz .out
.done:  mov eax, r14d
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_recvmmsg:                    ; recvmmsg(fd, msgs, count, flags, time): recvmsg for
        push rbx                ; the first, then for each that waits already. QUIC
        push r12                ; reads its datagrams so.
        push r13
        push r14
        push r15
        mov r12d, edi
        mov rbx, rsi
        mov r13d, edx
        mov r15d, r10d
        xor r14d, r14d          ; received
.m:     cmp r14d, r13d
        jae .done
        test r14d, r14d
        jz .get
        mov edi, r12d           ; after the first: only one that is there now
        call lx_fd
        test rax, rax
        jz .done
        call lx_ready
        test al, 1              ; POLLIN
        jz .done
.get:   mov edi, r12d
        mov rsi, rbx
        mov edx, r15d
        call lx_recvmsg
        test rax, rax
        js .err
        mov [rbx + 56], eax     ; msg_len
        add rbx, 64
        inc r14d
        jmp .m
.err:   test r14d, r14d
        jz .out
.done:  mov eax, r14d
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_recvmsg:                     ; recvmsg(fd, msg, flags): bytes, and the fds that came
        push rbx                ; with them
        push r12
        push r13
        push r14
        push r15
        mov r12d, edi
        mov r13, rsi
        mov r15d, edx
        mov rsi, [r13 + 16]
        mov rdx, [r13 + 24]
        mov r8, [r13]           ; msg_name: who sent a datagram
        mov rax, -14
        UPTR r8, .out
        lea r9, [r13 + 8]
        mov r10d, r15d
        call lx_fd
        test rax, rax
        jz .rd
        cmp dword [rax + F_TYPE], FT_PROC
        jne .rd
        cmp dword [rax + F_A], NL_PROC
        je .nl
.rd:    call lx_readv.from
        mov rbx, rax
        mov dword [r13 + 48], 0 ; msg_flags
        test rax, rax
        jle .none
        mov edi, r12d
        call lx_fd
        test rax, rax
        jz .none
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .none
        mov r14, [rax + F_A]    ; the channel in
        test r14, r14
        js .none
        mov rax, [r13 + 32]     ; read after the wait, so checked after it
        test rax, rax
        jz .none
        UPTR rax, .none
        mov r12, [r13 + 40]     ; room for this many fds
        sub r12, 16
        jb .none
        shr r12, 2
        shr r15d, 11            ; MSG_CMSG_CLOEXEC becomes O_CLOEXEC
        and r15d, 0x80000
        xor r8d, r8d            ; fds given
.pick:  cmp r8, r12
        jae .give
        mov ecx, r14d
        call lx_passnext
        test rax, rax
        jz .give
        push r8
        mov dword [rax + PS_CHAN], 0
        mov rax, [rax + PS_FILE]        ; its reference goes to the new fd
        mov esi, r15d
        call lx_install
        pop r8
        test eax, eax
        js .pick
        mov rdi, [r13 + 32]
        mov [rdi + 16 + r8 * 4], eax
        inc r8
        jmp .pick
.nl:    push rax                ; a netlink socket: also with no buffer at all, as GLib
        mov rax, -14            ; asks for an answer's size first
        UPTR rsi, .nlr
        call lx_iovok
        mov rax, -14
        jc .nlr
.nlv:   test rdx, rdx
        jz .nlg
        cmp qword [rsi + 8], 0
        jne .nlb
        add rsi, 16
        dec rdx
        jmp .nlv
.nlb:   mov rdx, [rsi + 8]
        mov rsi, [rsi]
.nlg:   mov rax, [rsp]
        call lx_nlread
.nlr:   pop rcx
        mov rbx, rax
        mov dword [r13 + 48], 0
        test rax, rax
        js .none
        mov [r13 + 48], edx     ; msg_flags
        jmp .none
.give:  test r8, r8
        jz .none
        mov rdi, [r13 + 32]
        lea rax, [r8 * 4 + 16]
        mov [rdi], rax          ; cmsg_len
        mov dword [rdi + 8], 1  ; SOL_SOCKET
        mov dword [rdi + 12], 1 ; SCM_RIGHTS
        add rax, 7
        and rax, -8
        mov [r13 + 40], rax
        jmp .out
.none:  mov qword [r13 + 40], 0 ; no fds
.out:   mov rax, rbx
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_passput: rdi = an open file, esi = a channel. The file waits in lx_pass for the
; byte about to be written there; it keeps a reference until a recvmsg takes it.
lx_passput:
        lea rax, [lx_pass]
        mov ecx, LX_PASS
.f:     cmp dword [rax + PS_CHAN], 0
        je .got
        add rax, PS_SIZE
        dec ecx
        jnz .f
        ret                     ; no room: the fd does not arrive
.got:   inc dword [rdi + F_REFS]
        mov [rax + PS_FILE], rdi
        lea ecx, [esi + 1]
        mov [rax + PS_CHAN], ecx
        shl esi, 4
        mov ecx, [lx_chans + rsi + CH_TAIL]
        mov [rax + PS_POS], ecx
        inc dword [lx_passseq]
        mov ecx, [lx_passseq]
        mov [rax + PS_SEQ], ecx
        ret

; lx_passnext: ecx = a channel. rax = the first-sent fd waiting there whose byte has
; been read, or 0. Changes rax rcx rdx rsi r9 r10.
lx_passnext:
        mov edx, ecx
        shl edx, 4
        mov r9d, [lx_chans + rdx + CH_HEAD]
        inc ecx
        xor eax, eax
        lea rsi, [lx_pass]
        mov r10d, LX_PASS
.f:     cmp [rsi + PS_CHAN], ecx
        jne .n
        mov edx, r9d
        sub edx, [rsi + PS_POS]
        jle .n                  ; its byte is still to come
        test rax, rax
        jz .take
        mov edx, [rsi + PS_SEQ]
        sub edx, [rax + PS_SEQ]
        jns .n
.take:  mov rax, rsi
.n:     add rsi, PS_SIZE
        dec r10d
        jnz .f
        ret

; lx_passdrop: ecx = a channel nobody reads now. The fds waiting there close.
lx_passdrop:
        push rbx
        push r12
        lea rbx, [lx_pass]
        lea r12d, [ecx + 1]
.f:     cmp [rbx + PS_CHAN], r12d
        jne .n
        mov dword [rbx + PS_CHAN], 0
        mov rdi, [rbx + PS_FILE]
        call lx_fput
.n:     add rbx, PS_SIZE
        lea rax, [lx_pass + LX_PASS * PS_SIZE]
        cmp rbx, rax
        jb .f
        pop r12
        pop rbx
        ret

; ---- inotify: a program hears what changes in the folders it watches ----
; A watch is a folder's whole path. The brick's own files only: a FUSE program's
; folder is not watched. With no watch at all each hook costs one compare.

lx_inotify_init:                ; inotify_init()
        xor edi, edi
lx_inotify_init1:               ; inotify_init1(flags): IN_NONBLOCK and IN_CLOEXEC are the O_ ones
        mov esi, edi
        xor ecx, ecx
.f:     cmp byte [lx_inquse + rcx], 0
        je .got
        inc ecx
        cmp ecx, IN_QS
        jb .f
        mov rax, -24            ; EMFILE
        ret
.got:   mov eax, FT_INO
        call lx_fnew            ; it keeps rcx
        test rax, rax
        jz lx_enfile
        mov byte [lx_inquse + rcx], 1
        mov byte [lx_inqov + rcx], 0
        mov dword [lx_inqn + rcx * 4], 0
        mov [rax + F_A], rcx
        jmp lx_install

lx_inotify_add:                 ; inotify_add_watch(fd, path, mask): eax = the watch's number
        push rbx
        push r12
        push r13
        mov r13d, edx
        push rsi
        call lx_fd
        pop rdi
        test rax, rax
        jz .ebadf
        cmp dword [rax + F_TYPE], FT_INO
        jne .einval
        mov r12, rax
        call lx_findf           ; lx_pbuf: the whole path
        test rax, rax
        jz .enoent
        cmp rax, lx_fent
        je .eperm               ; a FUSE program's
        lea rbx, [lx_inw]
        mov ecx, IW_N
        xor edx, edx            ; rdx: the first free watch
.f:     cmp qword [rbx + IW_FILE], 0
        jne .used
        test rdx, rdx
        cmovz rdx, rbx
        jmp .next
.used:  cmp [rbx + IW_FILE], r12
        jne .next
        lea rsi, [lx_pbuf]      ; watched already by this inotify: only the mask changes
        lea rdi, [rbx + IW_PATH]
.c:     mov al, [rsi]
        cmp al, [rdi]
        jne .next
        inc rsi
        inc rdi
        test al, al
        jnz .c
        jmp .set
.next:  add rbx, IW_SIZE
        dec ecx
        jnz .f
        test rdx, rdx
        jz .enospc
        mov rbx, rdx
        mov [rbx + IW_FILE], r12
        inc dword [lx_inwd]
        mov eax, [lx_inwd]
        mov [rbx + IW_WD], eax
        inc dword [lx_inwn]
        lea rsi, [lx_pbuf]
        lea rdi, [rbx + IW_PATH]
.p:     lodsb
        stosb
        test al, al
        jnz .p
.set:   mov [rbx + IW_MASK], r13d
        mov eax, [rbx + IW_WD]
.r:     pop r13
        pop r12
        pop rbx
        ret
.ebadf: mov rax, -9
        jmp .r
.einval: mov rax, -22
        jmp .r
.enoent: mov rax, -2
        jmp .r
.eperm: mov rax, -1
        jmp .r
.enospc: mov rax, -28
        jmp .r

lx_inotify_rm:                  ; inotify_rm_watch(fd, wd)
        push rsi
        call lx_fd
        pop rsi
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_INO
        jne lx_einval
        lea rdx, [lx_inw]
        mov ecx, IW_N
.f:     cmp [rdx + IW_FILE], rax
        jne .n
        cmp [rdx + IW_WD], esi
        je .got
.n:     add rdx, IW_SIZE
        dec ecx
        jnz .f
        jmp lx_einval
.got:   call lx_inign
        jmp lx_zero

; lx_inign: rdx = a watch that ends. Its inotify reads IN_IGNORED, and the watch is free.
; Keeps every register.
lx_inign:
        push rax
        push rcx
        push rsi
        mov eax, 0x8000
        xor ecx, ecx
        xor esi, esi
        call lx_inpush
        mov qword [rdx + IW_FILE], 0
        dec dword [lx_inwn]
        pop rsi
        pop rcx
        pop rax
        ret

; lx_inpush: rdx = a watch, eax = what happened (IN_ bits), ecx = a rename's number,
; rsi = the name in the watched folder, or 0 for none. The event joins the queue of the
; watch's inotify, and whoever polls or reads looks again. A full queue gets one
; IN_Q_OVERFLOW and drops the rest until it was read empty. Keeps every register.
lx_inpush:
        push rax
        push rbx
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        push r10
        push r11
        mov r8d, eax
        mov r9d, ecx
        mov r10, rdx
        xor ecx, ecx            ; ecx: the name's room, with its 0, a multiple of 16
        test rsi, rsi
        jz .len
.l:     cmp byte [rsi + rcx], 0
        je .le
        inc ecx
        jmp .l
.le:    add ecx, 16
        and ecx, -16
.len:   mov rbx, [r10 + IW_FILE]
        mov edx, [rbx + F_A]    ; edx: which queue
        mov edi, edx
        imul edi, edi, IN_QSZ
        lea rax, [lx_inq]
        add rdi, rax
        mov eax, [lx_inqn + rdx * 4]
        add rdi, rax            ; rdi: where the event goes
        lea r11d, [rax + rcx + 32]      ; with room left for an overflow's 16 bytes
        cmp r11d, IN_QSZ
        ja .over
        mov r11d, [r10 + IW_WD]
        mov [rdi], r11d
        mov [rdi + 4], r8d
        mov [rdi + 8], r9d
        mov [rdi + 12], ecx
        lea eax, [rax + rcx + 16]
        mov [lx_inqn + rdx * 4], eax
        add rdi, 16
        test ecx, ecx
        jz .wake
        push rdi
        xor eax, eax
        rep stosb               ; zeros, then the name over them
        pop rdi
.n:     lodsb
        test al, al
        jz .wake
        stosb
        jmp .n
.over:  cmp byte [lx_inqov + rdx], 0
        jne .out
        mov byte [lx_inqov + rdx], 1
        mov dword [rdi], -1
        mov dword [rdi + 4], 0x4000     ; IN_Q_OVERFLOW
        mov qword [rdi + 8], 0
        add dword [lx_inqn + rdx * 4], 16
.wake:  sub rbx, lx_ofiles      ; for EPOLLET this is news
        shr ebx, 7
        and byte [lx_fseen + rbx * 2], ~0x41 & 0xFF
        mov eax, 61
        call lx_wakek
.out:   pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rbx
        pop rax
        ret

; lx_dstamp: the folder that holds the path at rsi changed now. fleet reads a folder
; again only when its time moved, and here it never did. Leaves lx_pbuf alone, which
; a rename still needs. Keeps every register.
lx_dstamp:
        push rax
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        xor edx, edx            ; rdx = the folder's length
        xor ecx, ecx
.s:     mov al, [rsi + rcx]
        test al, al
        jz .e
        cmp al, '/'
        cmove edx, ecx
        inc ecx
        jmp .s
.e:     test edx, edx
        jz .out                 ; in /
        mov r8, lx_ram
.w:     cmp qword [r8], 0
        je .out                 ; a built-in folder keeps no time
        cmp dword [r8 + 16], DIR
        jne .n
        cmp byte [r8 + 24], 0
        je .n
        cmp byte [r8 + 24 + rdx], 0
        jne .n
        push rsi
        lea rdi, [r8 + 24]
        mov ecx, edx
        repe cmpsb
        pop rsi
        jne .n
        mov rcx, r8
        call lx_stamp
        jmp .out
.n:     add r8, [r8]
        jmp .w
.out:   pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rax
        ret

; lx_inoev: rsi = the whole path of what changed, edx = what happened (one IN_ bit,
; with IN_ISDIR for a folder), ecx = a rename's number. Every watch on the folder that
; holds it, and that asked for this, gets the event. Keeps every register.
lx_inoev:
        test edx, 0x2C0         ; a name went or came by a rename: the folder's time
        jz .ev
        call lx_dstamp
.ev:    cmp dword [lx_inwn], 0
        je .q
        push rax
        push rbx
        push rcx
        push rdx
        push rdi
        push r8
        push r9
        push r10
        push r11
        mov r10d, ecx
        mov r11d, edx
        mov rdi, rsi
        xor r8d, r8d            ; r8: the last / in the path
.s:     mov al, [rdi]
        test al, al
        jz .se
        cmp al, '/'
        jne .sn
        mov r8, rdi
.sn:    inc rdi
        jmp .s
.se:    test r8, r8
        jz .out
        mov r9, r8
        sub r9, rsi             ; r9: the folder's length, 0 for /
        lea rbx, [lx_inw]
        mov edi, IW_N
.w:     cmp qword [rbx + IW_FILE], 0
        je .wn
        mov eax, r11d
        and eax, 0xFFF
        test [rbx + IW_MASK], eax
        jz .wn
        test r9, r9
        jnz .cmp
        cmp word [rbx + IW_PATH], "/"
        jne .wn
        jmp .hit
.cmp:   xor eax, eax
.cc:    cmp rax, r9
        je .ce
        mov cl, [rsi + rax]
        cmp cl, [rbx + IW_PATH + rax]
        jne .wn
        inc rax
        jmp .cc
.ce:    cmp byte [rbx + IW_PATH + rax], 0
        jne .wn
.hit:   push rsi
        lea rsi, [r8 + 1]
        mov rdx, rbx
        mov eax, r11d
        mov ecx, r10d
        call lx_inpush
        pop rsi
.wn:    add rbx, IW_SIZE
        dec edi
        jnz .w
.out:   pop r11
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rdx
        pop rcx
        pop rbx
        pop rax
.q:     ret

; lx_inself: rsi = the whole path of a folder that went. Each watch on it reads
; IN_DELETE_SELF when it asked for that, then IN_IGNORED, and ends. Keeps every register.
lx_inself:
        cmp dword [lx_inwn], 0
        je .q
        push rax
        push rcx
        push rdx
        push rdi
        lea rdx, [lx_inw]
        mov edi, IW_N
.w:     cmp qword [rdx + IW_FILE], 0
        je .wn
        xor eax, eax
.c:     mov cl, [rsi + rax]
        cmp cl, [rdx + IW_PATH + rax]
        jne .wn
        inc rax
        test cl, cl
        jnz .c
        test dword [rdx + IW_MASK], 0x400
        jz .ig
        push rsi
        mov eax, 0x400
        xor ecx, ecx
        xor esi, esi
        call lx_inpush
        pop rsi
.ig:    call lx_inign
.wn:    add rdx, IW_SIZE
        dec edi
        jnz .w
        pop rdi
        pop rdx
        pop rcx
        pop rax
.q:     ret

lx_inread:                      ; read: rax = the inotify, rsi = buf, rdx = n. Whole events only
        mov ecx, [rax + F_A]
.again: mov r8d, [lx_inqn + rcx * 4]
        test r8d, r8d
        jnz .got
        test dword [rax + F_FLAGS], 0x800
        jnz lx_eagain
        push rax
        push rcx
        push rsi
        push rdx
        mov eax, 61             ; lx_inpush wakes this channel
        call lx_sleepch
        pop rdx
        pop rsi
        pop rcx
        pop rax
        jmp .again
.got:   mov r9d, ecx
        imul r9d, r9d, IN_QSZ
        lea r10, [lx_inq]
        add r9, r10             ; r9: the queue
        xor r10d, r10d          ; r10: the bytes of the events that fit
.ev:    cmp r10d, r8d
        jae .cp
        mov r11d, [r9 + r10 + 12]
        lea r11d, [r11 + r10 + 16]
        cmp r11, rdx
        ja .cp
        mov r10d, r11d
        jmp .ev
.cp:    test r10d, r10d
        jz lx_einval            ; not one fits
        push rcx
        mov rdi, rsi
        mov rsi, r9
        mov ecx, r10d
        rep movsb
        mov rdi, r9             ; what is left moves to the front
        mov ecx, r8d
        sub ecx, r10d
        rep movsb
        pop rcx
        sub r8d, r10d
        mov [lx_inqn + rcx * 4], r8d
        jnz .k
        mov byte [lx_inqov + rcx], 0
.k:     mov eax, r10d
        ret

; ---- eventfd and shared memory ----

lx_eventfd:                     ; eventfd(count)
        xor esi, esi
lx_eventfd2:                    ; eventfd2(count, flags): a count to wait on
        mov eax, FT_EVENT
        call lx_fnew            ; it keeps rdi
        test rax, rax
        jz lx_enfile
        mov edi, edi
        mov [rax + F_POS], rdi
        jmp lx_install          ; EFD_NONBLOCK and EFD_CLOEXEC are the O_ ones

lx_evread:                      ; read the count and set it to 0, waiting for one
        cmp rdx, 8
        jb lx_einval
.again: mov rcx, [rax + F_POS]
        test rcx, rcx
        jnz .got
        test dword [rax + F_FLAGS], 0x800
        jnz lx_eagain
        push rax
        push rsi
        mov eax, 61             ; lx_evwrite wakes this channel: any other wake left
        call lx_sleepch         ; it asleep, where it ran and looked for nothing
        pop rsi
        pop rax
        jmp .again
.got:   mov [rsi], rcx
        mov qword [rax + F_POS], 0
        mov eax, 8
        ret

lx_evwrite:                     ; add to the count, and wake whoever waits for it
        cmp rdx, 8
        jb lx_einval
        mov rcx, [rsi]
        call lx_evbump
        mov eax, 8
        ret
; lx_evbump: rax = an eventfd's file, rcx = what to add to its count. One that /dev/kvm
; holds as an interrupt's (KVM_IRQFD) sends that interrupt and keeps no count.
; Changes rax rcx rdx r11.
lx_evbump:
        cmp dword [lx_kvnirqfd], 0
        jne lx_kvirqev
.add:   add [rax + F_POS], rcx
        mov rcx, rax            ; for EPOLLET each write is news, also when nobody read the
        sub rcx, lx_ofiles      ; count: Bun wakes its network thread so and never reads it
        shr ecx, 7
        and byte [lx_fseen + rcx * 2], ~0x41 & 0xFF     ; POLLIN, POLLRDNORM
        mov eax, 61             ; who polls, or reads an eventfd, looks again; the threads
        jmp lx_wakek            ; asleep on a lock or a clock do not (lx_wake woke them all:
                                ; 70 threads for each word between a browser's threads)

lx_timerfd:                     ; timerfd_create(clock, flags)
        mov eax, FT_TIMER
        call lx_fnew            ; it keeps rdi
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], rdi
        mov qword [rax + F_B], 0
        jmp lx_install          ; TFD_NONBLOCK and TFD_CLOEXEC are the O_ ones

lx_timerset:                    ; timerfd_settime(fd, flags, new, old)
        push rsi
        call lx_fd
        pop rsi
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_TIMER
        jne lx_einval
        test r10, r10           ; the old setting: given as none
        jz .new
        xor ecx, ecx
        mov [r10], rcx
        mov [r10 + 8], rcx
        mov [r10 + 16], rcx
        mov [r10 + 24], rcx
.new:   mov r8, rax
        mov rdi, rdx
        call lx_tsms
        mov [r8 + F_B], rax     ; how often
        add rdi, 16
        call lx_tsms            ; when first
        test rax, rax
        jz .set                 ; 0 stops it
        test esi, 1             ; TFD_TIMER_ABSTIME
        jnz .abs
        push rax
        call lx_fresh
        pop rcx
        add rax, rcx
        jmp .set
.abs:   mov edi, [r8 + F_A]     ; a real-time clock counts from 1970
        push rax
        call lx_ms
        sub rax, [lx_now]
        mov rcx, rax
        pop rax
        sub rax, rcx
        jg .set
        mov eax, 1              ; already past: fires now
.set:   mov [r8 + F_POS], rax
        mov eax, 61             ; a thread asleep in poll or epoll_wait on this timer has
        call lx_wakek           ; the old time as its limit: it looks again
        jmp lx_zero

; lx_tsms: rdi = a struct timespec. rax = it in ms, rounded up. Keeps rsi, rdi, r8.
lx_tsms:
        mov rax, [rdi + 8]
        add rax, 999999
        xor edx, edx
        mov ecx, 1000000
        div rcx
        imul rcx, [rdi], 1000
        add rax, rcx
        ret

lx_timread:                     ; read how often it fired since the last read
        cmp rdx, 8
        jb lx_einval
.again: mov rcx, [rax + F_POS]
        test rcx, rcx
        jz .wait
        mov r8, [lx_now]
        cmp r8, rcx
        jae .fire
.wait:  test dword [rax + F_FLAGS], 0x800
        jnz lx_eagain
        push rax
        push rsi
        mov rax, rcx
        call lx_nap
        pop rsi
        pop rax
        jmp .again
.fire:  mov r9, [rax + F_B]
        mov r10d, 1
        test r9, r9
        jz .once
        mov r10, rax
        mov rax, r8
        sub rax, rcx
        xor edx, edx
        div r9
        inc rax
        imul r9, rax            ; it fires next one interval after the last time due
        add rcx, r9
        mov [r10 + F_POS], rcx
        mov r10, rax
        jmp .put
.once:  mov qword [rax + F_POS], 0
.put:   mov [rsi], r10
        mov eax, 8
        ret

lx_memfd:                       ; memfd_create(name, flags): memory to share
        lea rax, [lx_mems]
        mov ecx, LX_MEMS
.f:     cmp dword [rax + MO_REFS], 0
        je .got
        add rax, MO_LEN
        dec ecx
        jnz .f
        mov ecx, 4
        call lx_full
        jmp lx_enfile
.got:   mov dword [rax + MO_REFS], 1
        mov qword [rax + MO_SIZE], 0
        mov rdi, rax
        mov eax, FT_MEM
        call lx_fnew
        test rax, rax
        jz .full
        mov [rax + F_A], rdi
        and esi, 1              ; MFD_CLOEXEC
        shl esi, 19
        jmp lx_install
.full:  mov dword [rdi + MO_REFS], 0
        jmp lx_enfile

lx_ftruncate:                   ; ftruncate(fd, size): a file or shared memory gets its size
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FILE
        je .file
        cmp dword [rax + F_TYPE], FT_FUSE
        je fuse_ftrunc
        cmp dword [rax + F_TYPE], FT_MEM
        jne .no
        mov rcx, [rax + F_A]
        mov rdx, MO_N << 21
        cmp rsi, rdx
        ja .big
        mov [rcx + MO_SIZE], rsi
        jmp lx_zero
.big:   mov rax, -27            ; EFBIG
        ret
.no:    mov rax, -22            ; EINVAL: a pipe, a socket, a terminal
        ret
; A file: a write of no bytes at the larger of its size and the new one grows it with
; zeros, or moves a built-in file to memory; then it takes the new size. Bytes past a
; smaller size stay in its room, and a later write past the end zeroes them.
.file:  test rsi, rsi
        js lx_einval
        mov rdx, LX_RAM
        cmp rsi, rdx
        ja .big
        push rsi
        push qword [rax + F_POS]
        push qword [rax + F_FLAGS]
        push rax
        and dword [rax + F_FLAGS], ~0x400       ; not O_APPEND: the write goes there
        mov rcx, [rax + F_A]
        mov rdx, [rcx + 8]
        cmp rsi, rdx
        cmova rdx, rsi
        mov [rax + F_POS], rdx
        xor edx, edx
        call lx_fwrite
        pop rcx
        pop qword [rcx + F_FLAGS]
        pop qword [rcx + F_POS]
        pop rsi
        test rax, rax
        js .r                   ; ENOSPC, EISDIR
        mov rcx, [rcx + F_A]    ; where it is now
        mov [rcx + 8], rsi
        xor eax, eax
.r:     ret

; lx_shmap: rax = an open memfd, rsi = whole pages, r9 = the offset. Map its pieces,
; from a fresh 2 MiB boundary so other programs can map the same ones.
lx_shmap:
        test r9d, 0x1FFFFF
        jnz lx_einval
        mov r8, [rax + F_A]
        cmp qword [rax + F_B], 1        ; a chip object's file: the chip writes it past
        jne lx_shmo                     ; this CPU's cache
        mov byte [lx_shuc], 2   ; cached, as Linux maps such a file: frame reads whole
        call lx_shmo            ; pictures from it, and drops its cache lines first
        mov byte [lx_shuc], 0
        ret
; lx_shmo: the same for r8 = a MO_ entry, such as a picture's memory.
lx_shmo:
        call lx_owner           ; it changes rax rcx rdx
        lea rdx, [rsi + 0x1FFFFF]
        and rdx, -0x200000
        mov r11, rdx
        shr r11, 21
        shr r9, 21
        add r11, r9             ; past the last piece
        cmp r11, MO_N
        ja .nomem
        push rsi
        mov rsi, rdx
        mov edi, 0x1FFFFF
        call ho_get             ; a hole that fits, if there is one
        mov rdx, rsi
        pop rsi
        test rax, rax
        jnz .at
        mov rax, [rcx + P_BRK]
        add rax, 0x1FFFFF
        and rax, -0x200000
        lea rdi, [rax + rdx]
        mov r10, LX_STK
        cmp rdi, r10
        ja .nomem
        mov [rcx + P_BRK], rdi
.at:    push rax                ; where it starts
        mov rdi, rax
.p:     cmp r9, r11
        jae .done
        mov rax, [r8 + MO_PC + r9 * 8]
        test rax, rax
        jnz .have
        call lx_chunk
        test rax, rax
        jz .full
        mov [r8 + MO_PC + r9 * 8], rax
        cmp byte [lx_shuc], 0
        je .have
        call lx_gflush
.have:  push rax
        call lx_pdfor
        pop rdx
        test rax, rax
        jz .full
        mov rcx, [rax]
        test rcx, rcx
        jz .set
        call lx_kvlose
        shr rcx, 21             ; a private piece left above the break goes back
        and ecx, 0x7FFFFFF
        bts [lx_free], rcx
        push rax
        push rdx
        call lx_owner           ; one piece less in its share, or the share filled up
        dec dword [rcx + P_HELD] ; a little each time until the program was stopped
        pop rdx
        pop rax
.set:   or rdx, 0x87 | SHARED
        cmp byte [lx_shuc], 1
        jne .wc
        or rdx, 0x18            ; not cached
.wc:    cmp byte [lx_shuc], 3
        jne .st
        or rdx, 0x08            ; gathers writes (lx_pat)
.st:    mov [rax], rdx
        invlpg [rdi]
        inc dword [r8 + MO_REFS]
        add rdi, 0x200000
        inc r9
        jmp .p
.done:  pop rax
        ret
.full:  pop rax
.nomem: mov rax, -12
        ret

; lx_shfind: rax = the page entry of a shared piece. rax = its MO_ entry, or 0.
lx_shfind:
        push rcx
        push rdx
        and rax, -0x200000
        lea rdx, [lx_mems]
.o:     cmp dword [rdx + MO_REFS], 0    ; a free entry has no pieces (mo_unref)
        je .nx
        xor ecx, ecx
.p:     cmp [rdx + MO_PC + rcx * 8], rax
        je .got
        inc ecx
        cmp ecx, MO_N
        jb .p
.nx:    add rdx, MO_LEN
        lea rcx, [lx_mems + LX_MEMS * MO_LEN]
        cmp rdx, rcx
        jb .o
        xor edx, edx
.got:   mov rax, rdx
        pop rdx
        pop rcx
        ret

; lx_shput: rax = the page entry of a shared piece no longer mapped there. Changes rax.
lx_shput:
        call lx_shfind
        test rax, rax
        jz .r
        call mo_unref
.r:     ret

; mo_unref: rax = a MO_ entry. One reference fewer; at none its pieces go back.
mo_unref:
        dec dword [rax + MO_REFS]
        jnz .r
        push rcx
        push rdx
        xor ecx, ecx
.p:     mov rdx, [rax + MO_PC + rcx * 8]
        test rdx, rdx
        jz .n
        mov qword [rax + MO_PC + rcx * 8], 0
        shr rdx, 21
        bts [lx_free], rdx
.n:     inc ecx
        cmp ecx, MO_N
        jb .p
        pop rdx
        pop rcx
.r:     ret

lx_fread:                       ; a built-in file: rax = it, rsi = buf, rdx = n
        mov rcx, [rax + F_A]
        cmp dword [rcx + 16], DIR
        je .dir
        mov r8, [rax + F_POS]
        mov r9, [rcx + 8]
        sub r9, r8              ; what is left to read
        jle lx_zero
        cmp rdx, r9
        cmova rdx, r9
        add [rax + F_POS], rdx
        mov rdi, rsi
        mov esi, [rcx + 20]
        add rsi, rcx
        add rsi, r8
        mov rcx, rdx
        mov rax, rdx
        rep movsb
        ret
.dir:   mov rax, -21            ; EISDIR
        ret

; ---- FUSE: a folder whose files a program serves ----
; A program opens /dev/fuse and mounts that file on a folder (mount with "fd=N" in
; its options). From then on a path in that folder is asked of the program: each
; question is a message it reads from /dev/fuse, each answer one it writes back, as
; on Linux (protocol 7.18, which fuse2fs asks for). fuse2fs serves an ext4 disk so.
; One question is out at a time per connection; a program that asks waits its turn.
; The answer lands in the connection's own buffer, and the asker copies it out once
; it runs again, since only the running program's memory is mapped.
; Files are opened, made, read, written, cut, renamed and taken away there, and folders
; made and listed. mmap gives a program its own copy of a file's bytes. execve finds
; no file there. Links inside are not followed, and none is made.
LX_FUSES   equ 2                ; connections at once
LX_FPATHS  equ 32               ; open FUSE folders that keep their path, for openat
FUSE_CH    equ 62               ; the channel number all of this sleeps and wakes on
KVM_IOEVS  equ 64
KVM_IRQFDS equ 64
KVM_CPUS   equ 4                ; a guest's CPUs at most (a power of two); each one's
                                ; thread sleeps on a channel of its own, KVM_CH - 1 - n
KVX        equ KV_SIZE + 256    ; a vCPU's block and what follows it, to lx_kvxend
KVM_CH     equ 58               ; /dev/kvm's own: 63 is the bit of every sleeper no channel
                                ; wakes, so each guest stop woke them all and came 1 ms late
FUSE_MAXIO equ 0x20000          ; the most one read brings
FUSE_MAXW  equ 0x10000          ; the most one write takes
FUSE_MINOR equ 18
FC_STATE   equ 0                ; dd: 0 free, 1 open, 2 mounted with INIT not yet answered,
                                ; 3 serving, 4 unmounted (the program's read gets ENODEV)
FC_GEN     equ 4                ; dd: counts the opens of this slot; a file opened through
                                ; an older one gets ENOTCONN
FC_OWNER   equ 8                ; dq: the program whose question is out, 0 for none
FC_REQN    equ 16               ; dd: bytes of question the serving program has not read
FC_DONE    equ 20               ; dd: 1 once the answer is in
FC_REPN    equ 24               ; dd: the answer's length
FC_PLEN    equ 28               ; dd: the folder's path length
FC_UNIQ    equ 32               ; dq: the question's number (even; a close has 1)
FC_RELH    equ 40               ; dd: closes not yet told: the first,
FC_RELT    equ 44               ; dd: and one past the last
FC_PATH    equ 48               ; 208 bytes: the folder it is mounted on
FC_MAXW    equ 256              ; dd: the most the serving program takes in one write
FC_SRV     equ 260              ; dd: the pid of the program that mounted it, 0 once it ended
FC_REL     equ 264              ; 64 closes: dq the handle, dq the node (bit 63: a folder)
FC_REQ     equ FC_REL + 64 * 16 ; the question
FC_REP     equ FC_REQ + FUSE_MAXW + 4096        ; the answer
FC_SIZE    equ FC_REP + FUSE_MAXIO + 4096
F_FH       equ 48               ; an FT_FUSE file: dq the serving program's handle for it
F_FGEN     equ 56               ; dd: FC_GEN when it was opened
F_FDIR     equ 60               ; dd: 1 for a folder
F_FPATH    equ 64               ; dq: a folder's path in lx_fpaths, 0 for none
F_FSIZE    equ 72               ; dq: its size when last asked
F_FACC     equ 80               ; dd: opened for 0 reading, 1 writing, 2 both

fuse_dopen:                     ; open("/dev/fuse"): a connection of its own. esi = flags
        mov rax, [lx_cur]
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        lea rcx, [lx_fuses]
        mov edx, LX_FUSES
.f:     cmp dword [rcx + FC_STATE], 0
        je .got
        add rcx, FC_SIZE
        dec edx
        jnz .f
        jmp lx_enfile
.got:   mov eax, FT_FUSED
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], rcx
        mov dword [rcx + FC_STATE], 1
        inc dword [rcx + FC_GEN]
        xor edx, edx
        mov [rcx + FC_OWNER], rdx
        mov [rcx + FC_REQN], edx
        mov [rcx + FC_DONE], edx
        mov [rcx + FC_RELH], rdx        ; and FC_RELT
        jmp lx_install

fuse_dclose:                    ; lx_fput: the serving program closed /dev/fuse (rcx: its
        mov eax, [rcx + FC_STATE]       ; connection). Whoever waits gets ENOTCONN
        sub eax, 2
        cmp eax, 1
        ja .nm
        dec dword [lx_fusen]
.nm:    xor eax, eax
        mov [rcx + FC_STATE], eax
        mov [rcx + FC_OWNER], rax
        mov [rcx + FC_REQN], eax
        mov eax, FUSE_CH
        jmp lx_wakek

lx_mount:                       ; mount(source, folder, type, flags, options): only a
        mov rax, [lx_cur]       ; FUSE program's, which names its /dev/fuse as fd=N
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        cmp r8, 4096
        jb lx_enodev
        UPTR r8, lx_efault
        push rbx
        push r12
        mov r12, rsi
        mov rbx, r8
        mov ecx, 512
        mov al, ','
.o:     cmp al, ','             ; al = the byte before: an option starts here
        jne .nx
        cmp word [rbx], "fd"
        jne .nx
        cmp byte [rbx + 2], '='
        je .fd
.nx:    mov al, [rbx]
        inc rbx
        test al, al
        jz .nodev
        dec ecx
        jnz .o
.nodev: mov rax, -19            ; ENODEV: no such kind of file system
        jmp .out
.fd:    add rbx, 3
        xor edi, edi
.d:     movzx eax, byte [rbx]
        sub eax, '0'
        cmp eax, 9
        ja .dd
        imul edi, edi, 10
        add edi, eax
        inc rbx
        cmp edi, LX_FDS
        jb .d
        jmp .inval
.dd:    call lx_fd
        test rax, rax
        jz .inval
        cmp dword [rax + F_TYPE], FT_FUSED
        jne .inval
        mov rbx, [rax + F_A]
        cmp dword [rbx + FC_STATE], 1
        jne .inval
        mov rdi, r12
        call lx_find
        test rax, rax
        jz .noent
        cmp dword [rax + 16], DIR
        jne .notdir
        xor ecx, ecx
.l:     mov al, [lx_pbuf + rcx]
        mov [rbx + FC_PATH + rcx], al
        test al, al
        jz .le
        inc ecx
        cmp ecx, 200
        jb .l
        mov rax, -36            ; ENAMETOOLONG
        jmp .out
.le:    cmp ecx, 2              ; not on /
        jb .inval
        mov [rbx + FC_PLEN], ecx
        lea rdi, [rbx + FC_REQ] ; the first question: which protocol?
        mov dword [rdi], 56
        mov dword [rdi + 4], 26         ; INIT
        mov qword [rdi + 8], 2
        xor eax, eax
        mov [rdi + 16], rax
        mov [rdi + 24], rax
        mov [rdi + 32], rax
        mov dword [rdi + 40], 7
        mov dword [rdi + 44], FUSE_MINOR
        mov dword [rdi + 48], FUSE_MAXIO        ; read ahead
        mov dword [rdi + 52], 0x20      ; one extra: writes of more than 4096 bytes
        mov qword [rbx + FC_UNIQ], 2
        mov dword [rbx + FC_REQN], 56
        mov dword [rbx + FC_STATE], 2
        mov rax, [lx_cur]
        mov eax, [rax + P_TGID]
        mov [rbx + FC_SRV], eax
        inc dword [lx_fusen]
        mov eax, FUSE_CH
        call lx_wakek
        xor eax, eax
.out:   pop r12
        pop rbx
        ret
.inval: mov rax, -22
        jmp .out
.noent: mov rax, -2
        jmp .out
.notdir: mov rax, -20
        jmp .out

lx_umount:                      ; umount2(folder, flags): the serving program's next read
        mov rax, [lx_cur]       ; gets ENODEV, and it ends in good order
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        call lx_find            ; leaves the whole path in lx_pbuf
        call fuse_under
        test rax, rax
        jz .old
        cmp byte [lx_pbuf + rcx], 0
        jne lx_einval           ; a path inside it
        mov dword [rax + FC_STATE], 4
        dec dword [lx_fusen]
        mov eax, FUSE_CH
        call lx_wakek
        xor eax, eax
        ret
.old:   lea rax, [lx_fuses]     ; libfuse closes /dev/fuse, which unmounts here, and
        mov edx, LX_FUSES       ; then unmounts: that is no error, once
.oc:    cmp dword [rax + FC_STATE], 0
        jne .on
        mov ecx, [rax + FC_PLEN]
        test ecx, ecx
        jz .on
        lea rsi, [rax + FC_PATH]
        lea rdi, [lx_pbuf]
        inc ecx                 ; with its 0
        repe cmpsb
        jne .on
        mov dword [rax + FC_PLEN], 0
        xor eax, eax
        ret
.on:    add rax, FC_SIZE
        dec edx
        jnz .oc
        jmp lx_einval

; fuse_under: rax = the connection whose folder lx_pbuf is or is in, ecx = that
; folder's path length; or rax = 0. Changes rsi rdi r8.
fuse_under:
        lea rax, [lx_fuses]
        mov r8d, LX_FUSES
.c:     mov ecx, [rax + FC_STATE]
        sub ecx, 2
        cmp ecx, 1
        ja .n
        mov ecx, [rax + FC_PLEN]
        lea rsi, [rax + FC_PATH]
        lea rdi, [lx_pbuf]
        repe cmpsb
        jne .n
        cmp byte [rdi], 0
        je .y
        cmp byte [rdi], '/'
        je .y
.n:     add rax, FC_SIZE
        dec r8d
        jnz .c
        xor eax, eax
        ret
.y:     mov ecx, [rax + FC_PLEN]
        ret

; fuse_begin: r12 = a connection, edx = its FC_GEN when the caller's file was opened.
; Waits for this program's turn to ask. CF set and rax = ENOTCONN when the program
; that served it is gone. After a wait only rbx, rbp and r12 to r15 are as before.
fuse_begin:
        push rdx
.w:     mov eax, [rsp]
        cmp eax, [r12 + FC_GEN]
        jne .gone
        mov eax, [r12 + FC_STATE]
        cmp eax, 2
        je .wait                ; INIT is not answered yet
        cmp eax, 3
        jne .gone
        cmp qword [r12 + FC_OWNER], 0
        jne .wait
        mov rax, [lx_cur]
        mov [r12 + FC_OWNER], rax
        pop rdx
        clc
        ret
.wait:  mov eax, FUSE_CH
        call lx_sleepch
        jmp .w
.gone:  pop rdx
        mov rax, -107
        stc
        ret

; fuse_hdr: a question's first 40 bytes. edi = what is asked, rsi = of which node,
; edx = the question's whole length. rdi = where its own part goes.
fuse_hdr:
        lea rax, [r12 + FC_REQ]
        mov [rax], edx
        mov [rax + 4], edi
        mov [rax + 16], rsi
        mov rcx, [lx_cur]
        mov edx, [rcx + P_UID]
        mov [rax + 24], edx
        mov edx, [rcx + P_GID]
        mov [rax + 28], edx
        mov edx, [rcx + P_TGID]
        mov [rax + 32], edx
        mov dword [rax + 36], 0
        lea rdi, [rax + 40]
        ret

; fuse_send: the question at FC_REQ goes to the serving program; wait for the answer.
; rax = 0 with the answer at FC_REP (its own part from FC_REP + 16), or the error;
; the flags say which (js).
fuse_send:
        add qword [r12 + FC_UNIQ], 2
        mov rax, [r12 + FC_UNIQ]
        mov [r12 + FC_REQ + 8], rax
        mov dword [r12 + FC_DONE], 0
        mov eax, [r12 + FC_REQ]
        mov [r12 + FC_REQN], eax
        mov eax, FUSE_CH
        call lx_wakek
.w:     mov rax, [lx_cur]
        cmp [r12 + FC_OWNER], rax
        jne .gone               ; the serving program ended
        cmp dword [r12 + FC_DONE], 0
        jne .got
        mov eax, FUSE_CH
        call lx_sleepch
        jmp .w
.got:   movsxd rax, dword [r12 + FC_REP + 4]
        test rax, rax
        ret
.gone:  mov rax, -107
        test rax, rax
        ret

fuse_end:                       ; the next program's turn. Keeps rax.
        push rax
        mov rax, [lx_cur]
        cmp [r12 + FC_OWNER], rax
        jne .r
        mov qword [r12 + FC_OWNER], 0
        mov eax, FUSE_CH
        call lx_wakek
.r:     pop rax
        ret

; fuse_gone: rbx = a program that ended. A question of its is taken back.
fuse_gone:
        lea rax, [lx_fuses]
        mov ecx, LX_FUSES
.c:     cmp [rax + FC_OWNER], rbx
        jne .n
        mov qword [rax + FC_OWNER], 0
        mov dword [rax + FC_REQN], 0
        mov eax, FUSE_CH
        jmp lx_wakek
.n:     add rax, FC_SIZE
        dec ecx
        jnz .c
        ret

; fuse_left: rbx = a program whose first thread ended. If it served a folder, it has
; written all it had by now, and a power-off need not wait for it any more.
fuse_left:
        mov edx, [rbx + P_PID]
        cmp edx, [rbx + P_TGID]
        jne .r
        lea rax, [lx_fuses]
        mov ecx, LX_FUSES
.c:     cmp [rax + FC_SRV], edx
        jne .n
        mov dword [rax + FC_SRV], 0
.n:     add rax, FC_SIZE
        dec ecx
        jnz .c
.r:     ret

; fuse_stop: before the power goes. Every folder a program serves is unmounted, and
; the wait is for those programs to end: fuse2fs writes its last blocks after it
; has closed /dev/fuse. At most 10 s, since a hung one must not keep the machine on.
fuse_stop:
        push rbx
        lea rax, [lx_fuses]
        mov ecx, LX_FUSES
.c:     mov edx, [rax + FC_STATE]
        sub edx, 2
        cmp edx, 1
        ja .n
        mov dword [rax + FC_STATE], 4
        dec dword [lx_fusen]
.n:     add rax, FC_SIZE
        dec ecx
        jnz .c
        mov eax, FUSE_CH
        call lx_wakek
        mov ebx, 1000
.w:     lea rax, [lx_fuses]
        mov ecx, LX_FUSES
        xor edx, edx
.s:     or edx, [rax + FC_SRV]
        add rax, FC_SIZE
        dec ecx
        jnz .s
        test edx, edx
        jz .e
        mov rax, [lx_now]
        add rax, 10
        call lx_nap
        dec ebx
        jnz .w
.e:     cmp ebx, 1000
        je .r                   ; none served
        mov rax, [lx_now]       ; a shell that waited for one can still say so
        add rax, 50
        call lx_nap
.r:     pop rbx
        ret

; The serving program reads the next question: rax = its /dev/fuse, rsi = buf, rdx = n.
lx_fusedread:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rax
        mov r12, [rax + F_A]
        mov r13, rsi
        mov r14, rdx
        UPTR rsi, .fault
        lea rax, [rsi + rdx]
        cmp rax, [lx_utop]
        ja .fault
.again: cmp dword [r12 + FC_STATE], 4
        je .nodev
        mov ecx, [r12 + FC_REQN]
        test ecx, ecx
        jnz .req
        mov eax, [r12 + FC_RELH]
        cmp eax, [r12 + FC_RELT]
        jne .rel
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        call lx_sigready        ; a signal ends the wait: libfuse leaves its loop so
        mov rax, -4
        jnz .out
        mov eax, FUSE_CH
        call lx_sleepch
        jmp .again
.req:   mov rax, -22
        cmp r14, rcx
        jb .out
        lea rsi, [r12 + FC_REQ]
        mov rdi, r13
        mov eax, ecx
        rep movsb
        mov dword [r12 + FC_REQN], 0
        jmp .out
.rel:   mov rax, -22            ; a file was closed: RELEASE, made here
        cmp r14, 64
        jb .out
        mov eax, [r12 + FC_RELH]
        inc dword [r12 + FC_RELH]
        and eax, 63
        shl eax, 4
        lea rsi, [r12 + FC_REL + rax]
        mov rdi, r13
        mov ecx, 8
        xor eax, eax
        rep stosq
        mov dword [r13], 64
        mov rax, [rsi + 8]
        btr rax, 63
        mov [r13 + 16], rax
        mov eax, 18             ; RELEASE
        mov ecx, 29             ; RELEASEDIR
        cmovc eax, ecx
        mov [r13 + 4], eax
        mov qword [r13 + 8], 1  ; its answer is dropped
        mov rax, [rsi]
        mov [r13 + 40], rax
        mov eax, 64
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret
.nodev: mov rax, -19
        jmp .out
.fault: mov rax, -14
        jmp .out

lx_fusedwrite:                  ; write(fd, buf, n): one answer in one piece
        push rdx
        push rsi
        mov rsi, rsp
        mov edx, 1
        call lx_fusedwv
        add rsp, 16
        ret
; lx_fusedwv: rax = /dev/fuse, rsi = an iovec, rdx = how many (libfuse writes an
; answer's 16 bytes and its data as two). An answer nobody waits for is dropped.
lx_fusedwv:
        push rbx
        push r12
        push r13
        push r14
        mov r12, [rax + F_A]
        mov rbx, rsi
        mov r13, rdx
        test rdx, rdx
        jz .inval
        cmp rdx, 16
        ja .inval
        xor r14d, r14d          ; the whole length
        mov rcx, rdx
.t:     mov rax, [rsi]
        mov rdx, [rsi + 8]
        cmp rdx, FUSE_MAXIO + 4096
        ja .inval
        UPTR rax, .fault
        add rax, rdx
        cmp rax, [lx_utop]
        ja .fault
        add r14, rdx
        add rsi, 16
        dec rcx
        jnz .t
        cmp r14, FUSE_MAXIO + 4096
        ja .inval
        cmp qword [rbx + 8], 16
        jb .inval
        mov rsi, [rbx]
        cmp [rsi], r14d         ; it says its own length
        jne .inval
        mov rax, [rsi + 8]      ; which question it answers
        cmp rax, [r12 + FC_UNIQ]
        jne .drop
        mov ecx, [r12 + FC_STATE]
        cmp ecx, 2
        je .take                ; INIT's
        cmp ecx, 3
        jne .drop
        cmp qword [r12 + FC_OWNER], 0
        je .drop
        cmp dword [r12 + FC_DONE], 0
        jne .drop
        cmp dword [r12 + FC_REQN], 0
        jne .drop
.take:  lea rdi, [r12 + FC_REP]
.cp:    mov rsi, [rbx]
        mov rcx, [rbx + 8]
        rep movsb
        add rbx, 16
        dec r13
        jnz .cp
        mov [r12 + FC_REPN], r14d
        cmp dword [r12 + FC_STATE], 2
        jne .ans
        mov dword [r12 + FC_STATE], 3
        mov eax, [r12 + FC_REP + 36]    ; the most it takes in one write
        mov ecx, FUSE_MAXW
        cmp eax, ecx
        cmova eax, ecx
        mov ecx, 4096
        cmp r14d, 40
        cmovb eax, ecx
        test eax, eax
        cmovz eax, ecx
        mov [r12 + FC_MAXW], eax
        cmp dword [r12 + FC_REP + 4], 0
        je .wk
        mov dword [r12 + FC_STATE], 4   ; it refused: no mount
        dec dword [lx_fusen]
        jmp .wk
.ans:   mov dword [r12 + FC_DONE], 1
.wk:    mov eax, FUSE_CH
        call lx_wakek
.drop:  mov rax, r14
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret
.inval: mov rax, -22
        jmp .out
.fault: mov rax, -14
        jmp .out

; lx_findf: lx_find for a caller that knows what lx_fent is: the entry lx_find hands
; back for a path in a FUSE program's folder. It is good until the caller next waits,
; with the node in lx_fnode and all the program said of it in lx_fattr. Any other
; caller of lx_find finds nothing there.
lx_findf:
        mov byte [lx_fuseok], 1
        call lx_find
        mov byte [lx_fuseok], 0
        ret

; fuse_find: for lx_find, with the whole path in lx_pbuf. CF clear: the path is in no
; FUSE folder. CF set: rax = lx_fent, or 0. Asks the serving program for each part of
; the path, so it waits; lx_pbuf is as before on the way out.
fuse_find:
        movzx edx, byte [lx_fuseok]
        mov byte [lx_fuseok], 0
        call fuse_under
        test rax, rax
        jnz .in
        clc
        ret
.in:    test edx, edx
        jnz .yes
        xor eax, eax
        stc
        ret
.yes:   push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        sub rsp, 256
        movzx ebx, byte [lx_slash]      ; bl: the path ended in /, bh: and names no folder
        mov r12, rax
        mov r13d, [rax + FC_GEN]
        mov r14, rsp
        add r14, rcx            ; what comes after the folder: "" or "/a/b"
        lea rsi, [lx_pbuf]
        mov rdi, rsp
        mov ecx, 32
        rep movsq
        mov edx, r13d
        call fuse_begin
        jc .fail
        mov r15d, 1             ; the top folder's node
        cmp byte [r14], 0
        jne .walk
        mov edi, 3              ; GETATTR
        mov rsi, r15
        mov edx, 56
        call fuse_hdr
        xor eax, eax
        mov [rdi], rax
        mov [rdi + 8], rax
        call fuse_send
        js .nf
        lea rsi, [r12 + FC_REP + 32]
        jmp .attr
.walk:  inc r14
        xor ebp, ebp
.nl:    mov al, [r14 + rbp]
        test al, al
        jz .ne
        cmp al, '/'
        je .ne
        inc ebp
        jmp .nl
.ne:    test ebp, ebp
        jz .nf
        mov edi, 1              ; LOOKUP
        mov rsi, r15
        lea edx, [rbp + 41]
        call fuse_hdr
        mov rsi, r14
        mov ecx, ebp
        rep movsb
        mov byte [rdi], 0
        call fuse_send
        js .nf
        mov r15, [r12 + FC_REP + 16]
        test r15, r15
        jz .nf                  ; "not there", said the kind way
        add r14, rbp
        cmp byte [r14], 0
        jne .walk
        lea rsi, [r12 + FC_REP + 56]
.attr:  lea rdi, [lx_fattr]
        mov ecx, 11
        rep movsq
        call fuse_end
        lea rdi, [lx_fent]
        xor eax, eax
        mov [rdi], rax
        mov rax, [lx_fattr + 8]
        mov [rdi + 8], rax      ; its size
        mov eax, [lx_fattr + 60]
        mov ecx, eax
        and ecx, 0xF000
        cmp ecx, 0x4000
        jne .nd
        mov eax, DIR            ; a folder, the way the rest of this brick asks
        jmp .md
.nd:    test bl, bl             ; "file/" names a folder only
        jz .dv
        mov bh, 1
        jmp .fail
.dv:    cmp eax, DEV
        jne .md
        dec eax                 ; never one of the brick's own devices
.md:    mov [rdi + 16], eax
        mov dword [rdi + 20], 0
        add rdi, 24
        mov rsi, rsp
        mov ecx, 32
        rep movsq
        mov [lx_fnode], r15
        mov [lx_fconn], r12
        mov [lx_fgen], r13d
        lea rax, [lx_fent]
        jmp .back
.nf:    call fuse_end
.fail:  xor eax, eax
.back:  mov [lx_slash], bx      ; and lx_notdir, as lx_find leaves them
        mov rsi, rsp
        lea rdi, [lx_pbuf]
        mov ecx, 32
        rep movsq
        add rsp, 256
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        stc
        ret

; fuse_stat: rdx = what a FUSE program said of a file, rsi = struct stat.
fuse_stat:
        mov rdi, rsi
        mov ecx, 144 / 8
        xor eax, eax
        rep stosq
        mov qword [rsi], 0x30   ; a device number of its own
        mov rax, [rdx]
        mov [rsi + 8], rax      ; inode
        mov eax, [rdx + 64]
        mov [rsi + 16], rax     ; links
        mov eax, [rdx + 60]
        mov [rsi + 24], eax     ; mode
        mov rax, [rdx + 68]
        mov [rsi + 28], rax     ; owner and group
        mov eax, [rdx + 76]
        mov [rsi + 40], rax     ; rdev
        mov rax, [rdx + 8]
        mov [rsi + 48], rax     ; size
        mov eax, [rdx + 80]
        mov ecx, 4096
        test eax, eax
        cmovz eax, ecx
        mov [rsi + 56], rax     ; block size
        mov rax, [rdx + 16]
        mov [rsi + 64], rax     ; 512-byte blocks
        mov rax, [rdx + 24]
        mov [rsi + 72], rax     ; read,
        mov eax, [rdx + 48]
        mov [rsi + 80], rax
        mov rax, [rdx + 32]
        mov [rsi + 88], rax     ; changed,
        mov eax, [rdx + 52]
        mov [rsi + 96], rax
        mov rax, [rdx + 40]
        mov [rsi + 104], rax    ; its entry changed
        mov eax, [rdx + 56]
        mov [rsi + 112], rax
        xor eax, eax
        ret

; fuse_open: lx_open found a FUSE program's file (lx_fent). esi = the flags.
fuse_open:
        mov eax, esi
        and eax, 0xC0
        cmp eax, 0xC0
        je lx_open.exist
        xor ecx, ecx
        cmp dword [lx_fent + 16], DIR
        sete cl
        test esi, 0x10000       ; O_DIRECTORY
        jz .wr
        test ecx, ecx
        jz lx_enotdir
.wr:    test esi, 0x203         ; a folder is not opened for writing
        jz .go
        test ecx, ecx
        jnz lx_eisdir
.go:    push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        push rcx                ; [rsp]: 1 for a folder
        mov r12, [lx_fconn]
        mov r13d, [lx_fgen]
        mov r15, [lx_fnode]
        mov r14d, esi
        mov rbx, [lx_fent + 8]
        xor ebp, ebp            ; a folder keeps its path, for openat and the like
        test ecx, ecx
        jz .beg
        lea rax, [lx_fpaths]
        mov ecx, LX_FPATHS
.ps:    cmp byte [rax], 0
        je .pg
        add rax, 256
        dec ecx
        jnz .ps
        jmp .beg                ; none free: a folder all the same
.pg:    mov rbp, rax
        lea rsi, [lx_fent + 24]
        mov rdi, rax
        mov ecx, 32
        rep movsq
.beg:   mov edx, r13d
        call fuse_begin
        jc .err
        mov edi, 14             ; OPEN
        cmp dword [rsp], 0
        je .op
        mov edi, 27             ; OPENDIR
.op:    mov rsi, r15
        mov edx, 48
        call fuse_hdr
        mov eax, r14d
        and eax, ~0x2C0         ; without O_CREAT, O_EXCL and O_TRUNC
        mov [rdi], eax
        mov dword [rdi + 4], 0
        call fuse_send
        js .erre
        push qword [r12 + FC_REP + 16]  ; its handle
        test r14d, 0x200        ; O_TRUNC: its bytes go
        jz .nt
        cmp dword [rsp + 8], 0
        jne .nt
        mov rsi, r15
        xor ecx, ecx
        mov rdx, [rsp]
        mov r8d, 0x48
        call fuse_setsize
        xor ebx, ebx
.nt:    call fuse_end
        mov eax, FT_FUSE
        call lx_fnew
        pop rdx
        test rax, rax
        jz .nofile
        mov [rax + F_A], r15
        mov [rax + F_B], r12
        mov [rax + F_FH], rdx
        mov [rax + F_FGEN], r13d
        mov ecx, [rsp]
        mov [rax + F_FDIR], ecx
        mov [rax + F_FPATH], rbp
        mov [rax + F_FSIZE], rbx
        mov ecx, r14d
        and ecx, 3
        mov [rax + F_FACC], ecx
        mov esi, r14d
        add rsp, 8
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        jmp lx_install
.nofile: mov rax, -23
        jmp .err
.erre:  call fuse_end
.err:   test rbp, rbp
        jz .e2
        mov byte [rbp], 0
.e2:    add rsp, 8
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret
fuse_erofs:
        mov rax, -30            ; EROFS
        ret

; fuse_fclose: lx_fput closes a FUSE program's file: rdi = it, rcx = its node, rdx =
; its connection. The program is told when it next reads; nobody waits for that.
fuse_fclose:
        mov rax, [rdi + F_FPATH]
        test rax, rax
        jz .np
        mov byte [rax], 0
.np:    mov eax, [rdi + F_FGEN]
        cmp eax, [rdx + FC_GEN]
        jne .r
        cmp dword [rdx + FC_STATE], 3
        jne .r
        mov eax, [rdx + FC_RELT]
        mov r8d, eax
        sub r8d, [rdx + FC_RELH]
        cmp r8d, 64
        jae .r                  ; the list is full: the program keeps this one open
        inc dword [rdx + FC_RELT]
        and eax, 63
        shl eax, 4
        mov r8, [rdi + F_FH]
        mov [rdx + FC_REL + rax], r8
        cmp dword [rdi + F_FDIR], 0
        je .f
        bts rcx, 63
.f:     mov [rdx + FC_REL + rax + 8], rcx
        mov eax, FUSE_CH
        jmp lx_wakek
.r:     ret

lx_fuseread:                    ; read(fd, buf, n) on a FUSE program's file
        mov r10, [rax + F_POS]
        push rax
        call fuse_rd
        pop rcx
        test rax, rax
        js .r
        add [rcx + F_POS], rax
.r:     ret
fuse_pio:                       ; lx_pio: pread or pwrite (r11 says which) at r10
        test r10, r10
        js lx_einval
        lea rcx, [lx_rtab]
        cmp r11, rcx
        jne fuse_wr
; fuse_rd: rax = a FUSE program's file, rsi = buf, rdx = n, r10 = from where.
; rax = the bytes read: all asked for, unless the file ends first.
fuse_rd:
        cmp dword [rax + F_FDIR], 0
        jne lx_eisdir
        UPTR rsi, lx_efault
        lea rcx, [rsi + rdx]
        cmp rcx, [lx_utop]
        ja lx_efault
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov r12, [rax + F_B]
        mov r13, rsi
        mov r14, rdx
        mov r15, r10
        xor ebp, ebp
.more:  test r14, r14
        jz .done
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .err
        mov edi, 15             ; READ
        mov rsi, [rbx + F_A]
        mov edx, 80
        call fuse_hdr
        mov rax, [rbx + F_FH]
        mov [rdi], rax
        mov [rdi + 8], r15
        mov rax, r14
        mov ecx, FUSE_MAXIO
        cmp rax, rcx
        cmova rax, rcx
        mov [rdi + 16], eax
        xor ecx, ecx
        mov [rdi + 20], ecx
        mov [rdi + 24], rcx
        mov [rdi + 32], rcx
        push rax                ; how much was asked
        call fuse_send
        js .erre
        mov ecx, [r12 + FC_REPN]
        sub ecx, 16
        jg .has
        xor ecx, ecx
.has:   cmp rcx, [rsp]
        cmova rcx, [rsp]
        lea rsi, [r12 + FC_REP + 16]
        mov rdi, r13
        mov rax, rcx
        rep movsb
        call fuse_end
        pop rdx
        add r13, rax
        add r15, rax
        add rbp, rax
        sub r14, rax
        cmp rax, rdx
        jae .more               ; less than asked: the file ended
        jmp .done
.erre:  pop rdx
        call fuse_end
.err:   test rbp, rbp
        jz .out
.done:  mov rax, rbp
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; fuse_dents: getdents64 on a FUSE folder: rax = it, rsi = buf, rdx = n. The program's
; records are 4 bytes longer than Linux's, so what it sends for n bytes fits in n.
fuse_dents:
        cmp dword [rax + F_FDIR], 0
        je lx_enotdir
        cmp rdx, 280
        jb lx_einval
        UPTR rsi, lx_efault
        lea rcx, [rsi + rdx]
        cmp rcx, [lx_utop]
        ja lx_efault
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rax
        mov r12, [rax + F_B]
        mov r13, rsi
        mov r14, rdx
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .out
        mov edi, 28             ; READDIR
        mov rsi, [rbx + F_A]
        mov edx, 80
        call fuse_hdr
        mov rax, [rbx + F_FH]
        mov [rdi], rax
        mov rax, [rbx + F_POS]
        mov [rdi + 8], rax
        mov eax, 0x10000
        cmp r14, rax
        cmovb rax, r14
        mov [rdi + 16], eax
        xor ecx, ecx
        mov [rdi + 20], ecx
        mov [rdi + 24], rcx
        mov [rdi + 32], rcx
        call fuse_send
        js .end
        lea rsi, [r12 + FC_REP + 16]
        mov r8d, [r12 + FC_REPN]
        lea r8, [r12 + FC_REP + r8]     ; the answer's end
        mov rdi, r13
.rec:   lea rax, [rsi + 24]
        cmp rax, r8
        ja .fin
        mov ecx, [rsi + 16]     ; the name's length
        cmp ecx, 255
        ja .fin
        lea rax, [rsi + rcx + 24 + 7]
        and rax, ~7             ; where the next one starts
        cmp rax, r8
        ja .fin
        mov r9, rax
        mov rax, [rsi]
        mov [rdi], rax          ; d_ino
        mov rax, [rsi + 8]
        mov [rdi + 8], rax      ; d_off
        mov [rbx + F_POS], rax
        mov eax, [rsi + 20]
        mov [rdi + 18], al      ; d_type
        lea eax, [rcx + 20 + 7]
        and eax, ~7
        mov [rdi + 16], ax      ; d_reclen
        lea r10, [rdi + rax]
        add rsi, 24
        add rdi, 19
        rep movsb
.z:     mov byte [rdi], 0
        inc rdi
        cmp rdi, r10
        jb .z
        mov rsi, r9
        jmp .rec
.fin:   mov rax, rdi
        sub rax, r13
.end:   call fuse_end
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

fuse_fstat:                     ; fstat on a FUSE program's file: rax = it, rsi = struct stat
        push rbx
        push r12
        push r13
        mov rbx, rax
        mov r12, [rax + F_B]
        mov r13, rsi
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .out
        mov edi, 3              ; GETATTR
        mov rsi, [rbx + F_A]
        mov edx, 56
        call fuse_hdr
        mov qword [rdi], 1      ; by its handle
        mov rax, [rbx + F_FH]
        mov [rdi + 8], rax
        call fuse_send
        js .end
        lea rdx, [r12 + FC_REP + 32]
        mov rax, [rdx + 8]
        mov [rbx + F_FSIZE], rax
        mov rsi, r13
        call fuse_stat
.end:   call fuse_end
.out:   pop r13
        pop r12
        pop rbx
        ret

; FUSE, writing. Each of these asks the serving program once, and waits.
; fuse_par: lx_pbuf = a path in a FUSE program's folder. Asks its way to the folder
; the last name is in. rax = 0: this program has the turn (the caller ends it), r12 =
; the connection, r15 = that folder's node, and the last name is in lx_fnm, lx_fnml
; bytes long. rax < 0: the error, and no turn; -18 when the path is in no such folder.
; lx_pbuf is as before; rbx, rbp, r13 and r14 are kept.
fuse_par:
        push rbx
        push rbp
        push r13
        push r14
        sub rsp, 256
        call fuse_under
        test rax, rax
        jnz .in
        mov rax, -18
        jmp .out
.in:    mov r12, rax
        mov r13d, [rax + FC_GEN]
        mov r14, rsp
        add r14, rcx            ; what comes after the folder: "" or "/a/b"
        lea rsi, [lx_pbuf]
        mov rdi, rsp
        mov ecx, 32
        rep movsq
        mov edx, r13d
        call fuse_begin
        jc .back
        mov r15d, 1
        cmp byte [r14], 0
        je .busy                ; the folder it is mounted on
.walk:  inc r14
        xor ebp, ebp
.nl:    mov al, [r14 + rbp]
        test al, al
        jz .ne
        cmp al, '/'
        je .ne
        inc ebp
        jmp .nl
.ne:    test ebp, ebp
        jz .noent
        cmp byte [r14 + rbp], 0
        je .last
        mov edi, 1              ; LOOKUP
        mov rsi, r15
        lea edx, [rbp + 41]
        call fuse_hdr
        mov rsi, r14
        mov ecx, ebp
        rep movsb
        mov byte [rdi], 0
        call fuse_send
        js .end
        mov r15, [r12 + FC_REP + 16]
        test r15, r15
        jz .noent
        add r14, rbp
        jmp .walk
.last:  lea rdi, [lx_fnm]
        mov rsi, r14
        mov ecx, ebp
        rep movsb
        mov byte [rdi], 0
        mov [lx_fnml], ebp
        xor eax, eax
        jmp .back
.busy:  mov rax, -16
        jmp .end
.noent: mov rax, -2
.end:   call fuse_end
.back:  mov rsi, rsp
        lea rdi, [lx_pbuf]
        mov ecx, 32
        rep movsq
.out:   add rsp, 256
        pop r14
        pop r13
        pop rbp
        pop rbx
        ret

; fuse_name: the last name fuse_par found goes into the question at rdi, with its 0.
fuse_name:
        lea rsi, [lx_fnm]
        mov ecx, [lx_fnml]
        inc ecx
        rep movsb
        ret

; fuse_creat: lx_open makes a file. In a FUSE program's folder that program makes and
; opens it; anywhere else lx_open goes on. esi = the flags.
fuse_creat:
        cmp byte [lx_toolong], 0 ; lx_pbuf has half a path: nothing is made by it
        jne lx_etoolong
        push rsi
        call fuse_under
        pop rsi
        test rax, rax
        jz lx_open.own
        cmp byte [lx_slash], 0
        jne lx_eisdir
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov r14d, esi
        call fuse_par
        test rax, rax
        js .out
        mov r13d, [r12 + FC_GEN]
        mov ecx, [lx_fnml]
        mov edi, 35             ; CREATE
        mov rsi, r15
        lea edx, [rcx + 57]
        call fuse_hdr
        mov eax, r14d
        and eax, ~0x200
        mov [rdi], eax
        mov rcx, [lx_cur]       ; the mode asked for less the umask, as lx_open has it
        mov eax, [rcx + P_UMASK]
        xor eax, 0o22
        not eax
        and eax, [lx_omode]
        and eax, 0o777
        or eax, 0x8000
        mov [rdi + 4], eax
        mov qword [rdi + 8], 0
        add rdi, 16
        call fuse_name
        call fuse_send
        js .end
        mov r15, [r12 + FC_REP + 16]            ; its node,
        mov rbx, [r12 + FC_REP + 16 + 128]      ; and its handle
        call fuse_end
        mov eax, FT_FUSE
        call lx_fnew
        test rax, rax
        jz .nofile
        mov [rax + F_A], r15
        mov [rax + F_B], r12
        mov [rax + F_FH], rbx
        mov [rax + F_FGEN], r13d
        xor ecx, ecx
        mov [rax + F_FDIR], ecx
        mov [rax + F_FPATH], rcx
        mov [rax + F_FSIZE], rcx
        mov ecx, r14d
        and ecx, 3
        mov [rax + F_FACC], ecx
        mov esi, r14d
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        jmp lx_install
.nofile: mov rax, -23
        jmp .out
.end:   call fuse_end
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; fuse_mk: lx_mkent in a FUSE program's folder: a folder is made by that program (rax
; = lx_fent, which mkdir only tests), anything else is refused. eax = the mode.
fuse_mk:
        cmp eax, DIR
        jne fuse_erofs
        push r12
        push r15
        call fuse_par
        test rax, rax
        js .out
        mov ecx, [lx_fnml]
        mov edi, 9              ; MKDIR
        mov rsi, r15
        lea edx, [rcx + 49]
        call fuse_hdr
        mov qword [rdi], 0o755
        add rdi, 8
        call fuse_name
        call fuse_send
        js .end
        lea rax, [lx_fent]
.end:   call fuse_end
.out:   pop r15
        pop r12
        ret

; unlink and rmdir of a FUSE program's file or folder (lx_fent): that program takes
; it away. It is asked only for what is there and of the right sort.
fuse_rmdir:
        cmp dword [lx_fent + 16], DIR
        jne lx_enotdir
        mov edi, 11             ; RMDIR
        jmp fuse_rm
fuse_unlink:
        cmp dword [lx_fent + 16], DIR
        je lx_eisdir
        mov edi, 10             ; UNLINK
fuse_rm:
        push rbx
        push r12
        push r15
        mov ebx, edi
        call fuse_par
        cmp rax, -18
        je .noent
        test rax, rax
        js .out
        mov ecx, [lx_fnml]
        mov edi, ebx
        mov rsi, r15
        lea edx, [rcx + 41]
        call fuse_hdr
        call fuse_name
        call fuse_send
        js .end
        xor eax, eax
.end:   call fuse_end
.out:   pop r15
        pop r12
        pop rbx
        ret
.noent: mov rax, -2
        jmp .out

; fuse_rename: rename of a FUSE program's file or folder (lx_fent, its path in
; lx_pbuf) to the path at rdi. Both must be in the same FUSE program's folder.
fuse_rename:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        sub rsp, 256
        mov rbx, rdi
        call fuse_par
        cmp rax, -18
        je .noent
        test rax, rax
        js .out
        mov r13, r15            ; the folder the old name is in,
        mov rbp, r12
        mov r14d, [lx_fnml]
        lea rsi, [lx_fnm]       ; and that name
        mov rdi, rsp
        mov ecx, 32
        rep movsq
        call fuse_end           ; finding the new path asks again
        mov rdi, rbx
        call lx_find
        test rax, rax
        jnz .xdev               ; a file of the brick's own
        call fuse_par
        test rax, rax
        js .out
        cmp r12, rbp
        jne .xend
        mov ecx, [lx_fnml]
        mov edi, 12             ; RENAME
        mov rsi, r13
        lea edx, [rcx + r14 + 50]
        call fuse_hdr
        mov [rdi], r15
        add rdi, 8
        mov rsi, rsp
        lea ecx, [r14 + 1]
        rep movsb
        call fuse_name
        call fuse_send
        js .end
        xor eax, eax
.end:   call fuse_end
.out:   add rsp, 256
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret
.noent: mov rax, -2
        jmp .out
.xend:  call fuse_end
.xdev:  mov rax, -18
        jmp .out

; fuse_setsize: with the turn: rsi = a node, rcx = its new size, r8d = 0x48 with rdx
; an open handle for it, or 8 with none. The flags say how it went (js).
fuse_setsize:
        push rcx
        push rdx
        push r8
        mov edi, 4              ; SETATTR
        mov edx, 128
        call fuse_hdr
        mov rdx, rdi
        mov ecx, 11
        xor eax, eax
        rep stosq
        pop r8
        pop qword [rdx + 8]
        pop qword [rdx + 16]
        mov [rdx], r8d
        jmp fuse_send

fuse_ftrunc:                    ; ftruncate on a FUSE program's file: rax = it, rsi = size
        test dword [rax + F_FACC], 3
        jz lx_einval
        test rsi, rsi
        js lx_einval
        push rbx
        push r12
        push r13
        mov rbx, rax
        mov r12, [rax + F_B]
        mov r13, rsi
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .out
        mov rsi, [rbx + F_A]
        mov rcx, r13
        mov rdx, [rbx + F_FH]
        mov r8d, 0x48
        call fuse_setsize
        js .end
        xor eax, eax
.end:   call fuse_end
.out:   pop r13
        pop r12
        pop rbx
        ret

; fuse_chmod: chmod of a FUSE program's file (lx_fent): esi = the mode.
fuse_chmod:
        push rbx
        push r12
        mov ebx, esi
        mov r12, [lx_fconn]
        mov edx, [lx_fgen]
        push qword [lx_fnode]
        call fuse_begin
        pop rsi
        jc .out
        mov edi, 4              ; SETATTR
        mov edx, 128
        call fuse_hdr
        mov rdx, rdi
        mov ecx, 11
        xor eax, eax
        rep stosq
        mov dword [rdx], 1      ; the mode only
        and ebx, 0o7777
        mov [rdx + 68], ebx
        call fuse_send
        js .end
        xor eax, eax
.end:   call fuse_end
.out:   pop r12
        pop rbx
        ret

; fuse_utime: the times of a FUSE program's file (lx_fent): rsi = struct timespec[2],
; first when it was last read and then when last changed, or 0 for now.
; fuse_times: the same with rax = the node, rcx = its connection, edx = FC_GEN then.
fuse_utime:
        mov rax, [lx_fnode]
        mov rcx, [lx_fconn]
        mov edx, [lx_fgen]
fuse_times:
        push rbx
        push r12
        push r13
        sub rsp, 32
        mov r13, rax
        mov r12, rcx
        xor eax, eax
        mov [rsp], rax
        mov [rsp + 8], rax
        mov [rsp + 16], rax
        mov [rsp + 24], rax
        mov ebx, 0x1B0          ; both, and both now
        test rsi, rsi
        jz .go
        mov rax, [rsi]
        mov [rsp], rax
        mov rax, [rsi + 8]
        mov [rsp + 8], rax
        mov rax, [rsi + 16]
        mov [rsp + 16], rax
        mov rax, [rsi + 24]
        mov [rsp + 24], rax
        xor ebx, ebx
        mov rax, [rsp + 8]
        cmp rax, 0x3FFFFFFE     ; UTIME_OMIT: this one stays
        je .m
        or ebx, 0x10
        cmp rax, 0x3FFFFFFF     ; UTIME_NOW
        jne .m
        or ebx, 0x80
.m:     mov rax, [rsp + 24]
        cmp rax, 0x3FFFFFFE
        je .go
        or ebx, 0x20
        cmp rax, 0x3FFFFFFF
        jne .go
        or ebx, 0x100
.go:    xor eax, eax
        test ebx, ebx
        jz .out
        call fuse_begin
        jc .out
        mov edi, 4              ; SETATTR
        mov rsi, r13
        mov edx, 128
        call fuse_hdr
        mov rdx, rdi
        mov ecx, 11
        xor eax, eax
        rep stosq
        mov [rdx], ebx
        mov rax, [rsp]
        mov [rdx + 32], rax
        mov rax, [rsp + 16]
        mov [rdx + 40], rax
        mov eax, [rsp + 8]
        mov [rdx + 56], eax
        mov eax, [rsp + 24]
        mov [rdx + 60], eax
        call fuse_send
        js .end
        xor eax, eax
.end:   call fuse_end
.out:   add rsp, 32
        pop r13
        pop r12
        pop rbx
        ret

; fuse_map: mmap of a FUSE program's file, as lx_mmap has it: rax = the file, rsi =
; the length, edx = what the memory may do, r10d = the flags, r9 = from where. The
; program gets its own copy of those bytes, as it does of the brick's own files; what
; it writes there stays in its memory. SQLite's -shm file lives well with that while
; one program has the database open.
fuse_map:
        cmp dword [rax + F_FDIR], 0
        jne lx_einval
        test r10d, 1
        jz .cp
        test edx, 4
        jnz lx_eperm
.cp:    push rax
        push rsi
        push r9
        call lx_take
        pop r10
        pop rdx
        pop rcx
        cmp rax, -4096
        ja .r
        push rax
        mov rsi, rax
        mov rax, rcx
        call fuse_rd            ; a file that ends sooner leaves the rest zero
        pop rax
.r:     ret

; fuse_size: rax = a FUSE program's open file. rax = its size now, or the error.
fuse_size:
        push rbx
        push r12
        mov rbx, rax
        mov r12, [rax + F_B]
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .out
        mov edi, 3              ; GETATTR
        mov rsi, [rbx + F_A]
        mov edx, 56
        call fuse_hdr
        mov qword [rdi], 1      ; by its handle
        mov rax, [rbx + F_FH]
        mov [rdi + 8], rax
        call fuse_send
        js .end
        mov rax, [r12 + FC_REP + 40]
        mov [rbx + F_FSIZE], rax
.end:   call fuse_end
.out:   pop r12
        pop rbx
        ret

; lx_fsync: fsync and fdatasync. The brick's own files are on the disk within a
; second; a FUSE program is asked to write its file out, and the call waits for that.
lx_fsync:
        cmp dword [lx_fusen], 0
        je lx_zero
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_FUSE
        jne lx_zero
        push rbx
        push r12
        mov rbx, rax
        mov r12, [rax + F_B]
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .out
        mov edi, 20             ; FSYNC
        cmp dword [rbx + F_FDIR], 0
        je .f
        mov edi, 30             ; FSYNCDIR
.f:     mov rsi, [rbx + F_A]
        mov edx, 56
        call fuse_hdr
        mov rax, [rbx + F_FH]
        mov [rdi], rax
        mov qword [rdi + 8], 0
        call fuse_send
        jns .ok
        cmp rax, -38            ; a program with no fsync of its own
        jne .end
.ok:    xor eax, eax
.end:   call fuse_end
.out:   pop r12
        pop rbx
        ret

lx_fusewrite:                   ; write(fd, buf, n) on a FUSE program's file
        push rax
        mov r10, [rax + F_POS]
        test dword [rax + F_FLAGS], 0x400       ; O_APPEND: at its end, wherever that is
        jz .go
        push rsi
        push rdx
        call fuse_size
        pop rdx
        pop rsi
        test rax, rax
        js .e
        mov r10, rax
.go:    mov rax, [rsp]
        push r10
        call fuse_wr
        pop r10
        pop rcx
        test rax, rax
        js .r
        add r10, rax
        mov [rcx + F_POS], r10
.r:     ret
.e:     pop rcx
        ret

; fuse_wr: rax = a FUSE program's file, rsi = buf, rdx = n, r10 = where. rax = the
; bytes written, or the error when none were.
fuse_wr:
        cmp dword [rax + F_FDIR], 0
        jne lx_eisdir
        test dword [rax + F_FACC], 3
        jz lx_ebadf
        UPTR rsi, lx_efault
        lea rcx, [rsi + rdx]
        cmp rcx, [lx_utop]
        ja lx_efault
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov r12, [rax + F_B]
        mov r13, rsi
        mov r14, rdx
        mov r15, r10
        xor ebp, ebp
.more:  test r14, r14
        jz .done
        mov edx, [rbx + F_FGEN]
        call fuse_begin
        jc .err
        mov rax, r14
        mov ecx, [r12 + FC_MAXW]
        cmp rax, rcx
        cmova rax, rcx
        push rax                ; this piece
        mov edi, 16             ; WRITE
        mov rsi, [rbx + F_A]
        lea edx, [rax + 80]
        call fuse_hdr
        mov rax, [rbx + F_FH]
        mov [rdi], rax
        mov [rdi + 8], r15
        mov rcx, [rsp]
        mov [rdi + 16], ecx
        xor eax, eax
        mov [rdi + 20], eax
        mov [rdi + 24], rax
        mov [rdi + 32], rax
        add rdi, 40
        mov rsi, r13
        rep movsb
        call fuse_send
        js .erre
        mov eax, [r12 + FC_REP + 16]    ; how much it took
        call fuse_end
        pop rdx
        cmp rax, rdx
        cmova rax, rdx
        add r13, rax
        add r15, rax
        add rbp, rax
        sub r14, rax
        test rax, rax
        jnz .more
        jmp .done
.erre:  pop rdx
        call fuse_end
.err:   test rbp, rbp
        jz .out
.done:  mov rax, rbp
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret


; ---- Hardware files: /dev/mem, /dev/msr, /dev/port, /dev/pci, /dev/boot ----
; For trying power settings from a program (the power lab) and for `make install`. The
; place pread and pwrite give is an address: physical memory and device registers in
; /dev/mem, a register number in /dev/msr, a port in /dev/port, a byte of the boot part
; in /dev/boot, and in /dev/pci bus << 16 | slot << 11 | function << 8 | the setting (the
; first 256 bytes of each; the rest is in /dev/mem). A read or write of 1, 2, 4 or 8
; bytes at an address that size divides is one access that wide, as device registers
; want; /dev/mem copies other sizes a byte at a time. Each of them can take over the
; machine, so while the saved files are ciphered (lx_hwlock) a program needs a right to
; them (P_HW): it, or the program that started it, wrote the passphrase to /dev/unlock
; (unlock CMD does). With no ciphered files there is no passphrase, and every program may.
HW_MEM   equ 25                 ; the /proc numbers (F_A) of these files
HW_MSR   equ 26
HW_PORT  equ 27
HW_BOOT  equ 28
HW_PCI   equ 29
HW_BRICK equ 30                 ; /dev/brick: tools/swap writes a new brick here
HW_WIFI  equ 31                 ; /dev/wifi: the network's name; a write joins anew
HW_TICK  equ 32                 ; /dev/tick: the timer's longest period in ms; a write sets it
HW_NVME  equ 33                 ; /dev/nvme: the laptop's own disk, whole, for reading only
HW_VOL   equ 34                 ; /dev/volume: how loud, in percent; a write sets it
HW_UNLK  equ 35                 ; /dev/unlock: the passphrase, for the right to the above;
                                ; a read says 1 if the reader still needs it
HW_LIGHT equ 36                 ; /dev/backlight: the level and full; a write sets the level
HW_PROBE equ 37                 ; /dev/probe: what each brick's messages took; on, off
HW_TEMP  equ 38                 ; thermal_zone0/temp: the CPU's heat, read only
HW_CALLS equ 41                 ; /proc/calls: read as a /proc text (lx_pcalls), never written
HW_KIDS  equ 40                 ; /proc/N/task/N/children: read as a /proc text, never written
HW_STORE equ 42                 ; /dev/store: the store on the laptop's own disk, an ext4 file
                                ; system that Linux mounts too. Root reads and writes it
HW_STICK equ 43                 ; /dev/stick: a USB stick, whole, for reading only
HW_VMX   equ 45                 ; /dev/vmx: a write asks the vmx brick to run a guest once
HW_GSYS  equ 46                 ; 46 to 51: the graphics chip's PCI files under /sys (lx_pgsys)
HW_GPU   equ 44                 ; /dev/gpu: a write asks the gpu brick to try the chip
HW_CORES equ 39                 ; /dev/cores: 1 lets a second core run programs; a write sets it
HW_LOCK  equ 1 << HW_MEM | 1 << HW_MSR | 1 << HW_PORT | 1 << HW_BOOT | 1 << HW_PCI \
        | 1 << HW_BRICK         ; the files that need the right, and HW_NVME
LX_SWTXT equ 51                 ; what a read of /dev/brick gives: three hex numbers
HW_IO    equ 0xFFFF820000000000 ; where /dev/mem shows a GiB, uncached (PML4 slot 260)
LX_BOOTB equ 65536              ; /dev/boot: the most one call reads or writes

; lx_hwio: a read (r9d = 0) or write (r9d = 1) of hardware file rax: rdx bytes at the
; program's rsi, at the file's place, which then moves on by what was done.
lx_hwread:
        xor r9d, r9d
        jmp lx_hwio
lx_hwwrite:
        mov r9d, 1
lx_hwio:
        push rbx
        mov rbx, rax
        mov r8, [rax + F_POS]   ; the address
        mov ecx, [rax + F_A]
        mov rdi, HW_LOCK | 1 << HW_NVME
        bt rdi, rcx
        jnc .may
        call lx_hwno
        jnz .perm
.may:   cmp ecx, HW_BOOT
        je .boot
        cmp ecx, HW_NVME
        je .nvme
        cmp ecx, HW_STORE
        je .store
        cmp ecx, HW_STICK
        je .stick
        cmp ecx, HW_PORT
        je .port
        cmp ecx, HW_MSR
        je .msr
        cmp ecx, HW_PCI
        je .pci
        cmp ecx, HW_BRICK
        je .brick
        cmp ecx, HW_WIFI
        je .wifi
        cmp ecx, HW_TICK
        je .tick
        cmp ecx, HW_VOL
        je .vol
        cmp ecx, HW_LIGHT
        je .light
        cmp ecx, HW_UNLK
        je .unlk
        cmp ecx, HW_PROBE
        je .probe
        cmp ecx, HW_TEMP
        je .temp
        cmp ecx, HW_CORES
        je .cores
        cmp ecx, HW_GPU
        je .gpu
        cmp ecx, HW_VMX
        je .vmx
        cmp ecx, HW_KIDS
        je .inval
        cmp ecx, HW_CALLS
        je .inval
        cmp ecx, HW_GSYS        ; the graphics chip's /sys files are never written
        jae .inval
        test rdx, rdx           ; /dev/mem
        jz .zero
        cmp rdx, 0x100000       ; a MiB at most, all in one GiB of a real address
        ja .inval
        mov rax, r8
        shr rax, 46
        jnz .inval
        lea rcx, [r8 + rdx - 1]
        xor rcx, r8
        shr rcx, 30
        jnz .inval
        mov rax, r8
        call lx_hwmap           ; rax = where the address shows
        mov rdi, rax            ; a write: to the address, from the program
        test r9d, r9d
        jnz .one
        mov rdi, rsi            ; a read: from the address, to the program
        mov rsi, rax
.one:   cmp rdx, 8              ; 1, 2, 4 or 8 bytes at an address they divide: one
        ja .bytes               ; access that wide
        lea rcx, [rdx - 1]
        test rdx, rcx
        jnz .bytes
        test r8, rcx
        jnz .bytes
        cmp edx, 2
        jb .b1
        je .b2
        cmp edx, 4
        je .b4
        mov eax, [rsi]          ; 8 bytes go as two of 4: many chips' registers are 4
        mov [rdi], eax          ; wide, and one 8-byte read of them gave the low half
        mov eax, [rsi + 4]      ; twice on the Dell
        mov [rdi + 4], eax
        jmp .did
.b4:    mov eax, [rsi]
        mov [rdi], eax
        jmp .did
.b2:    mov ax, [rsi]
        mov [rdi], ax
        jmp .did
.b1:    mov al, [rsi]
        mov [rdi], al
        jmp .did
.bytes: mov rcx, rdx
        cld
        rep movsb
.did:   add [rbx + F_POS], rdx
        mov rax, rdx
        pop rbx
        ret
.zero:  xor eax, eax
        pop rbx
        ret
.inval: mov rax, -22            ; EINVAL
        pop rbx
        ret
.msr:   cmp rdx, 8              ; /dev/msr: 8 bytes, a register this CPU has
        jne .inval
        mov rax, r8
        shr rax, 32
        jnz .inval
        mov ecx, r8d
        test r9d, r9d
        jnz .wrmsr
        lea rax, [.eio]
        mov [lx_msrfix], rax
        rdmsr
        mov qword [lx_msrfix], 0
        mov [rsi], eax
        mov [rsi + 4], edx
        mov edx, 8
        jmp .did
.wrmsr: mov eax, [rsi]
        mov edx, [rsi + 4]
        lea r10, [.eio]
        mov [lx_msrfix], r10
        wrmsr
        mov qword [lx_msrfix], 0
        mov edx, 8
        jmp .did
.eio:   mov rax, -5             ; EIO: the CPU has no such register, or refused the value
        pop rbx
        ret
.pci:   cmp r8, 0xFFFFFF        ; /dev/pci: 1, 2 or 4 bytes at a place they divide; both
        ja .inval               ; ports in one call, so no brick comes in between
        cmp rdx, 4
        ja .inval
        lea rcx, [rdx - 1]
        test rdx, rcx
        jnz .inval
        test r8, rcx
        jnz .inval
        mov r10, rdx
        mov eax, r8d
        and eax, 0xFFFFFC
        bts eax, 31
        mov edx, 0xCF8
        out dx, eax
        mov edx, r8d
        and edx, 3
        add edx, 0xCFC
        jmp .pw
.port:  cmp r8, 0xFFFC          ; /dev/port: 1, 2 or 4 bytes
        ja .inval
        mov r10, rdx
        mov edx, r8d            ; the port
.pw:    cmp r10, 1
        je .p1
        cmp r10, 2
        je .p2
        cmp r10, 4
        jne .inval
        test r9d, r9d
        jnz .o4
        in eax, dx
        mov [rsi], eax
        jmp .pd
.o4:    mov eax, [rsi]
        out dx, eax
        jmp .pd
.p2:    test r9d, r9d
        jnz .o2
        in ax, dx
        mov [rsi], ax
        jmp .pd
.o2:    mov ax, [rsi]
        out dx, ax
        jmp .pd
.p1:    test r9d, r9d
        jnz .o1
        in al, dx
        mov [rsi], al
        jmp .pd
.o1:    mov al, [rsi]
        out dx, al
.pd:    mov rdx, r10
        jmp .did
.brick: test r9d, r9d           ; /dev/brick: a write is a brick tools/swap built,
        jz .bread               ; all of it in one call
        push rdx
        call brick_swap
        pop rdx
        test eax, eax
        jz .did
        movsx rax, eax
        pop rbx
        ret
.bread: push rsi                ; a read: this build's stamp, where the next brick
        push rdx                ; goes, and the room there, in hex
        push r8
        call lx_stkclean
        call swap_gap
        push rdx
        push rax
        lea rdi, [lx_swtxt]
        mov rax, BUILD_STAMP
        mov ecx, 16
        call lx_hex
        mov al, ' '
        stosb
        pop rax
        mov ecx, 16
        call lx_hex
        mov al, ' '
        stosb
        pop rax
        mov ecx, 16
        call lx_hex
        mov al, 10
        stosb
        pop r8
        pop rdx
        pop rdi                 ; the program's buffer
        mov ecx, LX_SWTXT
.text:  sub rcx, r8             ; what is left past the place
        jbe .zero
        cmp rdx, rcx
        cmova rdx, rcx
        lea rsi, [lx_swtxt]
        add rsi, r8
        mov rcx, rdx
        cld
        rep movsb
        jmp .did
.tick:  test r9d, r9d           ; /dev/tick: a write of a number of ms (10 to 1000) lets
        jz .tread               ; the timer's period grow that long while all is quiet
        xor eax, eax
        xor ecx, ecx
.tdig:  cmp rcx, rdx
        jae .tset
        movzx edi, byte [rsi + rcx]
        sub edi, '0'
        cmp edi, 9
        ja .tset
        imul eax, eax, 10
        add eax, edi
        inc ecx
        cmp ecx, 4
        jb .tdig
.tset:  cmp eax, 10
        jb .inval
        cmp eax, 1000
        ja .inval
        mov [tick_max], eax
        mov eax, 10             ; and the running period ends within 10 ms
        call tick_want
        jmp .did
.tread: push rsi                ; a read: the longest period, the one that runs now, and
        push rdx                ; how often the timer has woken the CPU since boot
        lea rdi, [lx_swtxt]
        mov eax, [tick_max]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [tick_step]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [tick_irqs]
        call lx_dec
        mov al, 10
        stosb
        lea rcx, [lx_swtxt]
        sub rdi, rcx
        mov ecx, edi
        pop rdx
        pop rdi
        jmp .text
.wifi:  test r9d, r9d           ; /dev/wifi: a write tells the wifi brick /etc/wifi anew,
        jz .wread               ; and it joins again. A write of "off" makes it leave
        mov byte [lx_woff], 0   ; and sleep until the next other write
        cmp rdx, 3
        jb .wjoin
        cmp word [rsi], 'of'
        jne .wjoin
        cmp byte [rsi + 2], 'f'
        jne .wjoin
        mov byte [lx_woff], 1
.wjoin: push rdx
        call lx_nets
        pop rdx
        jmp .did
.wread: push rsi                ; a read: the name of the network the card is on and a
        push rdx                ; new line, then its signal in dBm and a new line, or
        lea rdi, [lx_swtxt]     ; nothing when it is on none
        movzx ecx, byte [lx_wnetn]
        jrcxz .wnone
        lea rsi, [lx_wnet]
        cld
        rep movsb
        movzx eax, byte [lx_wsig]
        test eax, eax
        jz .v4
        mov word [rdi], 0x2D0A  ; a new line, then "-"
        add rdi, 2
        call lx_dec
        jmp .v4
.wnone: cmp byte [lx_woff], 0
        je .wnot
        mov dword [rdi], 0x66666F0A     ; switched off: an empty line, then "off"
        add rdi, 4
        jmp .v4
.wnot:  pop rdx
        pop rdi
        jmp .zero
.vol:   test r9d, r9d           ; /dev/volume: " 30", or " 30[off]" when it is muted, as a
        jz .vread               ; status bar shows it. A write takes the same
        xor eax, eax
        xor ecx, ecx
        xor edi, edi            ; digits read
.v:     cmp rcx, rdx
        jae .vend
        movzx r8d, byte [rsi + rcx]
        inc rcx
        cmp r8d, ' '
        je .v
        sub r8d, '0'
        cmp r8d, 9
        ja .vend
        inc edi
        cmp edi, 3
        ja .inval
        lea eax, [rax + rax * 4]
        lea eax, [r8 + rax * 2]
        jmp .v
.vend:  test edi, edi
        jz .inval
        cmp r8d, '[' - '0'
        sete [lx_voff]
        mov ecx, 100
        cmp eax, ecx
        cmova eax, ecx
        inc eax
        mov [lx_vol], al
        push rdx
        call lx_volsay
        pop rdx
        jmp .did
.vread: push rsi
        push rdx
        call lx_volnow
        lea rdi, [lx_swtxt]
        mov word [rdi], '  '
        cmp eax, 100
        jae .v3
        inc rdi
        cmp eax, 10
        jae .v3
        inc rdi
.v3:    call lx_dec
        cmp byte [lx_voff], 0
        je .v4
        mov eax, '[off'
        stosd
        mov al, ']'
        stosb
.v4:    mov al, 10
        stosb
        lea rcx, [lx_swtxt]
        sub rdi, rcx
        mov ecx, edi
        pop rdx
        pop rdi
        jmp .text
.perm:  mov rax, -1             ; EPERM
        jmp .r
.unlk:  test r9d, r9d
        jnz .inval
        call lx_hwno            ; /dev/unlock: does this program still need the passphrase?
        setnz al
        add al, '0'
        mov [lx_swtxt], al
        mov byte [lx_swtxt + 1], 10
        mov ecx, 2
        mov rdi, rsi
        jmp .text
.light: test r9d, r9d           ; /dev/backlight. "r120": the screen shows 120 pictures a
        jz .lgo                 ; second (30 to 240; 60 at start). The mode programs read
        test rdx, rdx           ; and WAIT_VBLANK go by it; it works with no backlight too
        jz .lgo
        cmp byte [rsi], 'r'
        jne .lgo
        xor eax, eax
        mov ecx, 1
.lr:    cmp rcx, rdx
        jae .lr2
        movzx r8d, byte [rsi + rcx]
        inc ecx
        sub r8d, '0'
        cmp r8d, 9
        ja .lr2
        lea eax, [rax + rax * 4]
        lea eax, [r8 + rax * 2]
        cmp eax, 240
        ja .inval
        jmp .lr
.lr2:   cmp eax, 30
        jb .inval
        mov [lx_hz], eax
        jmp .did
.lgo:   cmp dword [lx_lfull], 0 ; "600 1000"
        je .nodev               ; no brick drives a backlight
        test r9d, r9d
        jz .lread
        test rdx, rdx
        jz .inval
        cmp byte [rsi], 'p'     ; "p1": at the dark step the panel sleeps too; "p2": its
        jne .lnp                ; power is cut; "p0": neither (2 at start)
        cmp rdx, 2
        jb .inval
        movzx eax, byte [rsi + 1]
        sub eax, '0'
        cmp eax, 2
        ja .inval
        push rdx
        mov edx, eax
        mov esi, 2
        mov edi, LIGHT
        call send
        pop rdx
        jmp .did
.lnp:   cmp byte [rsi], 'd'     ; "d180 360": seconds until dim and until dark, 0 never
        jne .lnum
        mov ecx, 1
        xor edi, edi            ; which of the two
.ld0:   xor eax, eax
.ld1:   cmp rcx, rdx
        jae .ld2
        movzx r8d, byte [rsi + rcx]
        inc ecx
        sub r8d, '0'
        cmp r8d, 9
        ja .ld2
        cmp eax, 100000
        ja .inval
        lea eax, [rax + rax * 4]
        lea eax, [r8 + rax * 2]
        jmp .ld1
.ld2:   imul eax, eax, 1000
        mov [lx_dimms + rdi * 4], eax
        inc edi
        cmp edi, 2
        jb .ld0
        mov byte [lx_dimset], 1
        call lx_used            ; the new times count from this write, not from the last key
        jmp .did
.lnum:  xor eax, eax
        xor ecx, ecx
        xor edi, edi            ; digits read
.l:     cmp rcx, rdx
        jae .lend
        movzx r8d, byte [rsi + rcx]
        sub r8d, '0'
        cmp r8d, 9
        ja .lend
        inc ecx
        cmp ecx, 8
        ja .inval
        lea eax, [rax + rax * 4]
        lea eax, [r8 + rax * 2]
        jmp .l
.lend:  test ecx, ecx
        jz .inval
        mov ecx, 1              ; never off, never past full
        test eax, eax
        cmovz eax, ecx
        mov ecx, [lx_lfull]
        cmp eax, ecx
        cmova eax, ecx
        mov [lx_lnow], eax      ; the next read sees it; the brick's answer follows
        push rdx
        mov edx, eax
        xor esi, esi
        mov edi, LIGHT
        call send
        pop rdx
        jmp .did
.lread: push rsi
        push rdx
        lea rdi, [lx_swtxt]
        mov eax, [lx_lnow]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [lx_lfull]
        call lx_dec
        jmp .v4
.nodev: mov rax, -19            ; ENODEV
        jmp .r
.temp:  test r9d, r9d           ; thermal_zone0/temp: the CPU's heat in thousandths of a
        jnz .inval              ; degree, as Linux's x86_pkg_temp gives it: the most it
        push rsi                ; may reach (MSR 0x1A2, bits 16-23) less how far below
        push rdx                ; that the whole chip is (MSR 0x1B1, bits 16-22)
        lea rax, [.tno]
        mov [lx_msrfix], rax
        mov ecx, 0x1A2
        rdmsr
        shr eax, 16
        movzx r11d, al
        test al, al             ; no such most: a CPU made in software (QEMU's) reads 0
        jz .tno
        mov ecx, 0x1B1
        rdmsr
        mov qword [lx_msrfix], 0
        shr eax, 16
        and eax, 0x7F
        sub r11d, eax
        imul eax, r11d, 1000
        lea rdi, [lx_swtxt]
        call lx_dec
        jmp .v4
.tno:   mov qword [lx_msrfix], 0
        pop rdx                 ; a CPU without them (QEMU's): no such device
        pop rsi
        jmp .nodev
.gpu:   test r9d, r9d           ; /dev/gpu: a write asks the gpu brick to try the chip,
        jz .inval               ; which says in the log how it went
        test rdx, rdx
        jz .inval
        mov r8d, 3              ; "s135": ask the chip for that speed, in steps of
        cmp byte [rsi], 's'     ; 16.67 MHz, from the next batch on ("s0": ask no more)
        je .gnum
        mov r8d, 4              ; "p25": look that many times for a batch's end right
        cmp byte [rsi], 'p'     ; after its start; "c": say the counts in the log
        je .gnum
        mov r8d, 5
        cmp byte [rsi], 'c'
        jne .gtry
.gnum:  push rdx
        xor eax, eax
        mov ecx, 1
.gsd:   cmp rcx, rdx
        jae .gss
        movzx edi, byte [rsi + rcx]
        sub edi, '0'
        cmp edi, 9
        ja .gss
        imul eax, eax, 10
        add eax, edi
        inc rcx
        cmp eax, 0x1FF
        jbe .gsd
        mov eax, 0x1FF
.gss:   mov edx, eax
        mov edi, GPU
        mov esi, r8d
        call send
        pop rdx
        jmp .did
.gtry:  push rdx
        mov edi, GPU
        mov esi, 1
        call send
        pop rdx
        jmp .did
.vmx:   test r9d, r9d           ; /dev/vmx: a write asks the vmx brick to run a guest
        jz .inval               ; once, which says in the log how it went
        test rdx, rdx
        jz .inval
        push rdx
        mov edi, GUEST
        mov esi, 1
        call send
        pop rdx
        jmp .did
.cores: test r9d, r9d           ; /dev/cores: a write of 1 lets a second core run the
        jz .cread               ; threads the tick cuts, 0 brings the one there home
        test rdx, rdx           ; and keeps all on this core. A read: that 0 or 1, the
        jz .inval               ; second core (0 not started, 1 there, 3 broken), and
        cmp byte [rsi], 'e'     ; "e192": the CPU's energy setting on every core, by hand
        je .cepp                ; (0 speed first, 255 saving first); "ea": by the charger
        movzx eax, byte [rsi]   ; how many times a thread went to it
        sub eax, '0'
        cmp eax, 2              ; (2: as 1, and each thread on the sort of core that suits it)
        ja .inval
        mov [lx_cores], al
        test eax, eax
        jnz .cask
        call lx_wkhome
        jmp .did
.cask:  push rcx
        push rdx
        call lx_wklive
        pop rdx
        pop rcx                 ; no core came (quiet lends none while the cores
        test eax, eax           ; start): the next thread the tick cuts asks anew
        jnz .did
        cmp byte [wk_done], 0
        je .did
        mov byte [wk_done], 0
        mov byte [wk_ex], 0
        mov byte [wk_try], 0
        jmp .did
.cepp:  cmp rdx, 2
        jb .inval
        cmp byte [rsi + 1], 'a' ; "ea": it follows the charger again
        jne .cen
        mov byte [lx_eppman], 0
        jmp .did
.cen:   xor eax, eax
        mov r10d, 1
.ce1:   cmp r10, rdx
        jae .ce2
        movzx r8d, byte [rsi + r10]
        sub r8d, '0'
        cmp r8d, 9
        ja .ce2
        inc r10d
        lea eax, [rax + rax * 4]
        lea eax, [r8 + rax * 2]
        cmp eax, 255
        ja .inval
        jmp .ce1
.ce2:   cmp r10d, 1
        je .inval               ; no digit
        mov byte [lx_eppman], 1 ; a number stays until "ea" or the next start
        inc eax
        mov [lx_epp], eax       ; the other cores see it when they next take a thread
        dec eax
        push rcx
        push rdx
        call lx_eppset
        pop rdx
        pop rcx
        jmp .did
.cread: push rsi
        push rdx
        lea rdi, [lx_swtxt]
        movzx eax, byte [lx_cores]
        call lx_dec
        mov al, ' '
        stosb
        call lx_wklive
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [wk_runs]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [wk_runo]      ; and how many of those went to a core of the other sort
        call lx_dec
        jmp .v4
.probe: test r9d, r9d           ; /dev/probe: "on" zeroes the counts and starts the timing,
        jz .pread               ; "off" stops it, and the counts stay to be read
        cmp rdx, 2
        jb .inval
        cmp word [rsi], 'on'
        je .pon
        cmp rdx, 3
        jb .inval
        cmp word [rsi], 'of'
        jne .inval
        cmp byte [rsi + 2], 'f'
        jne .inval
        mov byte [pr_on], 0
        jmp .did
.pon:   mov byte [pr_on], 0
        push rdx
        lea rdi, [pr_brick]
        mov ecx, 3 * 32 + 2 * 40
        xor eax, eax
        cld
        rep stosq
        pop rdx
        mov byte [pr_on], 1
        jmp .did
.pread: push rsi
        push rdx
        lea rdi, [lx_ptxt]
        call lx_probetxt
        lea rcx, [lx_ptxt]
        sub rdi, rcx
        mov rcx, rdi
        pop rdx
        pop rdi
        sub rcx, r8             ; what is left past the place
        jbe .zero
        cmp rdx, rcx
        cmova rdx, rcx
        lea rsi, [lx_ptxt]
        add rsi, r8
        mov rcx, rdx
        cld
        rep movsb
        jmp .did
.nvme:  mov rax, -30            ; EROFS: this disk is only read
        test r9d, r9d
        jnz .r
        call lx_nvio
        jmp .took
.store: call lx_stio
        jmp .took
.stick: mov rax, -30            ; EROFS: a stick is only read this way
        test r9d, r9d
        jnz .r
        call lx_skio
        jmp .took
.boot:  call lx_bootio          ; rax = the bytes, or an error
.took:  test rax, rax
        js .r
        add [rbx + F_POS], rax
.r:     pop rbx
        ret

; lx_hwno: ZF = 0 if the hardware files are locked for the running program. Keeps every
; register but rax.
lx_hwno:
        mov al, [lx_hwlock]
        test al, al
        jz .r
        mov rax, [lx_cur]
        cmp dword [rax + P_HW], 1
.r:     ret

; lx_unlock: a write to /dev/unlock: rdx bytes at rsi, the passphrase of the ciphered
; files. If it is right, the program gets the right to the hardware files, and what it
; starts from then on has it too. A guess keeps the CPU busy, so only /bin/unlock may.
lx_unlock:
        call lx_hwno
        jz .yes                 ; nothing is locked for it
        mov rcx, [lx_cur]
        push rsi
        lea rsi, [rcx + P_EXE]
        lea rdi, [lx_ungate]
        mov ecx, LX_UNGATE
        cld
        repe cmpsb
        pop rsi
        jne lx_vask.acc
        cmp byte [lx_dcr], 0    ; they stayed locked at boot: nothing to check it by
        je lx_vask.eio
        cmp byte [lx_vwait], 0  ; the greeter has yet to open them
        jne lx_vask.eio
        call lx_vask
        test rax, rax
        js .r
        mov rcx, [lx_cur]
        mov dword [rcx + P_HW], 1
.r:     ret
.yes:   mov rax, rdx
        ret
lx_ungate: db "/bin/unlock", 0
LX_UNGATE equ $ - lx_ungate

; lx_hwmap: rax = a physical address. rax = where it shows, uncached, at HW_IO, which
; shows that address's GiB until the next call. Changes rcx.
lx_hwmap:
        mov rcx, rax
        and rcx, -0x40000000
        or rcx, 0x9B            ; present, writable, uncached, 1 GiB
        cmp [lx_hwpdpt], rcx
        je .on
        mov [lx_hwpdpt], rcx
        cmp qword [pml4 + 260 * 8], 0
        jne .inv
        push rax
        lea rax, [lx_hwpdpt]
        call phys
        or rax, 3
        mov [pml4 + 260 * 8], rax
        pop rax
.inv:   mov rcx, HW_IO
        invlpg [rcx]
.on:    and eax, 0x3FFFFFFF
        mov rcx, HW_IO
        add rax, rcx
        ret

; lx_bootio: /dev/boot, the first part (partition) of the disk the files are on, when
; that disk has a DOS partition table and the part is EFI or FAT32: on a stick, Brix OS
; and \files. Else, with the files' place on the laptop's own disk, the next image's
; room there. Whole sectors only, LX_BOOTB bytes at most. r9d = 0 to read, 1 to write;
; rsi = the program's buffer, rdx = bytes, r8 = the place in the part. The call waits
; for the disk, and for a save that has it: rax = the bytes.
lx_bootio:
        test rdx, rdx
        jz lx_zero
        mov rax, rdx
        or rax, r8
        test eax, 511
        jnz lx_einval
        cmp rdx, LX_BOOTB
        ja lx_einval
        cmp dword [lx_ddrive], 0
        je .eio
.again: cmp qword [lx_dnext], 0
        je .eio                 ; the disk went
        cmp byte [lx_fbusy], 0
        jne .busy
        cmp byte [lx_vbusy], 0
        jne .busy
        cmp qword [lx_dwhen], 0
        jne .busy
        push r12
        push r13
        push r14
        push r15
        mov r12, rsi
        mov r13, rdx
        mov r14, r8
        mov r15d, r9d
        call lx_fbset           ; no save starts meanwhile
        cmp qword [lx_bp1n], 0
        jne .have
        xor eax, eax            ; first the partition table, in sector 0
        xor edx, edx
        mov r8d, 512
        call lx_bask
        jnz .fail
        cmp word [lx_bbk + 510], 0xAA55
        jne .none
        mov al, [lx_bbk + 446 + 4]      ; the first part's type
        cmp al, 0xEF
        je .fat
        cmp al, 0x0C
        je .fat
        cmp al, 0x0B
        jne .none
.fat:   mov eax, [lx_bbk + 446 + 8]
        mov [lx_bp1], rax
        mov eax, [lx_bbk + 446 + 12]
        mov [lx_bp1n], rax
        test eax, eax
        jz .none
.have:  mov rax, r14
        shr rax, 9              ; the first sector in the part
        mov rcx, r13
        shr rcx, 9
        add rcx, rax
        cmp rcx, [lx_bp1n]
        ja .past
        add rax, [lx_bp1]
        mov rdx, rax            ; the sector on the disk
        test r15d, r15d
        jz .ask
        mov rsi, r12            ; a write: the program's bytes first
        lea rdi, [lx_bbk]
        mov rcx, r13
        cld
        rep movsb
.ask:   mov eax, r15d
        mov r8, r13
        call lx_bask
        jnz .fail
        test r15d, r15d
        jnz .done
        lea rsi, [lx_bbk]
        mov rdi, r12
        mov rcx, r13
        cld
        rep movsb
.done:  mov rax, r13
.out:   mov byte [lx_fbusy], 0
        pop r15
        pop r14
        pop r13
        pop r12
        ret
.fail:  mov rax, -5             ; EIO
        jmp .out
.none:  cmp dword [lx_ddrive], DK_NVSAVE
        jne .nodev
        mov eax, NX_AT + NX_LEN ; the files' place in another system's disk: /dev/boot is
        cmp [lx_dsize], rax     ; the next image's room in it (tools/nextput)
        jb .nodev
        mov qword [lx_bp1], NX_AT
        mov qword [lx_bp1n], NX_LEN
        jmp .have
.nodev: mov rax, -19            ; ENODEV: no such part
        jmp .out
.past:  mov rax, -22            ; EINVAL: past its end
        jmp .out
.eio:   mov rax, -5
        ret
.busy:  call lx_bnap
        jmp .again

; lx_bnap: a save has the disk: wait 5 ms, with the call's rsi, rdx, r8 and r9 kept.
; /dev/boot and /dev/nvme said EAGAIN here, and a dd just after a command that saved
; something ended with a read error.
lx_bnap:
        push rsi
        push rdx
        push r8
        push r9
        mov rax, [lx_now]
        add rax, 5
        call lx_nap
        pop r9
        pop r8
        pop rdx
        pop rsi
        ret

; lx_nvio: /dev/nvme, the laptop's own disk through the nvme brick, for reading only.
; Any place and length, as on a Linux disk: fuse2fs reads a partition's table of block
; groups in one call of several hundred KiB. rsi = the program's buffer, rdx = bytes,
; r8 = the place on the disk: rax = the bytes. A read past the disk's end is EIO.
lx_nvio:
        mov rcx, 1 << 40        ; the disk's sectors are not known here: the disk says EIO
        mov r9d, DK_NVME << 8   ; read
        jmp lx_dkio

; lx_stio: /dev/store, the store on the laptop's own disk through the nvme brick, which
; lets no sector outside the store's own file be written. Any place and length, as on a
; Linux disk: part of a sector is read, changed and written. rsi = the
; program's buffer, rdx = bytes, r8 = the place in the store, r9d = 1 to write. The call
; waits for the disk, and for a save of the files that runs: rax = the bytes.
lx_stio:
        mov rax, [lx_cur]
        cmp dword [rax + P_UID], 0
        jne lx_eperm
        mov rcx, [lx_stsize]
        or r9d, DK_STORE << 8
        jmp lx_dkio
; lx_skio: /dev/stick, a USB stick through the usb brick, whole and for reading only: a
; FAT stick is read with it. Any place and length, any user.
lx_skio:
        mov ecx, [lx_sksize]
        mov r9d, DK_STICK << 8
; lx_dkio: rcx = the disk's sectors, r9d = 1 to write, with the disk's number from bit 8.
lx_dkio:
        test rcx, rcx
        jz lx_enodev
        shl rcx, 9              ; the store's bytes
        sub rcx, r8
        jbe lx_zero             ; at its end, or past it
        cmp rdx, rcx
        cmova rdx, rcx
        test rdx, rdx
        jz lx_zero
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov r12, rsi
        mov r13, rdx
        mov r14, r8
        mov r15d, r9d
        xor ebx, ebx            ; the bytes done
.next:  cmp byte [lx_fbusy], 0
        je .go
        mov rax, [lx_now]       ; a save has the disk: look again in 5 ms
        add rax, 5
        call lx_nap
        jmp .next
.go:    call lx_fbset           ; no save starts meanwhile
        mov eax, r14d
        and eax, 511
        mov [lx_stoff], eax     ; where in its first sector this step starts
        mov ebp, LX_BOOTB
        sub ebp, eax
        cmp r13, rbp
        cmovb rbp, r13          ; this step's bytes
        lea ecx, [rax + rbp + 511]
        and ecx, -512
        mov [lx_stspan], ecx    ; and the whole sectors they lie in
        test r15b, 1
        jz .rd
        or eax, ebp
        test eax, 511
        jz .fill
        xor esi, esi            ; a write of part of a sector: read the sectors first
        call .disk
        jnz .fail
.fill:  mov rsi, r12
        lea rdi, [lx_bbk]
        mov eax, [lx_stoff]
        add rdi, rax
        mov rcx, rbp
        cld
        rep movsb
        mov esi, 1
        call .disk
        jnz .fail
        jmp .did
.rd:    xor esi, esi
        call .disk
        jnz .fail
        lea rsi, [lx_bbk]
        mov eax, [lx_stoff]
        add rsi, rax
        mov rdi, r12
        mov rcx, rbp
        cld
        rep movsb
.did:   mov byte [lx_fbusy], 0
        add r12, rbp
        add r14, rbp
        add rbx, rbp
        sub r13, rbp
        jnz .next
        mov rax, rbx
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret
.fail:  mov byte [lx_fbusy], 0
        mov rax, -5             ; EIO
        jmp .out
; esi = 1 to write: this step's sectors between lx_bbk and the disk. ZF if it went well.
.disk:  push rsi
        lea rax, [lx_bbk]
        call phys
        mov rcx, rax            ; b = the memory, the disk's until DONE
        pop rsi
        mov rdx, r14
        shr rdx, 9              ; a = the first sector
        mov r8d, [lx_stspan]
        mov byte [lx_bgot], 0
        mov eax, r15d
        shr eax, 8
        lea esi, [rsi + rax * 2] ; n = the disk, and read or write
        mov byte [lx_stwait], 1
        mov edi, DISK
        call send
        test eax, eax
        jz .ds
        mov byte [lx_stwait], 0 ; ZF is off: it was not sent
        ret
.ds:    mov byte [lx_bout], 1
.dw:    cmp byte [lx_bgot], 0
        jne .dg
        call lx_sleep
        jmp .dw
.dg:    mov byte [lx_stwait], 0
        cmp dword [lx_bst], 0
.dr:    ret

; lx_bask: ask the files' disk itself, past the crypt brick, and wait: eax = 0 to read,
; 1 to write; rdx = the sector on the disk, r8 = bytes, lx_bbk the memory. ZF = 1 if
; it went well.
lx_bask:
        push rax
        lea rax, [lx_bbk]
        call phys
        mov rcx, rax            ; b = the memory, the disk's until DONE
        pop rax
        mov byte [lx_bgot], 0
        mov byte [lx_braw], 1
        lea r9, [lx_bdone]
        mov [lx_dwhen], r9
        mov esi, [lx_ddrive]
        add esi, esi
        or esi, eax             ; n = the disk * 2, plus 1 to write
        mov edi, DISK
        call send
        test eax, eax
        jnz .no
        mov byte [lx_bout], 1
.w:     cmp byte [lx_bgot], 0
        jne .got
        call lx_sleep
        jmp .w
.got:   cmp dword [lx_bst], 0
        ret
.no:    mov byte [lx_braw], 0   ; the queue was full
        mov qword [lx_dwhen], 0
        or eax, 1               ; ZF = 0
        ret
; lx_bdone: the disk did /dev/boot's sectors (eax = 0 if it went well).
; lx_fbset: a program's disk call holds the disk (lx_fbusy), and lx_fbown says whose it
; is. If that program ends before it lets go (killed in the wait, or its buffer has no
; memory), lx_end lets go for it: at once, or when the disk's answer has come
; (lx_fbgone). Before, lx_fbusy stayed 1: no save until a restart, and sync never ended.
lx_fbset:
        push rax
        mov byte [lx_fbusy], 1
        mov rax, [lx_cur]
        mov [lx_fbown], rax
        pop rax
        ret

lx_bdone:
        mov byte [lx_bout], 0
        cmp byte [lx_fbgone], 0
        je .live
        mov byte [lx_fbgone], 0
        mov byte [lx_fbusy], 0
        mov byte [lx_stwait], 0 ; nobody is left to clear it: the next save's DONE
.live:  mov byte [lx_braw], 0   ; must not come here
        mov [lx_bst], eax
        mov byte [lx_bgot], 1
        jmp lx_wake

; /proc/meminfo, stat, loadavg and uptime: written afresh at each read, then read
; like a file. What the cpu and mem segments of the desktop's bar read.
lx_procread:
        cmp dword [rax + F_A], HW_KIDS
        je .txt
        cmp dword [rax + F_A], HW_CALLS
        je .txt
        cmp dword [rax + F_A], HW_GSYS
        jae .txt
        cmp dword [rax + F_A], HW_MEM
        jae lx_hwread
.txt:
        cmp dword [rax + F_A], NL_PROC
        je lx_nlread
        push rbx
        push r12
        push r13
        mov rbx, rax
        mov r12, rsi
        mov r13, rdx
        mov eax, [rbx + F_A]
        sub eax, 16             ; 16 to 21: the battery's
        cmp eax, 5
        ja .now
        cmp qword [rbx + F_POS], 0
        jne .now
        call lx_batnew
.now:   lea rdi, [lx_ptxt]
        mov eax, [rbx + F_A]
        cmp eax, HW_KIDS       ; its number is past the hardware files': the table's 25th
        jne .tab
        mov eax, 25
.tab:   cmp eax, HW_CALLS
        jne .tb2
        mov eax, 26
.tb2:   cmp eax, HW_GSYS
        jb .tb3
        mov eax, 27
.tb3:   lea rcx, [lx_proctab]
        call [rcx + rax * 8]    ; rdi = the end of the text
        lea rsi, [lx_ptxt]
        sub rdi, rsi            ; its length
        mov rax, [rbx + F_POS]
        sub rdi, rax            ; what is left to read
        jg .some
        xor eax, eax
        jmp .out
.some:  add rsi, rax
        cmp r13, rdi
        cmova r13, rdi
        add [rbx + F_POS], r13
        mov rdi, r12
        mov rcx, r13
        mov rax, r13
        rep movsb
.out:   pop r13
        pop r12
        pop rbx
        ret
lx_proctab: dq lx_pmem, lx_pstat, lx_pload, lx_pup, lx_pps, lx_ppcomm, lx_ppstat, lx_ppcmd
        dq lx_ppstatus, lx_pmodes, lx_pbricks, lx_plog, lx_ppci, lx_presolv, lx_parp
        dq lx_pnl, lx_pbcap, lx_pbstat, lx_pbnow, lx_pbcur, lx_pbvolt, lx_pbac
        dq linux.ret            ; 22, /dev/vault: nothing to read (lx_vwrite)
        dq lx_ppower, lx_pints, lx_ppkids, lx_pcalls, lx_pgsys
; lx_pgsys: the graphics chip as a PCI card under /sys/dev/char/226:128/device: Mesa
; reads there which chip it is. The numbers come from the chip's facts (/lib/gpu/q2);
; without them every file is empty, and Mesa draws with the CPU.
lx_pgsys:
        mov eax, [rbx + F_A]
        sub eax, HW_GSYS
        push rax
        push rdi
        lea rdi, [lx_gqp2]
        call lx_findr
        pop rdi
        pop r9
        test rax, rax
        jz .r
        mov ecx, [rax + 20]
        mov r8d, [rax + rcx + 8] ; the device in its low 16 bits, the revision above
        test r9d, r9d
        jnz .num
        lea rsi, [lx_gsysu]
        jmp lx_cat
.num:   mov ax, "0x"
        stosw
        mov eax, 0x8086
        cmp r9d, 1
        je .h4
        movzx eax, r8w
        cmp r9d, 2
        je .h4
        xor eax, eax
        cmp r9d, 3
        jne .h4
        mov eax, r8d
        shr eax, 16
        movzx eax, al
        mov ecx, 2
        jmp .h
.h4:    mov ecx, 4
.h:     call lx_hex
        mov al, 10
        stosb
.r:     ret
lx_gsysu: db "PCI_SLOT_NAME=0000:00:02.0", 10, 0
lx_gsysl: db "/sys/dev/char/226:128/device/subsystem", 0
lx_gsysl0: db "/sys/dev/char/226:0/device/subsystem", 0
lx_gsyst: db "../../../bus/pci", 0
lx_pipen: db "pipe:[1]", 0
; lx_pcalls: /proc/calls: a line per thread: its pid, its program's pid, R, S or Z, the
; number of the system call it made last (the one it sleeps in, when S), that call's
; first argument, the ms until its sleep ends by itself (0: it has no end), and its
; name. It shows which call a stuck program waits in. As many lines as the text has
; room for. Its cost: two stores per system call. While a VM is there its state comes
; first (lx_pkvm).
lx_pcalls:
        call lx_pkvm            ; on loan
        push rbx
        lea rbx, [lx_procs]
.p:     mov eax, [rbx + P_STATE]
        test eax, eax
        jz .n
        lea rax, [lx_ptxt + 8192 - 80]
        cmp rdi, rax
        jae .x
        mov eax, [rbx + P_PID]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [rbx + P_TGID]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [rbx + P_STATE]
        lea rcx, [lx_pst]
        mov al, [rcx + rax]
        stosb
        mov al, ' '
        stosb
        mov eax, [rbx + P_SYS]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [rbx + P_SYSA]
        call lx_dec
        mov al, ' '
        stosb
        mov rax, [rbx + P_WAKE]
        test rax, rax
        jz .w
        sub rax, [lx_now]
        mov ecx, 1
        cmp rax, rcx
        cmovl rax, rcx
.w:     call lx_dec
        mov al, ' '
        stosb
        lea rsi, [rbx + P_NAME]
        call lx_cat
        mov al, 10
        stosb
.n:     add rbx, P_SIZE
        mov rax, [lx_pend]
        cmp rbx, rax
        jb .p
.x:     pop rbx
        ret

; lx_pints: /proc/interrupts: a line per interrupt line that has fired since boot: its
; number, how often, and the bricks that may open it. Line 16 is a card's own message.
lx_pints:
        push rbx
        push r12
        xor ebx, ebx
.l:     lea rax, [irq_cnt]
        mov r12d, [rax + rbx * 4]
        test r12d, r12d
        jz .n
        mov eax, ebx
        call lx_dec
        mov ax, ': '
        stosw
        mov eax, r12d
        call lx_dec
        lea rsi, [brick_names]
        xor edx, edx
.b:     mov eax, edx
        shl eax, 5
        lea rcx, [manifests]
        mov eax, [rcx + rax + 16]
        movzx ecx, byte [rsi]
        inc rsi
        bt eax, ebx
        jnc .skip
        mov al, ' '
        stosb
        rep movsb
        jmp .nx
.skip:  add rsi, rcx
.nx:    inc edx
        cmp edx, NBRICKS
        jb .b
        mov al, 10
        stosb
.n:     inc ebx
        cmp ebx, 17
        jb .l
        pop r12
        pop rbx
        ret

; lx_ppower: /proc/power: the CPU's own counters, a name and a number in hex a line, for
; `watts`. pkg, cores and gpu count energy: a joule is 2^(bits 8-12 of unit) steps.
; pc2 to pc10 count, in the ticks of tsc, how long the whole chip slept that deep; cc6
; and cc7 the same for this core. ms is the time since boot. A counter this CPU does not
; have is left out: reading it faults, and lx_caught goes on at .no.
lx_ppower:
        push rbx
        lea rbx, [lx_pwtab]
.n:     mov ecx, [rbx + 8]
        lea rax, [.no]
        mov [lx_msrfix], rax
        rdmsr
        mov qword [lx_msrfix], 0
        shl rdx, 32
        or rdx, rax
        mov rsi, rbx
        call .line
.no:    add rbx, 12
        cmp dword [rbx + 8], 0
        jne .n
        lea rsi, [.ms]
        mov rdx, [lx_now]
        call .line
        pop rbx
        ret
.line:  lodsb                   ; the name at rsi, then rdx in hex
        test al, al
        jz .v
        stosb
        jmp .line
.v:     mov eax, ' 0x'
        stosd
        dec rdi
        mov ecx, 16
.h:     rol rdx, 4
        mov eax, edx
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .d
        add al, 39
.d:     stosb
        dec ecx
        jnz .h
        mov al, 10
        stosb
        ret
.ms:    db "ms", 0
%macro PWR 2                    ; a counter's name (7 letters at most) and its number
%%n:    db %1, 0
        times 8 - ($ - %%n) db 0
        dd %2
%endmacro
lx_pwtab:
        PWR "unit", 0x606
        PWR "pkg", 0x611
        PWR "cores", 0x639
        PWR "gpu", 0x641
        PWR "tsc", 0x10
        PWR "pc2", 0x60D
        PWR "pc3", 0x3F8
        PWR "pc6", 0x3F9
        PWR "pc7", 0x3FA
        PWR "pc8", 0x630
        PWR "pc9", 0x631
        PWR "pc10", 0x632
        PWR "cc6", 0x3FD
        PWR "cc7", 0x3FE
        dq 0
        dd 0

lx_parp:                        ; /proc/net/arp: the gateway, and the hosts on our
        lea rsi, [arp_head]     ; network whose MAC an ARP answer gave
        call lx_cat
        mov rsi, [lx_tcp]
        test rsi, rsi
        jz linux.ret
        mov eax, [rsi + TI_GW]
        test eax, eax
        jz .t
        add rsi, TI_GWMAC
        cmp dword [rsi], -1
        je .t                   ; no answer yet
        call .line
.t:     push rbx
        mov rbx, [lx_tcp]
        add rbx, TI_NBS
.n:     cmp word [rbx + 10], 0
        je .nx
        mov eax, [rbx]
        lea rsi, [rbx + 4]
        call .line
.nx:    add rbx, 16
        mov rax, [lx_tcp]
        add rax, TI_NBS + LK_NB * 16
        cmp rbx, rax
        jb .n
        pop rbx
        ret
.line:  push rsi                ; eax = the address, rsi = its MAC
        push rdi
        call lx_ip
        pop rcx
        add rcx, 17
.pad:   mov byte [rdi], ' '
        inc rdi
        cmp rdi, rcx
        jb .pad
        lea rsi, [arp_mid]
        call lx_cat
        pop rsi
        mov r8d, 6
.m:     movzx eax, byte [rsi]
        inc rsi
        mov ecx, 2
        call lx_hex
        mov al, ':'
        stosb
        dec r8d
        jnz .m
        dec rdi                 ; no : after the last
        lea rsi, [arp_tail]
        jmp lx_cat

arp_head: db "IP address       HW type     Flags       HW address            Mask     Device", 10, 0
arp_mid:  db "0x1         0x2         ", 0
arp_tail: db "     *        eth0", 10, 0

; lx_nlread: a read of a netlink socket, rax = the file, rsi = buf, rdx = n, r8 = where
; the sender's address goes (or 0), r9 = its length, r10 = the flags. The whole answer
; is one datagram, so a read takes it all unless MSG_PEEK (2) says to leave it, and
; with MSG_TRUNC (0x20) rax is its whole size. With no answer left it waits, as Linux:
; a 0 made glibc's getaddrinfo end the program. edx = MSG_TRUNC when some did not fit.
lx_nlread:
        push rbx
        push r12
        push r13
        push r14
        push r15
        push r10
        mov rbx, rax
        mov r12, rsi
        mov r13, rdx
        mov r14, r8
        mov r15, r9
.look:  cmp word [rbx + F_B], 0
        jne .got
        mov rax, -11            ; EAGAIN
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        call lx_sleep
        call lx_sigready
        jz .look
        mov rax, -4             ; EINTR
        jmp .out
.got:   test r14, r14
        jz .text
        mov rax, -14
        UPTR r14, .out
        test r15, r15
        jz .out
        UPTR r15, .out
        push 0                  ; sockaddr_nl: AF_NETLINK, from the kernel's port, 0
        push 16
        mov rsi, rsp
        mov rdi, r14
        mov ecx, 12
        cmp [r15], ecx
        cmovb ecx, [r15]
        rep movsb
        mov dword [r15], 12
        add rsp, 16
.text:  lea rdi, [lx_ptxt]
        call lx_pnl
        lea rsi, [lx_ptxt]
        sub rdi, rsi            ; the answer's size
        xor edx, edx
        mov rcx, r13
        cmp rcx, rdi
        jae .fits
        mov edx, 0x20
        jmp .copy
.fits:  mov rcx, rdi
.copy:  mov rax, rcx
        test byte [rsp], 0x20
        cmovnz rax, rdi
        test byte [rsp], 2
        jnz .keep
        mov word [rbx + F_B], 0
.keep:  mov rdi, r12
        rep movsb
.out:   pop r10
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_pnl: a netlink socket's answer. For RTM_GETLINK the links: lo, and eth0 when there
; is a network card. For RTM_GETADDR their IPv4 addresses: lo's, and eth0's once DHCP
; gave one. For RTM_GETROUTE the way out, by the gateway; GLib takes a machine with none
; for one with no network. NLMSG_DONE ends each answer. Go's net.Interfaces and glibc's
; getifaddrs ask so, and Syncthing's UPnP needs that list. F_B: the request's type, 0
; once its answer is read, and its number from bit 32 on; rbx = the file.
lx_pnl:
        cmp dword [rbx + F_B], NL_NEWS
        je .news
        movzx eax, word [rbx + F_B]
        cmp eax, 18             ; RTM_GETLINK
        je .link
        cmp eax, 26             ; RTM_GETROUTE
        je .route
        cmp eax, 22             ; RTM_GETADDR
        jne .done
        lea rsi, [nl_loaddr]
        mov ecx, NL_LOADDR
        mov edx, 20             ; RTM_NEWADDR
        call .msg
        mov eax, [lx_ti + TI_ME]
        test eax, eax
        jz .done                ; no address yet
        lea rsi, [nl_ethaddr]
        mov ecx, NL_ETHADDR
        mov edx, 20
        call .msg
        mov eax, [lx_ti + TI_ME]
        mov edx, [lx_ti + TI_MASK]
        mov [rdi - NL_ETHADDR + 12], eax        ; IFA_ADDRESS
        mov [rdi - NL_ETHADDR + 20], eax        ; IFA_LOCAL
        popcnt ecx, edx
        mov [rdi - NL_ETHADDR + 1], cl          ; the prefix length
        not edx
        or eax, edx
        mov [rdi - NL_ETHADDR + 28], eax        ; IFA_BROADCAST
        jmp .done
.route: cmp dword [lx_ti + TI_ME], 0
        je .done
        lea rsi, [nl_route]
        mov ecx, NL_ROUTE
        mov edx, 24             ; RTM_NEWROUTE
        call .msg
        mov eax, [lx_ti + TI_GW]
        mov [rdi - NL_ROUTE + 16], eax          ; RTA_GATEWAY
        jmp .done
.link:  lea rsi, [nl_lolink]
        mov ecx, NL_LOLINK
        mov edx, 16             ; RTM_NEWLINK
        call .msg
        cmp dword [lx_ti + TI_ON], 0
        je .done
        lea rsi, [nl_ethlink]
        mov ecx, NL_ETHLINK
        mov edx, 16
        call .msg
        mov eax, [lx_ti + TI_MAC]
        mov [rdi - NL_ETHLINK + 40], eax        ; IFLA_ADDRESS
        mov ax, [lx_ti + TI_MAC + 4]
        mov [rdi - NL_ETHLINK + 44], ax
.done:  mov eax, 20             ; NLMSG_DONE, with an error of 0
        mov edx, 3
        call .hdr
        mov dword [rdi], 0
        add rdi, 4
        ret
.news:  lea rsi, [nl_route]     ; news: the way out came, or went with our address
        mov ecx, NL_ROUTE
        mov edx, 24             ; RTM_NEWROUTE
        cmp dword [lx_ti + TI_ME], 0
        jne .nw
        inc edx                 ; RTM_DELROUTE
.nw:    call .msg
        mov eax, [lx_ti + TI_GW]
        mov [rdi - NL_ROUTE + 16], eax
        ret                     ; alone: GLib takes an NLMSG_DONE as the end of a dump
                                ; it asked for, and crashes on one it did not
.msg:   lea eax, [rcx + 16]     ; rsi = a message's body, ecx = its length, edx = its
        call .hdr               ; type: the message at rdi
        rep movsb
        ret
.hdr:   mov [rdi], eax          ; eax = the length, edx = the type: an nlmsghdr at rdi
        mov [rdi + 4], dx
        mov word [rdi + 6], 2   ; NLM_F_MULTI
        mov eax, [rbx + F_B + 4]
        mov [rdi + 8], eax      ; the request's number
        mov rax, rbx
        call nl_pid
        mov [rdi + 12], eax
        add rdi, 16
        ret

; nl_news: our address changed. Each netlink socket bound for news of routes
; (RTMGRP_IPV4_ROUTE) gets the route as news, as Linux sends it, unless an answer still
; waits there. GLib's network monitor then asks again and says the network changed;
; without it a GLib program started before the network came up (gaze) kept "only
; loopback" and "no network" for good. Changes rax rcx rdx.
NL_NEWS equ 0x10000 + 24        ; F_B for news: no request can have it (types are words)
nl_news:
        lea rax, [lx_ofiles]
        mov ecx, LX_FILES
        xor edx, edx
.f:     cmp dword [rax + F_TYPE], FT_PROC
        jne .n
        cmp dword [rax + F_A], NL_PROC
        jne .n
        test byte [rax + F_NLG], 0x40
        jz .n
        cmp word [rax + F_B], 0
        jne .n
        mov qword [rax + F_B], NL_NEWS          ; number 0
        inc edx
.n:     add rax, F_SIZE
        dec ecx
        jnz .f
        test edx, edx
        jnz lx_wake
        ret

; nl_pid: rax = a netlink socket. eax = its port id: its place among the open files,
; plus 1. getsockname and each answer give the same one, as Go and glibc check.
nl_pid: sub rax, lx_ofiles
        shr eax, 7
        inc eax
        ret

; lx_procwrite: a write to a /proc file. Only a netlink socket takes one: a request,
; whose type and number lx_pnl answers.
lx_procwrite:
        cmp dword [rax + F_A], HW_UNLK
        je lx_unlock
        cmp dword [rax + F_A], HW_MEM
        jae lx_hwwrite
%ifdef DESK
        cmp dword [rax + F_A], 22
        je lx_vwrite
%endif
        cmp dword [rax + F_A], NL_PROC
        jne lx_einval
        cmp rdx, 16
        jb lx_einval
        movzx ecx, word [rsi + 4]       ; nlmsg_type
        mov [rax + F_B], ecx
        mov ecx, [rsi + 8]              ; nlmsg_seq
        mov [rax + F_B + 4], ecx
        push rdx
        call lx_wake            ; another thread may wait for the answer
        pop rax
        ret

NL_PROC equ 15                  ; lx_proctab's entry for a netlink socket
nl_lolink:                      ; RTM_NEWLINK bodies: ifinfomsg, then attributes
        db 0, 0                 ; AF_UNSPEC
        dw 772                  ; ARPHRD_LOOPBACK
        dd 1, 0x10049, 0        ; index; IFF_UP, LOOPBACK, RUNNING, LOWER_UP
        dw 7, 3                 ; IFLA_IFNAME
        db "lo", 0, 0
        dw 8, 4                 ; IFLA_MTU
        dd 65536
        dw 10, 1                ; IFLA_ADDRESS: none
        db 0, 0, 0, 0, 0, 0, 0, 0
NL_LOLINK equ $ - nl_lolink
nl_ethlink:
        db 0, 0
        dw 1                    ; ARPHRD_ETHER
        dd 2, 0x11043, 0        ; IFF_UP, BROADCAST, RUNNING, MULTICAST, LOWER_UP
        dw 9, 3
        db "eth0", 0, 0, 0, 0
        dw 8, 4
        dd 1500
        dw 10, 1                ; the card's MAC goes here
        db 0, 0, 0, 0, 0, 0, 0, 0
NL_ETHLINK equ $ - nl_ethlink
nl_loaddr:                      ; RTM_NEWADDR bodies: ifaddrmsg, then attributes;
        db 2, 8, 0x80, 254      ; AF_INET, /8, IFA_F_PERMANENT, RT_SCOPE_HOST
        dd 1
        dw 8, 1                 ; IFA_ADDRESS, then IFA_LOCAL: Go takes IFA_LOCAL
        db 127, 0, 0, 1         ; when both are there
        dw 8, 2
        db 127, 0, 0, 1
NL_LOADDR equ $ - nl_loaddr
nl_ethaddr:
        db 2, 0, 0, 0           ; the prefix length goes in; RT_SCOPE_UNIVERSE
        dd 2
        dw 8, 1
        dd 0
        dw 8, 2
        dd 0
        dw 8, 4                 ; IFA_BROADCAST
        dd 0
NL_ETHADDR equ $ - nl_ethaddr
nl_route:                       ; an RTM_NEWROUTE body: rtmsg, then attributes
        db 2, 0, 0, 0           ; AF_INET, to everywhere
        db 254, 16, 0, 1        ; the main table, from DHCP, RT_SCOPE_UNIVERSE, unicast
        dd 0
        dw 8, 5                 ; RTA_GATEWAY
        dd 0
        dw 8, 4                 ; RTA_OIF: eth0
        dd 2
NL_ROUTE equ $ - nl_route

lx_presolv:                     ; /etc/resolv.conf: the name server DHCP gave
        lea rsi, [dh_nsline]
        call lx_cat
        mov eax, [lx_ti + TI_DNS]
        call lx_ip
        mov al, 10
        stosb
        ret

; /proc/N/comm, stat, status and cmdline, N a pid or self: written at each read from
; the program's slot. launch reads them to find its window and wait for it.
; lx_ppfind: lx_pbuf = a path under /proc/ that no entry has. rax = the entry
; for that kind of file, with lx_pppid = N, or 0. Changes rcx rdx rsi rdi.
lx_ppfind:
        call lx_ppnum
        je .sub
        cmp byte [rsi], 0       ; /proc/N alone: a folder while program N is there
        jne .no                 ; (fleet asks whether a session's program still runs)
        test edi, edi
        jz .no
        call lx_proc
        test rax, rax
        jz .r
        lea rax, [lx_pself]
        ret
.sub:
        cmp dword [rsi], "task" ; task/T/children, T any number
        jne .nt
        cmp byte [rsi + 4], '/'
        jne .no
        add rsi, 5
.td:    movzx eax, byte [rsi]
        inc rsi
        sub eax, '0'
        cmp eax, 9
        jbe .td
        cmp eax, '/' - '0'
        jne .no
        mov rax, "children"
        cmp [rsi], rax
        jne .no
        cmp byte [rsi + 8], 0
        jne .no
        mov edx, 4
        jmp .ok
.nt:    xor edx, edx            ; which: 0 comm, 1 stat, 2 cmdline, 3 status
        cmp dword [rsi], "comm"
        je .four
        inc edx
        cmp dword [rsi], "stat"
        je .st
        inc edx
        cmp dword [rsi], "cmdl"
        jne .no
        cmp dword [rsi + 4], "ine"      ; with its 0
        jne .no
        jmp .ok
.st:    cmp word [rsi + 4], "us"
        jne .four
        cmp byte [rsi + 6], 0
        jne .no
        mov edx, 3              ; status
        jmp .ok
.four:  cmp byte [rsi + 4], 0
        jne .no
.ok:    call lx_proc            ; is the program there?
        test rax, rax
        jz .r
        mov [lx_pppid], rdi
        lea rax, [lx_ppes]
        mov rax, [rax + rdx * 8]
.r:     ret
.no:    xor eax, eax
        ret
; lx_ppnum: lx_pbuf = a path under /proc/. If a pid or "self" and a / come next, ZF = 1,
; edi = the pid and rsi = what stands after the /.
lx_ppnum:
        lea rsi, [lx_pbuf + 6]  ; after "/proc/"
        mov rax, [lx_cur]
        mov edi, [rax + P_TGID]
        cmp dword [rsi], "self"
        jne .num
        add rsi, 4
        jmp .end
.num:   xor edi, edi
        mov ecx, 8              ; a pid has at most 7 digits
.dig:   movzx eax, byte [rsi]
        sub eax, '0'
        cmp eax, 9
        ja .end
        imul edi, edi, 10
        add edi, eax
        inc rsi
        dec ecx
        jnz .dig
        inc ecx                 ; ZF = 0
        ret
.end:   cmp byte [rsi], '/'
        jne .r
        inc rsi
        cmp eax, eax            ; ZF = 1
.r:     ret
lx_ppes: dq lx_ppe5, lx_ppe6, lx_ppe7, lx_ppe8, lx_ppe9

lx_ppget:                       ; rax = the slot of the program the open file rbx
        push rdi                ; names, or 0 once it has gone
        mov edi, [rbx + F_B]
        call lx_proc
        pop rdi
        ret

lx_ppcomm:                      ; /proc/N/comm: its name
        call lx_ppget
        test rax, rax
        jz .r
        lea rsi, [rax + P_NAME]
        call lx_cat
        mov al, 10
        stosb
.r:     ret

lx_ppcmd:                       ; /proc/N/cmdline: the words it was started with, each
        call lx_ppget           ; ended by a 0, read from its own memory (2 MiB pieces,
        test rax, rax           ; as lx_copy walks them); its name for one that never
        jz .r                   ; called execve. At most 2048 bytes.
        mov ecx, [rax + P_ARGN]
        test ecx, ecx
        jz .nm
        cmp ecx, 2048
        jbe .go
        mov ecx, 2048
.go:    push r8
        push r9
        push r10
        mov rsi, [rax + P_ARGA]
        mov r8, [rax + P_PD]
        mov r9, PHYS
.c:     mov rdx, rsi
        shr rdx, 30
        cmp rdx, LX_GIB
        jae .cut
        mov rdx, [r8 + rdx * 8]
        test rdx, rdx
        jz .cut
        and rdx, -4096
        add rdx, r9
        mov r10, rsi
        shr r10, 21
        and r10d, 511
        mov rdx, [rdx + r10 * 8]
        test dl, 0x80           ; a 2 MiB piece, or nothing we read
        jz .cut
        btr rdx, 63
        and rdx, -0x200000
        add rdx, r9
        mov r10, rsi
        and r10d, 0x1FFFFF
        mov al, [rdx + r10]
        stosb
        inc rsi
        dec ecx
        jnz .c
.cut:   pop r10
        pop r9
        pop r8
        ret
.nm:    lea rsi, [rax + P_NAME]
        call lx_cat
        xor eax, eax
        stosb
.r:     ret

lx_ppstat:                      ; /proc/N/stat: pid (name) state ppid pgid, then zeros up
        push r12                ; to the 22nd field, but for the group in front on its
                                ; terminal in the 8th and its CPU ticks in the 14th and 15th
        call lx_ppget
        test rax, rax
        jz .r
        mov r12, rax
        mov eax, [r12 + P_PID]
        call lx_dec
        mov ax, " ("
        stosw
        lea rsi, [r12 + P_NAME]
        call lx_cat
        mov ax, ") "
        stosw
        mov eax, [r12 + P_STATE]
        lea rcx, [lx_pst]
        mov al, [rcx + rax]
        stosb
        mov al, ' '
        stosb
        mov eax, [r12 + P_PPID]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [r12 + P_PGID]
        call lx_dec
        mov eax, " 0 0"
        stosd
        mov al, ' '
        stosb
        mov ecx, [r12 + P_CTTY]
        xor eax, eax
        dec ecx
        js .nof
        mov eax, [lx_ptfg + rcx * 4]
.nof:   call lx_dec
        lea rsi, [lx_pzero]
        call lx_cat
        mov rax, [r12 + P_PD]
        call lx_pdowner
        mov r12, rcx
        mov rax, [r12 + P_UT]
        call lx_dec
        mov al, ' '
        stosb
        mov rax, [r12 + P_ST]
        call lx_dec
        lea rsi, [lx_pzero2]
        call lx_cat
        call lx_ppget           ; the 22nd: when it was made (its own, also for a thread)
        mov eax, [rax + P_START]
        call lx_dec
        mov al, 10
        stosb
.r:     pop r12
        ret
lx_pzero: db " 0 0 0 0 0 ", 0
lx_pzero2: db " 0 0 0 0 0 0 ", 0

lx_ppstatus:                    ; /proc/N/status: its name, pids, and in SigCgt the
        push r12                ; signals it has a handler for. astro looks there
        call lx_ppget           ; before it signals frame
        test rax, rax
        jz .r
        mov r12, rax
        lea rsi, [lx_pstn]
        call lx_cat
        lea rsi, [r12 + P_NAME]
        call lx_cat
        lea rsi, [lx_pstt]
        call lx_cat
        mov eax, [r12 + P_TGID]
        call lx_dec
        lea rsi, [lx_pstp]
        call lx_cat
        mov eax, [r12 + P_PID]
        call lx_dec
        lea rsi, [lx_pstpp]
        call lx_cat
        mov eax, [r12 + P_PPID]
        call lx_dec
        lea rsi, [lx_pstc]
        call lx_cat
        xor edx, edx            ; a bit for each signal with a handler
        lea rsi, [r12 + P_SIGH]
        xor ecx, ecx
.h:     cmp qword [rsi], 1
        jbe .hn
        bts edx, ecx
.hn:    add rsi, 24
        inc ecx
        cmp ecx, 31
        jb .h
        mov ecx, 16             ; in 16 hex digits
.x:     rol rdx, 4
        mov eax, edx
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .d
        add al, 'a' - '9' - 1
.d:     stosb
        dec ecx
        jnz .x
        mov al, 10
        stosb
.r:     pop r12
        ret
lx_pstn:  db "Name:", 9, 0
lx_pstt:  db 10, "Tgid:", 9, 0
lx_pstp:  db 10, "Pid:", 9, 0
lx_pstpp: db 10, "PPid:", 9, 0
lx_pstc:  db 10, "SigCgt:", 9, 0

lx_pmodes:                      ; /sys/class/drm/card0-eDP-1/modes: the screen's mode,
        mov eax, [fb_w]         ; as 1280x800
        call lx_dec
        mov al, 'x'
        stosb
        mov eax, [fb_h]
        call lx_dec
        mov al, 10
        stosb
        ret
lx_dashp: db "/bin/dash", 0
lx_root: db "/"                 ; and lx_nul, a path with nothing in it
lx_nul:  db 0

lx_pmem:                        ; /proc/meminfo, in kB (a piece is 2048 kB); no swap
        call lx_freepcs
        shl eax, 11
        mov r8d, eax
        mov eax, [lx_total]
        shl eax, 11
        lea rsi, [lx_tmem]
        call lx_pkb             ; MemTotal
        mov eax, r8d
        call lx_pkb             ; MemFree
        mov eax, r8d
        call lx_pkb             ; MemAvailable
        xor eax, eax
        call lx_pkb             ; SwapTotal
        xor eax, eax            ; SwapFree
lx_pkb: push rax                ; the 0-ended name at rsi, then eax kB; rsi = the next name
        call lx_cat
        pop rax
        call lx_dec
        mov dword [rdi], ` kB\n`
        add rdi, 4
        ret
lx_tmem: db "MemTotal: ", 0, "MemFree: ", 0, "MemAvailable: ", 0, "SwapTotal: ", 0
        db "SwapFree: ", 0

lx_pstat:                       ; /proc/stat: where the timer found the CPU, in its ticks
        pushfq                  ; (10 ms, as Linux counts them), for all and for CPU 0
        cli
        mov r8, [cpu_ticks]
        mov r9, [cpu_idle]
        mov r10, [cpu_user]
        popfq
        sub r8, r9
        sub r8, r10             ; system: the brick and the base
        mov eax, "cpu "
        stosd
        call .line
        mov eax, "cpu0"
        stosd
        call .line
        mov eax, "btim"         ; when the system started, in seconds since 1970
        stosd
        mov ax, "e "
        stosw
        mov eax, [lx_epoch]
        call lx_dec
        mov al, 10
        stosb
        ret
.line:  mov al, ' '
        stosb
        mov eax, r10d
        call lx_dec
        lea rsi, [lx_tnice]
        call lx_cat
        mov eax, r8d
        call lx_dec
        mov al, ' '
        stosb
        mov eax, r9d
        call lx_dec
        lea rsi, [lx_tzeros]
        jmp lx_cat
lx_tnice: db " 0 ", 0
lx_tzeros: db " 0 0 0 0 0 0", 10, 0

; lx_ppci: /proc/pci: a line per card on the PCI bus, "BB:SS.F CCCC VVVV:DDDD", in
; hex: bus, slot and function, class, vendor and device. lspci names them. It reads
; only what each card says about itself, so it wakes none.
lx_ppci:
        push rbx
        push r12
        push r13
        cld
        xor ebx, ebx            ; bus * 32 + slot, as pci takes it
        mov r13d, 32            ; where to stop: past bus 0, or past the last bridged bus
.slot:  xor r12d, r12d          ; the function
.fn:    lea rax, [lx_ptxt + 8192 - 32]
        cmp rdi, rax
        jae .out                ; no room for another line
        mov ecx, r12d
        shl ecx, 8
        call pci
        cmp ax, 0xFFFF
        je .none
        mov r8d, eax            ; vendor, and device above it
        mov ecx, r12d
        shl ecx, 8
        or ecx, 0x0C
        call pci
        shr eax, 16
        mov r9d, eax            ; its header type: bit 7 on function 0 = it has more
        and al, 0x7F
        cmp al, 1
        jne .line
        mov ecx, r12d           ; a bridge: the buses under it
        shl ecx, 8
        or ecx, 0x18
        call pci
        shr eax, 16
        movzx eax, al           ; the last bus under it
        inc eax
        shl eax, 5
        cmp eax, r13d
        cmova r13d, eax
.line:  mov eax, ebx
        shr eax, 5
        mov ecx, 2
        call lx_hex             ; bus
        mov al, ':'
        stosb
        mov eax, ebx
        and eax, 31
        mov ecx, 2
        call lx_hex             ; slot
        mov al, '.'
        stosb
        lea eax, [r12 + '0']    ; function
        stosb
        mov al, ' '
        stosb
        mov ecx, r12d
        shl ecx, 8
        or ecx, 8
        call pci
        shr eax, 16
        mov ecx, 4
        call lx_hex             ; class and subclass
        mov al, ' '
        stosb
        mov eax, r8d
        mov ecx, 4
        call lx_hex             ; vendor
        mov al, ':'
        stosb
        mov eax, r8d
        shr eax, 16
        mov ecx, 4
        call lx_hex             ; device
        mov al, 10
        stosb
        test r12d, r12d
        jnz .more
        test r9b, 0x80
        jz .nexts
.more:  inc r12d
        cmp r12d, 8
        jb .fn
        jmp .nexts
.none:  test r12d, r12d         ; no function 0: no card in the slot
        jnz .more
.nexts: inc ebx
        cmp ebx, r13d
        jb .slot
.out:   pop r13
        pop r12
        pop rbx
        ret

; lx_hex: write the low ecx hex digits of rax at rdi. Changes rax rcx rdx.
lx_hex: mov rdx, rax
        shl ecx, 2              ; in bits
.d:     sub ecx, 4
        mov rax, rdx
        shr rax, cl
        and eax, 15
        add al, '0'
        cmp al, '9'
        jbe .p
        add al, 'a' - '9' - 1
.p:     stosb
        test ecx, ecx
        jnz .d
        ret

lx_pload:                       ; /proc/loadavg: "0.12 0.08 0.02 1/9 42"
        xor r8d, r8d
.a:     mov rax, [lx_load3 + r8 * 8]
        imul rax, rax, 100
        add rax, 1024           ; to the nearest hundredth
        shr rax, 11
        call lx_dec2
        mov al, ' '
        stosb
        inc r8d
        cmp r8d, 3
        jb .a
        call lx_runs
        push rdx
        call lx_dec
        mov al, '/'
        stosb
        pop rax
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [lx_nextpid]
        call lx_dec
        mov al, 10
        stosb
        ret

lx_pup:                         ; /proc/uptime: seconds since boot, and seconds asleep
        call lx_fresh
        xor edx, edx
        mov ecx, 10
        div rcx
        call lx_dec2
        mov al, ' '
        stosb
        mov eax, [cpu_idle]
        call lx_dec2
        mov al, 10
        stosb
        ret

; The battery's files: the numbers the laptop's brick read, as BATTERY brought them.
; lx_battery: BATTERY came: n = 1 there is one, 2 a charger is in, 4 it loses charge, 8 it
; gains; a = mAh now, mAh when full, mA (with a sign) and mV, a word each;
; c = the brick that says so, so this one needs no list of laptops.
lx_battery:
        mov eax, [rdi + 4]
        mov [lx_bflag], al
        mov eax, [rdi + 24]
        mov [lx_bwho], eax
        mov rax, [rdi + 8]
        mov [lx_batn], rax
        mov rax, [lx_now]
        mov [lx_batat], rax
        mov eax, 59             ; only the reader in lx_batnew waits for this
        jmp lx_wakek

; lx_batnew: before a battery file is read: numbers older than a second are asked for
; anew with LOOK, and the program sleeps until they come. After half a second without an
; answer, or at a signal, the old ones do.
lx_batnew:
        mov rax, [lx_now]
        sub rax, [lx_batat]
        cmp rax, 1000
        jb .r
        push rbx
        push rbp
        mov rbx, [lx_now]
        lea rbp, [rbx + 500]
        mov edi, LOOK
        xor esi, esi
        xor edx, edx
        xor ecx, ecx
        xor r8d, r8d
        call send
.w:     cmp [lx_batat], rbx     ; came since
        jae .got
        test byte [lx_bflag], 1 ; the laptop's brick broke
        jz .got
        cmp [lx_now], rbp
        jae .got
        mov rax, 1 << 59        ; BATTERY's channel
        mov [lx_wmask], rax
        mov rax, rbp
        call lx_nap
        call lx_sigready
        jz .w
.got:   pop rbp
        pop rbx
.r:     ret

lx_pbcap:                       ; BAT0/capacity: the charge now, in % of a full one
        movzx ecx, word [lx_batn + 2]
        jecxz .r
        movzx eax, word [lx_batn]
        imul eax, eax, 100
        xor edx, edx
        div ecx
        cmp eax, 100
        jbe .p
        mov eax, 100
.p:     call lx_dec
        mov al, 10
        stosb
.r:     ret
lx_pbstat:                      ; BAT0/status
        lea rsi, [lx_bdis]
        test byte [lx_bflag], 4
        jnz lx_cat
        lea rsi, [lx_bchg]
        test byte [lx_bflag], 8
        jnz lx_cat
        lea rsi, [lx_bfull]
        jmp lx_cat
lx_bdis:        db "Discharging", 10, 0
lx_bchg:        db "Charging", 10, 0
lx_bfull:       db "Full", 10, 0
lx_pbnow:                       ; BAT0/charge_now, in uAh (the controller counts mAh)
        movzx eax, word [lx_batn]
        jmp lx_pbmil
lx_pbvolt:                      ; BAT0/voltage_now, in uV
        movzx eax, word [lx_batn + 6]
        jmp lx_pbmil
lx_pbcur:                       ; BAT0/current_now, in uA: in or out, without its sign
        movsx eax, word [lx_batn + 4]
        test eax, eax
        jns lx_pbmil
        neg eax
lx_pbmil:                       ; eax a thousand times over
        imul eax, eax, 1000
        call lx_dec
        mov al, 10
        stosb
        ret
lx_pbac:                        ; AC/online: 1 while a charger is in
        mov al, [lx_bflag]
        shr al, 1
        and al, 1
        add al, '0'
        stosb
        mov al, 10
        stosb
        ret

lx_pps:                         ; /proc/ps: a line per program (not per thread): its pid,
        push rbx                ; its parent's, R, S or Z, its MiB, its CPU ticks, its name
        lea rbx, [lx_procs]
.p:     lea rax, [lx_ptxt + 8192 - 80]
        cmp rdi, rax            ; the text's room is full: some 250 programs fit
        jae .full
        mov eax, [rbx + P_STATE]
        test eax, eax
        jz .n
        mov eax, [rbx + P_PID]
        cmp eax, [rbx + P_TGID]
        jne .n
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [rbx + P_PPID]
        call lx_dec
        mov al, ' '
        stosb
        mov eax, [rbx + P_STATE]
        lea rcx, [lx_pst]
        mov al, [rcx + rax]
        stosb
        mov al, ' '
        stosb
        mov rax, [rbx + P_PD]
        call lx_pdowner
        mov eax, [rcx + P_HELD]
        add eax, eax            ; 2 MiB pieces
        call lx_dec
        mov al, ' '
        stosb
        mov rax, [rbx + P_UT]
        add rax, [rbx + P_ST]
        call lx_dec
        mov al, ' '
        stosb
        lea rsi, [rbx + P_NAME]
        call lx_cat
        mov al, 10
        stosb
.n:     add rbx, P_SIZE
        mov rax, [lx_pend]
        cmp rbx, rax
        jb .p
.full:  pop rbx
        ret
lx_pst: db "?RSZ"

; /proc/N/task/T/children: the pids of the programs N started, a space after each,
; zombies too. deck reads it to see whether Claude Code runs a command of its own;
; without it deck stopped an idle Claude with a job in the background, and the job's
; end woke nobody. Every T of a program shows the same list.
lx_ppkids:
        push rbx
        push r12
        mov r12d, [rbx + F_B]   ; N
        lea rbx, [lx_procs]
.p:     cmp dword [rbx + P_STATE], 0
        je .n
        cmp [rbx + P_PPID], r12d
        jne .n
        mov eax, [rbx + P_PID]
        cmp eax, [rbx + P_TGID]
        jne .n                  ; a thread of a child
        lea rcx, [lx_ptxt + 8192 - 64]
        cmp rdi, rcx
        jae .x
        call lx_dec
        mov al, ' '
        stosb
.n:     add rbx, P_SIZE
        cmp rbx, [lx_pend]
        jb .p
.x:     pop r12
        pop rbx
        ret

lx_dec2:                        ; write eax hundredths at rdi as 1.23
        xor edx, edx
        mov ecx, 100
        div ecx
        push rdx
        call lx_dec
        mov al, '.'
        stosb
        pop rax
        xor edx, edx
        mov ecx, 10
        div ecx
        add al, '0'
        stosb
        lea eax, [rdx + '0']
        stosb
        ret

lx_runs:                        ; eax = the programs that want the CPU, edx = all of them
        xor eax, eax
        xor edx, edx
        lea rcx, [lx_procs]
        mov r11, [lx_pend]
.c:     cmp dword [rcx + P_STATE], 0
        je .n
        inc edx
        cmp dword [rcx + P_STATE], RUN
        jne .n
        inc eax
.n:     add rcx, P_SIZE
        cmp rcx, r11
        jb .c
        ret

; lx_lavg: rax = now. Every 5 s, the load averages as Linux keeps them: in 2048ths,
; each a running average of the programs that want the CPU, over 1, 5 and 15 minutes.
lx_lavg:
        add rax, 5000
        mov [lx_lnext], rax
        call lx_runs
        shl eax, 11
        mov r8d, eax
        xor ecx, ecx
.a:     movzx r9d, word [lx_lexp + rcx * 2]
        mov rdx, [lx_load3 + rcx * 8]   ; the old average
        mov rax, rdx
        imul rax, r9
        mov r10d, 2048
        sub r10d, r9d
        imul r10, r8
        add rax, r10
        cmp r8, rdx
        jb .t
        add rax, 2047           ; rising: round up, as Linux does
.t:     shr rax, 11
        mov [lx_load3 + rcx * 8], rax
        inc ecx
        cmp ecx, 3
        jb .a
        ret
lx_lexp: dw 1884, 2014, 2037    ; 2048 / e^(5 s / 1, 5 and 15 min)

; The console: typed keys in, TEXT out.
lx_ttyread:
        push rbx
        push r12
        push r13
        mov rbx, rsi
        mov r12, rdx
        mov r13, rax
.wait:  mov eax, [lx_kb_head]
        cmp eax, [lx_kb_tail]
        jne .take
        xor eax, eax
        xchg eax, [lx_cline + LN_EOF]   ; Ctrl-D on an empty line: 0, the end
        test eax, eax
        jz .none
        xor eax, eax
        jmp .out
.none:  test dword [r13 + F_FLAGS], 0x800
        jnz .again
        call lx_sleep
        jmp .wait
.again: mov rax, -11
        jmp .out
.take:  xor edx, edx
.byte:  cmp rdx, r12
        jae .done
        mov eax, [lx_kb_head]
        cmp eax, [lx_kb_tail]
        je .done
        mov cl, [lx_kb + rax]
        mov [rbx + rdx], cl
        inc eax
        and eax, LX_KB - 1
        mov [lx_kb_head], eax
        inc rdx
        jmp .byte
.done:  mov rax, rdx
.out:   pop r13
        pop r12
        pop rbx
        ret

lx_ttywrite:
        cmp rdx, 4              ; "where is the cursor?" (ESC [ 6 n): answered here
        jne .text
        cmp dword [rsi], 0x6E365B1B
        je lx_where
.text:  push rdx
        call lx_out
        pop rax
        ret

; lx_out: show rdx bytes from rsi, 100 messages at a time, so the queue never fills.
lx_out: push rbx
        push r12
        mov rbx, rsi
        mov r12, rdx
.part:  test r12, r12
        jz .done
        mov edx, 100 * 24
        cmp r12, rdx
        cmovb rdx, r12
        mov al, [rbx + rdx - 1]
        mov [lx_last], al
        mov rsi, rbx
        add rbx, rdx
        sub r12, rdx
        call print_out
        call lx_yield
        jmp .part
.done:  pop r12
        pop rbx
        ret

; The answer to "where is the cursor?": column 1 right after a newline, else column 2.
; It goes in with the typed keys, as a terminal's answer would.
lx_where:
        lea rsi, [lx_cpr]
        mov ecx, lx_cpr_len
.b:     mov al, [rsi]
        cmp ecx, 2              ; the column digit
        jne .put
        cmp byte [lx_last], 10
        je .put
        mov al, '2'
.put:   mov edx, [lx_kb_tail]
        mov [lx_kb + rdx], al
        inc edx
        and edx, LX_KB - 1
        mov [lx_kb_tail], edx
        inc rsi
        dec ecx
        jnz .b
        mov eax, 4
        ret

lx_sigread:                     ; signalfd: a SIGCHLD, as 128 bytes
        cmp rdx, 128
        jb lx_einval
        push rbx
        push r12
        mov rbx, rax
        mov r12, rsi
.w:     mov rcx, [lx_cur]
        btr dword [rcx + P_FLAGS], 1
        jc .got
        test dword [rbx + F_FLAGS], 0x800
        jnz .again
        call lx_sleep
        jmp .w
.again: mov rax, -11
        jmp .out
.got:   mov rdi, r12
        mov ecx, 16
        xor eax, eax
        rep stosq
        mov dword [r12], 17
        mov dword [r12 + 8], 1  ; ssi_code: it ended by itself (script asks for this)
        mov rdx, [lx_cur]
        mov edx, [rdx + P_TGID]
        lea rax, [lx_procs]
        mov rcx, [lx_pend]
.c:     cmp dword [rax + P_STATE], ENDED
        jne .cn
        cmp [rax + P_PPID], edx
        je .ch
.cn:    add rax, P_SIZE
        cmp rax, rcx
        jb .c
        jmp .ok
.ch:    mov ecx, [rax + P_PID]  ; which child, and how it ended
        mov [r12 + 12], ecx
        mov ecx, [rax + P_STATUS]
        test cl, 0x7F
        jz .ex
        mov dword [r12 + 8], 2  ; a signal ended it
        and ecx, 0x7F
        jmp .st
.ex:    shr ecx, 8
        and ecx, 0xFF
.st:    mov [r12 + 40], ecx
.ok:    mov eax, 128
.out:   pop r12
        pop rbx
        ret

; ---- Channels: 64 KiB rings of bytes, for pipes, sockets and terminals ----

; chan_new: eax = a free channel, emptied, or -1. The caller sets who has it open.
; A channel with both ends closed is not free while a TCP connection still names it:
; when that connection went, it would shut the new owner's end.
chan_new:
        xor eax, eax
        lea rcx, [lx_chans]
.f:     mov edx, [rcx + CH_R]
        or edx, [rcx + CH_W]
        jnz .nx
        cmp byte [lx_chtcb + rax], 0
        je .got
.nx:    add rcx, 16
        inc eax
        cmp eax, LX_BIGC
        jb .f
        mov ecx, 3
        call lx_full
        mov eax, -1
        ret
.got:   mov qword [rcx], 0
        mov byte [lx_chfifo + rax], 0   ; no named pipe's any more
        ret

; chan_tcp: the same for the TCP socket rbx this machine opens: a channel with a
; 2 MiB ring if one is free and there is memory for it, else a small one. A fast line
; fills 64 KiB many times a second: with a ring that small the other end waits for us
; most of the time. A connection to this machine itself (127.x.x.x) gets small ones.
chan_tcp:
        cmp byte [rbx + SK_RIP], 127
        je chan_new
        mov eax, LX_BIGC
.f:     mov ecx, eax
        shl ecx, 4
        mov edx, [lx_chans + rcx + CH_R]
        or edx, [lx_chans + rcx + CH_W]
        jnz .nx
        cmp byte [lx_chtcb + rax], 0
        je .got
.nx:    inc eax
        cmp eax, LX_CHANS
        jb .f
        jmp chan_new
.got:   cmp qword [lx_bigr + rax * 8 - LX_BIGC * 8], 0
        jne .have
        push rax
        call lx_chunk
        mov rdx, rax
        pop rax
        test rdx, rdx
        jz chan_new
        mov rcx, PHYS
        add rdx, rcx
        mov [lx_bigr + rax * 8 - LX_BIGC * 8], rdx
.have:  mov ecx, eax
        shl ecx, 4
        mov qword [lx_chans + rcx], 0
        ret

; chan_sweep: the ring of each big channel that nobody has open goes back to the free
; memory (sk_chs calls it). Changes nothing.
chan_sweep:
        push rax
        push rcx
        push rdx
        mov eax, LX_BIGC
.f:     mov rdx, [lx_bigr + rax * 8 - LX_BIGC * 8]
        test rdx, rdx
        jz .nx
        mov ecx, eax
        shl ecx, 4
        cmp qword [lx_chans + rcx + CH_R], 0    ; readers and writers
        jne .nx
        cmp byte [lx_chtcb + rax], 0
        jne .nx
        mov qword [lx_bigr + rax * 8 - LX_BIGC * 8], 0
        mov rcx, PHYS
        sub rdx, rcx
        shr rdx, 21
        bts [lx_free], rdx
.nx:    inc eax
        cmp eax, LX_CHANS
        jb .f
        pop rdx
        pop rcx
        pop rax
        ret

; chan_at: ecx = a channel. rax = where its ring is, ecx = the ring's size (a power of
; two). Changes nothing else.
chan_at:
        cmp ecx, LX_BIGC
        jae .big
        mov eax, ecx
        shr eax, 5              ; in piece channel / 32, at channel % 32
        mov rax, [lx_rings + rax * 8]
        and ecx, 31
        shl ecx, 16
        add rax, rcx
        mov ecx, 0x10000
        ret
.big:   mov rax, [lx_bigr + rcx * 8 - LX_BIGC * 8]
        mov ecx, LX_BIGN
        ret

; chan_get: ecx = a channel, rdi = where to, rdx = the most bytes. rax = bytes taken.
chan_get:
        push rbx
        mov ebx, ecx
        shl ebx, 4
        add rbx, lx_chans
        call chan_at            ; the ring, and its size
        mov rsi, rax
        mov eax, [rbx + CH_TAIL]
        sub eax, [rbx + CH_HEAD]
        cmp rdx, rax
        cmovb rax, rdx          ; rax = how many
        lea r8d, [rcx - 1]
        and r8d, [rbx + CH_HEAD]        ; where in it
        add [rbx + CH_HEAD], eax
        mov r9, rax
        sub ecx, r8d            ; up to the ring's end, then from its start
        cmp rcx, rax
        cmova rcx, rax
        sub rax, rcx
        push rsi
        add rsi, r8
        rep movsb
        pop rsi
        mov rcx, rax
        rep movsb
        mov rax, r9
        pop rbx
        ret

; chan_put: ecx = a channel, rsi = from where, rdx = the most bytes. rax = bytes put.
chan_put:
        push rbx
        mov ebx, ecx
        shl ebx, 4
        add rbx, lx_chans
        call chan_at            ; the ring, and its size
        mov rdi, rax
        mov eax, [rbx + CH_HEAD]
        sub eax, [rbx + CH_TAIL]
        add eax, ecx            ; room
        cmp rdx, rax
        cmovb rax, rdx
        lea r8d, [rcx - 1]
        and r8d, [rbx + CH_TAIL]
        add [rbx + CH_TAIL], eax
        mov r9, rax
        sub ecx, r8d
        cmp rcx, rax
        cmova rcx, rax
        sub rax, rcx
        push rdi
        add rdi, r8
        rep movsb
        pop rdi
        mov rcx, rax
        rep movsb
        mov rax, r9
        pop rbx
        ret

; lx_cread: read from a channel, waiting for bytes unless the file is nonblocking.
; rax = the open file, ecx = the channel, rsi = buf, rdx = n, r8 = what to return
; once no writer is left. rax = bytes, that end value, or -EAGAIN.
lx_cread:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov r12d, ecx
        mov r13, rsi
        mov r14, rdx
        mov r15, r8
.again: mov ecx, r12d
        mov rdi, r13
        mov rdx, r14
        call chan_get
        test rax, rax
        jnz .got
        test r14, r14
        jz .out
        mov eax, r12d
        shl eax, 4
        cmp dword [lx_chans + rax + CH_W], 0
        mov rax, r15
        je .out
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        mov eax, r12d
        call lx_sleepch
        jmp .again
.got:   push rax
        mov eax, r12d
        call lx_wakek           ; a writer may wait for room
        movzx eax, byte [lx_chtcb + r12]
        test eax, eax
        jz .gw
        call tcp_win            ; or the network may
.gw:    pop rax
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_cwrite: write to a channel, waiting for room unless nonblocking.
; rax = the open file, ecx = the channel, rsi = buf, rdx = n.
lx_cwrite:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov r12d, ecx
        mov r13, rsi
        mov r14, rdx
        xor r15d, r15d          ; bytes written
.again: mov eax, r12d
        shl eax, 4
        cmp dword [lx_chans + rax + CH_R], 0
        je .pipe                ; nobody can read it
        mov ecx, r12d
        lea rsi, [r13 + r15]
        mov rdx, r14
        sub rdx, r15
        call chan_put
        add r15, rax
        test rax, rax
        jz .full
        mov eax, r12d
        call lx_wakek           ; the reader may wait for bytes
        movzx eax, byte [lx_chtcb + r12]
        test eax, eax
        jz .full
        call tcp_push           ; or be the network
.full:  cmp r15, r14
        jae .done
        test dword [rbx + F_FLAGS], 0x800
        jnz .nb
        mov eax, r12d
        call lx_sleepch
        jmp .again
.nb:    test r15, r15
        jnz .done
        mov rax, -11
        jmp .out
.pipe:  test r15, r15
        jnz .done
        mov rax, -32            ; EPIPE
        jmp .out
.done:  mov rax, r15
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_piperead:
        mov ecx, [rax + F_A]
        xor r8d, r8d
        jmp lx_cread
lx_pipewrite:
        mov ecx, [rax + F_A]
        jmp lx_cwrite
lx_sockread:
        mov rcx, [rax + F_A]
        test rcx, rcx
        js .nc
        cmp dword [rax + F_PKT], 0
        jne .pkt
        xor r8d, r8d
        jmp lx_cread
.pkt:   cmp dword [rax + F_TCB], 0
        jne udp_recv
        jmp lx_pktread
.nc:    mov rax, -107           ; ENOTCONN
        ret
lx_sockwrite:
        cmp dword [rax + F_PKT], 0
        jne .pkt
        mov rcx, [rax + F_B]
        test rcx, rcx
        js lx_sockread.nc
        mov r8d, ecx
        shl r8d, 4
        cmp dword [lx_chans + r8 + CH_W], 0
        jne lx_cwrite
        mov rax, -32            ; EPIPE: shutdown ended this way
        ret
.pkt:   push rdx                ; one buffer, as one packet
        push rsi
        mov rsi, rsp
        mov edx, 1
        call lx_sockv
        add rsp, 16
        ret
; lx_sockv: one packet from buffers: rax = the open file, rsi = an iovec, rdx = how
; many, r8 = where a UDP datagram goes (or 0).
lx_sockv:
        cmp dword [rax + F_TCB], 0
        jne udp_send
        mov rcx, [rax + F_B]
        test rcx, rcx
        js lx_sockread.nc
        jmp lx_pktput

; lx_pktput: send one packet: its size (dd), then its bytes, all at once or not at all.
; rax = the open file, ecx = the channel, rsi = buffers (iovec), rdx = how many.
lx_pktput:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov r12d, ecx
        mov r13, rsi
        mov r14, rdx
.size:  mov rsi, r13            ; its buffers, checked again after each wait, since
        mov rdx, r14            ; another thread may change them
        call lx_iovok
        mov rax, -14
        jc .out
        mov r15, r11            ; the packet's size
        mov rax, -90            ; EMSGSIZE
        cmp r15, 0x10000 - 4
        ja .out
        mov eax, r12d
        shl eax, 4
        cmp dword [lx_chans + rax + CH_R], 0
        je .pipe
        mov ecx, 0x10000 - 4    ; room, after the size
        sub ecx, [lx_chans + rax + CH_TAIL]
        add ecx, [lx_chans + rax + CH_HEAD]
        movsxd rcx, ecx
        cmp rcx, r15
        jge .put
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        mov eax, r12d
        call lx_sleepch
        jmp .size
.put:   mov rcx, r14            ; every page of every buffer is read once first: one
        mov rdx, r13            ; with no memory behind it ends the sender here, before
.t:     test rcx, rcx           ; the size is in the ring. Half a packet there sent the
        jz .tok                 ; reader past the ring's end
        mov rsi, [rdx]
        mov rax, [rdx + 8]
        test rax, rax
        jz .tn
        lea rax, [rsi + rax - 1]
.tp:    movzx edi, byte [rsi]
        add rsi, 0x1000
        and rsi, -0x1000
        cmp rsi, rax
        jbe .tp
        movzx edi, byte [rax]
.tn:    add rdx, 16
        dec rcx
        jmp .t
.tok:   push r15
        mov ecx, r12d
        mov rsi, rsp
        mov edx, 4
        call chan_put
        pop rax
.buf:   test r14, r14
        jz .done
        mov ecx, r12d
        mov rsi, [r13]
        mov rdx, [r13 + 8]
        call chan_put
        add r13, 16
        dec r14
        jmp .buf
.done:  mov eax, r12d
        call lx_wakek           ; the reader may wait for it
        mov rax, r15
        jmp .out
.pipe:  mov rax, -32            ; EPIPE
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_pktread: take one packet. What does not fit in the buffer is dropped.
; rax = the open file, ecx = the channel, rsi = buf, rdx = n. rax = bytes, 0 or -EAGAIN.
lx_pktread:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rax
        mov r12d, ecx
        mov r13, rsi
        mov r14, rdx
.again: mov eax, r12d
        shl eax, 4
        mov ecx, [lx_chans + rax + CH_TAIL]
        cmp ecx, [lx_chans + rax + CH_HEAD]
        jne .got
        cmp dword [lx_chans + rax + CH_W], 0
        mov eax, 0
        je .out                 ; no writer left
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        mov eax, r12d
        call lx_sleepch
        jmp .again
.got:   push 0                  ; its size
        mov ecx, r12d
        mov rdi, rsp
        mov edx, 4
        call chan_get
        pop r8
        mov rax, r8
        cmp r14, rax
        cmovb rax, r14          ; how much fits
        push r8
        push rax
        mov ecx, r12d
        mov rdi, r13
        mov rdx, rax
        call chan_get
        pop rax
        pop r8
        sub r8, rax
        mov ecx, r12d
        shl ecx, 4
        add [lx_chans + rcx + CH_HEAD], r8d
        push rax
        mov eax, r12d
        call lx_wakek           ; a writer may wait for room
        pop rax
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_pipe:
        xor esi, esi
lx_pipe2:                       ; pipe2(fds, flags)
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rdi
        mov r12d, esi
        call chan_new
        test eax, eax
        js .nf
        mov r13d, eax
        shl eax, 4
        mov dword [lx_chans + rax + CH_R], 1
        mov dword [lx_chans + rax + CH_W], 1
        mov eax, FT_PIPEW
        call lx_fnew
        mov r14, rax
        mov eax, FT_PIPER
        call lx_fnew
        test rax, rax
        jz .nf1
        test r14, r14
        jz .nf1
        mov [rax + F_A], r13
        mov [r14 + F_A], r13
        mov esi, r12d
        call lx_install
        test eax, eax
        js .w
        mov [rbx], eax
        mov rax, r14
        mov esi, r12d
        call lx_install
        test eax, eax
        js .rd
        mov [rbx + 4], eax
        xor eax, eax
        jmp .out
.w:     push rax                ; no fd for the reader (lx_install freed it): the
        mov rdi, r14            ; writer goes too
        call lx_fput
        pop rax
        jmp .out
.rd:    push rax                ; no fd for the writer: the reader's fd closes
        mov edi, [rbx]
        call lx_close
        pop rax
        jmp .out
.nf1:   test rax, rax           ; no free open file: what was made is given back, or
        jz .a                   ; a loop of failed calls used up every channel
        mov dword [rax + F_TYPE], 0
.a:     test r14, r14
        jz .b
        mov dword [r14 + F_TYPE], 0
.b:     mov eax, r13d
        shl eax, 4
        mov qword [lx_chans + rax + CH_R], 0
.nf:    mov rax, -23
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; ---- Named pipes (mkfifo) ----
; On the disk a named pipe is an empty file, so an older Brix OS reads the same files. A
; slot in lx_fifos says which files are pipes; after a restart they are plain files again.
; Both ends share one channel, as an unnamed pipe's do. An end opened for reading and
; writing at once (QEMU does that) is a socket whose two channels are the same one.
FI_ENT   equ 0                  ; dq: the file's entry, 0 for a free slot
FI_CH    equ 8                  ; dd: its channel while an end is open, -1 before the first
FI_ID    equ 12                 ; dd: this slot's number + 1, as lx_chfifo has it
FI_RN    equ 16                 ; dd: how often it was opened for reading,
FI_WN    equ 20                 ; dd: and for writing
FI_SIZE  equ 24
FI_N     equ 32

; fifo_find: rax = a file's entry. r8 = its slot, or ZF = 1. Changes only r8.
fifo_find:
        cmp dword [lx_fifon], 0 ; no named pipe anywhere: ZF = 1
        je .r
        push rcx
        lea r8, [lx_fifos]
        mov ecx, FI_N
.f:     cmp [r8 + FI_ENT], rax
        je .got
        add r8, FI_SIZE
        dec ecx
        jnz .f                  ; it ends with ZF = 1
        pop rcx
.r:     ret
.got:   pop rcx
        test r8, r8             ; ZF = 0
        ret

lx_mknodat:                     ; mknodat(folder, path, mode, device)
        lea r11, [lx_atb]
        call lx_atpath
        jc .r
        mov rdi, rsi
        mov esi, edx
        jmp lx_mknod
.r:     ret

lx_mknod:                       ; mknod(path, mode, device): a named pipe or a plain file
        push rbx
        push r12
        mov r12d, esi
        mov eax, esi
        and eax, 0xF000
        jz .ok
        cmp eax, 0x8000
        je .ok
        cmp eax, 0x1000
        mov rax, -1             ; EPERM: no devices
        jne .out
.ok:    call lx_findf
        test rax, rax
        mov rax, -17            ; EEXIST
        jnz .out
        xor ebx, ebx
        test r12d, 0x1000
        jz .mk
        lea rbx, [lx_fifos]     ; a free slot
        mov ecx, FI_N
        mov eax, 1
.f:     cmp qword [rbx + FI_ENT], 0
        je .slot
        add rbx, FI_SIZE
        inc eax
        dec ecx
        jnz .f
        mov rax, -28            ; ENOSPC
        jmp .out
.slot:  mov [rbx + FI_ID], eax
        mov dword [rbx + FI_CH], -1
.mk:    mov rcx, [lx_cur]
        mov eax, [rcx + P_UMASK]
        not eax
        and eax, r12d
        and eax, 0o777
        or eax, 0x8000
        call lx_mkent
        test rax, rax
        jz .noent
        cmp rax, -4096
        ja .out
        test rbx, rbx
        jz .zero
        mov rcx, rax
        shr rcx, 32
        cmp ecx, LX_RAMHI       ; in a FUSE program's folder: not a pipe
        jne .perm
        mov [rbx + FI_ENT], rax
        inc dword [lx_fifon]
.zero:  xor eax, eax
        jmp .out
.perm:  mov rax, -1
        jmp .out
.noent: mov rax, -2
.out:   pop r12
        pop rbx
        ret

; fifo_open: open the named pipe in slot r8, esi = flags. Opened for one way only, it waits
; until the other way is opened too, unless O_NONBLOCK says not to.
fifo_open:
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, r8
        mov r12d, esi
        mov eax, [rbx + FI_CH]
        test eax, eax
        js .new
        mov ecx, [rbx + FI_ID]
        cmp [lx_chfifo + rax], cl
        jne .new
        mov ecx, eax
        shl ecx, 4
        mov edx, [lx_chans + rcx + CH_R]
        or edx, [lx_chans + rcx + CH_W]
        jnz .have
.new:   call chan_new           ; nobody has it open: a fresh channel
        test eax, eax
        js .nf
        mov [rbx + FI_CH], eax
        mov ecx, [rbx + FI_ID]
        mov [lx_chfifo + rax], cl
.have:  mov r13d, eax
        mov r14d, r12d
        and r14d, 3             ; 0 reading, 1 writing, 2 both
        mov ecx, FT_PIPER
        jz .type
        mov ecx, FT_SOCK
        cmp r14d, 1
        jne .type
        mov ecx, FT_PIPEW
        test r12d, 0x800        ; O_NONBLOCK, and nobody reads: ENXIO
        jz .type
        shl eax, 4
        cmp dword [lx_chans + rax + CH_R], 0
        mov rax, -6
        je .out
.type:  mov eax, ecx
        call lx_fnew
        test rax, rax
        jz .nf
        mov [rax + F_A], r13
        mov ecx, r13d
        shl ecx, 4
        cmp r14d, 1
        je .w
        inc dword [lx_chans + rcx + CH_R]
        inc dword [rbx + FI_RN]
        test r14d, r14d
        jz .in
        mov [rax + F_B], r13
.w:     inc dword [lx_chans + rcx + CH_W]
        inc dword [rbx + FI_WN]
.in:    mov esi, r12d
        call lx_install
        test rax, rax
        js .out
        push rax                ; the fd
        mov eax, r13d
        call lx_wakek           ; the other way may wait for this one
        cmp r14d, 2
        je .done
        test r12d, 0x800
        jnz .done
        mov ecx, r13d
        shl ecx, 4
        lea r12, [lx_chans + rcx + CH_W]        ; r12 = the count of the other way,
        lea rcx, [lx_chans + rcx + CH_R]
        lea rax, [rbx + FI_WN]  ; and rax = how often that way was opened
        lea rdx, [rbx + FI_RN]
        test r14d, r14d
        cmovnz r12, rcx
        cmovnz rax, rdx
        mov r14, rax
        mov r15d, [r14]
.wait:  cmp dword [r12], 0
        jne .done
        cmp [r14], r15d         ; it came and went while this one slept
        jne .done
        mov eax, r13d
        call lx_sleepch
        jmp .wait
.done:  pop rax
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.nf:    mov rax, -23            ; ENFILE
        jmp .out

; ---- Terminals: /dev/ptmx and /dev/pts/N ----

lx_ptmx:
        push rbx
        push r12
        push rsi
        lea rbx, [lx_ptys]      ; a free terminal
        xor r12d, r12d
.f:     cmp byte [rbx + PT_USED], 0
        je .got
        add rbx, PT_SIZE
        inc r12d
        cmp r12d, LX_PTYS
        jb .f
        jmp .nf
.got:   call chan_new           ; typed keys, master to slave
        test eax, eax
        js .nf
        mov [rbx + PT_M2S], eax
        shl eax, 4              ; the master writes; the slave counts as open
        mov dword [lx_chans + rax + CH_W], 1
        mov dword [lx_chans + rax + CH_R], 1
        call chan_new           ; what programs write, slave to master
        test eax, eax
        js .undo
        mov [rbx + PT_S2M], eax
        shl eax, 4
        mov dword [lx_chans + rax + CH_W], 1
        mov dword [lx_chans + rax + CH_R], 1
        mov word [rbx + PT_USED], 1     ; in use, its slave not opened yet
        mov dword [lx_ptfg + r12 * 4], 0
        mov dword [rbx + PT_WS], 80 << 16 | 24
        mov dword [rbx + PT_WS + 4], 0
        lea rsi, [lx_tio0]
        lea rdi, [rbx + PT_TIO]
        mov ecx, 36
        rep movsb
        mov eax, FT_PTM
        call lx_fnew
        test rax, rax
        jz .nofile
        mov [rax + F_A], r12
        pop rsi
        pop r12
        pop rbx
        jmp lx_install
.nofile:
        mov word [rbx + PT_USED], 0 ; no free open file: the terminal and both its
        mov eax, [rbx + PT_S2M]     ; channels are free again
        shl eax, 4
        mov qword [lx_chans + rax + CH_R], 0
.undo:  mov eax, [rbx + PT_M2S]
        shl eax, 4
        mov qword [lx_chans + rax + CH_R], 0
.nf:    pop rsi
        pop r12
        pop rbx
        mov rax, -23
        ret

lx_ptsopen:                     ; ecx = the terminal, esi = open's flags
        imul eax, ecx, PT_SIZE
        lea rdx, [lx_ptys + rax]
        cmp byte [rdx + PT_USED], 0
        je lx_enoent
        mov rax, [lx_cur]       ; a program setsid left with no terminal takes this
        cmp dword [rax + P_CTTY], -1    ; one, unless O_NOCTTY
        jne .own
        test esi, 0x100
        jnz .own
        lea r8d, [rcx + 1]
        mov [rax + P_CTTY], r8d
.own:   cmp byte [rdx + PT_OPEN], 0
        jne .more
        mov byte [rdx + PT_OPEN], 1     ; the first slave takes the place kept for it
        jmp .new
.more:  mov eax, [rdx + PT_M2S]
        shl eax, 4
        inc dword [lx_chans + rax + CH_R]
        mov eax, [rdx + PT_S2M]
        shl eax, 4
        inc dword [lx_chans + rax + CH_W]
.new:   push rcx
        mov eax, FT_PTS
        call lx_fnew
        pop rcx
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], rcx
        jmp lx_install

lx_ptmread:                     ; the master reads what programs wrote
        mov ecx, [rax + F_A]
        imul ecx, ecx, PT_SIZE
        mov ecx, [lx_ptys + rcx + PT_S2M]
        mov r8, -5              ; EIO once every slave has closed
        jmp lx_cread
lx_ptsread:                     ; a slave reads typed keys
        mov ecx, [rax + F_A]
        imul r9d, ecx, LN_SIZE
        imul ecx, ecx, PT_SIZE
        mov ecx, [lx_ptys + rcx + PT_M2S]
        mov r10d, ecx
        shl r10d, 4
        mov r11d, [lx_chans + r10 + CH_TAIL]
        cmp r11d, [lx_chans + r10 + CH_HEAD]
        jne .read
        xor r11d, r11d
        xchg r11d, [lx_plines + r9 + LN_EOF]    ; Ctrl-D on an empty line: 0
        test r11d, r11d
        jnz lx_zero
        cmp dword [lx_chans + r10 + CH_W], 0
        je .hung
        test dword [rax + F_FLAGS], 0x800
        jnz .read
        push rax                ; nothing yet: wait, then look again
        push rsi
        push rdx
        mov eax, r10d
        shr eax, 4
        call lx_sleepch
        pop rdx
        pop rsi
        pop rax
        call lx_sigready
        jz lx_ptsread
        mov rax, -4             ; EINTR: a signal came (SIGHUP, when glass ends)
        ret
.hung:  mov rax, -5             ; EIO: the master side (glass) has closed
        ret
.read:  xor r8d, r8d
        jmp lx_cread

; lx_ptyline: the master writes typed keys to a terminal in line mode (r8: its entry).
lx_ptyline:
        push rbx
        push r12
        push r13
        push r14
        push r15
        push rdx
        mov r12, r8
        lea r13, [r8 + PT_TIO]
        imul ebx, [rax + F_A], LN_SIZE
        add rbx, lx_plines
        mov r14, rsi
        mov r15, rdx
.b:     test r15, r15
        jz .done
        mov al, [r14]
        inc r14
        dec r15
        call ld_byte
        jmp .b
.done:  pop rax
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; ---- Line mode: what a terminal does with typed keys before a program reads them ----
; With ICANON a typed line waits for Enter, and Backspace (VERASE) and Ctrl-U (VKILL)
; take back what is typed. Ctrl-D (VEOF) hands over the line so far; on an empty line
; the next read gets 0, the end. With ECHO each key shows. Ctrl-C is a plain key here.

; ld_byte: al = a typed byte. rbx = its line, r13 = its settings, r12 = its terminal
; (an lx_ptys entry), or 0 for the console.
ld_byte:
        test byte [r13 + 1], 1  ; ICRNL
        jz .c
        cmp al, 13
        jne .c
        mov al, 10
.c:     mov [lx_ldc], al
        test byte [r13 + 12], 2 ; ICANON
        jz .raw
        mov ecx, [rbx + LN_LEN]
        cmp al, 10
        je .nl
        cmp al, [r13 + 19]      ; VERASE
        je .erase
        cmp al, [r13 + 20]      ; VKILL
        je .kill
        cmp al, [r13 + 21]      ; VEOF
        je .eof
        cmp ecx, 4095           ; the newline keeps its room
        jae .r
        mov [rbx + LN_BUF + rcx], al
        inc dword [rbx + LN_LEN]
        jmp .echo
.nl:    mov [rbx + LN_BUF + rcx], al
        inc dword [rbx + LN_LEN]
        call ld_line
        jmp .echo
.eof:   test ecx, ecx
        jnz ld_line
        mov dword [rbx + LN_EOF], 1
        jmp lx_wake
.erase: test ecx, ecx
        jz .r
        dec dword [rbx + LN_LEN]
        jmp ld_rub
.kill:  mov ecx, [rbx + LN_LEN]
        test ecx, ecx
        jz .r
        dec dword [rbx + LN_LEN]
        call ld_rub
        jmp .kill
.raw:   lea rsi, [lx_ldc]
        mov edx, 1
        call ld_push
.echo:  test byte [r13 + 12], 8 ; ECHO
        jz .r
        lea rsi, [lx_ldc]
        mov edx, 1
        cmp byte [rsi], 10
        jne ld_echo
        lea rsi, [lx_nl]
        mov edx, 2
        jmp ld_echo
.r:     ret

; ld_rub: one typed byte was taken back: rub it out on the screen.
ld_rub: test byte [r13 + 12], 8 ; ECHO
        jz .r
        lea rsi, [lx_rub]
        mov edx, 3
        jmp ld_echo
.r:     ret

; ld_line: line rbx is ready: its reader gets it.
ld_line:
        lea rsi, [rbx + LN_BUF]
        mov edx, [rbx + LN_LEN]
        mov dword [rbx + LN_LEN], 0
; ld_push: rsi = bytes, edx = how many, for the reader of terminal r12 (0: the console).
ld_push:
        test r12, r12
        jz .con
        mov ecx, [r12 + PT_M2S]
        call chan_put
        mov eax, [r12 + PT_M2S]
        jmp lx_wakek
.con:   test edx, edx
        jz lx_wake
        mov eax, [lx_kb_tail]
        lea ecx, [eax + 1]
        and ecx, LX_KB - 1
        cmp ecx, [lx_kb_head]
        je lx_wake              ; full: the rest is lost
        mov r9b, [rsi]
        mov [lx_kb + rax], r9b
        mov [lx_kb_tail], ecx
        inc rsi
        dec edx
        jmp .con

; ld_echo: show rsi, edx bytes on terminal r12 (0: the console).
ld_echo:
        test r12, r12
        jz .con
        mov ecx, [r12 + PT_S2M]
        call chan_put
        mov eax, [r12 + PT_S2M]
        jmp lx_wakek
.con:   mov al, [rsi + rdx - 1]
        mov [lx_last], al
        jmp print_out

; ld_flush: line mode went off: what was typed of a line goes to the reader as it is.
; rbx = the line, r12 = its terminal (0: the console).
ld_flush:
        cmp dword [rbx + LN_LEN], 0
        jne ld_line
        ret

; lx_ptywrite: rax = a terminal's master or slave, rsi = buf, rdx = n. The master's
; CR becomes LF (ICRNL); a slave's LF becomes CR LF (OPOST and ONLCR). With neither,
; the bytes go straight through.
lx_ptywrite:
        mov ecx, [rax + F_A]
        imul ecx, ecx, PT_SIZE
        lea r8, [lx_ptys + rcx]
        cmp dword [rax + F_TYPE], FT_PTS
        je .slave
        test byte [r8 + PT_TIO + 12], 0x0A      ; ICANON or ECHO: line mode
        jnz lx_ptyline
        mov ecx, [r8 + PT_M2S]
        test dword [r8 + PT_TIO], 0x100
        jz lx_cwrite
        jmp .slow
.slave: mov ecx, [r8 + PT_S2M]
        mov r9d, [r8 + PT_TIO + 4]
        and r9d, 5
        cmp r9d, 5
        jne lx_cwrite
.slow:  push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov rbx, rax
        mov ebp, ecx            ; the channel
        mov r13, rsi
        mov r14, rdx
        xor r15d, r15d          ; bytes taken
.b:     cmp r15, r14
        jae .done
        mov eax, ebp
        shl eax, 4
        cmp dword [lx_chans + rax + CH_R], 0
        je .gone
        mov r8d, [lx_chans + rax + CH_TAIL]
        sub r8d, [lx_chans + rax + CH_HEAD]
        cmp r8d, 0x10000 - 2    ; room for two bytes
        ja .wait
        movzx eax, byte [r13 + r15]
        mov edx, 1
        lea rsi, [lx_crlf + 1]
        cmp dword [rbx + F_TYPE], FT_PTS
        je .out
        cmp al, 13
        jne .put
        mov al, 10
        jmp .put
.out:   cmp al, 10
        jne .put
        mov edx, 2
        dec rsi
.put:   mov byte [lx_crlf], 13
        mov [lx_crlf + 1], al
        mov ecx, ebp
        call chan_put
        inc r15
        jmp .b
.wait:  test dword [rbx + F_FLAGS], 0x800
        jnz .nb
        mov eax, ebp
        call lx_wakek           ; the reader makes room
        mov eax, ebp
        call lx_sleepch
        jmp .b
.nb:    test r15, r15
        jnz .done
        mov rax, -11
        jmp .ret
.gone:  test r15, r15
        jnz .done
        mov rax, -5             ; EIO: nobody reads it
        jmp .ret
.done:  mov eax, ebp
        call lx_wakek
        mov rax, r15
.ret:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret

; ---- Sockets: AF_UNIX streams, and TCP when there is a network card ----

lx_socket:                      ; socket(domain, type, protocol)
        cmp edi, 2              ; AF_INET
        je .inet
        cmp edi, 16             ; AF_NETLINK
        je .nl
        cmp edi, 1              ; AF_UNIX
        jne .af
        mov eax, FT_SOCK
        call lx_fnew
        jmp lx_install
.inet:  mov eax, esi             ; with no card too: 127.0.0.1 works
        and eax, 15
        cmp eax, 2              ; SOCK_DGRAM: UDP
        je udp_new
        cmp eax, 1              ; SOCK_STREAM: TCP
        jne .af
        call sk_new
        test rax, rax
        jz lx_enfile
        mov rdx, rax
        mov eax, FT_SOCK
        call lx_fnew
        test rax, rax
        jz .nof
        sub rdx, lx_socks - SK_SIZE
        shr edx, 7
        mov [rax + F_TCB], edx
        jmp lx_install
.nof:   mov dword [rdx + SK_WANT], 0
        jmp lx_enfile
.af:    mov rax, -97            ; EAFNOSUPPORT
        ret
.nl:    test edx, edx           ; NETLINK_ROUTE alone: a /proc file of a kind, its
        jnz .af                 ; answer made by lx_pnl when read
        mov eax, FT_PROC
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov qword [rax + F_A], NL_PROC
        mov qword [rax + F_B], 0        ; nothing asked yet
        jmp lx_install

; lx_name: rsi = a sockaddr_un, edx = its length, rdi = where to put the name. A path
; is made whole as lx_find makes it: from the program's folder, and inside the folder
; chroot shut it in, so a jailed program reaches only names in its jail. An abstract
; name (a leading 0) is kept as it is without the 0, so both kinds of X11 names meet.
; lx_dirof: rsi = a socket's name. rax = the entry of the folder it would be in, or 0
; when that folder is missing, so that no server can ever listen there.
lx_dirof:
        lea rdi, [lx_nbuf]
        mov rdx, rdi            ; past the last /
.c:     lodsb
        stosb
        cmp al, '/'
        jne .z
        mov rdx, rdi
.z:     test al, al
        jnz .c
        lea rax, [lx_nbuf + 1]
        cmp rdx, rax
        jbe .yes                ; in /, or an abstract name with no /
        mov byte [rdx - 1], 0
        lea rdi, [lx_nbuf]
        jmp lx_findr            ; a whole path: no chroot again
.yes:   mov eax, 1
        ret

lx_name:
        add rsi, 2
        sub edx, 2
        jle .end
        cmp byte [rsi], 0
        je .abs
        push rdi
        call .c                 ; the path as it came, then made whole in lx_pbuf
        mov rdi, [rsp]
        call lx_find
        pop rdi
        lea rsi, [lx_pbuf]
        mov edx, 256
        jmp .c
.abs:   inc rsi
        dec edx
.c:     mov ecx, 107
.ch:    test edx, edx
        jz .end
        lodsb
        test al, al
        jz .end
        stosb
        dec edx
        dec ecx
        jnz .ch
.end:   mov byte [rdi], 0
        ret

; lx_listener: rsi = a name. rax = the listener with that name, or 0.
lx_listener:
        lea rax, [lx_lsn]
        mov ecx, LX_LSN
.l:     cmp dword [rax + LS_USED], 1    ; 2: a TCP port, which has no name
        jne .n
        lea rdi, [rax + LS_NAME]
        push rsi
.c:     mov dl, [rsi]
        cmp dl, [rdi]
        jne .no
        inc rsi
        inc rdi
        test dl, dl
        jnz .c
        pop rsi
        ret
.no:    pop rsi
.n:     add rax, LS_SIZE
        dec ecx
        jnz .l
        xor eax, eax
        ret

; lx_shutdown: shutdown(fd, how). SHUT_WR or SHUT_RDWR on a TCP connection: no more
; writes, and a FIN once the bytes before it are sent; the other end reads to its end
; and can still answer. SHUT_RD, and a Unix socket, change nothing.
lx_shutdown:
        call lx_fd
        test rax, rax
        jz .badf
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .nsock
        cmp esi, 2
        ja .inval
        mov ecx, [rax + F_TCB]
        test ecx, ecx
        jz .ok                  ; a Unix socket
        test esi, esi
        jz .ok                  ; SHUT_RD
        push rbx
        shl ecx, 7
        lea rbx, [lx_socks + rcx - SK_SIZE]
        mov rax, -107           ; ENOTCONN
        cmp dword [rbx + SK_WANT], SW_CONN
        jne .r
        cmp dword [rbx + SK_ST], TS_EST
        jne .r
        mov eax, [rbx + SK_TX]
        shl eax, 4
        mov dword [lx_chans + rax + CH_W], 0    ; the FIN goes after the bytes
        or dword [rbx + SK_FLAGS], SO_END
        call sk_look
        xor eax, eax
.r:     pop rbx
        ret
.ok:    xor eax, eax
        ret
.badf:  mov rax, -9
        ret
.nsock: mov rax, -88            ; ENOTSOCK
        ret
.inval: mov rax, -22
        ret

lx_bind:                        ; bind(fd, addr, len): listen on a name
        call lx_fd
        test rax, rax
        jz .unix
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .nl
        mov ecx, [rax + F_TCB]
        test ecx, ecx
        jnz net_bind
.unix:  push rbx
        call lx_fd
        test rax, rax
        jz .badf
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .inval
        mov rbx, rax
        lea rdi, [lx_nbuf]
        call lx_name
        lea rsi, [lx_nbuf]
        call lx_listener
        test rax, rax
        jnz .inuse
        lea rax, [lx_lsn]
        xor ecx, ecx
.f:     cmp dword [rax + LS_USED], 0
        je .got
        add rax, LS_SIZE
        inc ecx
        cmp ecx, LX_LSN
        jb .f
        mov rax, -105           ; ENOBUFS
        jmp .out
.got:   mov dword [rax + LS_USED], 1
        mov dword [rax + LS_N], 0
        lea rsi, [lx_nbuf]
        lea rdi, [rax + LS_NAME]
        push rcx
        mov ecx, 108
        rep movsb
        pop rcx
        mov dword [rbx + F_TYPE], FT_LSN
        mov [rbx + F_B], rcx
        call lx_wake            ; someone may wait to connect to this name
        xor eax, eax
        jmp .out
.badf:  mov rax, -9
        jmp .out
.inval: mov rax, -22
        jmp .out
.inuse: mov rax, -98            ; EADDRINUSE
.out:   pop rbx
        ret
.nl:    cmp dword [rax + F_TYPE], FT_PROC       ; a netlink socket has its port id
        jne .unix                               ; already
        cmp dword [rax + F_A], NL_PROC
        jne .unix
        cmp edx, 12             ; a whole sockaddr_nl: the groups it wants news of
        jb .nl0
        mov rcx, rax
        mov rax, -14
        UPTR rsi, .nlr
        mov eax, [rsi + 8]
        mov [rcx + F_NLG], eax
.nl0:   xor eax, eax
.nlr:   ret

lx_listen:                      ; listen(fd, n): a Unix socket listens once bound;
        call lx_fd              ; a TCP socket gets a listener, as a name has
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_SOCK
        jne lx_zero
        mov ecx, [rax + F_TCB]
        test ecx, ecx
        jz lx_zero
        push rbx
        shl ecx, 7
        lea rbx, [lx_socks + rcx - SK_SIZE]
        mov rdx, -22            ; EINVAL: connected, or UDP
        cmp dword [rbx + SK_WANT], SW_NEW
        jne .out
        lea rdx, [lx_lsn]
        xor ecx, ecx
.f:     cmp dword [rdx + LS_USED], 0
        je .got
        add rdx, LS_SIZE
        inc ecx
        cmp ecx, LX_LSN
        jb .f
        mov rdx, -105           ; ENOBUFS
        jmp .out
.got:   mov dword [rdx + LS_USED], 2
        mov dword [rdx + LS_N], 0
        mov [rbx + SK_LS], ecx
        mov dword [rax + F_TYPE], FT_LSN
        mov [rax + F_B], rcx
        call net_port           ; no bind: a port of our own, as Linux gives
        mov dword [rbx + SK_WANT], SW_LSN
        mov byte [lx_spon], 1
        call sk_spares
        call sk_look
        xor edx, edx
.out:   mov rax, rdx
        pop rbx
        ret

lx_accept:
        xor r10d, r10d
lx_accept4:                     ; accept4(fd, addr, addrlen, flags)
        push rbx
        push r12
        push r13
        push r14
        call lx_fd
        test rax, rax
        jz .badf
        cmp dword [rax + F_TYPE], FT_LSN
        jne .inval
        mov rbx, rax
        mov r12, rsi
        mov r13, rdx
        mov r14d, r10d
.again: mov rcx, [rbx + F_B]
        imul rcx, rcx, LS_SIZE
        add rcx, lx_lsn
        mov edx, [rcx + LS_N]
        test edx, edx
        jnz .take
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        call lx_sleep
        jmp .again
.take:  mov rax, [rcx + LS_Q]   ; the oldest waits first
        lea rdi, [rcx + LS_Q]
        lea rsi, [rcx + LS_Q + 8]
        push rcx
        lea ecx, [rdx - 1]      ; the others move up
        rep movsq
        pop rcx
        dec dword [rcx + LS_N]
        mov edx, [rbx + F_TCB]
        test edx, edx
        jz .name
        shl edx, 7
        dec dword [lx_socks + rdx - SK_SIZE + SK_QN]
.name:  test r12, r12
        jz .na
        mov edx, [rax + F_TCB]
        test edx, edx
        jnz .tcp
        mov word [r12], 1       ; AF_UNIX, no name
        test r13, r13
        jz .na
        mov dword [r13], 2
        jmp .na
.tcp:   shl edx, 7              ; AF_INET: who connected
        lea rdx, [lx_socks + rdx - SK_SIZE]
        mov dword [r12], 2
        mov cx, [rdx + SK_RPORT]
        mov [r12 + 2], cx
        mov ecx, [rdx + SK_RIP]
        mov [r12 + 4], ecx
        mov qword [r12 + 8], 0
        test r13, r13
        jz .na
        mov dword [r13], 16
.na:    mov esi, r14d
        call lx_install
        jmp .out
.badf:  mov rax, -9
        jmp .out
.inval: mov rax, -22
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_connect:                     ; connect(fd, addr, len)
        call lx_fd
        test rax, rax
        jz .unix
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .unix
        cmp dword [rax + F_TCB], 0
        jne tcp_connect
.unix:  push rbx
        push r12
        push r13
        push r14
        sub rsp, 112            ; the name, kept here while waiting
        call lx_fd
        test rax, rax
        jz .badf
        cmp dword [rax + F_TYPE], FT_SOCK
        jne .inval
        cmp qword [rax + F_A], 0
        jge .isconn
        mov rbx, rax
        mov rdi, rsp
        call lx_name
        mov r12, [lx_now]       ; wait up to 5 s for the name to appear: a server
        mov rsi, rsp            ; started at the same time may not be listening yet,
        call lx_dirof           ; unless its folder is missing (glibc asks nscd)
        test rax, rax
        jz .look
        add r12, 5000
.look:  mov rsi, rsp
        call lx_listener
        test rax, rax
        jnz .found
        mov rax, -111           ; ECONNREFUSED
        cmp [lx_now], r12
        jae .out
        mov rax, r12
        call lx_nap
        jmp .look
.found: mov r13, rax
        cmp dword [r13 + LS_N], LS_MAX
        jae .busy
        call chan_new           ; client to server
        test eax, eax
        js .busy
        mov r14d, eax
        shl eax, 4
        mov dword [lx_chans + rax + CH_R], 1
        mov dword [lx_chans + rax + CH_W], 1
        call chan_new           ; server to client
        test eax, eax
        js .undo
        mov ecx, eax
        shl ecx, 4
        mov dword [lx_chans + rcx + CH_R], 1
        mov dword [lx_chans + rcx + CH_W], 1
        mov [rbx + F_A], rax
        mov [rbx + F_B], r14
        mov ecx, eax
        mov eax, FT_SOCK        ; the server's end, for accept
        call lx_fnew
        test rax, rax
        jz .nofile
        mov [rax + F_A], r14
        mov [rax + F_B], rcx
        mov edx, [r13 + LS_N]
        mov [r13 + LS_Q + rdx * 8], rax
        inc dword [r13 + LS_N]
        call lx_wake
        xor eax, eax
        jmp .out
.nofile:
        mov rax, [rbx + F_A]    ; no free open file: the socket is not connected, and
        shl eax, 4              ; both channels are free again
        mov qword [lx_chans + rax + CH_R], 0
        mov qword [rbx + F_A], -1
        mov qword [rbx + F_B], -1
.undo:  mov eax, r14d
        shl eax, 4
        mov qword [lx_chans + rax + CH_R], 0
.busy:  mov rax, -11
        jmp .out
.badf:  mov rax, -9
        jmp .out
.isconn:
        mov rax, -106           ; EISCONN
        jmp .out
.inval: mov rax, -22
.out:   add rsp, 112
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_socketpair:                  ; socketpair(domain, type, protocol, fds)
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, r10
        mov r12d, esi
        mov eax, esi
        and eax, 0xf
        cmp eax, 1              ; SOCK_STREAM, or packets kept apart
        setne al
        movzx r15d, al
        call chan_new
        test eax, eax
        js .nf
        mov r13d, eax
        shl eax, 4
        mov dword [lx_chans + rax + CH_R], 1
        mov dword [lx_chans + rax + CH_W], 1
        call chan_new
        test eax, eax
        js .u1
        mov r14d, eax
        shl eax, 4
        mov dword [lx_chans + rax + CH_R], 1
        mov dword [lx_chans + rax + CH_W], 1
        mov eax, FT_SOCK
        call lx_fnew
        test rax, rax
        jz .u2e
        mov [rax + F_A], r13
        mov [rax + F_B], r14
        mov [rax + F_PKT], r15d
        mov esi, r12d
        call lx_install
        test eax, eax
        js .u2
        mov [rbx], eax
        mov eax, FT_SOCK
        call lx_fnew
        test rax, rax
        jz .u3e
        mov [rax + F_A], r14
        mov [rax + F_B], r13
        mov [rax + F_PKT], r15d
        mov esi, r12d
        call lx_install
        test eax, eax
        js .u3
        mov [rbx + 4], eax
        xor eax, eax
        jmp .out
; A step failed: what the steps before it took is given back, or a loop of failed
; calls used up every channel and open file.
.u3e:   mov rax, -23
.u3:    push rax                ; the first socket's fd closes
        mov edi, [rbx]
        call lx_close
        pop rax
.u2:    mov ecx, r14d           ; both channels are free again
        shl ecx, 4
        mov qword [lx_chans + rcx + CH_R], 0
        mov ecx, r13d
        shl ecx, 4
        mov qword [lx_chans + rcx + CH_R], 0
        jmp .out
.u2e:   mov rax, -23
        jmp .u2
.u1:    mov ecx, r13d
        shl ecx, 4
        mov qword [lx_chans + rcx + CH_R], 0
.nf:    mov rax, -23
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_sockname:                    ; getsockname(fd, addr, len): AF_UNIX with no name,
        xor r8d, r8d            ; or a TCP socket's address
        jmp lx_names
lx_peername:                    ; getpeername: the same, of the other end
        mov r8d, 1
lx_names:
        test rsi, rsi
        jz lx_zero
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_PROC
        jne .sock
        cmp dword [rax + F_A], NL_PROC
        je .nl
.sock:  mov eax, [rax + F_TCB]
        test eax, eax
        jnz .tcp
        mov word [rsi], 1
        mov ecx, 2
        jmp .len
.nl:    mov dword [rsi], 16     ; AF_NETLINK: our port id, or the kernel's 0 for
        xor ecx, ecx            ; getpeername
        test r8d, r8d
        jnz .pid
        call nl_pid
        mov ecx, eax
.pid:   mov [rsi + 4], ecx
        mov dword [rsi + 8], 0
        mov ecx, 12
        jmp .len
.tcp:   shl eax, 7
        lea rax, [lx_socks + rax - SK_SIZE]
        mov dword [rsi], 2      ; AF_INET, then the port
        mov qword [rsi + 8], 0
        mov cx, [rax + SK_LPORT]
        mov edi, [lx_ti + TI_ME]
        test r8d, r8d
        jnz .peer
        test dword [rax + SK_FLAGS], SO_LOCAL   ; bound or connected inside this machine
        jnz .lo
        cmp byte [rax + SK_RIP], 127
        jne .in
.lo:    mov edi, 0x0100007F     ; 127.0.0.1
        jmp .in
.peer:
        mov cx, [rax + SK_RPORT]
        mov edi, [rax + SK_RIP]
.in:    mov [rsi + 2], cx
        mov [rsi + 4], edi
        mov ecx, 16
.len:   test rdx, rdx
        jz lx_zero
        mov [rdx], ecx
        jmp lx_zero

lx_setsockopt:                  ; setsockopt(fd, level, name, val, len): nothing, but
        cmp esi, 6              ; how a quiet TCP connection asks whether the other end
        jne lx_zero             ; is there: TCP_KEEPIDLE, TCP_KEEPINTVL and TCP_KEEPCNT
        lea ecx, [rdx - 4]
        cmp ecx, 2
        ja lx_zero
        test r10, r10
        jz lx_zero
        cmp r8d, 4
        jb lx_zero
        push rcx
        call lx_fd
        pop rcx
        test rax, rax
        jz lx_zero
        mov eax, [rax + F_TCB]
        test eax, eax
        jz lx_zero
        mov edx, [r10]
        cmp edx, 1
        jl lx_zero
        cmp edx, 32767
        ja lx_zero
        shl eax, 7
        mov [lx_socks + rax - SK_SIZE + SK_KA + rcx*4], edx
        xor eax, eax
        ret

lx_getsockopt:                  ; getsockopt(fd, level, name, val, len): zeros, but
        test r8, r8             ; a TCP socket's SO_ERROR
        jz lx_zero
        test r10, r10
        jz lx_zero
        cmp edx, 4              ; IP_OPTIONS: none came (sshd ends a connection that
        jne .so                 ; has any, as they can route a reply elsewhere)
        test esi, esi
        jnz .so
        mov dword [r8], 0
        xor eax, eax
        ret
.so:    cmp esi, 1              ; SOL_SOCKET
        jne .zero
        cmp edx, 3              ; SO_TYPE
        je .type
        cmp edx, 4              ; SO_ERROR
        jne .zero
        call lx_fd
        test rax, rax
        jz .zero
        mov eax, [rax + F_TCB]
        test eax, eax
        jz .zero
        shl eax, 7
        mov eax, [lx_socks + rax - SK_SIZE + SK_ERR]
        mov [r10], eax
        mov dword [r8], 4
        xor eax, eax
        ret
.type:  call lx_fd              ; python's TLS asks, and takes a stream only
        test rax, rax
        jz .zero
        mov edx, 1              ; SOCK_STREAM
        mov eax, [rax + F_TCB]
        test eax, eax
        jz .ty
        shl eax, 7
        cmp dword [lx_socks + rax - SK_SIZE + SK_WANT], SW_UDP
        jne .ty
        inc edx                 ; SOCK_DGRAM
.ty:    mov [r10], edx
        mov dword [r8], 4
        xor eax, eax
        ret
.zero:  mov ecx, [r8]
        cmp ecx, 64
        jbe .z
        mov ecx, 64
.z:     mov rdi, r10
        xor eax, eax
        rep stosb
        ret

; ---- The disk: the files programs make, kept over a restart ----
; A disk brick drives the disk: the disk brick QEMU's virtio disk, the usb brick a USB
; stick. This brick asks with DISK, lending the memory to read into or write from, and
; goes on when DONE comes back. The files' place starts either at the disk's first sector
; or at a partition's. Its first sector reads SLOPDISK, then how many bytes of lx_ram are
; in use; lx_ram itself starts 2 MiB in. At start the brick reads it all back before the
; first program runs. Then once a second it writes each 2 MiB piece that changed: the CPU
; marks a piece's page entry dirty whenever anything writes to it, so the brick needs no
; list of what changed. One request at a time; programs run on while the disk works.
; A place with room for two copies (DK_SECTORS2) has two regions: a save writes to the
; one not in use, then the first sector, which names it. A cut before that sector leaves
; the last whole save to load. The first sector also maps the pieces the other region
; lacks (bit 9 of a piece's entry while it runs), and the next save writes them too.

; lx_drive: a disk brick has a disk (n = which, a = its sectors): noted, until this
; brick's own DRIVE with n = 0 says the list is whole. A disk found later is not used.
lx_drive:
        cmp dword [rdi + 4], DK_STORE   ; the store: /dev/store, never the files' disk
        jne .files
        mov rax, [rdi + 8]
        mov [lx_stsize], rax
        ret
.files: cmp dword [rdi + 4], DK_STICK
        jne .list
        mov rax, [rdi + 8]
        mov [lx_sksize], eax    ; /dev/stick reads it, whatever is on it
.list:  cmp byte [lx_dlist], 0
        je lx_dback
        mov ecx, [rdi + 4]
        test ecx, ecx
        jz lx_dpick
        cmp ecx, DK_DRIVES
        ja linux.ret
        mov rax, [rdi + 8]
        mov [lx_drives + rcx * 8 - 8], rax
        mov eax, [rdi + 24]
        mov [lx_downer + rcx * 8 - 8], rax
        ret

; lx_dback: a DRIVE after start, from a disk brick the base started again or swapped in.
; If it is the disk the files were saved to, save every file to it again, then go on
; saving. That is the disk whose brick broke, or, after a save failed, a disk of the
; same size while none is in use.
lx_dback:
        mov ecx, [rdi + 4]
        test ecx, ecx
        jz linux.ret
        cmp ecx, [lx_dlost]
        je .back
        cmp byte [lx_dfail], 0
        je linux.ret
        cmp dword [lx_ddrive], 0
        jne linux.ret
        mov rax, [rdi + 8]
        cmp rax, [lx_dsize]
        jne linux.ret
.back:  mov dword [lx_dlost], 0
        mov [lx_ddrive], ecx
        mov eax, [rdi + 24]
        mov [lx_downer + rcx * 8 - 8], rax
        mov rcx, [lx_ram_used]
        add rcx, 8 + 0x1FFFFF
        shr rcx, 21             ; each piece in use counts as changed
.d:     dec ecx
        js .h
        test byte [lx_rampd + rcx * 8], 1
        jz .d
        or qword [lx_rampd + rcx * 8], 0x40
        jmp .d
.h:     mov qword [lx_dused], -1        ; and so does the first sector
        mov rax, [lx_now]
        inc rax
        mov [lx_dnext], rax     ; the saves start at the next tick
        mov byte [lx_dfail], 0
        lea rsi, [lx_tback]
        mov edx, lx_tback_len
        jmp print
lx_tback:       db "linux: the disk is back, so every file is saved to it again", 10
lx_tback_len    equ $ - lx_tback

; lx_dpick: try the next disk, lowest number first. None left: start the programs, and
; the files they make last until the machine stops.
lx_dpick:
        mov byte [lx_dlist], 0
        mov dword [lx_ddrive], 0
        mov byte [lx_dcr], 0
        mov dword [lx_dhs], 0
        xor ecx, ecx
.n:     inc ecx
        cmp ecx, DK_DRIVES
        ja lx_go
        mov rax, [lx_drives + rcx * 8 - 8]
        test rax, rax
        jz .n
        mov qword [lx_drives + rcx * 8 - 8], 0  ; tried
        mov [lx_ddrive], ecx
        mov [lx_dsize], rax
        mov qword [lx_dbase], 0
        lea r9, [lx_dhead]
; lx_dsec0: read the first sector of the files' place into lx_dsec, then go on at r9.
lx_dsec0:
        lea rax, [lx_dsec]
        call phys
        mov rsi, rax
        mov edx, [lx_dhs]
        mov ecx, 512
        xor eax, eax
; lx_dask: ask the disk. eax = 0 to read, 1 to write; rdx = the first sector of the
; files' place, rsi = the memory (a physical address), ecx = bytes; r9 = where to go on
; when DONE comes, with eax = 0 if it went well.
lx_dask:
        mov [lx_dwhen], r9
        add rdx, [lx_dbase]
        mov r8d, ecx            ; c = the bytes
        mov rcx, rsi            ; b = the memory, the disk's until DONE
        mov esi, [lx_ddrive]
        add esi, esi
        mov edi, DISK
        cmp byte [lx_dcr], 0
        je .n
        add esi, esi            ; a ciphered place: the crypt brick stands in between
        mov edi, VAULT
.n:     or esi, eax             ; n = the disk, and read or write
        jmp send

; lx_done: a disk did what it was asked (n = 0 if it went well, a = which disk). A
; failure nobody waited for means the disk went (a stick pulled out): no more saves.
lx_done:
        cmp dword [rdi + 8], DK_NVME    ; the laptop's own disk: /dev/nvme waits,
        je .own
        cmp dword [rdi + 8], DK_STORE   ; or /dev/store
        je .own
        cmp byte [lx_stwait], 0 ; or /dev/stick, which has the files' disk meanwhile
        je .files
.own:   mov eax, [rdi + 4]
        jmp lx_bdone
.files: cmp byte [lx_braw], 0   ; /dev/boot asked the disk itself
        jne .go
        cmp byte [lx_dcr], 0    ; a ciphered place: the crypt brick asked the disk, and
        jne linux.ret           ; its VDONE is the answer
.go:    mov eax, [rdi + 8]
        cmp eax, [lx_ddrive]
        jne linux.ret
        mov rcx, [lx_dwhen]
        mov qword [lx_dwhen], 0
        mov eax, [rdi + 4]
        test rcx, rcx
        jz .idle
        jmp rcx
.idle:  test eax, eax
        jz linux.ret
lx_doff:
        cmp qword [lx_dnext], 0
        je .q
        mov byte [lx_dfail], 1
        lea rsi, [lx_dgone]
        mov edx, lx_dgone_len
        call print
.q:     mov dword [lx_ddrive], 0
        mov qword [lx_dnext], 0
        mov byte [lx_fbusy], 0
        cmp byte [lx_shold], 0
        je .nh
        mov byte [lx_shold], 0  ; programs waited for a save to be whole: they run again
        call lx_kick
.nh:    mov eax, [lx_saves]
        cmp eax, [lx_swant]
        jb lx_wake              ; a sync waits: it hears the disk failed
        ret

; lx_vdone: the crypt brick did what it was asked, as a disk's DONE says.
lx_vdone:
        cmp byte [lx_dcr], 0
        jne lx_done.go
        ret

; lx_dcopen: the files' place is ciphered: ask the crypt brick to open it. It asks for
; the passphrase, so until it answers the keys typed are no program's.
lx_dcopen:
        mov byte [lx_dlock], 1
        xor ecx, ecx
        lea rax, [lx_dcgot]
.ask:   mov [lx_dwhen], rax     ; rcx = a passphrase to go by (lx_vwrite), 0 to ask
        mov esi, [lx_ddrive]
        mov r8d, [lx_downer + rsi * 8 - 8]      ; c = the brick whose disk it is
        shl esi, 2
        or esi, 2
        mov rdx, [lx_dbase]
        mov edi, VAULT
        jmp send
lx_dcgot:
        mov byte [lx_dlock], 0
%ifdef DESK
        cmp byte [lx_vwait], 0
        je .con
        test eax, eax
        jz .open
        mov ecx, -13            ; the greeter's passphrase was wrong: its write hears
        jmp lx_vend             ; so, and the place waits for the next
.con:
%endif
        test eax, eax
        jnz lx_dpick            ; it stays locked: go on without it
.open:
        mov dword [lx_dhs], 1   ; this brick's own first sector is the second, ciphered
        lea r9, [lx_dchead]
        jmp lx_dsec0
lx_dchead:
        test eax, eax
        jnz lx_dbad
        mov rax, 'SLOPDISK'
        cmp [lx_dsec], rax
        jne lx_dbad
        jmp lx_dload.in

; lx_vwrite: a write to /dev/vault, by the desk's greeter: rdx bytes at rsi, the
; passphrase of the ciphered files. While they wait (lx_vwait) it opens them and loads
; them; later, after a log out, the crypt brick only says if it is the passphrase. The
; write waits for the answer: its length, EACCES for a wrong one, EIO if the files will
; not read, EAGAIN while a save has the disk. Only the greeter may ask; once
; they are open the screen lock's gate, bolt-auth, may too. Making the keys for a guess
; keeps the CPU busy, so no other program may.
lx_vwrite:
%ifdef DESK
        mov rcx, [lx_cur]
        test dword [rcx + P_FLAGS], 8
        jnz .may
        cmp byte [lx_vwait], 0
        jne lx_vask.acc
        push rsi
        lea rsi, [rcx + P_EXE]
        lea rdi, [lx_vgate]
        mov ecx, LX_VGATE
        cld
        repe cmpsb
        pop rsi
        jne lx_vask.acc
.may:
%else
        ret                     ; only the desk has the greeter
%endif
; lx_vask: the crypt brick is asked about the passphrase at rsi, rdx bytes, and the
; program waits for the answer. rax = the bytes, or an error.
lx_vask:
        test rdx, rdx
        jz lx_einval
        cmp rdx, 63
        ja .acc                 ; longer than any the crypt brick takes
        cmp dword [lx_ddrive], 0
        je .eio
        cmp byte [lx_vbusy], 0
        jne lx_eagain
        cmp byte [lx_vwait], 0
        jne .late
        cmp qword [lx_dnext], 0
        je .eio                 ; the disk went
        cmp byte [lx_fbusy], 0
        jne lx_eagain
        jmp .take
.late:  cmp qword [lx_ram_used], 0      ; a file made meanwhile: the load would lose it
        jne .eio
.take:  push rdx
        mov [lx_vpw], dl
        lea rdi, [lx_vpw + 1]
        mov ecx, edx
        cld
        rep movsb
        mov byte [lx_vbusy], 1
        mov dword [lx_vres], 0
        lea rax, [lx_vpw]
        call phys
        mov rcx, rax
        lea rax, [lx_dcgot]
        cmp byte [lx_vwait], 0
        jne .send
        mov byte [lx_fbusy], 1  ; no save starts while the answer is waited for
        mov qword [lx_fbown], 0 ; held by no program's disk call
        lea rax, [lx_vchk]
.send:  call lx_dcopen.ask
.w:     cmp dword [lx_vres], 0
        jne .got
        call lx_sleep
        jmp .w
.got:   pop rax
        movsxd rcx, dword [lx_vres]
        test rcx, rcx
        cmovs rax, rcx
        ret
.acc:   mov rax, -13            ; EACCES
        ret
.eio:   mov rax, -5             ; EIO
        ret
lx_vgate: db "/usr/local/bin/bolt-auth", 0
LX_VGATE equ $ - lx_vgate
; lx_vchk: the crypt brick said if the passphrase written is the open place's.
lx_vchk:
        mov byte [lx_fbusy], 0
        mov ecx, 1
        test eax, eax
        jz lx_vend
        mov ecx, -13
; lx_vend: the greeter's write hears ecx, and the passphrase goes from this brick.
lx_vend:
        mov [lx_vres], ecx
        mov byte [lx_vbusy], 0
        lea rdi, [lx_vpw]
        mov ecx, 64
        xor eax, eax
        cld
        rep stosb
        jmp lx_wake

; lx_dmark: ZF = 1 if lx_dsec starts with a files' place's mark; lx_dcr says which.
lx_dmark:
        mov byte [lx_dcr], 0
        mov rax, 'SLOPDISK'
        cmp [lx_dsec], rax
        je .r
        mov rax, 'SLOPCRPT'
        cmp [lx_dsec], rax
        jne .r
        mov byte [lx_dcr], 1
        mov byte [lx_hwlock], 1 ; and the hardware files need its passphrase from now on
.r:     ret

; lx_fault: the base unplugged a brick (n = why, a = which, b = where). Say so on the
; console. If it was the brick with the disk in use, that disk failed: what waits for
; its DONE hears so, and the saves stop, so a sync or a reboot does not wait forever.
; lx_fault: a brick broke; the base said so on the console. If it was the disk brick, the
; disk is lost, or comes back when the base started the brick again.
lx_fault:
%ifdef screen_id
        cmp dword [rdi + 8], screen_id
        je lx_scfault
%endif
%ifdef sound_id
        cmp dword [rdi + 8], sound_id
        je lx_sdfault
%endif
%ifdef tcpip_id
        cmp dword [rdi + 8], tcpip_id
        je lk_fault
%endif
%ifdef timer_id
        cmp dword [rdi + 8], timer_id
        je lx_tmfault
%endif
%ifdef gpu_id
        cmp dword [rdi + 8], gpu_id
        je lx_gfault
%endif
        mov eax, [rdi + 8]
        cmp eax, [lx_bwho]
        je lx_btfault
        mov ecx, [lx_ddrive]
        test ecx, ecx
        jz linux.ret
        mov eax, [rdi + 8]
%ifdef crypt_id
        cmp eax, crypt_id       ; the crypt brick broke: its keys went with it, so a
        jne .own                ; ciphered place is as a disk that went
        cmp byte [lx_dcr], 0
        jne .dead
.own:
%endif
        cmp eax, [lx_downer + rcx * 8 - 8]
        jne linux.ret
        cmp dword [rdi + 24], 0 ; started again: its DRIVE brings the disk back
        je .dead
        mov [lx_dlost], ecx
.dead:  mov rcx, [lx_dwhen]     ; as if its DONE said it failed
        mov qword [lx_dwhen], 0
        mov eax, 1
        test rcx, rcx
        jz lx_doff
        jmp rcx

; lx_gfault: the graphics chip's brick broke. Each batch on its way ends as one whose
; engine stood still, or every wait for it lasted for ever. Nothing the chip may still
; read is freed after that (lx_gleak).
lx_gfault:
        push rbx
        lea rbx, [lx_gqs]
.q:     cmp dword [rbx + G_BUSY], 0
        je .n
        sub rsp, 16
        mov dword [rsp + 4], 2
        mov rax, rbx
        lea rcx, [lx_gqs]
        sub rax, rcx
        shr rax, 4
        mov [rsp + 8], eax
        mov eax, [rbx + G_B]
        mov [rsp + 12], eax
        mov rdi, rsp
        call lx_gdone
        add rsp, 16
.n:     add rbx, 16
        lea rax, [lx_gqs + GP_CTXS * 16]
        cmp rbx, rax
        jb .q
        pop rbx
        ret

; lx_scfault: the screen brick broke. Started again, it shows text; the picture a program
; showed and the pointer go to it once more.
lx_scfault:
        cmp dword [rdi + 24], 0
        je .r                   ; out for good
        mov edi, [lx_fbshown]
        test edi, edi
        jz .r                   ; no program draws the screen
        call lx_show
        jmp lx_dcursor.say
.r:     ret

; lx_tmfault: the timer brick broke. Started again, it counts from 0, so what it sends
; from now on goes on top of the last time it gave: the clock never runs back.
lx_tmfault:
        mov rax, [lx_now]
        mov [lx_tbase], rax
        mov [lx_tlast], rax
        ret

; lx_btfault: the laptop's brick broke, and the battery's files went with it. Started
; again, it says BATTERY anew, after this FAULT.
lx_btfault:
        mov byte [lx_bflag], 0
        jmp lx_wake

; lx_pbricks: /proc/bricks: a line per brick, in the order they hear a message, with why
; the base unplugged it if it did.
lx_pbricks:
        push rbx
        xor ebx, ebx
.b:     mov ecx, ebx
        xor r8d, r8d            ; started again and running: its last fault, then so
        cmp byte [unplugged + rbx], 0
        jne .w
        movzx r8d, byte [restarts + rbx]
.w:     call brick_why
        mov al, 10
        stosb
        inc ebx
        cmp ebx, NBRICKS
        jb .b
        pop rbx
        ret

; lx_probetxt: /dev/probe as text at rdi: whether the timing is on and the CPU's clock,
; then a line for each brick and each message type that had messages. rdi = its end.
lx_probetxt:
        push rbx
        push r12
        push r13
        lea rsi, [lx_pb_off]
        cmp byte [pr_on], 0
        je .head
        lea rsi, [lx_pb_on]
.head:  call lx_cat
        xor eax, eax            ; the clock's MHz (CPUID 0x16), 0 if the CPU does not say
        cpuid
        cmp eax, 0x16
        mov r13d, 0
        jb .mhz
        mov eax, 0x16
        cpuid
        mov r13d, eax
.mhz:   lea rsi, [lx_pb_tsc]
        test r13d, r13d
        jz .say
        lea rsi, [lx_pb_clk]
        call lx_cat
        mov eax, r13d
        call lx_dec
        lea rsi, [lx_pb_mhz]
.say:   call lx_cat
        xor ebx, ebx            ; the bricks, in brick_names's order
        lea r12, [brick_names]
.b:     cmp ebx, NBRICKS
        jae .types
        lea rax, [rbx + rbx * 2]
        lea rcx, [pr_brick]
        lea rcx, [rcx + rax * 8]
        movzx edx, byte [r12]
        lea rsi, [r12 + 1]
        lea r12, [rsi + rdx]
        inc ebx
        cmp qword [rcx], 0
        je .b
        push rcx
        mov ecx, edx
        rep movsb
        pop rcx
        call .nums
        lea rsi, [lx_pb_most]
        call lx_cat
        mov rax, [rcx + 16]
        call .time
        mov al, 10
        stosb
        jmp .b
.types: xor ebx, ebx            ; then each message type
.t:     mov eax, ebx
        shl eax, 4
        lea rcx, [pr_kind]
        add rcx, rax
        cmp qword [rcx], 0
        je .tn
        lea rsi, [lx_kinds + rbx * 8]
        mov edx, 8
.tc:    lodsb
        cmp al, ' '
        je .tnum
        stosb
        dec edx
        jnz .tc
.tnum:  call .nums
        mov al, 10
        stosb
.tn:    inc ebx
        cmp ebx, 40
        jb .t
        pop r13
        pop r12
        pop rbx
        ret
.nums:  mov eax, ': '           ; ": N messages, T each", from rcx's messages and ticks
        stosw
        mov rax, [rcx]
        call .dec
        lea rsi, [lx_pb_msgs]
        call lx_cat
        mov rax, [rcx + 8]
        xor edx, edx
        div qword [rcx]
        call .time
        lea rsi, [lx_pb_each]
        jmp lx_cat
.time:  test r13d, r13d         ; rax ticks: in ns when the clock is known, else ticks
        jz .tick
        imul rax, rax, 1000
        xor edx, edx
        div r13
        call .dec
        mov eax, ' ns'
        stosd
        dec rdi
        ret
.tick:  call .dec
        lea rsi, [lx_pb_ticks]
        jmp lx_cat
.dec:   push rcx                ; rax in decimal, at most 4294967295
        mov ecx, -1
        cmp rax, rcx
        cmova rax, rcx
        call lx_dec
        pop rcx
        ret
lx_pb_on:    db "probe: on", 0
lx_pb_off:   db "probe: off", 0
lx_pb_clk:   db ", the clock at ", 0
lx_pb_mhz:   db " MHz", 10, 0
lx_pb_tsc:   db ", times in the clock's ticks", 10, 0
lx_pb_msgs:  db " messages, ", 0
lx_pb_each:  db " each", 0
lx_pb_most:  db ", at most ", 0
lx_pb_ticks: db " ticks", 0
lx_kinds:    db "START   KEY     TEXT    CLEAR   IRQ     FAULT   RESUME  SIZE    "
             db "TICK    SCAN    PICTURE MOUSE   DONE    DISK    DRIVE   SOUND   "
             db "ROOM    FRAME   WIRE    SENT    POINTER VAULT   VDONE   NETS    "
             db "SWAP    BATTERY LOOK    CLOCK   VOLUME  LIGHT   LINK    CORE    "
             db "GPU     ?       ?       ?       ?       ?       ?       ?       "

; lx_plog: /proc/log: what the base and the bricks printed, the last KLOG bytes, oldest
; first, without the CRs.
lx_plog:
        mov rcx, [klog_end]
        xor edx, edx
        cmp rcx, KLOG
        jbe .b
        lea rdx, [rcx - KLOG]
.b:     cmp rdx, rcx
        jae .r
        mov eax, edx
        and eax, KLOG - 1
        mov al, [klog + rax]
        inc rdx
        cmp al, 13
        je .b
        stosb
        jmp .b
.r:     ret

; lx_dhead: the disk's first sector came. It has the mark, or a table of partitions to
; look through; else, or if it will not read, the next disk.
lx_dhead:
        test eax, eax
        jnz lx_dpick
        call lx_dmark
        jne .mbr
        mov rax, [lx_dsize]
        mov [lx_dplace], rax
        cmp rax, DK_SECTORS
        jae lx_dload
        jmp lx_dpick
.mbr:   cmp word [lx_dsec + 510], 0xAA55
        jne lx_dpick
        lea rsi, [lx_dsec + 446]
        lea rdi, [lx_dparts]
        mov ecx, 8
        cld
        rep movsq               ; kept: the next read overwrites it
        mov dword [lx_dpart], 0
; lx_dtry: the next partition big enough for the files, inside the disk: read its first
; sector. None left: the next disk.
lx_dtry:
        mov eax, [lx_dpart]
        cmp eax, 4
        jae lx_dpick
        inc dword [lx_dpart]
        shl eax, 4
        cmp byte [lx_dparts + rax + 4], 0       ; its type, 0 for an empty entry
        je lx_dtry
        mov ecx, [lx_dparts + rax + 8]  ; where it starts
        mov edx, [lx_dparts + rax + 12] ; and its sectors
        cmp rdx, DK_SECTORS
        jb lx_dtry
        mov [lx_dplace], rdx
        add rdx, rcx
        cmp rdx, [lx_dsize]
        ja lx_dtry
        mov [lx_dbase], rcx
        lea r9, [lx_dpmark]
        jmp lx_dsec0
lx_dpmark:
        test eax, eax
        jnz lx_dpick
        call lx_dmark
        jne lx_dtry

; lx_dload: the files' place is found: read back the pieces its bytes in use fill.
lx_dload:
        cmp byte [lx_dcr], 0
%ifdef DESK
        je .in
        mov byte [lx_vwait], 1  ; ciphered: the greeter asks for the passphrase and
        jmp lx_go               ; writes it to /dev/vault, which opens them (lx_vwrite)
%else
        jne lx_dcopen
%endif
.in:    mov rax, [lx_dsec + 8]  ; the bytes in use
        mov rcx, LX_RAM - 8
        cmp rax, rcx
        ja lx_dbad
        mov [lx_dused], rax
        cmp qword [lx_dplace], DK_SECTORS2
        setae byte [lx_dpp]
        xor eax, eax
        cmp dword [lx_dsec + 16], 2     ; 0: one region (old, or new); else 1 + the region
        ja lx_dbad
        jne .r0
        cmp byte [lx_dpp], 0    ; region 2 on a place with room for one: the saves would
        je lx_dbad              ; write past its end
        mov eax, DK_REG
.r0:    mov [lx_droff], rax
        mov dword [lx_fp], 0
        xor eax, eax
lx_dpiece:                      ; the last piece came (eax = 0): on to the next
        test eax, eax
        jnz lx_dbad
        mov rax, [lx_dused]
        add rax, 8 + 0x1FFFFF
        shr rax, 21             ; the pieces they fill
        cmp [lx_fp], eax
        jae .all
        call lx_chunk
        test rax, rax
        jz lx_dbad
        mov ecx, [lx_fp]
        inc dword [lx_fp]
        lea rdx, [rax + 0x83]   ; present, writable, 2 MiB
        cmp dword [lx_dsec + 16], 0
        je .lacks               ; one region till now: the other has none of it
        cmp dword [lx_dsec + 20], 0
        jne .lacks              ; a save to the other was cut short: none of it counts
        bt [lx_dsec + 24], ecx
        jnc .set
.lacks: or rdx, 0x200           ; the region not in use lacks it
.set:   mov [lx_rampd + rcx * 8], rdx
        mov rsi, rax
        lea rdx, [rcx + 1]
        shl rdx, 12             ; piece i starts at sector (i + 1) * 4096
        add rdx, [lx_droff]     ; in the region in use
        mov ecx, 0x200000
        xor eax, eax
        lea r9, [lx_dpiece]
        jmp lx_dask
.all:   mov rax, [lx_dused]
        mov [lx_ram_used], rax
        cmp dword [lx_dsec + 296], 0
        je .tidy
        call lx_dnote
.tidy:  call lx_dtidy
        mov rax, [lx_now]
        add rax, 1000
        mov [lx_dnext], rax
%ifdef DESK
        cmp byte [lx_vwait], 0
        je lx_go
        mov byte [lx_vwait], 0  ; opened late, by the greeter: /etc/rc starts now, and
        call lx_rcgo            ; the greeter's write hears it went well
        mov ecx, 1
        jmp lx_vend
%else
        jmp lx_go
%endif
lx_dbad:                        ; it does not fit, or will not read: leave it be,
        mov dword [lx_ddrive], 0
        xor ecx, ecx            ; the pieces read so far go back: their bytes would
.gv:    mov rdx, [lx_rampd + rcx * 8]   ; follow the first new file as if they were files
        test rdx, rdx
        jz .gn
        mov qword [lx_rampd + rcx * 8], 0
        shr rdx, 21
        and edx, 0x7FFFFFF
        bts [lx_free], rdx
        mov rax, rcx
        shl rax, 21
        mov rdx, lx_ram
        invlpg [rax + rdx]
.gn:    inc ecx
        cmp ecx, LX_RAM >> 21
        jb .gv
        mov qword [lx_ram_used], 0
        inc qword [lx_fmoved]   ; what lx_find kept of the pieces is old
        inc qword [lx_fnamed]
        mov rax, lx_ram         ; and start with no files made
        mov qword [rax], 0
        lea rsi, [lx_nodisk]
        mov edx, lx_nodisk_len
        call print
%ifdef DESK
        cmp byte [lx_vwait], 0
        je lx_go
        mov byte [lx_vwait], 0  ; the greeter's passphrase opened them, and they will
        call lx_rcgo            ; not read: its write hears so, and /dev/vault is gone
        mov ecx, -5
        jmp lx_vend
%else
        jmp lx_go
%endif

; lx_flush: save what changed since the last time, unless the last save still runs.
lx_flush:
        cmp byte [lx_fbusy], 0
        jne linux.ret
%ifdef TEST
        cmp byte [lx_dhold], 1  ; test/run.sh holds the saves
        je linux.ret
%endif
        mov byte [lx_fbusy], 1
        mov qword [lx_fbown], 0 ; the timed save: no program's disk call holds it
        mov dword [lx_fp], 0
        mov eax, 0x40           ; the pieces to write: those that changed and, with two
        mov rcx, [lx_ram_used]  ; regions, those the region written to lacks, when anything
        cmp rcx, [lx_dused]     ; changed at all
        jne .all
        add rcx, 8 + 0x1FFFFF
        shr rcx, 21
.c:     dec ecx
        js .m
        test byte [lx_rampd + rcx * 8], al
        jz .c
.all:   call lx_dchk            ; only now, with something to save: at rest this walk
        mov eax, 0x40           ; of every file's header ran once a second
        cmp byte [lx_dpp], 0
        je .m
        mov eax, 0x240
.m:     mov [lx_dnow], eax
        mov rax, [lx_droff]     ; the region to write to: the one not in use, with two
        cmp byte [lx_dpp], 0
        je .t
        xor eax, DK_REG
.t:     mov [lx_dtoff], rax
        xor eax, eax
; lx_fnext: the last piece went (eax = 0): write the next piece of lx_ram that changed,
; from piece lx_fp on, then the first sector if the bytes in use changed.
lx_fnext:
        test eax, eax
        jnz lx_doff             ; it failed: no more saves
%ifdef TEST
        cmp byte [lx_dslow], 1  ; test/run.sh: the save waits after its first piece
        jne .ns
        cmp byte [lx_dwrote], 0
        je .ns
        mov byte [lx_dslow], 2
        lea rsi, [lx_tslow]
        mov edx, lx_tslow_len
        jmp print
.ns:
%endif
        push rbx
        push r12
        mov ebx, [lx_fp]
.p:     mov r12, [lx_ram_used]
        add r12, 8 + 0x1FFFFF
        shr r12, 21             ; the pieces in use
        cmp ebx, r12d
        jae .head
        mov rax, [lx_rampd + rbx * 8]
        inc ebx
        test eax, [lx_dnow]     ; dirty (written to since its last save), or lacking
        jz .p
        cmp byte [lx_dpp], 0    ; before the first piece goes to the region not in use, the
        je .nm                  ; first sector says a save to it began. If the power goes
        cmp dword [lx_dsec + 20], 0 ; now, that region has pieces newer than the one in
        jne .nm                 ; use, and the next start must not take it for a copy
        dec ebx
        mov dword [lx_dsec + 20], 1
        lea rax, [lx_dsec]
        call phys
        mov rsi, rax
        mov edx, [lx_dhs]
        mov ecx, 512
        mov [lx_fp], ebx
        pop r12
        pop rbx
        mov eax, 1
        lea r9, [lx_fnext]
        jmp lx_dask
.nm:
        mov rcx, rax            ; after this save the other region lacks it if it changed
        and rcx, ~0x240
        test al, 0x40
        jz .cl
        cmp byte [lx_dpp], 0
        je .cl
        or rcx, 0x200
.cl:    mov [lx_rampd + rbx * 8 - 8], rcx
        mov rdi, rbx
        shl rdi, 21
        mov rcx, lx_ram - 0x200000
        invlpg [rdi + rcx]      ; so the next write marks it again
        mov rsi, 0x000FFFFFFFE00000
        and rsi, rax            ; where it is in memory
        mov rdx, rbx
        shl rdx, 12             ; piece i starts at sector (i + 1) * 4096
        add rdx, [lx_dtoff]
        mov byte [lx_dwrote], 1
        mov ecx, 0x200000
        jmp .put
.head:  mov rax, [lx_ram_used]  ; the first sector, once, when a piece went or the bytes
        cmp byte [lx_dwrote], 0 ; in use changed
        jne .hd
        cmp rax, [lx_dused]
        je .end
.hd:    cmp byte [lx_shold], 0  ; programs ran while the pieces went, so one written
        jne .hw                 ; early may have changed since: the disk would have the
        xor ecx, ecx            ; files at two moments, and a file that moved would be
.hs:    cmp ecx, r12d           ; there twice or not at all. Those pieces go again, and
        jae .hw                 ; no program runs until the first sector is written
        test byte [lx_rampd + rcx * 8], 0x40
        jnz .again
        inc ecx
        jmp .hs
.again: mov byte [lx_shold], 1
        mov dword [lx_dnow], 0x40
        xor ebx, ebx
        jmp .p
.hw:    mov rax, [lx_ram_used]
        mov byte [lx_dwrote], 0
        mov [lx_dused], rax
        mov [lx_dsec + 8], rax
        mov rax, [lx_dtoff]     ; it names the region just written
        mov [lx_droff], rax
        xor ecx, ecx
        cmp byte [lx_dpp], 0
        je .fmt
        cmp rax, 1              ; 1 for the first region, 2 for the second
        sbb ecx, -2
.fmt:   mov [lx_dsec + 16], ecx
        mov dword [lx_dsec + 20], 0     ; this save is whole
        call lx_dlacks
        lea rax, [lx_dsec]
        call phys
        mov rsi, rax
        mov edx, [lx_dhs]
        mov ecx, 512
.put:   mov [lx_fp], ebx
        pop r12
        pop rbx
%ifdef TEST
        cmp byte [lx_dhold], 3  ; one piece of this save went: the power goes now
        je lx_dpower
        cmp byte [lx_dhold], 2
        jne .go
        inc byte [lx_dhold]
.go:
%endif
        mov eax, 1              ; write
        lea r9, [lx_fnext]
        jmp lx_dask
.end:   mov byte [lx_fbusy], 0
        pop r12
        pop rbx
        cmp byte [lx_shold], 0
        je .rel
        mov byte [lx_shold], 0  ; the save is whole: the programs run again
        call lx_kick
.rel:
%ifdef TEST
        cmp byte [lx_dslow], 3
        jne .tw
        mov byte [lx_dslow], 0
        mov byte [lx_dhold], 1
        lea rsi, [lx_tslow2]
        mov edx, lx_tslow2_len
        call print
.tw:
%endif
        inc dword [lx_saves]
        mov eax, [lx_saves]
        cmp eax, [lx_swant]
        jb lx_flush             ; a sync waits for a save that starts after this one
        je lx_wake              ; the last save a sync waits for: they look again
        ret

; lx_dlacks: the first sector's map of the pieces the region not in use lacks: bit i
; for piece i, from bit 9 of its entry.
lx_dlacks:
        cld
        lea rdi, [lx_dsec + 24]
        xor eax, eax
        mov ecx, LX_PCS / 64
        rep stosq
        xor ecx, ecx
.p:     test dword [lx_rampd + rcx * 8], 0x200
        jz .n
        bts [lx_dsec + 24], ecx
.n:     inc ecx
        cmp ecx, LX_RAM >> 21
        jb .p
        ret

%ifdef TEST
; lx_dpower: test/run.sh cut the power one piece into a save: the saves stop there.
lx_dpower:
        mov byte [lx_dhold], 0
        lea rsi, [lx_tpower]
        mov edx, lx_tpower_len
        call print
        jmp lx_doff
lx_tpower:      db "linux: test: the power goes now, one piece into a save", 10
lx_tpower_len   equ $ - lx_tpower
lx_tslow:       db "linux: test: one piece of a save went, and the rest waits", 10
lx_tslow_len    equ $ - lx_tslow
lx_tslow2:      db "linux: test: that save is whole, and no save follows", 10
lx_tslow2_len   equ $ - lx_tslow2
%endif

; lx_dent: is the entry at rsi whole? eax = 0 if so, else the check it fails: 1 its length
; is not 8-aligned, 2 it is shorter than a header, 3 it goes past the bytes in use, 4 its
; header's size is wrong, 5 it has more bytes than room, 6 it has a name and is no file
; and no folder (programs make nothing else, and an alias or a device from the disk would
; let its writer reach the base's memory). rcx = its length. Changes rax rcx.
lx_dent:
        push rdx
        mov rcx, [rsi]
        mov eax, 1
        test cl, 7
        jnz .r
        inc eax
        cmp rcx, RAM_HDR
        jb .r
        inc eax
        mov rdx, lx_ram
        add rdx, [lx_ram_used]
        sub rdx, rsi
        cmp rcx, rdx
        ja .r
        inc eax
        cmp dword [rsi + 20], RAM_HDR
        jne .r
        inc eax
        lea rdx, [rcx - RAM_HDR]
        cmp [rsi + 8], rdx
        ja .r
        inc eax
        cmp byte [rsi + 24], 0
        je .ok
        mov edx, [rsi + 16]
        cmp edx, DIR
        je .ok
        and edx, ~0o777
        cmp edx, 0x8000
        jne .r
.ok:    xor eax, eax
.r:     pop rdx
        ret

; lx_dwhat: say "<r8> X of Y fails check N: W W W": where the entry at rsi is in the
; list, the bytes in use, the check it fails (eax, as lx_dent counts) and its first three
; words. Changes rax rcx rdx rsi rdi r8-r11.
lx_dwhat:
        push rbx
        push r12
        mov rbx, rsi
        mov r12d, eax
        cld
        lea rdi, [lx_line]
        mov rsi, r8
        call lx_cat
        mov rax, rbx
        mov rcx, lx_ram
        sub rax, rcx
        mov ecx, 9
        call lx_hex
        lea rsi, [lx_dw1]
        call lx_cat
        mov rax, [lx_ram_used]
        mov ecx, 9
        call lx_hex
        lea rsi, [lx_dw2]
        call lx_cat
        lea eax, [r12 + '0']
        stosb
        mov ax, ': '
        stosw
        mov rax, [rbx]
        mov ecx, 16
        call lx_hex
        mov rax, lx_ram         ; the next two words, if they are inside the bytes in use
        add rax, [lx_ram_used]
        sub rax, rbx
        cmp rax, 24
        jb .nl
        mov al, ' '
        stosb
        mov rax, [rbx + 8]
        mov ecx, 16
        call lx_hex
        mov al, ' '
        stosb
        mov rax, [rbx + 16]
        mov ecx, 16
        call lx_hex
.nl:    mov al, 10
        stosb
        lea rsi, [lx_line]
        mov rdx, rdi
        sub rdx, rsi
        pop r12
        pop rbx
        jmp print

; lx_dchk: before a save: is the list whole in memory? If an entry is not, say so, once,
; and note it in the first sector (the entry's place at 288, the check at 296), which this
; save writes. The next start reads the note: damage that was in memory came from this
; brick's own code, and damage with no note from the save, the disk or the load.
; One read of each file's header per save; nothing when no file changed.
lx_dchk:
        cmp dword [lx_dsec + 296], 0
        jne .q
        push rsi                ; lx_flush changes only rax and rcx around this: its
        push rdi                ; callers go on with the rest
        push rdx
        push r8
        push r9
        push r10
        push r11
        mov rsi, lx_ram
.e:     mov rax, lx_ram
        add rax, [lx_ram_used]
        cmp rsi, rax
        jae .r
        cmp qword [rsi], 0
        je .r
        call lx_dent
        test eax, eax
        jnz .bad
        add rsi, rcx
        jmp .e
.bad:   mov [lx_dsec + 296], eax
        mov rdx, rsi
        mov rcx, lx_ram
        sub rdx, rcx
        mov [lx_dsec + 288], rdx
        lea r8, [lx_dinmem]
        call lx_dwhat
.r:     pop r11
        pop r10
        pop r9
        pop r8
        pop rdx
        pop rdi
        pop rsi
.q:     ret

; lx_dnote: the first sector says the list was damaged in memory when it was saved: say
; so, and forget it.
lx_dnote:
        cld
        lea rdi, [lx_line]
        lea rsi, [lx_dnotem]
        call lx_cat
        mov rax, [lx_dsec + 288]
        mov ecx, 9
        call lx_hex
        lea rsi, [lx_dw2]
        call lx_cat
        mov eax, [lx_dsec + 296]
        add al, '0'
        stosb
        mov al, 10
        stosb
        mov qword [lx_dsec + 288], 0
        mov dword [lx_dsec + 296], 0
        lea rsi, [lx_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; lx_dtidy: after a load, drop the places files left behind (removed, renamed, or
; moved to grow) and the files made under /tmp and /dev/shm, and let a file a program made hide
; the built-in file of the same name. A save cut short (the power went) can leave an entry
; that makes no sense: the list ends before it, so the files saved after it are lost but
; the brick does not break.
lx_dtidy:
        push rbx
        xor ebx, ebx            ; the last file with a name that stays
        cld
        mov rsi, lx_ram
        mov rdi, rsi
.e:     mov rax, lx_ram         ; the list ends at the bytes in use. The 0 after them is
        add rax, [lx_ram_used]  ; not read: a piece with no memory is never saved, and when
        cmp rsi, rax            ; the 0 lies in one, a ciphered place gives random bytes
        jae .end                ; there (0.0.360 and 0.0.361 called that a damaged file)
        mov rcx, [rsi]
        test rcx, rcx
        jz .end
        call lx_dent            ; a whole entry? (eax = 0)
        test eax, eax
        jnz .bad
        lea rdx, [rsi + rcx]
        cmp byte [rsi + 24], 0
        je .gone
        cmp dword [rsi + 24], '/tmp'
        jne .shm
        cmp byte [rsi + 28], '/'
        je .drop
.shm:   mov rax, '/dev/shm'
        cmp [rsi + 24], rax
        jne .keep
        cmp byte [rsi + 32], '/'
        je .drop
.keep:  mov rax, [rsi + 8]      ; a file that landed in the room of a larger one that
        add rax, 4095           ; went kept all of that room: it keeps what its bytes
        and rax, -4096          ; need, and the rest goes back
        add rax, RAM_HDR
        cmp rax, rcx
        jae .fits
        mov rcx, rax
        mov [rsi], rax
.fits:  cmp byte [rsi + 24], 0
        je .nn
        mov rbx, rdi
.nn:    cmp rsi, rdi
        je .same
        rep movsb
        mov rsi, rdx
        jmp .e
.same:  add rdi, rcx
        mov rsi, rdx
        jmp .e
.gone:  cmp dword [rsi + 16], TOMB      ; a built-in that went stays gone
        je .keep
.drop:  mov rsi, rdx
        jmp .e
.bad:   push rax                ; say where it is and what is wrong with it
        push rsi
        push rdi
        lea r8, [lx_dondisk]
        call lx_dwhat
        pop rdi
        pop rsi
        pop rax
        cmp eax, 4
        jb .cut                 ; its length makes no sense: where the next one starts is not known
        mov rcx, [rsi]          ; its length does: it alone goes, and the next ones load
        lea rdx, [rsi + rcx]
        push rdi
        push rdx
        push rsi
        lea rsi, [lx_dskip]
        mov edx, lx_dskip_len
        call print
        pop rsi
        add rsi, 24             ; its name, as far as it is plain text
        xor edx, edx
.sn:    mov al, [rsi + rdx]
        cmp al, ' '
        jb .sp
        cmp al, '~'
        ja .sp
        inc edx
        cmp edx, 255
        jb .sn
.sp:    call print
        lea rsi, [lx_dlast + lx_dlast_len]
        mov edx, 1
        call print
        pop rdx
        pop rdi
        jmp .drop
.cut:   mov qword [rdi], 0      ; the list ends here; all after it is zeroed and given back
        push rdi
        lea rsi, [lx_dcut]
        mov edx, lx_dcut_len
        call print
        test rbx, rbx
        jz .cq
        lea rsi, [lx_dlast]     ; say where: the name of the last whole file before it
        mov edx, lx_dlast_len
        call print
        lea rsi, [rbx + 24]
        xor edx, edx
.ln:    cmp byte [rsi + rdx], 0
        je .lp
        inc edx
        cmp edx, 255
        jb .ln
.lp:    call print
        lea rsi, [lx_dlast + lx_dlast_len]
        mov edx, 1
        call print
.cq:    pop rdi
.end:   mov rcx, lx_ram         ; the list ends at rdi, whatever the first sector says:
        mov rsi, rcx            ; what follows in the pieces read is zeroed, as a new file
        add rsi, [lx_ram_used]  ; expects of the room it lands in (a prepared disk could
        mov rax, rdi            ; hide entries there). Only words not zero are written,
        sub rax, rcx            ; so a clean piece does not count as changed
        mov [lx_ram_used], rax
        mov rdx, lx_ram
        sub rsi, rdx
        lea rcx, [rsi + 8 + 0x1FFFFF]
        and rcx, -0x200000      ; the end of the pieces read, from lx_ram
.zr:    cmp rax, rcx
        jae .zd
        cmp qword [rdx + rax], 0
        je .zn
        mov qword [rdx + rax], 0
.zn:    add rax, 8
        jmp .zr
.zd:    add rcx, rdx
        lea rdi, [rdi + 8]      ; and the pieces wholly past it go back
        call lx_give
.hide:  inc qword [lx_fmoved]   ; a load: what lx_find kept is old
        inc qword [lx_fnamed]
        mov rsi, lx_ram         ; each file made...
.f:     cmp qword [rsi], 0
        je .r
        lea rbx, [lx_files]     ; ...against each built-in one
.b:     mov rax, lx_ram
        cmp rbx, rax
        je .fn
        lea rdi, [rbx + 25]     ; past the '/', which a nameless one lacks
        lea rcx, [rsi + 25]
.c:     mov al, [rdi]
        cmp al, [rcx]
        jne .bn
        inc rdi
        inc rcx
        test al, al
        jnz .c
        mov byte [rbx + 24], 0
.bn:    add rbx, [rbx]
        jmp .b
.fn:    add rsi, [rsi]
        jmp .f
.r:     pop rbx
        ret

; ---- Sound: /dev/dsp, played by the sound brick ----
; A program writes 16-bit stereo samples at 48 kHz, the card's own rate, to /dev/dsp,
; as with Linux's old OSS. They fill a ring of SD_BUFS buffers; a full one is lent to the
; sound brick with SOUND, and comes back once ROOM says the card played it. A writer
; that finds no free buffer waits, and ROOM wakes it.

; lx_room: the card played n of the buffers lent to it (at START: it is there, and takes
; n at once).
lx_room:
        mov eax, [rdi + 4]
        add [lx_sdfree], eax
        mov byte [lx_sdon], 1
        cmp eax, SD_BUFS        ; it is there, or plays again after a rest: how loud
        jne .woke
        call lx_volsay
.woke:
        cmp byte [lx_sdwait], 0
        je linux.ret
        mov byte [lx_sdwait], 0
        jmp lx_wake

; lx_volnow: eax = the volume, 0 to 100. It starts at 30.
lx_volnow:
        movzx eax, byte [lx_vol]
        dec eax
        jns .r
        mov eax, 30
.r:     ret

; lx_volsay: tell the sound brick how loud. The ear hears steps of the cube as even, so
; 50 is an eighth of the full height, as with Linux's PipeWire.
lx_volsay:
        call lx_volnow
        cmp byte [lx_voff], 0
        je .on
        xor eax, eax
.on:    mov ecx, eax
        imul eax, ecx
        imul eax, ecx
        mov ecx, 0x7FFFFFFF
        mul rcx
        mov ecx, 1000000
        div rcx
        mov rdx, rax
        xor esi, esi
        mov edi, VOLUME
        jmp send

; lx_sdfault: the sound brick broke, and the buffers lent to it went with it. Started
; again, its ROOM gives the whole ring back. Out for good, /dev/dsp is gone, and a
; writer that waits for room gets EIO.
lx_sdfault:
        mov dword [lx_sdfree], 0
        cmp dword [rdi + 24], 0
        jne linux.ret
        mov byte [lx_sdon], 0
        cmp byte [lx_sdwait], 0
        je linux.ret
        mov byte [lx_sdwait], 0
        jmp lx_wake

; sd_queue: lend buffer lx_sdw, with what it has, to the sound brick.
sd_queue:
        mov ecx, [lx_sdn]
        cmp ecx, 2
        jb .r                   ; not one sample
        mov eax, [lx_sdw]
        lea edx, [rax + 1]
        and edx, SD_BUFS - 1
        mov [lx_sdw], edx
        mov dword [lx_sdn], 0
        dec dword [lx_sdfree]
        shl eax, 12
        add rax, lx_sdbuf
        call phys
        mov rdx, rax            ; a = where it is
        mov esi, ecx            ; n = its bytes
        mov rax, [lx_now]       ; sound plays: the screen stays lit (a video)
        mov [lx_inlast], rax
        mov edi, SOUND
        jmp send
.r:     ret

; lx_dspwrite: rax = /dev/dsp, rsi = samples, rdx = how many bytes. A program that asked
; for mono has each 2-byte sample put in twice, left and right.
lx_dspwrite:
        push rbx
        push r12
        push r13
        push r14
        mov rbx, rax
        mov r12, rsi
        mov r13, rdx
        xor r14d, r14d          ; bytes taken
.more:  cmp r14, r13
        jae .done
        cmp dword [lx_sdfree], 0
        jne .fill
        mov rax, -5             ; EIO: the sound brick is out for good
        cmp byte [lx_sdon], 0
        je .gone
        test dword [rbx + F_FLAGS], 0x800
        jz .wait
        mov rax, -11
.gone:  test r14, r14
        jnz .done
        jmp .out
.wait:  mov byte [lx_sdwait], 1
        call lx_sleep
        jmp .more
.fill:  mov edi, [lx_sdw]
        shl edi, 12
        add rdi, lx_sdbuf
        mov eax, [lx_sdn]
        add rdi, rax
        mov edx, SD_BUF
        sub edx, eax            ; room in it
        mov rcx, r13
        sub rcx, r14            ; what is left to take
        lea rsi, [r12 + r14]
        cmp dword [rbx + F_MONO], 0
        jne .mono
        cmp rcx, rdx
        cmova rcx, rdx
        add r14, rcx
        add [lx_sdn], ecx
        rep movsb
.full:  cmp dword [lx_sdn], SD_BUF
        jb .more
        call sd_queue
        jmp .more
.mono:  shr edx, 2              ; room, in whole samples
        shr rcx, 1              ; samples left to take
        jz .odd
        test edx, edx
        jz .q
        cmp rcx, rdx
        cmova rcx, rdx
        lea eax, [rcx * 4]
        add [lx_sdn], eax
        lea r14, [r14 + rcx * 2]
.m:     lodsw
        stosw
        stosw
        dec ecx
        jnz .m
        jmp .full
.odd:   inc r14                 ; one stray byte: dropped
        jmp .more
.q:     call sd_queue           ; no room for a whole sample: send what it has
        jmp .more
.done:  mov rax, r14
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_dspctl: OSS's settings. The card plays 16-bit stereo at 48 kHz, so every
; setting answers that, but for mono: GStreamer asks for it and never reads the answer.
; Then lx_dspwrite doubles each sample, and the sizes the program is told are halved.
lx_dspctl:
        mov r8, rax             ; the open /dev/dsp
        mov eax, esi
        shr eax, 8
        cmp al, 'P'
        jne .notty
        movzx ecx, sil
        cmp ecx, 1              ; SNDCTL_DSP_SYNC: what is left plays
        je .sync
        cmp ecx, 0x0B           ; SNDCTL_DSP_GETFMTS
        je .fmt
        cmp ecx, 0x0C           ; SNDCTL_DSP_GETOSPACE
        je .space
        cmp ecx, 0x17           ; SNDCTL_DSP_GETODELAY
        je .delay
        cmp ecx, 3              ; SNDCTL_DSP_STEREO: 0 asks for mono
        je .stereo
        cmp ecx, 6              ; SNDCTL_DSP_CHANNELS: 1 asks for mono
        je .chans
        cmp ecx, 2
        jb lx_zero              ; SNDCTL_DSP_RESET
        cmp ecx, 5
        ja lx_zero
        mov eax, [lx_sdans + rcx * 4 - 8]
        cmp ecx, 4              ; SNDCTL_DSP_GETBLKSIZE: in the program's bytes
        jne .put
        mov ecx, [r8 + F_MONO]
        shr eax, cl
.put:   mov [rdx], eax
        jmp lx_zero
.stereo: xor eax, eax
        cmp dword [rdx], 0
        sete al
        mov [r8 + F_MONO], eax
        xor al, 1
        mov [rdx], eax          ; 0 for mono, 1 for stereo
        jmp lx_zero
.chans: xor eax, eax
        cmp dword [rdx], 1
        sete al
        mov [r8 + F_MONO], eax
        mov ecx, 2
        sub ecx, eax
        mov [rdx], ecx          ; 1 or 2
        jmp lx_zero
.fmt:   mov dword [rdx], 0x10   ; AFMT_S16_LE
        jmp lx_zero
.sync:  call sd_queue
        jmp lx_zero
.delay: xor eax, eax            ; the bytes not played yet: those lent to the card
        cmp byte [lx_sdon], 0   ; and those in the buffer being filled. A video
        je .dl                  ; keeps its picture in step with its sound by it
        mov eax, SD_BUFS
        sub eax, [lx_sdfree]
        jns .dn
        xor eax, eax
.dn:    imul eax, eax, SD_BUF
        add eax, [lx_sdn]
.dl:    mov ecx, [r8 + F_MONO]
        shr eax, cl             ; in the program's bytes
        mov [rdx], eax
        jmp lx_zero
.space: mov eax, [lx_sdfree]
        mov [rdx], eax          ; buffers free, of how many, their size, bytes,
        mov dword [rdx + 4], SD_BUFS    ; in the program's bytes
        mov ecx, [r8 + F_MONO]
        mov r9d, SD_BUF
        shr r9d, cl
        mov [rdx + 8], r9d
        imul eax, r9d
        mov [rdx + 12], eax
        jmp lx_zero
.notty: mov rax, -25
        ret

; ---- The network: TCP and UDP over IPv4 ----
; The tcpip brick has the connections and speaks to the cards; this one has the sockets
; and their rings of bytes (SK_, TC_ and LINK in types.inc). A TCP socket has two
; channels, as a Unix socket has, with the tcpip brick at their other end, so read, write
; and poll work unchanged. When that brick breaks, its connections end as if the other
; end had reset them; sockets that listen, and UDP, go on once it is started again.

; lx_sent: the wifi card is on its network, or off it: keep the name for /dev/wifi.
lx_sent:
        cmp byte [rdi + 24], 0
        je .is
        mov byte [lx_wnetn], 0  ; the wifi brick is off its network: /dev/wifi is empty
        mov byte [lx_wsig], 0
        cmp byte [rdi + 24], 1  ; it tries again, or it just started: it wants
        je lx_nets              ; /etc/wifi anew
.is:    mov al, [rdi + 27]      ; a wifi card's signal (-dBm) rides on each SENT
        test al, al
        jz .ad
        mov [lx_wsig], al
.ad:    cmp qword [rdi + 8], 0
        je linux.ret
        movzx ecx, byte [rdi + 25]      ; a wifi card says its network's name with its
        dec ecx                         ; address: 1 to 32 bytes
        cmp ecx, 31
        ja linux.ret
        inc ecx
        mov [lx_wnetn], cl
        mov rsi, PHYS
        add rsi, [rdi + 16]
        lea rdi, [lx_wnet]
        cld
        rep movsb
        ret

; lx_link: the tcpip brick says something, or it is this brick's own LINK, heard here
; just before that brick hears it.
lx_link:
        mov eax, [rdi + 4]
        mov rdx, [rdi + 8]
        cmp eax, LK_SEE
        je lk_see
        cmp eax, LK_LOOK
        je .look
        cmp eax, LK_DGRAM
        je .dg
        cmp eax, LK_ADDR
        je .addr
        cmp eax, LK_UP
        jne linux.ret
        push rdx                ; it started, and knows no socket
        call lk_dead
        pop rax
        mov [lx_tcp], rax
        mov edi, LINK
        mov esi, LK_HI
        lea rdx, [lx_socks]
        call send
        jmp lk_all
.look:  shl edx, 7
        mov dword [lx_socks + rdx + SK_ASK], 0
        ret
.dg:    dec dword [lx_dgn]      ; it reads the datagram before a program runs again
        ret
.addr:  mov rsi, [lx_tcp]
        test rsi, rsi
        jz linux.ret
        lea rdi, [lx_ti]
        mov ecx, TI_NBS / 8
        cld
        rep movsq
        jmp nl_news

; lk_fault: the tcpip brick broke. Started again it says LK_UP; out for good, every
; connection is gone and no new one can be made.
lk_fault:
        cmp dword [rdi + 24], 0
        jne linux.ret
        mov qword [lx_tcp], 0
        ; on into lk_dead

; lk_dead: the tcpip brick's connections are gone: reads end, writes fail. UDP sockets
; lose the datagrams that waited, as their ring starts anew.
lk_dead:
        mov dword [lx_ti + TI_ME], 0
        mov dword [lx_ti + TI_ON], 0
        push rbx
        lea rbx, [lx_socks]
.s:     mov eax, [rbx + SK_WANT]
        cmp eax, SW_LSN
        jb .n
        cmp eax, SW_SPARE
        je .n
        test dword [rbx + SK_FLAGS], SO_GONE
        jz .kept
        call sk_free
        jmp .n
.kept:  mov ecx, [rbx + SK_RX]
        shl ecx, 4
        cmp eax, SW_UDP
        jne .conn
        mov qword [lx_chans + rcx], 0   ; both counts
        jmp .n
.conn:  cmp eax, SW_CONN
        jne .n
        mov dword [rbx + SK_WANT], SW_DEAD
        mov dword [rbx + SK_ST], TS_DEAD
        mov dword [rbx + SK_ERR], 104   ; ECONNRESET
        mov dword [lx_chans + rcx + CH_W], 0
        mov ecx, [rbx + SK_TX]
        shl ecx, 4
        mov dword [lx_chans + rcx + CH_R], 0
.n:     add rbx, SK_SIZE
        cmp rbx, lx_socks + LK_SOCKS * SK_SIZE
        jb .s
        pop rbx
        jmp lx_wake

; lk_all: ask the tcpip brick to look at every socket it should know.
lk_all: mov byte [lx_sklost], 0
        push rbx
        lea rbx, [lx_socks]
.s:     mov eax, [rbx + SK_WANT]
        cmp eax, SW_LSN
        jb .n
        cmp eax, SW_SPARE
        je .n
        mov dword [rbx + SK_ASK], 0
        call sk_look
.n:     add rbx, SK_SIZE
        cmp rbx, lx_socks + LK_SOCKS * SK_SIZE
        jb .s
        pop rbx
        ret

; lk_see: connection edx changed: bytes came in, some went out, or its state is another.
lk_see: mov r8, [lx_tcp]
        test r8, r8
        jz linux.ret
        cmp edx, LK_SOCKS
        jae linux.ret
        push rbx
        push r12
        shl edx, 7
        lea rbx, [lx_socks + rdx]
        lea r12, [r8 + rdx + TI_TCBS]
        cmp dword [rbx + SK_WANT], SW_LSN
        jb .r
        mov ecx, [rbx + SK_GEN]
        cmp ecx, [r12 + TC_GEN]
        jne .r                  ; news of the socket that was here before
        cmp dword [r12 + TC_STATE], 0
        je .free
        cmp dword [rbx + SK_WANT], SW_SPARE
        jne .ours
        call lk_came
.ours:  mov eax, [r12 + TC_STATE]
        mov [rbx + SK_ST], eax
        mov ecx, [r12 + TC_ERR]
        mov [rbx + SK_ERR], ecx
        cmp dword [rbx + SK_WANT], SW_LSN
        je .r
        mov edx, [rbx + SK_RX]
        shl edx, 4
        mov ecx, [r12 + TC_ITAIL]
        mov r9d, ecx
        sub r9d, [lx_chans + rdx + CH_HEAD]
        cmp r9d, [rbx + SK_INN]
        ja .r                   ; more than the ring has room for: not true
        mov [lx_chans + rdx + CH_TAIL], ecx
        cmp dword [r12 + TC_EOF], 0
        jne .eof
        cmp eax, TS_DEAD
        jne .out
.eof:   mov dword [lx_chans + rdx + CH_W], 0
.out:   cmp qword [rbx + SK_OUT], 0
        je .wake                ; UDP
        mov edx, [rbx + SK_TX]
        shl edx, 4
        mov ecx, [r12 + TC_OHEAD]
        mov r9d, [lx_chans + rdx + CH_TAIL]
        sub r9d, ecx
        cmp r9d, [rbx + SK_OUTN]
        ja .r
        mov [lx_chans + rdx + CH_HEAD], ecx
        cmp eax, TS_DEAD
        jne .wake
        mov dword [lx_chans + rdx + CH_R], 0
.wake:  call lx_wake
.r:     pop r12
        pop rbx
        ret
.free:  test dword [rbx + SK_FLAGS], SO_GONE
        jz .r
        call sk_free            ; the program closed it, and now it has ended too
        jmp .r

; lk_came: a connection came in to a listener, r12, and took the spare rings of rbx: it
; gets a file, for accept to hand out. One nobody wants any more is closed.
lk_came:
        mov dword [rbx + SK_WANT], SW_CONN
        mov eax, [r12 + TC_RIP]
        mov [rbx + SK_RIP], eax
        mov eax, [r12 + TC_RPORT]       ; their port, then ours
        mov [rbx + SK_RPORT], eax
        mov r8d, [r12 + TC_LSN]
        cmp r8d, LK_SOCKS
        jae .no
        shl r8d, 7
        add r8, lx_socks
        cmp dword [r8 + SK_WANT], SW_LSN
        jne .no
        test dword [r8 + SK_FLAGS], SO_GONE
        jnz .no
        cmp dword [r8 + SK_QN], LK_QMAX
        jae .no
        mov eax, FT_SOCK
        call lx_fnew
        test rax, rax
        jz .no
        mov ecx, [rbx + SK_RX]
        mov [rax + F_A], rcx
        mov ecx, [rbx + SK_TX]
        mov [rax + F_B], rcx
        call sk_ix
        mov [rax + F_TCB], edx
        imul ecx, [r8 + SK_LS], LS_SIZE
        add rcx, lx_lsn
        mov edx, [rcx + LS_N]
        mov [rcx + LS_Q + rdx * 8], rax
        inc dword [rcx + LS_N]
        inc dword [r8 + SK_QN]
        jmp sk_spares
.no:    call sk_shut
        jmp sk_spares

; sk_ix: edx = socket rbx's number + 1, as F_TCB has it. Changes nothing else.
sk_ix:  mov rdx, rbx
        sub rdx, lx_socks - SK_SIZE
        shr edx, 7
        ret

; sk_look: ask the tcpip brick to look at socket rbx, unless it has yet to hear the last
; ask. Changes rax rcx rdx rsi rdi r8-r11.
sk_look:
        cmp dword [rbx + SK_ASK], 0
        jne .r
        cmp qword [lx_tcp], 0
        je .r                   ; its LK_UP brings it
        call sk_ix
        dec edx
        mov edi, LINK
        mov esi, LK_LOOK
        call send
        test eax, eax
        jnz .lost
        mov dword [rbx + SK_ASK], 1
.r:     ret
.lost:  mov byte [lx_sklost], 1 ; the queue was full: the next TICK asks again
        ret

; sk_new: rax = a free socket, made new, or 0. Changes rcx only.
sk_new: lea rax, [lx_socks]
        mov ecx, LK_SOCKS
.f:     cmp dword [rax + SK_WANT], 0
        je .got
        add rax, SK_SIZE
        dec ecx
        jnz .f
        xor eax, eax
        ret
.got:   push rdi
        push rax
        mov rdi, rax
        mov ecx, SK_SIZE / 8
        xor eax, eax
        cld
        rep stosq
        pop rax
        pop rdi
.g:     inc dword [lx_skgen]    ; a number of its own, never 0
        jz .g
        mov ecx, [lx_skgen]
        mov [rax + SK_GEN], ecx
        mov dword [rax + SK_WANT], SW_NEW
        ret

; sk_in: channel eax is socket rbx's ring in, open at both ends. Changes rax rcx rdx.
sk_in:  mov [rbx + SK_RX], eax
        call sk_open
        mov [rbx + SK_IN], rax
        mov [rbx + SK_INN], ecx
        lea rax, [lx_chans + rdx + CH_HEAD]
        mov [rbx + SK_INC], rax
        ret
; sk_out: the same for its ring out.
sk_out: mov [rbx + SK_TX], eax
        call sk_open
        mov [rbx + SK_OUT], rax
        mov [rbx + SK_OUTN], ecx
        lea rax, [lx_chans + rdx + CH_TAIL]
        mov [rbx + SK_OUTC], rax
        ret
; sk_open: rax = where channel eax's bytes are, ecx = their room, edx = eax * 16
sk_open:
        call sk_ix
        mov [lx_chtcb + rax], dl
        mov ecx, eax
        mov edx, eax
        shl edx, 4
        mov dword [lx_chans + rdx + CH_R], 1
        mov dword [lx_chans + rdx + CH_W], 1
        jmp chan_at

; sk_chs: socket rbx's channels, if it has any, are free again. Changes rax.
sk_chs: cmp qword [rbx + SK_IN], 0
        je .o
        mov eax, [rbx + SK_RX]
        call .ch
        mov qword [rbx + SK_IN], 0
.o:     cmp qword [rbx + SK_OUT], 0
        je .r
        mov eax, [rbx + SK_TX]
        call .ch
        mov qword [rbx + SK_OUT], 0
.r:     jmp chan_sweep          ; big rings go back
.ch:    mov byte [lx_chtcb + rax], 0
        shl eax, 4
        mov qword [lx_chans + rax + CH_R], 0    ; readers and writers
        ret

; sk_free: the tcpip brick has no connection for socket rbx, and no program has it: it
; is free. Changes rax rcx rdx.
sk_free:
        call sk_chs
        mov dword [rbx + SK_WANT], 0
        cmp byte [lx_spon], 0
        jne sk_spares           ; a spare may want its channels
        ret

; sk_spares: keep LK_SPARE sockets with two small rings each for connections that come
; in, as many as there are channels for. Changes rax rcx rdx.
sk_spares:
        push rbx
.again: lea rbx, [lx_socks]
        xor edx, edx
.c:     cmp dword [rbx + SK_WANT], SW_SPARE
        jne .n
        inc edx
.n:     add rbx, SK_SIZE
        cmp rbx, lx_socks + LK_SOCKS * SK_SIZE
        jb .c
        cmp edx, LK_SPARE
        jae .r
        call sk_new
        test rax, rax
        jz .r
        mov rbx, rax
        call chan_new
        test eax, eax
        js .no
        call sk_in
        call chan_new
        test eax, eax
        js .no
        call sk_out
        mov dword [rbx + SK_WANT], SW_SPARE
        jmp .again
.no:    call sk_chs
        mov dword [rbx + SK_WANT], 0
.r:     pop rbx
        ret

; sk_shut: no program has socket rbx: the tcpip brick sends what is in its ring out, then
; ends the connection, and its LK_SEE frees the socket. Changes rax rcx rdx rsi rdi r8-r11.
sk_shut:
        or dword [rbx + SK_FLAGS], SO_GONE | SO_END
        cmp qword [rbx + SK_IN], 0
        je .o
        mov eax, [rbx + SK_RX]
        shl eax, 4
        mov dword [lx_chans + rax + CH_R], 0    ; the program's ends
.o:     cmp qword [rbx + SK_OUT], 0
        je sk_look
        mov eax, [rbx + SK_TX]
        shl eax, 4
        mov dword [lx_chans + rax + CH_W], 0
        jmp sk_look

; lx_ip: write the address in eax, as the wire has it, at rdi as 10.0.2.15.
; Changes rax, rcx, rdx.
lx_ip:  push rbx
        mov ebx, eax
        bts rbx, 32             ; a marker: the four bytes are out when it alone is left
.d:     movzx eax, bl
        call lx_dec
        shr rbx, 8
        cmp rbx, 1
        je .r
        mov al, '.'
        stosb
        jmp .d
.r:     pop rbx
        ret

; tcp_connect: connect on a TCP socket: rax = its file, rsi = a sockaddr_in. A
; nonblocking socket returns EINPROGRESS, others wait for the answer.
tcp_connect:
        push rbx
        push r12
        mov r12, rax
        mov ebx, [rax + F_TCB]
        shl ebx, 7
        add rbx, lx_socks - SK_SIZE
        cmp dword [rbx + SK_WANT], SW_UDP
        je .udp
        cmp dword [rbx + SK_WANT], SW_NEW
        je .new
        mov rax, -114           ; EALREADY: on its way
        cmp dword [rbx + SK_ST], TS_SYN
        je .out
        mov rax, -106           ; EISCONN, or it broke before
        jmp .out
.new:   mov rax, -97
        cmp word [rsi], 2       ; AF_INET
        jne .out
        mov rax, -101           ; ENETUNREACH: no card, and not this machine, or no
        cmp qword [lx_tcp], 0   ; tcpip brick
        je .out
        cmp dword [lx_ti + TI_ON], 0
        jne .card
        cmp byte [rsi + 4], 127
        jne .out
.card:  mov eax, [rsi + 4]
        mov [rbx + SK_RIP], eax
        mov ax, [rsi + 2]       ; the port, as the wire has it
        mov [rbx + SK_RPORT], ax
        call chan_tcp
        test eax, eax
        js .full
        call sk_in
        call chan_tcp
        test eax, eax
        js .full
        call sk_out
        mov eax, [rbx + SK_RX]
        mov [r12 + F_A], rax
        mov eax, [rbx + SK_TX]
        mov [r12 + F_B], rax
        call net_port
        mov dword [rbx + SK_ST], TS_SYN
        mov dword [rbx + SK_WANT], SW_CONN
        call sk_look
        mov rax, -115           ; EINPROGRESS
        test dword [r12 + F_FLAGS], 0x800
        jnz .out
.wait:  cmp dword [rbx + SK_ST], TS_SYN
        jne .done
        call lx_sleep
        jmp .wait
.done:  mov eax, [rbx + SK_ERR]
        neg rax
        jmp .out
.full:  call sk_chs
        mov rax, -105           ; ENOBUFS
        jmp .out
.uns:   mov [rbx + SK_RIP], eax
        mov [rbx + SK_RPORT], ax
        jmp .out
.udp:   xor eax, eax            ; UDP: only where datagrams go from now on
        cmp word [rsi], 0       ; AF_UNSPEC: nowhere (glibc does this)
        je .uns
        mov rax, -97
        cmp word [rsi], 2
        jne .out
        mov eax, [rsi + 4]
        mov [rbx + SK_RIP], eax
        mov ax, [rsi + 2]
        mov [rbx + SK_RPORT], ax
        call net_port
        xor eax, eax
.out:   pop r12
        pop rbx
        ret

; net_port: socket rbx gets a port of our own, unless it has one: a random one from 49152
; up that no other socket has. Ports in order let someone off the network guess the next
; one; a forged DNS answer then needs only the query's 16-bit number right.
; Changes rax rcx rdx rsi rdi r8-r11.
net_port:
        cmp word [rbx + SK_LPORT], 0
        jne .r
.try:   call lx_rdrand
        or eax, 0xC000
        xchg al, ah             ; as the wire has it
        lea rcx, [lx_socks]
.c:     cmp dword [rcx + SK_WANT], 0
        je .n
        cmp [rcx + SK_LPORT], ax
        je .try                 ; taken: another
.n:     add rcx, SK_SIZE
        cmp rcx, lx_socks + LK_SOCKS * SK_SIZE
        jb .c
        mov [rbx + SK_LPORT], ax
        cmp dword [rbx + SK_WANT], SW_UDP
        je sk_look              ; what comes to that port is for this socket now
.r:     ret

; net_bind: bind on a TCP or UDP socket: ecx = its number + 1, rsi = a sockaddr_in. It
; takes that port, or one of our own for port 0. An address of 127.x.x.x is this machine
; only: nothing from the network reaches the socket then (Syncthing's web page waits
; there, and the whole wifi could reach it once).
net_bind:
        push rbx
        mov ebx, ecx
        shl ebx, 7
        add rbx, lx_socks - SK_SIZE
        mov rax, -22            ; EINVAL: connected, or it was
        cmp dword [rbx + SK_WANT], SW_CONN
        je .out
        cmp dword [rbx + SK_WANT], SW_DEAD
        je .out
        mov rax, -97
        cmp word [rsi], 2
        jne .out
        mov ax, [rsi + 2]
        mov [rbx + SK_LPORT], ax
        cmp byte [rsi + 4], 127
        jne .any
        or dword [rbx + SK_FLAGS], SO_LOCAL
.any:   call net_port
        cmp dword [rbx + SK_WANT], SW_UDP
        jne .ok
        call sk_look
.ok:    xor eax, eax
.out:   pop rbx
        ret

; udp_new: socket() for UDP, esi = its type and flags. It gets one channel, where the
; datagrams that come in wait. With edx = 1 (ICMP) it is a ping socket: what it sends is
; an ICMP echo, and the answers to it come in.
udp_new:
        push rbx
        call sk_new
        test rax, rax
        jz .none
        mov rbx, rax
        cmp edx, 1
        jne .udp
        mov dword [rbx + SK_FLAGS], SO_ICMP
.udp:   call chan_new
        test eax, eax
        js .full
        call sk_in
        mov eax, FT_SOCK
        call lx_fnew
        test rax, rax
        jz .full
        mov ecx, [rbx + SK_RX]
        mov [rax + F_A], rcx
        mov dword [rax + F_PKT], 1
        call sk_ix
        mov [rax + F_TCB], edx
        mov dword [rbx + SK_WANT], SW_UDP
        push rax
        push rsi
        call sk_look
        pop rsi
        pop rax
        pop rbx
        jmp lx_install
.full:  call sk_chs
        mov dword [rbx + SK_WANT], 0
.none:  pop rbx
        jmp lx_enfile

; udp_send: one datagram from UDP socket rax: rsi = its buffers (iovec), rdx = how
; many, r8 = a sockaddr_in to send it to, or 0 for the one it connected to. The tcpip
; brick reads it from lx_dgs; when all of those are on their way, the program waits.
udp_send:
        push rbx
        push r12
        push r13
        push r14
        mov r12, rsi
        mov r13, rdx
        mov ebx, [rax + F_TCB]
        shl ebx, 7
        add rbx, lx_socks - SK_SIZE
        mov r14d, [rbx + SK_RIP]        ; r14: the address, its port above it
        movzx eax, word [rbx + SK_RPORT]
        test r8, r8
        jz .to
        mov rax, -97
        cmp word [r8], 2
        jne .out
        mov r14d, [r8 + 4]
        movzx eax, word [r8 + 2]
.to:    shl rax, 32
        or r14, rax
        mov rax, -89            ; EDESTADDRREQ
        test r14d, r14d
        jz .out
        xor ecx, ecx
        xor r11d, r11d          ; its size
.sum:   cmp rcx, r13
        jae .sized
        mov rax, rcx
        shl rax, 4
        add r11, [r12 + rax + 8]
        inc rcx
        jmp .sum
.sized: mov rax, -90            ; EMSGSIZE: more than one frame takes. Inside this machine
        mov ecx, 1472           ; that is the loop's buffer (2048 with 42 bytes of headers):
        cmp r14b, 127           ; QEMU sends a guest's whole frames, 1514 bytes, that way
        jne .most
        mov ecx, 2006
.most:  cmp r11, rcx
        ja .out
        test dword [rbx + SK_FLAGS], SO_ICMP
        jz .fits
        mov rax, -22            ; an echo is 8 bytes at least
        cmp r11, 8
        jb .out
.fits:  push r11
        call net_port
.slot:  cmp qword [lx_tcp], 0
        je .sent                ; no tcpip brick: lost
        cmp dword [lx_dgn], LX_DGS
        jb .room
        call lx_yield
        jmp .slot
.room:  mov edx, [lx_dgw]
        and edx, LX_DGS - 1
        imul edx, edx, DG_SIZE
        add rdx, lx_dgs
        mov rax, rbx
        sub rax, lx_socks
        shr eax, 7
        mov [rdx + DG_SOCK], eax
        mov [rdx + DG_IP], r14d
        mov rax, r14
        shr rax, 32
        mov [rdx + DG_PORT], ax
        mov rax, [rsp]
        mov [rdx + DG_N], eax
        lea rdi, [rdx + DG_DATA]
        lea r8, [rdi + rax]     ; another thread may make a buffer longer meanwhile
        cld
.cp:    test r13, r13
        jz .go
        mov rsi, [r12]
        mov rcx, [r12 + 8]
        mov rax, r8
        sub rax, rdi
        cmp rcx, rax
        cmova rcx, rax
        rep movsb
        add r12, 16
        dec r13
        jmp .cp
.go:    mov edi, LINK
        mov esi, LK_DGRAM
        call send
        test eax, eax
        jnz .sent               ; the queue was full: lost, as on a busy network
        inc dword [lx_dgn]
        inc dword [lx_dgw]
.sent:  pop rax
.out:   pop r14
        pop r13
        pop r12
        pop rbx
        ret

; udp_recv: take one datagram from UDP socket rax: ecx = its channel, rsi = buf, rdx
; = n, r8 = where to tell who sent it (or 0), r9 = that room's size. What does not
; fit is dropped. rax = bytes, or -EAGAIN.
udp_recv:
        push rbx
        push r12
        push r13
        push r14
        push r15
        push r9
        mov rbx, rax
        mov r12d, ecx
        mov r13, rsi
        mov r14, rdx
        mov r15, r8
.again: mov eax, r12d
        shl eax, 4
        mov ecx, [lx_chans + rax + CH_TAIL]
        cmp ecx, [lx_chans + rax + CH_HEAD]
        jne .got
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        call lx_sleep
        jmp .again
.got:   sub rsp, 16             ; its size, address and port
        mov ecx, r12d
        mov rdi, rsp
        mov edx, 12
        call chan_get
        mov eax, [rsp]
        cmp r14, rax
        cmova r14, rax          ; how much fits
        mov ecx, r12d
        mov rdi, r13
        mov rdx, r14
        call chan_get
        mov eax, [rsp]
        sub eax, r14d
        mov ecx, r12d
        shl ecx, 4
        add [lx_chans + rcx + CH_HEAD], eax     ; the rest is dropped
        test r15, r15
        jz .nn
        mov dword [r15], 2      ; AF_INET, the port, the address
        mov ax, [rsp + 8]
        mov [r15 + 2], ax
        mov eax, [rsp + 4]
        mov [r15 + 4], eax
        mov qword [r15 + 8], 0
        mov rdi, [rsp + 16]
        test rdi, rdi
        jz .nn
        mov dword [rdi], 16
.nn:    add rsp, 16
        mov rax, r14
.out:   pop r9
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; tcp_drop: eax = the number + 1 of a socket its program has closed.
tcp_drop:
        push rbx
        mov ebx, eax
        shl ebx, 7
        add rbx, lx_socks - SK_SIZE
        cmp dword [rbx + SK_WANT], SW_LSN
        jb .now                 ; never connected, or the connection went
        cmp qword [lx_tcp], 0
        je .now
        call sk_shut
        jmp .r
.now:   call sk_free
.r:     pop rbx
        jmp lx_wake

; tcp_push: eax = the number + 1 of a socket whose program wrote to it.
tcp_push:
        push rbx
        mov ebx, eax
        shl ebx, 7
        add rbx, lx_socks - SK_SIZE
        call sk_look
        pop rbx
        ret

; tcp_win: eax = the number + 1 of a socket whose program read from it. If that made
; 16 KiB more room than the other end knows of, the tcpip brick tells it, or it waits.
tcp_win:
        push rbx
        mov ebx, eax
        shl ebx, 7
        mov rdx, [lx_tcp]
        test rdx, rdx
        jz .r
        lea rdx, [rdx + rbx + TI_TCBS - TC_SIZE]
        add rbx, lx_socks - SK_SIZE
        cmp dword [rbx + SK_WANT], SW_CONN
        jne .r
        mov rax, [rbx + SK_INC]
        mov eax, [rax]
        add eax, [rbx + SK_INN]
        sub eax, [rdx + TC_ITAIL]       ; the room now
        add eax, [rdx + TC_RCV]
        sub eax, [rdx + TC_EDGE]
        cmp eax, 0x4000
        jl .r
        call sk_look
.r:     pop rbx
        ret

; ---- Waiting on many files ----

; An epoll set is EP_N entries in lx_epool. EPOLLET, which Go's netpoller asks for,
; says each change once: an fd's ready bits that epoll_wait said are kept in
; lx_fseen until the fd is seen not ready, or a call on it gives EAGAIN. Else a
; socket with room to write would wake the poller at once, again and again.

lx_epcreate:                    ; epoll_create1(flags): a list of fds to watch
        xor ecx, ecx            ; a free set
.f:     cmp byte [lx_epuse + rcx], 0
        je .got
        inc ecx
        cmp ecx, EP_SETS
        jb .f
        mov rax, -12            ; ENOMEM
        ret
.got:   mov esi, edi            ; EPOLL_CLOEXEC is O_CLOEXEC
        mov eax, FT_EPOLL
        call lx_fnew            ; it keeps rcx
        test rax, rax
        jz lx_install
        mov [rax + F_A], rcx
        mov byte [lx_epuse + rcx], 1
        push rax
        imul edi, ecx, EP_N * 16        ; its entries start free
        add rdi, lx_epool
        mov ecx, EP_N * 2
        xor eax, eax
        rep stosq
        pop rax
        jmp lx_install

lx_epctl:                       ; epoll_ctl(epfd, op, fd, event)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_EPOLL
        jne lx_einval
        mov r9, [rax + F_A]     ; r9 = its set
        imul r9, r9, EP_N * 16
        add r9, lx_epool
        mov edi, edx            ; r11 = the file watched
        call lx_fd
        test rax, rax
        jz lx_ebadf
        mov r11, rax
        inc edx                 ; kept as fd + 1, so 0 is a free entry
        mov r8, r9
        mov ecx, EP_N
.f:     cmp [r8], edx
        je .got
        add r8, 16
        dec ecx
        jnz .f
        cmp esi, 1              ; EPOLL_CTL_ADD: take a free entry
        jne lx_enoent
        mov r8, r9
        mov ecx, EP_N
.free:  cmp dword [r8], 0
        je .set
        add r8, 16
        dec ecx
        jnz .free
        mov rax, -28            ; ENOSPC
        ret
.got:   cmp esi, 2              ; EPOLL_CTL_DEL
        je .del
        cmp esi, 3              ; EPOLL_CTL_MOD
        jne .exist
.set:   mov [r8], edx
        mov ecx, [r10]          ; events, then the data the program gets back
        mov [r8 + 4], ecx
        mov rcx, [r10 + 4]
        mov [r8 + 8], rcx
        sub r11, lx_ofiles      ; its edges start anew
        shr r11d, 7             ; / F_SIZE
        mov word [lx_fseen + r11 * 2], 0
        jmp lx_zero
.del:   mov dword [r8], 0
        jmp lx_zero
.exist: mov rax, -17            ; EEXIST
        ret

lx_epwait:                      ; epoll_wait(epfd, events, max, ms): a poll over the set
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_EPOLL
        jne lx_einval
        push rbx
        push r12
        push r13
        push r14
        mov rbx, [rax + F_A]    ; rbx = its set
        imul rbx, rbx, EP_N * 16
        add rbx, lx_epool
        mov r12, rsi
        mov r13d, edx
        mov r14d, r10d
        sub rsp, EP_N * 8       ; a pollfd for each entry
        mov r8, rbx
        mov r9, rsp
        mov r10d, EP_N
.b:     mov edi, [r8]
        dec edi                 ; the fd, -1 for a free entry
        js .put
        call lx_fd              ; a closed fd is left out too
        test rax, rax
        jz .out
        cmp dword [r8 + 4], 0x40000000  ; an EPOLLONESHOT entry that has said its
        jne .put                        ; event: left out until EPOLL_CTL_MOD
.out:   mov edi, -1
.put:   mov [r9], edi
        mov eax, [r8 + 4]
        bt eax, 31              ; EPOLLET: lx_poll says only what is new (bit 15),
        jnc .lt                 ; errors and hangups too
        or eax, 0x8000 | 0x18
.lt:    mov [r9 + 4], ax
        mov word [r9 + 6], 0
        add r8, 16
        add r9, 8
        dec r10d
        jnz .b
        mov rdi, rsp
        mov esi, EP_N
        mov edx, r14d
        call lx_poll
        test eax, eax
        jz .done
        js .done                ; EINTR
        xor r11d, r11d          ; r11 = events handed back
        mov r8, rbx
        mov r9, rsp
        mov r10d, EP_N
.c:     cmp r11d, r13d
        jae .all
        movzx ecx, word [r9 + 6]
        test ecx, ecx
        jz .cn
        mov [r12], ecx          ; struct epoll_event: events, data, packed
        mov rax, [r8 + 8]
        mov [r12 + 4], rax
        add r12, 12
        inc r11d
        test byte [r8 + 7], 0x40        ; EPOLLONESHOT: said once, then the entry
        jz .et                          ; waits for nothing
        mov dword [r8 + 4], 0x40000000
.et:    test byte [r8 + 7], 0x80        ; EPOLLET: said once, until it is new again
        jz .cn
        mov edi, [r9]
        call lx_fd              ; it changes rax and rcx
        test rax, rax
        jz .cn
        movzx ecx, word [r9 + 6]
        sub rax, lx_ofiles
        shr eax, 7
        or [lx_fseen + rax * 2], cx
.cn:    add r8, 16
        add r9, 8
        dec r10d
        jnz .c
.all:   mov eax, r11d
.done:  add rsp, EP_N * 8
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_ppoll:                       ; ppoll(fds, n, time, mask): poll, with the time in ms
        test r10, r10           ; and the mask given while it waits: sshd lets SIGCHLD
        jz .nm                  ; in only here, and so learns a command has ended
        mov rcx, [lx_cur]
        mov rax, [r10]
        btr rax, 8              ; SIGKILL and SIGSTOP are never blocked
        btr rax, 18
        mov r8, [rcx + P_SIGM]
        bts r8, 8               ; the mask to go back to, as in rt_sigsuspend
        mov [rcx + P_SIGO], r8
        mov [rcx + P_SIGM], rax
        call .nm
        cmp rax, -4             ; EINTR: the handler's return puts the old mask back
        je .r
        mov rcx, [lx_cur]
        mov rdx, [rcx + P_SIGM]
        call lx_sigold
        mov [rcx + P_SIGM], rdx
.r:     ret
.nm:    test rdx, rdx
        jz .ever                ; no time given: wait until something is ready
        mov rcx, rdx
        imul rdx, [rcx], 1000   ; the seconds
        mov rax, [rcx + 8]      ; and the nanoseconds, rounded up
        add rax, 999999
        push rdx
        xor edx, edx
        mov ecx, 1000000
        div rcx
        pop rdx
        add rdx, rax
        mov eax, 0x7FFFFFFF
        cmp rdx, rax
        cmova rdx, rax
        jmp lx_poll
.ever:  mov edx, -1
        jmp lx_poll

lx_select:                      ; select(n, read, write, except, time): pselect6 with the
        xor r9d, r9d            ; time in microseconds and no mask
        test r8, r8
        jz lx_pselect
        imul rax, [r8 + 8], 1000
        push rax
        push qword [r8]
        mov r8, rsp
        call lx_pselect
        add rsp, 16
        ret

; lx_pselect: pselect6(n, read, write, except, time, {mask, its size}). Each fd in one of
; the three sets becomes an entry for poll, and what poll says goes back in the sets. The
; time that was left is not written back.
lx_pselect:
        push rbx
        push r12
        push r13
        push r14
        push r15
        sub rsp, LX_FDS * 8
        mov r12, rsi
        mov r13, rdx
        mov r14, r10
        mov eax, LX_FDS         ; more fds than that no program has
        cmp edi, eax
        cmova edi, eax
        mov ebx, edi
        xor r15d, r15d          ; r15 = how many entries
        xor ecx, ecx
.fd:    cmp ecx, ebx
        jae .go
        xor eax, eax
        test r12, r12
        jz .w
        bt [r12], ecx
        jnc .w
        or eax, 1               ; POLLIN
.w:     test r13, r13
        jz .x
        bt [r13], ecx
        jnc .x
        or eax, 4               ; POLLOUT
.x:     test r14, r14
        jz .put
        bt [r14], ecx
        jnc .put
        or eax, 2               ; POLLPRI
.put:   test eax, eax
        jz .nx
        mov [rsp + r15 * 8], ecx
        mov [rsp + r15 * 8 + 4], eax
        inc r15d
.nx:    inc ecx
        jmp .fd
.go:    xor r10d, r10d
        test r9, r9
        jz .nm
        mov r10, [r9]
        test r10, r10
        jz .nm
        mov rax, -14            ; EFAULT
        UPTR r10, .out
.nm:    mov rdi, rsp
        mov esi, r15d
        mov rdx, r8
        call lx_ppoll
        test rax, rax
        js .out
        xor eax, eax            ; eax = how many bits stay set
        xor edx, edx
.b:     cmp edx, r15d
        jae .out
        mov ecx, [rsp + rdx * 8]
        movzx esi, word [rsp + rdx * 8 + 4]     ; what was asked
        movzx edi, word [rsp + rdx * 8 + 6]     ; and what poll says
        inc edx
        test edi, 0x20          ; POLLNVAL: no such fd
        jnz .badf
        test esi, 1
        jz .bw
        btr [r12], ecx
        test edi, 0x19          ; POLLIN, POLLERR, POLLHUP
        jz .bw
        bts [r12], ecx
        inc eax
.bw:    test esi, 4
        jz .bx
        btr [r13], ecx
        test edi, 0x1C          ; POLLOUT, POLLERR, POLLHUP
        jz .bx
        bts [r13], ecx
        inc eax
.bx:    test esi, 2
        jz .b
        btr [r14], ecx
        test edi, 2
        jz .b
        bts [r14], ecx
        inc eax
        jmp .b
.badf:  mov rax, -9             ; EBADF
.out:   add rsp, LX_FDS * 8
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_poll:                        ; poll(fds, n, ms)
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov rbx, rdi
        mov r12, rsi
        movsxd r13, edx
        xor r14d, r14d          ; r14 = when to give up, 0 for never
        test r13, r13
        jle .look
        call lx_fresh
        lea r14, [rax + r13]
.look:  xor r8d, r8d            ; r8 = how many are ready
        xor r9d, r9d
        xor r15d, r15d          ; r15 = when the first timerfd fires, 0 for none
        mov [lx_wacc], r9       ; the channels it looks at, and whether it looks at
        mov [lx_wany], r9b      ; another kind of file too (lx_ready)
.fd:    cmp r9, r12
        jae .seen
        lea r10, [rbx + r9 * 8]
        mov word [r10 + 6], 0
        mov edi, [r10]
        test edi, edi
        js .next
        call lx_fd
        mov ecx, 0x20           ; POLLNVAL
        test rax, rax
        jz .set
        cmp dword [rax + F_TYPE], FT_TIMER
        jne .rd
        mov rcx, [rax + F_POS]
        jrcxz .rd
        test r15, r15
        jz .first
        cmp rcx, r15
        jae .rd
.first: mov r15, rcx
.rd:    test byte [r10 + 5], 0x80       ; epoll's EPOLLET entry: only what is new
        jnz .edge
        call lx_ready
        movzx ecx, word [r10 + 4]
        or ecx, 0x38            ; errors and hangups count anyway
        and ecx, eax
        jmp .set
.edge:  push rax
        call lx_ready
        pop rdx
        movzx ecx, word [r10 + 4]
        and ecx, 0x7FFF
        and ecx, eax
        sub rdx, lx_ofiles
        shr edx, 7
        and [lx_fseen + rdx * 2], ax    ; what is not ready now is new when it comes
        movzx eax, word [lx_fseen + rdx * 2]
        not eax
        and ecx, eax
.set:   mov [r10 + 6], cx
        test ecx, ecx
        jz .next
        inc r8d
.next:  inc r9
        jmp .fd
.seen:  mov eax, r8d
        test eax, eax
        jnz .out
        test r13, r13
        jz .yield
        js .wait
        cmp [lx_now], r14
        jae .out                ; time is up: rax = 0
.wait:  mov rcx, [lx_cur]       ; a flip on its way: look at the panel's next beat
        mov ecx, [rcx + P_TGID]
        cmp [lx_flq], ecx
        jne .nofl
        call lx_flnext
        test r15, r15
        jz .fl
        cmp rax, r15
        jae .nofl
.fl:    mov r15, rax
.nofl:  mov rax, r14
        test r15, r15           ; a timerfd may fire first
        jz .nap
        test rax, rax
        jz .tm
        cmp rax, r15
        jbe .nap
.tm:    mov rax, r15
.nap:   mov rdx, [lx_wacc]      ; channel wakes reach it only for its own channels
        cmp byte [lx_wany], 0
        je .ch
        mov r11, ~(1 << 62)     ; another kind of file: any channel may matter, but
        or rdx, r11             ; a chip batch's end (62) changes nothing poll reports.
        jmp .mk                 ; Each one woke every poller, 190 times a second (0.0.321)
.ch:    test rdx, rdx
        jnz .mk
        bts rdx, 63             ; no file at all: time and signals wake it
.mk:    mov [lx_wmask], rdx
        call lx_nap
        call lx_sigready
        jz .look
        mov rax, -4             ; EINTR: a signal came, and its handler runs
        jmp .out
.yield: call lx_yield           ; nothing ready: let the others run first
        xor eax, eax
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_ready: rax = an open file. eax = what poll may say of it now. Keeps r8 to r10.
lx_ready:
        mov ecx, [rax + F_TYPE]
        mov edx, 1 << 3 | 1 << 4 | 1 << 5 | 1 << 7 | 1 << 8    ; pipes, sockets, terminals:
        bt edx, ecx                                             ; lx_cin and lx_cout note
        jc .ch                                                  ; their channels in lx_wacc
        mov byte [lx_wany], 1
.ch:    lea rdx, [lx_ptab]
        jmp [rdx + rcx * 8]
lx_ptab: dq .none, .tty, .both, .pr, .pw, .sock, .lsn, .ptm, .pts, .drm, .kbd, .both, .sig, .none
        dq .ev, .both, .both, .tim, .dsp, .proc, .fused, .both, .ino, .none
.ino:   mov ecx, [rax + F_A]    ; POLLIN while an event waits
        xor eax, eax
        cmp dword [lx_inqn + rcx * 4], 0
        setne al
        ret
.fused: mov rcx, [rax + F_A]    ; POLLIN while a question or a close waits to be read
        mov eax, 4
        cmp dword [rcx + FC_REQN], 0
        jne .fin
        mov edx, [rcx + FC_RELH]
        cmp edx, [rcx + FC_RELT]
        je .fr
.fin:   or eax, 1
.fr:    ret
.dsp:   cmp dword [lx_sdfree], 0        ; POLLOUT while the card has room
        je .full
        mov eax, 4
        ret
.full:  mov eax, 8              ; POLLERR: the sound brick is out for good
        cmp byte [lx_sdon], 0
        je .dspr
        mov byte [lx_sdwait], 1 ; ROOM wakes it
        xor eax, eax
.dspr:  ret
.none:  xor eax, eax
        ret
.tim:   mov rcx, [rax + F_POS]  ; POLLIN once it fired
        xor eax, eax
        jrcxz .tr
        cmp rcx, [lx_now]
        seta al
        xor al, 1
.tr:    ret
.ev:    cmp qword [rax + F_POS], 0
        mov eax, 4              ; POLLOUT, and POLLIN once the count is not 0
        je .evr
        mov eax, 5
.evr:   ret
.proc:  cmp dword [rax + F_A], NL_PROC
        jne .both
        cmp word [rax + F_B], 0 ; netlink: POLLIN only while an answer waits, or
        mov eax, 4              ; GLib's network monitor would read without end
        je .evr
.both:  mov eax, 5              ; POLLIN | POLLOUT
        ret
.drm:   mov rcx, [lx_cur]       ; a program that shows pictures waits for its flips here;
        mov ecx, [rcx + P_TGID]
        mov edx, 1
.dp:    imul eax, edx, DB_SIZE
        cmp dword [lx_dumb + rax + DB_USED], 0
        je .dn
        cmp [lx_dumb + rax + DB_OWN], ecx
        je .mine
.dn:    inc edx
        cmp edx, LX_DUMBS
        jbe .dp
.hup:   mov eax, 0x10           ; any other hears "hung up", and does not wait
        ret
.mine:  call lx_dregs
        cmp rax, 1
        jbe .hup                ; no panel to count by
        mov [lx_flw], ecx
        xor eax, eax
        cmp [lx_flq], ecx
        jne .r
        jmp lx_fldone           ; 1: POLLIN
.tty:   mov ecx, [lx_kb_tail]
        cmp ecx, [lx_kb_head]
        mov eax, 4
        je .r
        mov eax, 5
.r:     ret
.pr:    mov ecx, [rax + F_A]
        jmp lx_cin
.pw:    mov ecx, [rax + F_A]
        jmp lx_cout
.sock:  mov rcx, [rax + F_A]
        test rcx, rcx
        js .none
        mov edx, [rax + F_TCB]
        test edx, edx
        jz .sk
        shl edx, 7
        cmp dword [lx_socks + rdx - SK_SIZE + SK_ST], TS_SYN
        je .none                ; a TCP socket still connecting: nothing yet
        cmp dword [lx_socks + rdx - SK_SIZE + SK_WANT], SW_UDP
        jne .sk
        call lx_cin             ; UDP: datagrams that wait, and room out always
        or eax, 4
        ret
.sk:    push qword [rax + F_B]
        call lx_cin
        pop rcx
        mov r11d, eax
        call lx_cout
        or eax, r11d
        ret
.lsn:   mov rcx, [rax + F_B]
        imul rcx, rcx, LS_SIZE
        add rcx, lx_lsn
        xor eax, eax
        cmp dword [rcx + LS_N], 0
        setne al
        ret
.ptm:   mov ecx, [rax + F_A]
        imul ecx, ecx, PT_SIZE
        mov ecx, [lx_ptys + rcx + PT_S2M]
        call lx_cin             ; ecx is now the channel times 16
        mov edx, [lx_chans + rcx + CH_TAIL]
        cmp edx, [lx_chans + rcx + CH_HEAD]
        jne .pm
        and eax, ~1             ; its program ended, nothing to read: POLLHUP alone,
.pm:    or eax, 4               ; as on Linux. glass then closes instead of spinning
        ret
.pts:   mov ecx, [rax + F_A]
        imul ecx, ecx, PT_SIZE
        mov ecx, [lx_ptys + rcx + PT_M2S]
        call lx_cin
        or eax, 4
        ret
.kbd:   mov ecx, [lx_kev_tail]
        xor eax, eax
        cmp ecx, [lx_kev_head]
        setne al
        ret
.sig:   mov rcx, [lx_cur]
        mov eax, [rcx + P_FLAGS]
        shr eax, 1
        and eax, 1
        ret

lx_cin: mov eax, ecx
        and eax, 63
        bts [lx_wacc], rax
        shl ecx, 4              ; ecx = a channel: POLLIN when bytes wait, plus
        mov eax, [lx_chans + rcx + CH_TAIL]     ; POLLHUP when no writer is left
        cmp eax, [lx_chans + rcx + CH_HEAD]
        setne al
        movzx eax, al
        cmp dword [lx_chans + rcx + CH_W], 0
        jne .r
        or eax, 0x11
.r:     ret
lx_cout:
        mov eax, ecx
        and eax, 63
        bts [lx_wacc], rax
        push rdx
        mov edx, ecx
        call chan_at
        xchg ecx, edx           ; edx = the ring's size
        shl ecx, 4              ; POLLOUT when there is room, POLLERR when no reader
        mov eax, 8
        cmp dword [lx_chans + rcx + CH_R], 0
        je .r
        mov eax, [lx_chans + rcx + CH_TAIL]
        sub eax, [lx_chans + rcx + CH_HEAD]
        cmp eax, edx
        setb al
        movzx eax, al
        shl eax, 2
.r:     pop rdx
        ret

; ---- Device settings ----

lx_ioctl:                       ; ioctl(fd, request, arg)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        UPTR rdx, .far
.near:  cmp esi, 0x5421         ; FIONBIO
        je .nbio
        cmp esi, 0x802C542A     ; TCGETS2: musl asks this way; the plain call answers
        jne .t2
        mov esi, 0x5401
.t2:    lea ecx, [esi - 0x402C542B]     ; TCSETS2, TCSETSW2, TCSETSF2
        cmp ecx, 2
        ja .t3
        lea esi, [ecx + 0x5402]
.t3:
        mov ecx, [rax + F_TYPE]
        cmp ecx, FT_TTY
        je lx_ttyctl
        cmp ecx, FT_PTM
        je lx_ptyctl
        cmp ecx, FT_PTS
        je lx_ptyctl
        cmp ecx, FT_DRM
        je lx_drm
        cmp ecx, FT_KBD
        je lx_evdev
        cmp ecx, FT_DSP
        je lx_dspctl
        cmp ecx, FT_MEM
        je lx_dmactl
        cmp ecx, FT_KVM
        je lx_kvctl
        cmp ecx, FT_PROC
        jne .notty
        cmp dword [rax + F_A], HW_STORE
        jne .notty
        cmp esi, 0x80081272     ; BLKGETSIZE64: the store's bytes
        jne .notty
        mov rcx, [lx_stsize]
        shl rcx, 9
        mov [rdx], rcx
        jmp lx_zero
.notty: mov rax, -25            ; ENOTTY
        ret
.far:   cmp esi, 0x641E         ; DRM SET_MASTER and DROP_MASTER take no argument
        je .near
        cmp esi, 0x641F
        je .near
        cmp esi, 0x5422         ; TIOCNOTTY
        je .near
        cmp esi, 0x540E         ; TIOCSCTTY: a number
        je .near
        jmp lx_efault
.nbio:  mov ecx, [rdx]
        test ecx, ecx
        setnz cl
        movzx ecx, cl
        shl ecx, 11
        mov [rax + F_FLAGS], ecx
        jmp lx_zero

lx_ttyctl:                      ; the console: a terminal that says yes
        cmp esi, 0x5401         ; TCGETS
        je .get
        lea eax, [esi - 0x5402] ; TCSETS, TCSETSW, TCSETSF
        cmp eax, 2
        jbe .set
        cmp esi, 0x5413         ; TIOCGWINSZ
        je .size
        xor ecx, ecx
        cmp esi, 0x540E         ; TIOCSCTTY: the console is its terminal
        je lx_ctty
        cmp esi, 0x5422         ; TIOCNOTTY: none
        je lx_notty
        cmp esi, 0x540F         ; TIOCGPGRP
        jne lx_zero
        mov rax, [lx_cur]
        mov eax, [rax + P_PGID]
        mov [rdx], eax
        jmp lx_zero
.get:   mov rdi, rdx
        lea rsi, [lx_termios]
        mov ecx, 36
        rep movsb
        jmp lx_zero
.set:   lea rdi, [lx_termios]
        mov rsi, rdx
        mov ecx, 36
        rep movsb
        test byte [lx_termios + 12], 2  ; ICANON
        jnz lx_zero
        push rbx
        push r12
        lea rbx, [lx_cline]
        xor r12d, r12d
        call ld_flush
        pop r12
        pop rbx
        jmp lx_zero
.size:  mov ax, [lx_rows]
        mov [rdx], ax
        mov ax, [lx_cols]
        mov [rdx + 2], ax
        mov dword [rdx + 4], 0
        jmp lx_zero

lx_ptyctl:                      ; a terminal from /dev/ptmx
        mov ecx, [rax + F_A]
        imul r8d, ecx, PT_SIZE
        add r8, lx_ptys
        cmp esi, 0x5401         ; TCGETS
        je .get
        lea r9d, [esi - 0x5402]
        cmp r9d, 2
        jbe .set
        cmp esi, 0x5413         ; TIOCGWINSZ
        je .gsize
        cmp esi, 0x5414         ; TIOCSWINSZ
        je .ssize
        cmp esi, 0x80045430     ; TIOCGPTN
        je .ptn
        cmp esi, 0x5441         ; TIOCGPTPEER: a new fd for the slave side
        je .peer
        cmp esi, 0x540E         ; TIOCSCTTY: this terminal is the program's
        je .ctty
        cmp esi, 0x5422         ; TIOCNOTTY
        je lx_notty
        cmp esi, 0x540F         ; TIOCGPGRP
        je .pgrp
        cmp esi, 0x5410         ; TIOCSPGRP: the group in front here, for /proc/N/stat
        je .front
        cmp esi, 0x541B         ; FIONREAD
        jne lx_zero
        mov ecx, [r8 + PT_S2M]
        cmp dword [rax + F_TYPE], FT_PTM
        je .avail
        mov ecx, [r8 + PT_M2S]
.avail: shl ecx, 4
        mov eax, [lx_chans + rcx + CH_TAIL]
        sub eax, [lx_chans + rcx + CH_HEAD]
        mov [rdx], eax
        jmp lx_zero
.get:   mov rdi, rdx
        lea rsi, [r8 + PT_TIO]
        mov ecx, 36
        rep movsb
        jmp lx_zero
.set:   lea rdi, [r8 + PT_TIO]
        mov rsi, rdx
        mov ecx, 36
        rep movsb
        test byte [r8 + PT_TIO + 12], 2 ; ICANON
        jnz lx_zero
        push rbx
        push r12
        imul ebx, [rax + F_A], LN_SIZE
        add rbx, lx_plines
        mov r12, r8
        call ld_flush
        pop r12
        pop rbx
        jmp lx_zero
.gsize: mov rax, [r8 + PT_WS]
        mov [rdx], rax
        jmp lx_zero
.ssize: mov rax, [rdx]
        mov [r8 + PT_WS], rax
        jmp lx_zero
.ptn:   mov [rdx], ecx
        jmp lx_zero
.peer:  cmp dword [rax + F_TYPE], FT_PTM
        jne .notty
        mov esi, edx            ; its flags, as open's
        jmp lx_ptsopen
.notty: mov rax, -25            ; ENOTTY
        ret
.ctty:  inc ecx
        jmp lx_ctty
.front: mov eax, [rdx]
        mov [lx_ptfg + rcx * 4], eax
        jmp lx_zero
.pgrp:  mov rax, [lx_cur]
        mov eax, [rax + P_PGID]
        mov [rdx], eax
        jmp lx_zero

lx_notty:                       ; TIOCNOTTY: the program has no terminal now
        mov ecx, -1
lx_ctty:                        ; ecx = the program's terminal, as P_CTTY keeps it
        mov rax, [lx_cur]
        mov [rax + P_CTTY], ecx
        jmp lx_zero

; /dev/input/event0: says it is a keyboard with keys 1 to 127.
lx_evdev:
        mov eax, esi
        shr eax, 8
        cmp al, 'E'
        jne .notty
        mov r8d, esi
        shr r8d, 16
        and r8d, 0x3FFF         ; the buffer's size
        test esi, esi
        jns .w                  ; the program reads: zeros, then what we know
        mov rdi, rdx
        mov ecx, r8d
        xor eax, eax
        rep stosb
.w:     movzx ecx, sil
        cmp ecx, 0x01           ; EVIOCGVERSION
        je .ver
        cmp ecx, 0x06           ; EVIOCGNAME
        je .name
        cmp ecx, 0x20           ; EVIOCGBIT(0): event types
        je .types
        cmp ecx, 0x21           ; EVIOCGBIT(EV_KEY): keys
        jne lx_zero
        test r8d, r8d
        jz lx_zero
        mov byte [rdx], 0xFE
        mov ecx, 1
.k:     cmp ecx, 29             ; the last one is key 231
        jae lx_zero
        cmp ecx, r8d
        jae lx_zero
        mov byte [rdx + rcx], 0xFF
        inc ecx
        jmp .k
.ver:   mov dword [rdx], 0x10001
        jmp lx_zero
.types: test r8d, r8d
        jz lx_zero
        mov byte [rdx], 0xF     ; EV_SYN, EV_KEY, EV_REL, EV_ABS: keyboard, mouse, touchpad
        jmp lx_zero
.name:  lea rsi, [lx_kbname]
        mov rdi, rdx
        mov ecx, lx_kbname_len
        cmp ecx, r8d
        cmova ecx, r8d
        rep movsb
        jmp lx_zero
.notty: mov rax, -25
        ret

lx_kbdread:                     ; whole input events, 24 bytes each
        push rbx
        push r12
        push r13
        mov rbx, rax
        mov r12, rsi
        mov r13, rdx
        mov rcx, [lx_cur]       ; it reads the keyboard and pointer: lx_run lets it
        or dword [rcx + P_FLAGS], 64    ; run first when an event comes
.again: mov eax, [lx_kev_tail]
        sub eax, [lx_kev_head]
        and eax, 127            ; events waiting
        jnz .got
        mov rax, -11
        test dword [rbx + F_FLAGS], 0x800
        jnz .out
        call lx_sleep
        jmp .again
.got:   mov r8d, eax
        mov rax, r13
        xor edx, edx
        mov ecx, 24
        div rcx                 ; events that fit
        cmp rax, r8
        cmova rax, r8
        test rax, rax
        jz .small
        mov r8, rax
        mov rdi, r12
.e:     mov ecx, [lx_kev_head]
        imul esi, ecx, 24
        add rsi, lx_kevs
        mov ecx, 24
        rep movsb
        mov ecx, [lx_kev_head]
        inc ecx
        and ecx, 127
        mov [lx_kev_head], ecx
        dec r8
        jnz .e
        imul rax, rax, 24
        jmp .out
.small: mov rax, -22
.out:   pop r13
        pop r12
        pop rbx
        ret

; ---- /dev/dri/card0: one screen, one mode, pictures the screen brick shows ----

lx_drm: lea r11, [lx_drmcalls]
.find:  mov ecx, [r11]
        cmp ecx, -1
%ifdef DRMASK                   ; a lab build names each call that has no answer yet
        jne .is
        sub rsp, 32
        mov rdi, rsp
        mov rax, 'drm ask '
        stosq
        mov eax, esi
        mov ecx, 8
        call lx_hex
        mov al, 10
        stosb
        mov rsi, rsp
        mov edx, 17
        call print
        add rsp, 32
        jmp lx_einval
.is:
%else
        je lx_einval
%endif
        cmp esi, ecx
        je .found
        add r11, 12
        jmp .find
; A call that fails is named in the log ("drm no CALL ERRNO ..."): Mesa ends its program
; on some of them without a word. A lab build names all; else a wait that timed out and
; a question with no answer are left out, and 16 lines a boot are the most.
.found: push rsi
        push rdx
        call [r11 + 4]
        pop rdx
        pop rsi
        test rax, rax
        jns .fine
%ifndef DRMASK
        cmp eax, -62            ; ETIME
        je .fine
        cmp sil, 0x40           ; DEVICE_QUERY
        je .fine
        cmp esi, [lx_drmlc]     ; the same call failing the same way again: named once
        jne .new
        cmp eax, [lx_drmle]
        je .fine
.new:   mov [lx_drmlc], esi
        mov [lx_drmle], eax
        cmp byte [lx_drmn], 16
        jae .fine
        inc byte [lx_drmn]
%endif
        push rax
        push rbx
        mov rbx, rdx
        sub rsp, 96
        mov rdi, rsp
        mov rcx, 'drm no  '
        mov [rdi], rcx
        add rdi, 8
        mov eax, esi
        mov ecx, 8
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rsp + 104]
        neg eax
        mov ecx, 2
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rbx + 8]
        mov ecx, 8
        call lx_hex
        mov al, ' '
        stosb
        mov rax, [rbx + 48]
        mov ecx, 12
        call lx_hex
        mov al, ' '
        stosb
        mov rax, [rbx + 56]
        mov ecx, 12
        call lx_hex
        mov al, ' '
        stosb
        mov rax, [rbx + 64]
        mov ecx, 16
        call lx_hex
        mov al, 10
        stosb
        mov rsi, rsp
        mov rdx, rdi
        sub rdx, rsi
        call print
        add rsp, 96
        pop rbx
        pop rax
.fine:  ret
lx_drmcalls:
        LXCALL 0xC04064A0, lx_dres      ; GETRESOURCES
        LXCALL 0xC05064A7, lx_dconn     ; GETCONNECTOR
        LXCALL 0xC01464A6, lx_denc      ; GETENCODER
        LXCALL 0xC06864A1, lx_dgetcrtc  ; GETCRTC
        LXCALL 0xC06864A2, lx_dsetcrtc  ; SETCRTC
        LXCALL 0xC01864B0, lx_dflip     ; PAGE_FLIP
        LXCALL 0xC02064B2, lx_dcreate   ; CREATE_DUMB
        LXCALL 0xC01064B3, lx_dmap      ; MAP_DUMB
        LXCALL 0xC01C64AE, lx_daddfb    ; ADDFB
        LXCALL 0x0000641E, lx_zero      ; SET_MASTER
        LXCALL 0xC01C64A3, lx_dcursor   ; CURSOR
        LXCALL 0x0000641F, lx_zero      ; DROP_MASTER
        LXCALL 0xC0406400, lx_gver      ; VERSION
        LXCALL 0xC00464AF, lx_zero      ; RMFB
        LXCALL 0xC00464B4, lx_ddestroy  ; DESTROY_DUMB
        LXCALL 0x40086409, lx_gclose    ; GEM_CLOSE
        LXCALL 0xC00C642D, lx_gprime    ; PRIME_HANDLE_TO_FD
        LXCALL 0xC00C642E, lx_gimport   ; PRIME_FD_TO_HANDLE
        LXCALL 0xC010640C, lx_gcap      ; GET_CAP
        LXCALL 0xC0286440, lx_gquery    ; the chip's calls: DEVICE_QUERY
        LXCALL 0xC0386441, lx_gcreate   ; GEM_CREATE
        LXCALL 0xC0286442, lx_gmmapoff  ; GEM_MMAP_OFFSET
        LXCALL 0xC0206443, lx_gvmcreate ; VM_CREATE
        LXCALL 0x40186444, lx_gvmdestroy        ; VM_DESTROY
        LXCALL 0x40886445, lx_gbind     ; VM_BIND
        LXCALL 0xC0306446, lx_gqcreate  ; EXEC_QUEUE_CREATE
        LXCALL 0x40186447, lx_gqdestroy ; EXEC_QUEUE_DESTROY
        LXCALL 0x40386449, lx_gexec     ; EXEC
        LXCALL 0xC00864BF, lx_gscreate  ; SYNCOBJ_CREATE
        LXCALL 0xC00864C0, lx_gsdestroy ; SYNCOBJ_DESTROY
        LXCALL 0xC01064C1, lx_gstofd    ; SYNCOBJ_HANDLE_TO_FD
        LXCALL 0xC01064C2, lx_gsfromfd  ; SYNCOBJ_FD_TO_HANDLE
        LXCALL 0xC02864C3, lx_gswait    ; SYNCOBJ_WAIT
        LXCALL 0xC03064CA, lx_gstwait   ; SYNCOBJ_TIMELINE_WAIT
        LXCALL 0xC01064C4, lx_gsreset   ; SYNCOBJ_RESET
        LXCALL 0xC01064C5, lx_gssignal  ; SYNCOBJ_SIGNAL
        LXCALL 0xC018643A, lx_dvbl      ; WAIT_VBLANK
        dd -1

; The same device as a graphics chip: the calls Mesa's driver for Intel's chips makes
; (Linux's "xe" calls; numbers and layouts from its public header, no code of it).
; A program makes objects (memory it maps and the chip reads), an address space of its
; own for the chip (page tables this brick builds: the program names addresses, never
; memory), a queue, and sync objects that tell when a batch ended. The gpu brick runs
; the batches. All of it is the program's own: a number another program made is unknown
; here, and at the program's end everything goes back, after its last batch has ended.
; Limits for now: an object is never freed before its program ends; an address space
; has 511 tables (about 1 GiB named); the end of a batch is seen within 10 ms.
LX_GOBJ  equ 2048               ; objects
LX_GVMS  equ 32                 ; address spaces
LX_GSYN  equ 256                ; sync objects
G_A      equ 0                  ; dq, 0 if free. Object: its MO_ entry. Space: its 2 MiB of
                                ; tables (physical). Queue: dd its space. Sync object: dd 1
G_BUSY   equ 4                  ; queue: dd a batch of it runs
G_SIG    equ 4                  ; sync object: dd what it waited for has ended
G_B      equ 8                  ; dd. Space: tables handed out. Queue, sync object: the
                                ; number of the run it has, or waits for
G_OWN    equ 12                 ; dd: the program that made it, -1 once that ended
%macro GARG 1                   ; the call's words lie in the program's room
        lea rcx, [rdx + %1]
        UPTR rcx, lx_efault
%endmacro

; lx_gnew: rdi = a table, ecx = its entries. rdi = a free one, now the running program's,
; and eax = its number from 1; or eax = 0. The caller fills G_A. Changes rcx r9.
lx_gnew:
        mov r9d, ecx
.f:     cmp qword [rdi + G_A], 0
        je .got
        add rdi, 16
        dec ecx
        jnz .f
        xor eax, eax
        ret
.got:   mov eax, r9d
        sub eax, ecx
        inc eax
        mov r9, [lx_cur]
        mov r9d, [r9 + P_TGID]
        mov [rdi + G_OWN], r9d
        ret

; lx_gget: rdi = a table, ecx = its entries, eax = a number. rdi = that entry if the
; running program made it; else rdi = 0 and the zero flag is set. Changes rax r9.
lx_gget:
        dec eax
        cmp eax, ecx
        jae .no
        shl eax, 4
        add rdi, rax
        cmp qword [rdi + G_A], 0
        je .no
        mov r9, [lx_cur]
        mov r9d, [r9 + P_TGID]
        cmp [rdi + G_OWN], r9d
        jne .no
        test rdi, rdi
        ret
.no:    xor edi, edi
        ret

lx_gcreate:                     ; GEM_CREATE: size in; handle out
        GARG 56
        mov rax, [rdx + 8]
        add rax, 0xFFF
        and rax, -0x1000
        jz lx_einval
        cmp rax, MO_N << 21
        ja lx_einval
        lea r8, [lx_mems]
        mov ecx, LX_MEMS
.m:     cmp dword [r8 + MO_REFS], 0
        je .mo
        add r8, MO_LEN
        dec ecx
        jnz .m
        mov ecx, 4
        call lx_full
.full:  mov rax, -12
        ret
.mo:    lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        push rax
        call lx_gnew
        pop rcx
        test eax, eax
        jnz .made
        mov ecx, 5
        call lx_full
        jmp .full
.made:
        mov [rdi + G_A], r8
        mov dword [r8 + MO_REFS], 1     ; the object's own hold on its memory
        mov [r8 + MO_SIZE], rcx
        movzx ecx, word [rdx + 32]      ; how Mesa wants to see it: 1 cached, 2 gathering
        mov [rdi + G_B], ecx            ; writes
        add eax, 0x100          ; pictures have the low numbers
        mov [rdx + 28], eax
        jmp lx_zero

; GEM_CLOSE: the object is no program's now. Its memory goes back when no batch runs
; and no file or map of it is left.
lx_gclose:
        GARG 8
        mov eax, [rdx]
        sub eax, 0x100
        jbe lx_zero             ; a picture of the screen's: those end with DESTROY_DUMB
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gget
        jz lx_einval
        mov dword [rdi + G_OWN], -1
        call lx_gsweep
        jmp lx_zero

; PRIME_HANDLE_TO_FD: an object as a file, to hand to another program (frame gets a
; window's picture this way). The file keeps the memory alive, as a memfd does.
lx_gprime:
        GARG 12
        mov eax, [rdx]
        sub eax, 0x100
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gget
        jz lx_enoent
        mov r8, [rdi + G_A]
        mov esi, [rdx + 4]
        and esi, 0x80000        ; O_CLOEXEC
        mov eax, FT_MEM
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov [rax + F_A], r8
        mov qword [rax + F_B], 1        ; a chip object: maps of it go around the cache
        inc dword [r8 + MO_REFS]
        push rdx
        call lx_install
        pop rdx
        test rax, rax
        js .r
        mov [rdx + 8], eax
        xor eax, eax
.r:     ret

; PRIME_FD_TO_HANDLE: such a file as an object of the running program. The same object
; gets the same number each time, as Mesa counts on.
lx_gimport:
        GARG 12
        mov edi, [rdx + 8]
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_MEM
        jne lx_einval
        cmp qword [rax + F_B], 1
        jne lx_einval
        mov r8, [rax + F_A]
        mov r9, [lx_cur]
        mov r9d, [r9 + P_TGID]
        lea rdi, [lx_gobj]
        xor eax, eax
.f:     cmp [rdi + G_A], r8
        jne .n
        cmp [rdi + G_OWN], r9d
        je .got
.n:     add rdi, 16
        inc eax
        cmp eax, LX_GOBJ
        jb .f
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gnew
        test eax, eax
        jz .full
        mov [rdi + G_A], r8
        inc dword [r8 + MO_REFS]
        dec eax
.got:   add eax, 0x101
        mov [rdx], eax
        jmp lx_zero
.full:  mov rax, -12
        ret

; ioctl on an object's file: frame says when it reads (SYNC), Mesa hands over and asks
; for the file that tells when drawing is done. Drawing is waited for elsewhere here.
lx_dmactl:
        cmp qword [rax + F_B], 1
        jne .no
        cmp esi, 0x40086200     ; DMA_BUF_IOCTL_SYNC
        je .sync
        cmp esi, 0x40086203     ; IMPORT_SYNC_FILE
        je lx_zero
        cmp esi, 0xC0086202     ; EXPORT_SYNC_FILE: one that is always ready
        jne .no
        push rdx
        mov eax, FT_NULL
        call lx_fnew
        mov esi, 0x80000
        call lx_install
        pop rdx
        test rax, rax
        js .r
        mov [rdx + 4], eax
        xor eax, eax
.r:     ret
.no:    mov rax, -25            ; ENOTTY
        ret
; frame is about to read a picture: wait until the chip has run every batch handed in
; so far, or frame reads rows the chip has not drawn yet. Which batch draws into which
; object is not known here, so it waits for all of those; they take milliseconds. A
; batch handed in after this call draws a later picture: waiting for those too kept
; frame asleep two thirds of the time while a page scrolled.
.sync:  GARG 8
        test dword [rdx], 4     ; the end of a read: nothing to wait for
        jnz lx_zero
        mov eax, [lx_grun]
        push rax                ; the last batch handed in so far
.w:     mov eax, [lx_gfin]
        sub eax, [rsp]
        jns .ran                ; it has ended, and so have all before it
        lea rax, [lx_gqs]
        mov ecx, GP_CTXS
.b:     cmp dword [rax + G_BUSY], 0
        jne .nap
        add rax, 16
        dec ecx
        jnz .b
.ran:   pop rax
        jmp lx_zero
.nap:   xor eax, eax
        call lx_nap
        jmp .w

lx_gmmapoff:                    ; GEM_MMAP_OFFSET: handle in; the offset mmap takes out
        GARG 40
        mov eax, [rdx + 8]
        sub eax, 0x100
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gget
        jz lx_enoent
        mov eax, [rdx + 8]
        shl rax, 28
        mov [rdx + 16], rax
        jmp lx_zero

lx_gvmcreate:                   ; VM_CREATE: an address space; its number out
        GARG 32
        lea rdi, [lx_gvms]
        mov ecx, LX_GVMS
        call lx_gnew
        test eax, eax
        jz .full
        mov ecx, eax
        call lx_chunk           ; zeroed: its first page is the top table
        test rax, rax
        jz .full
        call lx_gflush
        mov [rdi + G_A], rax
        mov dword [rdi + G_B], 1
        mov [rdx + 12], ecx
        jmp lx_zero
.full:  mov rax, -12
        ret

lx_gvmdestroy:                  ; VM_DESTROY: not while a batch runs in it
        GARG 24
        mov eax, [rdx]
        mov r8d, eax
        lea rdi, [lx_gvms]
        mov ecx, LX_GVMS
        call lx_gget
        jz lx_enoent
        lea rax, [lx_gqs]
        mov ecx, GP_CTXS
.q:     cmp [rax + G_A], r8d
        jne .n
        cmp dword [rax + G_BUSY], 0
        jne lx_gbusy
.n:     add rax, 16
        dec ecx
        jnz .q
        cmp byte [lx_gleak], 0  ; the engine stood still once and may still read these
        jne .mark               ; tables: the space is no program's, its memory stays
        mov rax, [rdi + G_A]
        shr rax, 21
        bts [lx_free], rax
        mov qword [rdi + G_A], 0
        jmp lx_zero
.mark:  mov dword [rdi + G_OWN], -1
        jmp lx_zero
lx_gbusy:
        mov rax, -16
        ret

; lx_gflush: rax = 2 MiB (physical) the chip will read. The chip reads memory itself and
; sees nothing that waits in this CPU's cache: the zeros lx_chunk wrote go out to memory.
; Tables are flushed again line by line as they are written, and a program sees an
; object through a view that is not cached. Keeps every register.
lx_gflush:
        push rax
        push rcx
        mov rcx, PHYS
        add rax, rcx
        mov ecx, 0x200000 / 64
.f:     clflush [rax]
        add rax, 64
        dec ecx
        jnz .f
        mfence
        pop rcx
        pop rax
        ret

; lx_gpte: r12 = an address space, r13 = an address in it, esi = 1 to make the tables
; on the way. rax = where that page's entry lies, or 0 (no table, or none left).
; Changes rcx rdx r8 r9 r10.
lx_gpte:
        mov r8, [r12 + G_A]
        mov ecx, 39
.l:     mov rdx, r13
        shr rdx, cl
        and edx, 0x1FF
        mov r9, PHYS
        add r9, r8
        lea r9, [r9 + rdx * 8]
        cmp ecx, 12
        je .at
        mov r8, [r9]
        test r8b, 1
        jnz .dn
        test esi, esi
        jz .no
        mov r10d, [r12 + G_B]
        cmp r10d, 512
        jae .no
        inc dword [r12 + G_B]
        shl r10, 12
        add r10, [r12 + G_A]
        mov r8, r10
        or r10, 3
        mov [r9], r10
        clflush [r9]
.dn:    and r8, -0x1000
        sub ecx, 9
        jmp .l
.at:    mov rax, r9
        ret
.no:    xor eax, eax
        ret

lx_gbind:                       ; VM_BIND: an object's pages at an address (op 0), or
        GARG 136                ; nothing there any more (op 1). One at a time
        cmp dword [rdx + 20], 1
        jne lx_einval
        push rbx
        push r12
        push r13
        push r14
        push r15
        mov eax, [rdx + 8]
        lea rdi, [lx_gvms]
        mov ecx, LX_GVMS
        call lx_gget
        jz .noent
        mov r12, rdi
        mov r13, [rdx + 56]     ; the address,
        mov r14, [rdx + 48]     ; how much,
        mov rbx, [rdx + 40]     ; and from where in the object
        mov rax, r13
        or rax, r14
        or rax, rbx
        test eax, 0xFFF
        jnz .inval
        test r14, r14
        jz .inval
        cmp r14, MO_N << 21
        ja .inval
        mov rax, r13
        shr rax, 48             ; the chip's addresses have 48 bits
        jnz .inval
        lea rax, [r13 + r14 - 1]
        shr rax, 48
        jnz .inval
        xor r15d, r15d
        mov eax, [rdx + 64]
        cmp eax, 1
        je .go
        ja .inval
        mov eax, [rdx + 32]
        sub eax, 0x100
        lea rdi, [lx_gobj]
        mov ecx, LX_GOBJ
        call lx_gget
        jz .noent
        mov r15, [rdi + G_A]
        cmp rbx, [r15 + MO_SIZE] ; first alone: the sum below could wrap past 2^64
        ja .inval
        lea rax, [rbx + r14]
        cmp rax, [r15 + MO_SIZE]
        ja .inval
.go:    push rdx
.p:     xor esi, esi
        test r15, r15
        setnz sil
        call lx_gpte
        test r15, r15
        jz .un
        test rax, rax
        jz .nomem
        mov rdi, rax
        mov rcx, rbx
        shr rcx, 21
        mov rax, [r15 + MO_PC + rcx * 8]
        test rax, rax
        jnz .have
        call lx_chunk
        test rax, rax
        jz .nomem
        mov [r15 + MO_PC + rcx * 8], rax
        call lx_gflush
.have:  mov rcx, rbx
        and ecx, 0x1FFFFF
        add rax, rcx
        or rax, 3
        mov [rdi], rax
        clflush [rdi]
        jmp .nx
.un:    test rax, rax
        jz .nx
        mov qword [rax], 0
        clflush [rax]
.nx:    add r13, 0x1000
        add rbx, 0x1000
        sub r14, 0x1000
        jnz .p
        mfence
        pop rdx
        mov ecx, [rdx + 108]    ; it is done at once: so say its sync objects
        mov rsi, [rdx + 112]
        xor r8d, r8d
        call lx_gsyncs
        jmp .out
.nomem: pop rdx
        mov rax, -12
        jmp .out
.inval: mov rax, -22
        jmp .out
.noent: mov rax, -2
.out:   pop r15
        pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_gsyncs: rsi = a call's list of ecx sync entries (48 bytes each), r8d = the run
; they wait for, 0 for none (they are told at once). rax = 0, or the error. Only sync
; objects to be told are looked at. Changes rax rcx rsi rdi r9.
lx_gsyncs:
        test ecx, ecx
        jz lx_zero
        cmp ecx, 1024           ; as many as Linux takes
        ja lx_einval
        UPTR rsi, lx_efault
        lea eax, [rcx + rcx * 2]
        shl eax, 4
        add rax, rsi            ; the list's end
        UPTR rax, lx_efault
.s:     cmp dword [rsi + 8], 0
        jne .n
        test dword [rsi + 12], 1
        jz .n
        mov eax, [rsi + 16]
        lea rdi, [lx_gsyn]
        push rcx
        mov ecx, LX_GSYN
        call lx_gget
        pop rcx
        jz lx_enoent
        mov [rdi + G_B], r8d
        xor eax, eax
        test r8d, r8d
        setz al
        mov [rdi + G_SIG], eax
.n:     add rsi, 48
        dec ecx
        jnz .s
        jmp lx_zero

lx_gqcreate:                    ; EXEC_QUEUE_CREATE: one engine (render), one space
        GARG 48
        cmp word [rdx + 8], 1
        jne lx_einval
        cmp word [rdx + 10], 1
        jne lx_einval
        mov rsi, [rdx + 24]
        UPTR rsi, lx_efault
        lea rax, [rsi + 8]
        UPTR rax, lx_efault
        cmp word [rsi], 1       ; the engine: 0 render, 1 copy
        ja lx_einval
        mov eax, [rdx + 12]
        lea rdi, [lx_gvms]
        mov ecx, LX_GVMS
        call lx_gget
        jz lx_enoent
        lea rdi, [lx_gqs]
        mov ecx, GP_CTXS
        call lx_gnew
        test eax, eax
        jz .full
        mov ecx, [rdx + 12]
        mov [rdi + G_A], ecx
        mov dword [rdi + G_BUSY], 0
        mov dword [rdi + G_B], 0
        mov [rdx + 20], eax
        mov rsi, [rdx + 24]
        mov cl, [rsi]
        lea rax, [lx_gqs]
        sub rdi, rax
        shr rdi, 4              ; the queue's place, as lx_gexec counts it
        mov [lx_gqeng + rdi], cl
        jmp lx_zero
.full:  mov rax, -12
        ret

lx_gqdestroy:                   ; EXEC_QUEUE_DESTROY: not while its batch runs
        GARG 24
        mov eax, [rdx]
        lea rdi, [lx_gqs]
        mov ecx, GP_CTXS
        call lx_gget
        jz lx_enoent
        cmp dword [rdi + G_BUSY], 0
        jne lx_gbusy
        mov qword [rdi], 0
        mov qword [rdi + 8], 0
        jmp lx_zero

lx_gexec:                       ; EXEC: run the batch at an address of the queue's space
        sfence                  ; what the program wrote through a gathering view: to memory
        GARG 56
        cmp word [rdx + 32], 1
        je .again
        ja lx_einval
        mov eax, [rdx + 8]      ; no batch: its sync objects are told when the queue's
        lea rdi, [lx_gqs]       ; last batch has ended, at once if none runs
        mov ecx, GP_CTXS
        call lx_gget
        jz lx_enoent
        xor r8d, r8d
        cmp dword [rdi + G_BUSY], 0
        je .idle
        mov r8d, [rdi + G_B]
.idle:  mov ecx, [rdx + 12]
        mov rsi, [rdx + 16]
        jmp lx_gsyncs
.again: mov eax, [rdx + 8]
        lea rdi, [lx_gqs]
        mov ecx, GP_CTXS
        call lx_gget
        jz lx_enoent
        cmp dword [rdi + G_BUSY], 0
        je .free
        push rdx                ; one batch of a queue at a time: wait for the last
        xor eax, eax
        call lx_nap
        pop rdx
        jmp .again
.free:  mov r10, rdi
        mov eax, [rdi + G_A]
        lea rdi, [lx_gvms]
        mov ecx, LX_GVMS
        call lx_gget
        jz lx_enoent
        mov r11, [rdi + G_A]
        inc dword [lx_grun]     ; the run's number, never 0
        jnz .ok
        inc dword [lx_grun]
.ok:    mov r8d, [lx_grun]
        mov ecx, [rdx + 12]
        mov rsi, [rdx + 16]
        call lx_gsyncs
        test rax, rax
        jnz .r
        xor eax, eax
        cmp dword [r10 + G_B], 0
        jne .ran
        mov eax, 0x10000        ; the queue's first batch: its context starts empty
.ran:   mov [r10 + G_B], r8d
        mov dword [r10 + G_BUSY], 1
        push r10
        lea rcx, [lx_gqs]
        sub r10, rcx
        shr r10, 4              ; its context in the gpu brick
        shl r8, 32
        or r8, r10
        or r8, rax
        movzx eax, byte [lx_gqeng + r10]
        shl eax, 8              ; and its engine
        or r8, rax
        mov rcx, [rdx + 24]
        mov rdx, r8
        mov r8, r11
        mov edi, GPU
        mov esi, 2
        call send
        pop rcx
        test eax, eax
        jns .sent
        sub rsp, 16             ; the message queue was full, so the batch is lost: end
        mov dword [rsp + 4], 1  ; it as a GPUDONE "did not run" would, or the next EXEC
        mov eax, [rcx + G_B]    ; and frame's SYNC wait for it for ever
        mov [rsp + 12], eax
        lea rax, [lx_gqs]
        sub rcx, rax
        shr rcx, 4
        mov [rsp + 8], ecx
        mov rdi, rsp
        call lx_gdone
        add rsp, 16
        mov rax, -11
        ret
.sent:  xor eax, eax
.r:     ret

; ---- /dev/kvm: a guest machine, as Linux's KVM gives one ----
; One VM with one vCPU at a time, for the program that made it. The guest's memory is
; that program's own room: when the guest first touches a slot's address, the vmx brick
; stops it (KX_EPT) and lx_kvmap gives the guest's page tables (EPT) that part of the
; room, as the program's page entries say then. When the program lets memory go
; (munmap, madvise, exit), lx_kvlose empties those tables, so the guest never reaches a
; piece that has gone elsewhere. Not yet: MMIO, the interrupt controller, MSRs, more
; vCPUs.
KVM_SLOTS equ 128
KVM_ROUTES equ 128              ; message lines a VM's program may name
KS_GPA   equ 0                  ; a memory slot: the guest's address,
KS_SIZE  equ 8                  ; its length (0: the slot is empty),
KS_UA    equ 16                 ; and the program's address it stands for
KS_FLAGS equ 24                 ; dd: 2 = the guest may only read it
KS_LEN   equ 32
KVM_EPTMASK equ 0x000FFFFFFFFFF000      ; an EPT entry's address bits

lx_kvopen:                      ; open("/dev/kvm"): ENODEV without VT-x
        push rbx
        mov eax, 1
        cpuid
        pop rbx
        bt ecx, 5
        jnc lx_enodev
        mov ecx, 0x3A           ; the firmware's switch: locked with VT-x not allowed
        rdmsr
        and eax, 5
        cmp eax, 1
        je lx_enodev
        mov eax, FT_KVM
        call lx_fnew
        jmp lx_install

; lx_kvctl: ioctl on a FT_KVM file: rax = it (F_A: -1 /dev/kvm, 1 the VM, 2 the vCPU),
; esi = the call, rdx = its argument.
lx_kvctl:
        mov rcx, [rax + F_A]
        cmp esi, 0xAE03         ; KVM_CHECK_EXTENSION
        je lx_kvcap
        cmp rcx, 1
        je lx_kvvm
        cmp rcx, 2
        jge lx_kvcpu_ctl
        cmp esi, 0xAE00         ; KVM_GET_API_VERSION
        je .api
        cmp esi, 0xC004AE02     ; KVM_GET_MSR_INDEX_LIST
        je lx_kvmsrlist
        cmp esi, 0xC008AE05     ; KVM_GET_SUPPORTED_CPUID
        je lx_kvcpuids
        cmp esi, 0x8008AE9D     ; KVM_X86_GET_MCE_CAP_SUPPORTED: none
        je .mce
        cmp esi, 0xAE04         ; KVM_GET_VCPU_MMAP_SIZE: kvm_run, then the port data
        je .msz
        cmp esi, 0xAE01         ; KVM_CREATE_VM
        jne lx_kvwhat
        test rdx, rdx           ; the plain machine type only
        jnz lx_einval
        cmp qword [lx_kvpd], 0
        jne .busy
        mov eax, FT_KVM
        call lx_fnew
        test rax, rax
        jz lx_enfile
        mov qword [rax + F_A], 1
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_PD]
        mov [lx_kvpd], rcx      ; the VM is this program's
        mov dword [lx_kvrefs], 1
        push rax
        lea rdi, [lx_kvslots]
        mov ecx, KVM_SLOTS * KS_LEN / 8
        xor eax, eax
        rep stosq
        pop rax
        mov esi, 1 << 19        ; O_CLOEXEC, as KVM opens it
        jmp lx_install
.api:   mov eax, 12
        ret
.msz:   mov eax, 8192
        ret
.busy:  mov rax, -16            ; EBUSY: one VM at a time
        ret
.mce:   GARG 8
        mov qword [rdx], 0
        jmp lx_zero

lx_kvmsrlist:                   ; struct kvm_msr_list at rdx: the registers a program may ask for
        GARG 4
        mov eax, [rdx]
        mov dword [rdx], KV_NMSR
        cmp eax, KV_NMSR
        jb lx_kve2big
        GARG 4 + KV_NMSR * 4
        lea rsi, [lx_kv_msrlist]
        lea rdi, [rdx + 4]
        mov ecx, KV_NMSR
        rep movsd
        jmp lx_zero
lx_kve2big:
        mov rax, -7             ; E2BIG
        ret

; lx_kvcpe: one entry of a CPUID list at rdi: function eax, index ecx, flags r8d, with
; this CPU's answer. rsi = the entry, rdi = behind it. Changes rax rcx rdx.
lx_kvcpe:
        push rbx
        mov [rdi], eax
        mov [rdi + 4], ecx
        mov [rdi + 8], r8d
        cpuid
        mov [rdi + 12], eax
        mov [rdi + 16], ebx
        mov [rdi + 20], ecx
        mov [rdi + 24], edx
        xor eax, eax
        mov [rdi + 28], eax
        mov [rdi + 32], rax
        mov rsi, rdi
        add rdi, 40
        pop rbx
        ret

; lx_kvcpuids: KVM_GET_SUPPORTED_CPUID: what a guest's CPUID may say: this CPU's answers,
; less what a guest cannot have here (VT-x, the APIC's newer ways, PCID, what needs
; settings of VT-x that are off), plus "a guest" and KVM's own two leaves.
lx_kvcpuids:
        GARG 8
        push r12
        push r13
        mov r12, rdx
        mov rax, cr4
        xor r13d, r13d
        bt eax, 18
        setc r13b               ; 1: XSAVE is on here, so a guest may have it too
        lea rdi, [lx_kvtmp]
        xor r8d, r8d
        xor eax, eax
        xor ecx, ecx
        call lx_kvcpe
        mov eax, 1
        xor ecx, ecx
        call lx_kvcpe
        and dword [rsi + 20], L1C
        or dword [rsi + 20], 1 << 31
        and dword [rsi + 24], L1D
        test r13d, r13d
        jnz .x1
        and dword [rsi + 20], ~(1 << 26 | 1 << 28 | 1 << 29 | 1 << 12)
.x1:    mov eax, 7
        xor ecx, ecx
        mov r8d, 1              ; the index counts
        call lx_kvcpe
        mov dword [rsi + 12], 0
        and dword [rsi + 16], L7B
        and dword [rsi + 20], L7C
        and dword [rsi + 24], L7D
        test r13d, r13d
        jnz .x7
        and dword [rsi + 16], ~(1 << 5)
        and dword [rsi + 20], ~(1 << 9 | 1 << 10)
        jmp .nod
.x7:    mov eax, 0xD            ; XSAVE: x87, SSE and AVX only
        xor ecx, ecx
        call lx_kvcpe
        and dword [rsi + 12], 7
        mov eax, 576
        test dword [rsi + 12], 4
        jz .d0
        mov eax, 832
.d0:    mov [rsi + 16], eax
        mov [rsi + 20], eax
        mov dword [rsi + 24], 0
        push rax
        mov eax, 0xD
        mov ecx, 1
        call lx_kvcpe
        pop rax
        and dword [rsi + 12], 7
        mov [rsi + 16], eax
        mov dword [rsi + 20], 0
        mov dword [rsi + 24], 0
        mov eax, 0xD
        mov ecx, 2
        call lx_kvcpe
.nod:   xor r8d, r8d
        xor eax, eax            ; KVM's two: its name, and no extras
        mov ecx, 10
        push rdi
        rep stosq
        pop rdi
        mov dword [rdi], 0x40000000
        mov dword [rdi + 12], 0x40000001
        mov dword [rdi + 16], 'KVMK'
        mov dword [rdi + 20], 'VMKV'
        mov dword [rdi + 24], 'M'
        mov dword [rdi + 40], 0x40000001
        add rdi, 80
        mov eax, 0x80000000
        xor ecx, ecx
        call lx_kvcpe
        mov dword [rsi + 12], 0x80000008
        mov eax, 0x80000001
        xor ecx, ecx
        call lx_kvcpe
        mov dword [rsi + 16], 0
        and dword [rsi + 20], E1C
        and dword [rsi + 24], E1D
        mov eax, 0x80000008
        xor ecx, ecx
        call lx_kvcpe
        xor eax, eax
        mov [rsi + 16], eax
        mov [rsi + 20], rax
        lea rsi, [lx_kvtmp]
        sub rdi, rsi
        mov rax, rdi            ; bytes
        xor edx, edx
        mov ecx, 40
        div ecx                 ; entries
        mov rdx, r12
        cmp [rdx], eax
        jb .big
        lea rcx, [rdx + rdi + 8]
        UPTR rcx, .flt
        mov [rdx], eax
        mov rcx, rdi
        lea rdi, [rdx + 8]
        rep movsb
        xor eax, eax
        jmp .r
.big:   mov rax, -7
        jmp .r
.flt:   mov rax, -14
.r:     pop r13
        pop r12
        ret
L1C equ 0x76D83203
L1D equ 0x0F8BBB7F
L7B equ 0x219C03A9
L7C equ 0x1A000704
L7D equ 0x00004410
E1C equ 0x00000121
E1D equ 0x24100800
KV_MSRCODE lx_kv

; lx_kvcap: what this /dev/kvm has, by KVM's feature number (rdx): 0 for the rest.
lx_kvcap:
        test edx, edx           ; IRQCHIP and SPLIT_IRQCHIP: if the CPU can keep the
        jz lx_kvapicv           ; local APIC's registers itself
        cmp edx, 121
        je lx_kvapicv
        lea rcx, [lx_kvcaps]
.l:     movzx eax, word [rcx]
        cmp eax, 0xFFFF
        je lx_zero
        cmp eax, edx
        je .hit
        add rcx, 4
        jmp .l
.hit:   movzx eax, word [rcx + 2]
        ret
lx_kvcaps:                      ; feature, answer
        dw 3, 1                 ; USER_MEMORY
        dw 4, 1                 ; SET_TSS_ADDR
        dw 7, 1                 ; EXT_CPUID
        dw 9, KVM_CPUS          ; NR_VCPUS
        dw 10, KVM_SLOTS        ; NR_MEMSLOTS
        dw 14, 1                ; MP_STATE
        dw 16, 1                ; SYNC_MMU
        dw 21, 1                ; DESTROY_MEMORY_REGION_WORKS
        dw 25, 1024             ; IRQ_ROUTING: so many lines
        dw 26, 1                ; IRQ_INJECT_STATUS
        dw 30, 1                ; JOIN_MEMORY_REGIONS_WORKS
        dw 31, 32               ; MCE: the count of banks
        dw 32, 1                ; IRQFD: asked for, never used without a device that needs it
        dw 36, 1                ; IOEVENTFD
        dw 37, 1                ; SET_IDENTITY_MAP_ADDR
        dw 39, 1                ; ADJUST_CLOCK
        dw 40, 1                ; INTERNAL_ERROR_DATA
        dw 41, 1                ; VCPU_EVENTS
        dw 50, 1                ; DEBUGREGS
        dw 51, 1                ; X86_ROBUST_SINGLESTEP
        dw 55, 1                ; XSAVE
        dw 56, 1                ; XCRS
        dw 66, KVM_CPUS         ; MAX_VCPUS
        dw 77, 1                ; SIGNAL_MSI
        dw 81, 1                ; READONLY_MEM
        dw 122, 1               ; IOEVENTFD_ANY_LENGTH
        dw 128, KVM_CPUS        ; MAX_VCPU_ID
        dw 136, 1               ; IMMEDIATE_EXIT
        dw 0xFFFF

; lx_kvapicv: eax = 1 if this CPU keeps a guest's local APIC itself (its registers in a
; page, its interrupts handed over without a stop), which the split chip here needs.
lx_kvapicv:
        mov ecx, 0x48B
        rdmsr
        and edx, 0x301
        cmp edx, 0x301
        jne lx_zero
        mov ecx, 0x482
        rdmsr
        bt edx, 21
        jnc lx_zero
        mov eax, 1
        ret

; /dev/kvm's interrupt chip, split in two: the CPU's own chip (the local APIC) is
; kept here and its timer too; the program keeps the board's chips and sends each
; interrupt as a message (MSI): address eax, data edx.

; A guest has up to KVM_CPUS CPUs. One vCPU's block is in lx_kvcpu at a time, with what
; follows it up to lx_kvxend; the others are kept in lx_kvstore. A vCPU's thread brings
; its own in before it touches it (lx_kvuse). What one CPU sends another, and what the
; program's chip sends, is written where the target's block is just then (lx_kvxp).

; lx_kvxp: eax = a vCPU's number. rax = its block: lx_kvcpu if it is the one in use,
; else its place in lx_kvstore. Changes nothing else.
lx_kvxp:
        cmp eax, [lx_kvcurn]
        je .cur
        imul eax, eax, KVX
        push rcx
        lea rcx, [lx_kvstore]
        add rax, rcx
        pop rcx
        ret
.cur:   lea rax, [lx_kvcpu]
        ret

; lx_kvuse: ecx = a vCPU's number: its block comes into lx_kvcpu, and the one there
; goes to its place in lx_kvstore. While another vCPU's guest runs, and while others
; wait that are before it in the round, the thread sleeps: the guest gives way at the
; next tick at the latest (lx_kvdone). Changes rax rcx.
lx_kvuse:
        cmp ecx, [lx_kvcurn]
        je .r
        push rdx
        push rsi
        push rdi
        push rcx
.l:     mov ecx, [rsp]
        cmp ecx, [lx_kvcurn]
        je .mine
        bts dword [lx_kvwantm], ecx
        cmp dword [lx_kvcpu + KV_STATE], 1
        je .slp
        mov eax, [lx_kvcurn]    ; whose turn: the first that waits, counting on from
.t:     inc eax                 ; the one in use
        and eax, KVM_CPUS - 1
        bt dword [lx_kvwantm], eax
        jnc .t
        cmp eax, ecx
        je .swap
.slp:   mov eax, KVM_CH
        call lx_sleepch
        jmp .l
.swap:  btr dword [lx_kvwantm], ecx
        mov eax, [lx_kvcurn]
        imul eax, eax, KVX
        lea rdi, [lx_kvstore]
        add rdi, rax
        lea rsi, [lx_kvcpu]
        mov ecx, KVX / 8
        rep movsq
        mov eax, [rsp]
        mov [lx_kvcurn], eax
        imul eax, eax, KVX
        lea rsi, [lx_kvstore]
        add rsi, rax
        lea rdi, [lx_kvcpu]
        mov ecx, KVX / 8
        rep movsq
        cmp dword [lx_kvwantm], 0       ; the next in the round looks again: this one
        je .out                         ; may leave without a guest run
        mov eax, KVM_CH
        call lx_wakek
        jmp .out
.mine:  btr dword [lx_kvwantm], ecx
.out:   pop rcx
        pop rdi
        pop rsi
        pop rdx
.r:     ret

; lx_kvhits: ZF = 0 if the vCPU r9d is the one a message names: eax = the number in it,
; ecx = 1 if that is a group (logical), 0 if it is the CPU's own number. Changes rax
; rcx.
lx_kvhits:
        push rdx
        mov edx, eax
        mov eax, r9d
        call lx_kvxp
        test ecx, ecx
        jnz .log
        cmp edx, 0xFF           ; all of them
        je .yes
        mov ecx, [rax + KV_LAPIC + 0x20]
        shr ecx, 24
        cmp ecx, edx
        jne .no
.yes:   pop rdx
        or eax, 1               ; ZF = 0
        ret
.log:   mov ecx, [rax + KV_LAPIC + 0xD0]
        shr ecx, 24
        mov eax, [rax + KV_LAPIC + 0xE0]
        shr eax, 28
        cmp eax, 0xF            ; flat: one bit for each CPU
        je .flat
        mov eax, ecx
        xor eax, edx
        test eax, 0xF0          ; else in groups of four: its group,
        jnz .no
        and ecx, 0xF            ; and its bit in it
.flat:  test ecx, edx
        jnz .yes
.no:    pop rdx
        xor eax, eax
        ret

; lx_kvgive: an interrupt for the vCPU r9d: edx = the message's data (the vector, how
; it comes in bits 8 to 10, "level" in bit 15). It waits in its lx_kvpend until that
; CPU next goes in (lx_kvmerge), and its thread wakes. eax = 1 if it was taken. Changes
; rax rcx r11.
lx_kvgive:
        mov eax, r9d
        call lx_kvxp
        mov r11, rax
        mov ecx, edx
        shr ecx, 8
        and ecx, 7
        cmp ecx, 4
        je .nmi
        test byte [r11 + KV_LAPIC + 0xF1], 1    ; the guest has that APIC off
        jz lx_zero
        movzx eax, dl
        cmp eax, 16
        jb lx_zero
        bts dword [r11 + lx_kvpend - lx_kvcpu], eax
        btr dword [r11 + lx_kvpendl - lx_kvcpu], eax
        bt edx, 15              ; "level": the program hears when the guest ends it
        jnc .wake
        bts dword [r11 + lx_kvpendl - lx_kvcpu], eax
.wake:  call lx_kvwk            ; a vCPU that sleeps in HLT looks again
        mov eax, 1
        ret
.nmi:   mov byte [r11 + lx_kvpnmi - lx_kvcpu], 1
        jmp .wake

; lx_kvmsi: the program's chip has an interrupt for the guest: eax = the message's
; address (which CPU), edx = its data. eax = 1 if a CPU took it. Changes rax rcx rdx
; r11.
lx_kvmsi:
        mov ecx, edx
        shr ecx, 8
        and ecx, 7
        cmp ecx, 4
        je .ok
        cmp ecx, 1
        ja lx_zero              ; SMI, INIT, "from the old chip": not through here
.ok:    push r8
        push r9
        push r10
        mov r8d, eax
        xor r9d, r9d
        xor r10d, r10d
.l:     bt dword [lx_kvhave], r9d
        jnc .n
        mov eax, r8d
        shr eax, 12
        movzx eax, al
        mov ecx, r8d
        shr ecx, 2
        and ecx, 1
        call lx_kvhits
        jz .n
        call lx_kvgive
        test eax, eax
        jz .n
        mov r10d, 1
        test dh, 1              ; "the one with least to do": the first that takes it
        jnz .d
.n:     inc r9d
        cmp r9d, KVM_CPUS
        jb .l
.d:     mov eax, r10d
        pop r10
        pop r9
        pop r8
        ret

; lx_kvipi: the CPU in use sent the vCPU r9d a message through its own chip: r8d = what
; it wrote (the ICR). An interrupt waits there; an INIT and a start address (SIPI) are
; kept for that CPU's thread (lx_kvstart). Changes rax rcx rdx r11.
lx_kvipi:
        mov ecx, r8d
        shr ecx, 8
        and ecx, 7
        cmp ecx, 5
        je .init
        cmp ecx, 6
        je .sipi
        cmp ecx, 4
        je .fix
        cmp ecx, 1
        ja .r
.fix:   mov edx, r8d
        and edx, 0x7FF
        jmp lx_kvgive
.init:  cmp r9d, [lx_kvcurn]
        je .r
        bt r8d, 14              ; "level, and low": the old way to end an INIT
        jc .i1
        bt r8d, 15
        jc .r
.i1:    mov eax, r9d
        call lx_kvxp
        mov byte [rax + lx_kvxinit - lx_kvcpu], 1
        mov byte [rax + lx_kvxsipi - lx_kvcpu], 0
        jmp .wk
.sipi:  cmp r9d, [lx_kvcurn]
        je .r
        mov eax, r9d
        call lx_kvxp
        mov [rax + lx_kvxvec - lx_kvcpu], r8b
        mov byte [rax + lx_kvxsipi - lx_kvcpu], 1
.wk:    jmp lx_kvwk
.r:     ret

; lx_kvwk: the thread of the vCPU r9d looks again. Changes rax rcx r11: lx_wakek may
; send a message, which changes more.
lx_kvwk:
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        push r10
        mov eax, KVM_CH - 1
        sub eax, r9d
        call lx_wakek
        pop r10
        pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        ret

; lx_kvstart: what another CPU of the guest sent this one to start it. An INIT leaves
; it as after a reset, waiting; a start address then sets it going there, 16-bit.
; Changes rax rcx rdi.
lx_kvstart:
        cmp byte [lx_kvxinit], 0
        je .s
        mov byte [lx_kvxinit], 0
        push qword [lx_kvcpu + KV_SREGS + 272]
        lea rdi, [lx_kvcpu]     ; its registers, all of KV_REGS and KV_SREGS
        mov ecx, KV_RUN / 8
        xor eax, eax
        rep stosq
        pop qword [lx_kvcpu + KV_SREGS + 272]
        call lx_kvregs0
        xor eax, eax
        mov [lx_kvcpu + KV_INTR], eax
        mov [lx_kvcpu + KV_NMI], eax
        mov [lx_kvcpu + KV_REINJ], rax
        mov [lx_kvcpu + KV_REINJ + 8], eax
        mov [lx_kvcpu + KV_ISTATE], eax
        mov [lx_kvcpu + KV_IN], eax
        mov [lx_kvmpend], al
        mov dword [lx_kvcpu + KV_MP], 2
.s:     cmp byte [lx_kvxsipi], 0
        je .r
        mov byte [lx_kvxsipi], 0
        cmp dword [lx_kvcpu + KV_MP], 2
        jne .r
        movzx eax, byte [lx_kvxvec]
        shl eax, 8
        mov [lx_kvcpu + KV_SREGS + 12], ax
        shl eax, 4
        mov [lx_kvcpu + KV_SREGS], rax
        mov qword [lx_kvcpu + 128], 0
        mov dword [lx_kvcpu + KV_MP], 0
.r:     ret

; lx_kvmerge: what waits for the guest goes into its local APIC, and its timer fires if
; due. Only while the guest stands still. Changes rax rcx rdx r8 r9 r10.
lx_kvmerge:
        cmp byte [lx_kvsplit], 0
        je .r
        call lx_kvtfire
        lea r9, [lx_kvcpu + KV_LAPIC]
        lea r10, [lx_kvpend]
        xor ecx, ecx
.l:     xor eax, eax
        mov eax, [r10 + rcx * 4]        ; no xchg with memory: it locks, and across two
        test eax, eax                   ; cache lines a host stops the thread for each one
        jz .n
        mov dword [r10 + rcx * 4], 0
        mov edx, ecx
        shl edx, 4
        or [r9 + rdx + 0x200], eax      ; it waits
        mov r8d, eax
        not r8d
        and [r9 + rdx + 0x180], r8d     ; level or not
        and eax, [r10 + rcx * 4 + 32]
        or [r9 + rdx + 0x180], eax
        and [r10 + rcx * 4 + 32], r8d
.n:     inc ecx
        cmp ecx, 8
        jb .l
        xor eax, eax
        xchg al, [lx_kvpnmi]
        test al, al
        jz .r
        mov dword [lx_kvcpu + KV_NMI], 1
.r:     ret

; lx_kvtfire: the local APIC's timer: if its time has come, its interrupt waits; a
; periodic one starts again. Changes rax rcx rdx.
lx_kvtfire:
        cmp qword [lx_kvtdl], 0
        je .r
        call lx_fine
        cmp rax, [lx_kvtdl]
        jb .r
        mov ecx, [lx_kvcpu + KV_LAPIC + 0x320]
        bt ecx, 17              ; periodic
        jnc .once
        mov rdx, [lx_kvtper]
        add [lx_kvtdl], rdx
        cmp rax, [lx_kvtdl]
        jb .fire
        add rax, rdx            ; far behind: from now
        mov [lx_kvtdl], rax
        jmp .fire
.once:  mov qword [lx_kvtdl], 0
.fire:
        bt ecx, 16              ; masked
        jc .r
        test byte [lx_kvcpu + KV_LAPIC + 0xF1], 1
        jz .r
        movzx eax, cl
        cmp eax, 16
        jb .r
        bts dword [lx_kvpend], eax
        btr dword [lx_kvpendl], eax
.r:     ret

; lx_kvtarm: the guest set its timer's count or divider: it runs from now. One count
; is one ns times the divider, as in KVM. Changes rax rcx rdx.
lx_kvtarm:
        mov qword [lx_kvtdl], 0
        mov eax, [lx_kvcpu + KV_LAPIC + 0x380]
        test eax, eax
        jz .r
        mov ecx, [lx_kvcpu + KV_LAPIC + 0x3E0]
        mov edx, ecx
        and ecx, 3
        shr edx, 1
        and edx, 4
        or ecx, edx
        inc ecx
        and ecx, 7              ; the divider as a shift: 7 means 1, 0 means 2
        mov [lx_kvtsh], ecx
        shl rax, cl
        mov [lx_kvtper], rax
        push rax
        call lx_fine
        pop rcx
        add rax, rcx
        mov [lx_kvtdl], rax
.r:     ret

; lx_kvtcur: eax = the timer's count now. Changes rcx rdx.
lx_kvtcur:
        cmp qword [lx_kvtdl], 0
        je lx_zero
        call lx_fine
        mov rdx, [lx_kvtdl]
        sub rdx, rax
        jbe lx_zero
        mov ecx, [lx_kvtsh]
        shr rdx, cl
        mov eax, edx
        ret

; lx_kvapw: the guest wrote the register of its local APIC that KV_QUAL names; the new
; value is in the block already. The timer's two, a message to a CPU of the guest, and
; the error register, which a write empties. Changes rax rcx rdx r11.
lx_kvapw:
        mov eax, [lx_kvcpu + KV_QUAL]
        and eax, 0xFFF
        cmp eax, 0x380
        je lx_kvtarm
        cmp eax, 0x3E0
        je lx_kvtarm
        cmp eax, 0x280
        je .esr
        cmp eax, 0x300
        jne .r
        push r8
        push r9
        mov r8d, [lx_kvcpu + KV_LAPIC + 0x300]
        xor r9d, r9d
.c:     bt dword [lx_kvhave], r9d
        jnc .cn
        mov ecx, r8d
        shr ecx, 18
        and ecx, 3              ; 0 the one named, 1 itself, 2 all, 3 all but itself
        jz .dst
        cmp ecx, 2
        je .hit
        cmp r9d, [lx_kvcurn]
        sete al
        cmp ecx, 1
        sete cl
        cmp al, cl
        je .hit
        jmp .cn
.dst:   mov eax, [lx_kvcpu + KV_LAPIC + 0x310]
        shr eax, 24
        mov ecx, r8d
        shr ecx, 11
        and ecx, 1
        call lx_kvhits
        jz .cn
.hit:   call lx_kvipi
.cn:    inc r9d
        cmp r9d, KVM_CPUS
        jb .c
        pop r9
        pop r8
.r:     ret
.esr:   mov dword [lx_kvcpu + KV_LAPIC + 0x280], 0
        ret

; lx_kvwakes: ZF = 0 if something waits that ends the guest's HLT. Changes rax rcx rdx.
lx_kvwakes:
        lea rcx, [lx_kvcpu + KV_LAPIC + 0x200]
        xor eax, eax
        mov edx, 8
.l:     or eax, [rcx]
        add rcx, 16
        dec edx
        jnz .l
        or eax, [lx_kvcpu + KV_INTR]
        or eax, [lx_kvcpu + KV_NMI]
        ret

; lx_kvroute: KVM_SET_GSI_ROUTING: which message each of the program's lines sends.
lx_kvroute:
        GARG 8
        mov ecx, [rdx]
        cmp ecx, 4096
        ja lx_einval
        mov r8d, ecx
        imul rcx, rcx, 48
        lea rcx, [rdx + rcx + 8]
        UPTR rcx, lx_efault
        lea rsi, [rdx + 8]
        lea rdi, [lx_kvroutes]
        xor r9d, r9d
.l:     test r8d, r8d
        jz .end
        cmp dword [rsi + 4], 2  ; a message (MSI); the board's chips are the program's
        jne .n
        cmp r9d, KVM_ROUTES
        jae .n
        mov eax, [rsi]
        mov [rdi], eax
        mov eax, [rsi + 16]
        mov [rdi + 4], eax
        mov eax, [rsi + 24]
        mov [rdi + 8], eax
        add rdi, 12
        inc r9d
.n:     add rsi, 48
        dec r8d
        jmp .l
.end:   mov [lx_kvnroute], r9d
        jmp lx_zero

; lx_kvline: KVM_IRQ_LINE and KVM_IRQ_LINE_STATUS: a line went up or down. Up sends its
; message; the second call hears whether the guest got it.
lx_kvline:
        GARG 8
        mov r10d, esi
        mov eax, [rdx]
        mov r8d, [rdx + 4]
        xor r9d, r9d            ; not delivered
        test r8d, r8d
        jz .st
        lea rcx, [lx_kvroutes]
        mov r8d, [lx_kvnroute]
.f:     test r8d, r8d
        jz .st
        cmp eax, [rcx]
        je .hit
        add rcx, 12
        dec r8d
        jmp .f
.hit:   push rdx
        push r10
        mov eax, [rcx + 4]
        mov edx, [rcx + 8]
        call lx_kvmsi
        pop r10
        pop rdx
        mov r9d, eax
.st:    cmp r10d, 0xC008AE67
        jne lx_zero
        mov [rdx], r9d
        jmp lx_zero

lx_kvsmsi:                      ; KVM_SIGNAL_MSI: one message, straight
        GARG 32
        mov eax, [rdx]
        mov edx, [rdx + 8]
        jmp lx_kvmsi

; lx_kvgsi: eax = one of the program's lines. Its message goes to the guest, if the
; routes have one. Changes rax rcx rdx r8 r11.
lx_kvgsi:
        lea rcx, [lx_kvroutes]
        mov r8d, [lx_kvnroute]
.f:     test r8d, r8d
        jz lx_zero
        cmp eax, [rcx]
        je .hit
        add rcx, 12
        dec r8d
        jmp .f
.hit:   mov eax, [rcx + 4]
        mov edx, [rcx + 8]
        jmp lx_kvmsi

; lx_kvioeventfd: KVM_IOEVENTFD: a guest's write to this port or device address adds one
; to this eventfd, and the guest goes on without the program's vCPU thread hearing of it.
; A virtio disk is rung so: another thread of the program does the work.
lx_kvioeventfd:
        GARG 64
        mov r8, [rdx]           ; the value it must write, with flag 1
        mov r9, [rdx + 8]       ; where
        mov r10d, [rdx + 16]    ; how wide, 0 for any
        mov edi, [rdx + 20]
        mov r11d, [rdx + 24]    ; 1 the value counts, 2 a port, 4 take it away
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_EVENT
        jne lx_einval
        lea rcx, [lx_kvioev]
        mov edx, KVM_IOEVS
        test r11d, 4
        jnz .d
.f:     cmp qword [rcx + 24], 0
        je .put
        add rcx, 32
        dec edx
        jnz .f
        jmp lx_enospc
.put:   mov [rcx], r9
        mov [rcx + 8], r8
        mov [rcx + 16], r10d
        mov [rcx + 20], r11d
        mov [rcx + 24], rax
        inc dword [lx_kvnioev]
        jmp lx_zero
.d:     cmp [rcx + 24], rax
        jne .dn
        cmp [rcx], r9
        jne .dn
        mov edi, [rcx + 20]
        xor edi, r11d
        test edi, 2
        jnz .dn
        mov qword [rcx + 24], 0
        dec dword [lx_kvnioev]
        jmp lx_zero
.dn:    add rcx, 32
        dec edx
        jnz .d
        jmp lx_enoent

; lx_kvioevhit: the guest wrote r8 (ecx bytes) to rax, a port (edx = 2) or a device
; address (edx = 0). eax = 1 if an eventfd waits for that: it got its one.
; Changes rcx rdx rdi r9 r10 r11.
lx_kvioevhit:
        lea rdi, [lx_kvioev]
        mov r9d, KVM_IOEVS
.f:     cmp qword [rdi + 24], 0
        je .n
        cmp [rdi], rax
        jne .n
        mov r10d, [rdi + 20]
        mov r11d, r10d
        and r11d, 2
        cmp r11d, edx
        jne .n
        mov r11d, [rdi + 16]
        test r11d, r11d
        jz .any
        cmp r11d, ecx
        jne .n
.any:   test r10d, 1
        jz .hit
        mov r11, r8
        xor r11, [rdi + 8]
        cmp ecx, 8
        jae .cm
        push rcx
        shl ecx, 3
        mov r10d, 1
        shl r10, cl
        dec r10
        pop rcx
        and r11, r10
.cm:    test r11, r11
        jnz .n
.hit:   mov rax, [rdi + 24]
        cmp dword [rax + F_TYPE], FT_EVENT      ; closed since: nobody to tell
        jne .no
        mov ecx, 1
        call lx_evbump.add
        mov eax, 1
        ret
.n:     add rdi, 32
        dec r9d
        jnz .f
.no:    xor eax, eax
        ret

; lx_kvirqfd: KVM_IRQFD: a write to this eventfd is an interrupt on line gsi. The
; program's disk thread ends its work so, with no call into /dev/kvm.
lx_kvirqfd:
        GARG 32
        mov edi, [rdx]
        mov r9d, [rdx + 4]
        mov r10d, [rdx + 8]     ; 1 take it away, 2 with a second eventfd (not here)
        call lx_fd
        test rax, rax
        jz lx_ebadf
        cmp dword [rax + F_TYPE], FT_EVENT
        jne lx_einval
        lea rcx, [lx_kvirqfds]
        mov edx, KVM_IRQFDS
        test r10d, 1
        jnz .d
        test r10d, 2
        jnz lx_einval
.f:     cmp qword [rcx], 0
        je .put
        add rcx, 16
        dec edx
        jnz .f
        jmp lx_enospc
.put:   mov [rcx], rax
        mov [rcx + 8], r9d
        inc dword [lx_kvnirqfd]
        cmp qword [rax + F_POS], 0      ; a count that waits already goes in now
        je lx_zero
        mov qword [rax + F_POS], 0
        mov eax, r9d
        call lx_kvgsi
        jmp lx_zero
.d:     cmp [rcx], rax
        jne .dn
        cmp [rcx + 8], r9d
        jne .dn
        mov qword [rcx], 0
        dec dword [lx_kvnirqfd]
        jmp lx_zero
.dn:    add rcx, 16
        dec edx
        jnz .d
        jmp lx_zero

; lx_kvirqev: rax = an eventfd that is written, rcx = by how much, while /dev/kvm holds
; some as interrupts. One of those sends its interrupt; any other counts as always.
lx_kvirqev:
        lea rdx, [lx_kvirqfds]
        mov r11d, KVM_IRQFDS
.f:     cmp [rdx], rax
        je .hit
        add rdx, 16
        dec r11d
        jnz .f
        jmp lx_evbump.add
.hit:   test rcx, rcx
        jz .r
        push r8
        mov eax, [rdx + 8]
        call lx_kvgsi
        pop r8
.r:     ret

; /dev/kvm: instructions done for the guest. The CPU stops the guest at a string port
; instruction and at memory no slot has (a device's registers, MMIO); the vCPU's thread
; then reads the instruction from the guest's memory, which is the program's own, and
; does it: the program hears a port or a memory stop (KVM_EXIT_IO, KVM_EXIT_MMIO), and
; what it answers to a read goes into the guest at the next KVM_RUN (lx_kvfin).

; lx_kvua: rax = a guest address. rax = the program's address for it, with memory under
; it; CF = 1 if no slot has it. Changes rcx rdx rdi.
lx_kvua:
        push rbx
        lea rbx, [lx_kvslots]
        mov ecx, KVM_SLOTS
.f:     mov rdx, rax
        sub rdx, [rbx + KS_GPA]
        jb .n
        cmp rdx, [rbx + KS_SIZE]
        jb .got
.n:     add rbx, KS_LEN
        dec ecx
        jnz .f
.no:    pop rbx
        stc
        ret
.got:   mov rdi, [rbx + KS_UA]
        add rdi, rdx
        cmp rdi, LX_VIRT        ; room the program set aside, as for lx_kvmap
        jb .no
        mov rax, LX_STK
        cmp rdi, rax
        jae .stk
        call lx_owner
        cmp rdi, [rcx + P_BRK]
        jb .map
        jmp .no
.stk:   mov rax, LX_TOP
        cmp rdi, rax
        jae .no
.map:   call lx_map
        test rax, rax
        jz .no
        mov rax, rdi
        pop rbx
        clc
        ret

; lx_kvpr: rax = the 8 bytes at guest address rax; CF = 1 if no slot has it.
; Changes rcx rdx rdi.
lx_kvpr:
        call lx_kvua
        jc .r
        mov rax, [rax]
        clc
.r:     ret

; lx_kvwalk: rax = an address as the guest's code sees it. rax = the guest address its
; page tables give it: none without paging, four tables deep in 64-bit mode, PAE's
; three, or the two of 32-bit paging. CF = 1 if they have no page there.
; Changes rcx rdx rdi.
lx_kvwalk:
        push rbx
        push r12
        mov rbx, rax
        bt dword [lx_kvcpu + KV_SREGS + 224], 31
        jc .pg
        mov eax, ebx
        jmp .ok
.pg:    mov r12, [lx_kvcpu + KV_SREGS + 240]
        bt dword [lx_kvcpu + KV_SREGS + 264], 10
        jnc .n64
        mov ecx, 39
.l:     mov rax, 0x000FFFFFFFFFF000
        and r12, rax
        mov rax, rbx
        shr rax, cl
        and eax, 511
        lea rax, [r12 + rax * 8]
        push rcx
        call lx_kvpr
        pop rcx
        jc .no
        test al, 1
        jz .no
        mov r12, rax
        cmp ecx, 12
        je .big
        cmp ecx, 39
        je .dn
        test al, 0x80
        jnz .big
.dn:    sub ecx, 9
        jmp .l
.big:   mov rax, -1             ; a page of 1 << cl bytes
        shl rax, cl
        mov rdx, 0x000FFFFFFFFFF000
        and r12, rdx
        and r12, rax
        not rax
        and rax, rbx
        or rax, r12
        jmp .ok
.n64:   bt dword [lx_kvcpu + KV_SREGS + 248], 5
        jnc .p32
        mov ebx, ebx
        mov eax, ebx
        shr eax, 30
        lea rdx, [lx_kvcpu + KV_PDPTE]
        mov r12, [rdx + rax * 8]
        test r12b, 1
        jz .no
        mov ecx, 21
        jmp .l
.p32:   mov ebx, ebx
        mov rax, r12
        and eax, 0xFFFFF000
        mov edx, ebx
        shr edx, 22
        lea rax, [rax + rdx * 4]
        call lx_kvpr
        jc .no
        test al, 1
        jz .no
        test al, 0x80
        jz .pt
        bt dword [lx_kvcpu + KV_SREGS + 248], 4
        jnc .pt
        and eax, 0xFFC00000     ; a 4 MiB page
        mov edx, ebx
        and edx, 0x3FFFFF
        or eax, edx
        jmp .ok
.pt:    and eax, 0xFFFFF000
        mov edx, ebx
        shr edx, 12
        and edx, 0x3FF
        lea rax, [rax + rdx * 4]
        call lx_kvpr
        jc .no
        test al, 1
        jz .no
        and eax, 0xFFFFF000
        mov edx, ebx
        and edx, 0xFFF
        or eax, edx
.ok:    clc
        pop r12
        pop rbx
        ret
.no:    stc
        pop r12
        pop rbx
        ret

; lx_kvgcopy: ecx bytes between the guest's memory at rax (as its code sees it) and
; this brick's at rdi: edx = 0 from the guest, 1 to it. CF = 1 if the guest has no
; memory there. Changes rax rcx rdx rsi rdi.
lx_kvgcopy:
        push rbx
        push r12
        push r13
        push r14
        mov r12, rax
        mov r13, rdi
        mov r14d, ecx
        mov ebx, edx
.l:     test r14d, r14d
        jz .ok
        mov rax, r12
        call lx_kvwalk
        jc .r
        call lx_kvua
        jc .r
        mov ecx, 4096
        mov edx, r12d
        and edx, 0xFFF
        sub ecx, edx
        cmp ecx, r14d
        jbe .n
        mov ecx, r14d
.n:     sub r14d, ecx
        add r12, rcx
        mov rsi, rax
        mov rdi, r13
        add r13, rcx
        test ebx, ebx
        jz .c
        xchg rsi, rdi
.c:     rep movsb
        jmp .l
.ok:    clc
.r:     pop r14
        pop r13
        pop r12
        pop rbx
        ret

; Each register's place in the block, by the CPU's number for it.
lx_kvregi: db 0, 16, 24, 8, 48, 56, 32, 40, 64, 72, 80, 88, 96, 104, 112, 120

; lx_kvdec: read the instruction at the guest's rip: one that moves a value between a
; register or a number and memory (MOV, MOVZX, MOVSX), or one that reckons with memory
; (ADD, OR, ADC, SBB, AND, SUB, XOR, CMP, TEST). Fills lx_kvd_: _op (1 register to memory,
; 2 number to memory, 3 memory to register, 4 memory compared, flags only, 5 memory
; changed in place, 6 memory reckoned into the register), _size (bytes in memory), _dsize
; (of the register), _ext (1 fill with 0, 2 with the sign; for _op 4 to 6: bits 0 to 3
; which sum, in the order above, bit 4 with _imm, else with the register, bit 5 the
; register comes first), _reg (the register's place in the block), _imm, _len. Where the
; memory is, the CPU has said already. CF = 1 for any other.
lx_kvdec:
        push rbx
        push r12
        push r13
        push r14
        lea rdi, [lx_kvi]
        xor eax, eax
        stosq
        stosq
        xor r12d, r12d          ; the code's kind: 0 16-bit, 1 32-bit, 2 64-bit
        cmp byte [lx_kvcpu + KV_SREGS + 17], 0
        setne r12b
        bt dword [lx_kvcpu + KV_SREGS + 264], 10
        jnc .m
        cmp byte [lx_kvcpu + KV_SREGS + 19], 0
        je .m
        mov r12d, 2
.m:     mov rbx, [lx_kvcpu + 128]
        cmp r12d, 2
        je .f
        mov ebx, ebx
        add rbx, [lx_kvcpu + KV_SREGS]
        mov ebx, ebx
.f:     mov ecx, 4096           ; up to 15 bytes; those in a next page only if it is there
        mov eax, ebx
        and eax, 0xFFF
        sub ecx, eax
        cmp ecx, 15
        jbe .f1
        mov ecx, 15
.f1:    mov r13d, ecx
        mov rax, rbx
        lea rdi, [lx_kvi]
        xor edx, edx
        call lx_kvgcopy
        jc .no
        cmp r13d, 15
        jae .f2
        lea rax, [rbx + r13]
        lea rdi, [lx_kvi]
        add rdi, r13
        mov ecx, 15
        sub ecx, r13d
        xor edx, edx
        call lx_kvgcopy
.f2:    lea rsi, [lx_kvi]
        xor r13d, r13d          ; 1: 0x66 (the other operand size), 2: 0x67 (address size)
        xor r14d, r14d          ; REX
        lea rbx, [lx_kvi + 12]
.p:     cmp rsi, rbx
        jae .no
        lodsb
        cmp al, 0x66
        jne .p1
        or r13d, 1
        jmp .p
.p1:    cmp al, 0x67
        jne .p2
        or r13d, 2
        jmp .p
.p2:    cmp al, 0xF0
        je .p
        cmp al, 0xF2
        je .p
        cmp al, 0xF3
        je .p
        cmp al, 0x2E
        je .p
        cmp al, 0x36
        je .p
        cmp al, 0x3E
        je .p
        cmp al, 0x26
        je .p
        cmp al, 0x64
        je .p
        cmp al, 0x65
        je .p
        cmp r12d, 2
        jne .op
        mov ecx, eax
        and ecx, 0xF0
        cmp ecx, 0x40
        jne .op
        movzx r14d, al
        lodsb
.op:    xor r8d, r8d            ; r8d = 1: addresses the 16-bit way
        cmp r12d, 2
        je .as
        mov r8d, r13d
        shr r8d, 1
        cmp r12d, 1
        je .as
        xor r8d, 1
.as:    mov ecx, 4              ; the operand's size
        test r12d, r12d
        jnz .o1
        mov ecx, 2
        test r13d, 1
        jz .o3
        mov ecx, 4
        jmp .o3
.o1:    test r14d, 8
        jz .o2
        mov ecx, 8
        jmp .o3
.o2:    test r13d, 1
        jz .o3
        mov ecx, 2
.o3:    xor r9d, r9d
        mov qword [lx_kvd_imm], 0
        movzx eax, al
        mov edx, 1
        cmp eax, 0x89
        je .m1
        cmp eax, 0x88
        je .b
        mov edx, 3
        cmp eax, 0x8B
        je .m1
        cmp eax, 0x8A
        je .b
        mov edx, 2
        cmp eax, 0xC7
        je .m1
        cmp eax, 0xC6
        je .b
        mov edx, 4              ; a sum with memory: which one, the ModRM byte may say
        cmp eax, 0x40
        jae .g1
        mov r9d, eax
        and r9d, 7
        cmp r9d, 4
        jae .nalu
        mov r9d, eax
        shr r9d, 3
        test al, 2
        jz .al1
        or r9d, 0x20
.al1:   test al, 1
        jnz .m1
        jmp .b
.g1:    mov r9d, 8              ; TEST with a register
        cmp eax, 0x85
        je .m1
        cmp eax, 0x84
        je .b
        mov r9d, 8 | 0x10 | 0x200       ; with a number; 0x200: the digit must be 0 or 1
        cmp eax, 0xF7
        je .m1
        cmp eax, 0xF6
        je .b
        mov r9d, 0x10 | 0x100   ; 0x100: the digit says which sum
        cmp eax, 0x81
        je .m1
        cmp eax, 0x80
        je .b
        mov r9d, 0x10 | 0x100 | 0x400   ; 0x400: the number is one byte with a sign
        cmp eax, 0x83
        je .m1
.nalu:  xor r9d, r9d
        cmp eax, 0x0F
        je .two
        sub eax, 0xA0           ; A0 to A3: AL or eAX and memory at a plain address
        cmp eax, 3
        ja .no
        mov edx, 3
        test eax, 2
        jz .mo1
        mov edx, 1
.mo1:   test eax, 1
        jnz .mo2
        mov ecx, 1
.mo2:   mov [lx_kvd_op], edx
        mov [lx_kvd_size], ecx
        mov [lx_kvd_dsize], ecx
        mov dword [lx_kvd_ext], 0
        mov dword [lx_kvd_reg], 0
        add rsi, 2
        test r8d, r8d
        jnz .len
        add rsi, 2
        cmp r12d, 2
        jne .len
        test r13d, 2
        jnz .len
        add rsi, 4
        jmp .len
.two:   lodsb
        mov edx, 3
        mov r10d, ecx
        mov r9d, 1
        mov ecx, 1
        cmp al, 0xB6
        je .modrm
        mov ecx, 2
        cmp al, 0xB7
        je .modrm
        mov r9d, 2
        cmp al, 0xBF
        je .modrm
        mov ecx, 1
        cmp al, 0xBE
        je .modrm
        jmp .no
.b:     mov ecx, 1
.m1:    mov r10d, ecx
.modrm: mov [lx_kvd_op], edx
        mov [lx_kvd_size], ecx
        mov [lx_kvd_dsize], r10d
        mov [lx_kvd_ext], r9d
        lodsb
        movzx edx, al
        mov ebx, edx
        shr ebx, 6
        cmp ebx, 3
        je .no
        mov r11d, edx
        and r11d, 7
        test r8d, r8d
        jz .a32
        cmp ebx, 1
        je .d1
        ja .d2w
        cmp r11d, 6
        jne .d0
.d2w:   add rsi, 2
        jmp .d0
.a32:   cmp r11d, 4
        jne .ns
        lodsb
        and eax, 7
        cmp eax, 5
        jne .ns1
        test ebx, ebx
        jnz .ns1
        add rsi, 4
        jmp .ns1
.ns:    cmp r11d, 5
        jne .ns1
        test ebx, ebx
        jnz .ns1
        add rsi, 4
.ns1:   cmp ebx, 1
        jb .d0
        je .d1
        add rsi, 4
        jmp .d0
.d1:    inc rsi
.d0:    shr edx, 3              ; the register
        and edx, 7
        test r14d, 4
        jz .nr
        or edx, 8
.nr:    lea rcx, [lx_kvregi]
        movzx eax, byte [rcx + rdx]
        mov r9d, [lx_kvd_size]
        cmp dword [lx_kvd_op], 3
        jne .rz
        mov r9d, [lx_kvd_dsize]
.rz:    cmp r9d, 1
        jne .rs
        test r14d, r14d
        jnz .rs
        cmp edx, 4
        jb .rs
        movzx eax, byte [rcx + rdx - 4] ; AH, CH, DH, BH
        inc eax
.rs:    mov [lx_kvd_reg], eax
        cmp dword [lx_kvd_op], 4
        jne .rs2
        mov eax, [lx_kvd_ext]
        mov ecx, edx
        and ecx, 7              ; the ModRM digit
        test eax, 0x200
        jz .g1c
        cmp ecx, 1
        ja .no
.g1c:   test eax, 0x100
        jz .fin
        and eax, -16
        or eax, ecx
.fin:   mov ecx, eax
        and ecx, 15
        cmp ecx, 7
        jae .o4                 ; CMP and TEST change only the flags
        mov dword [lx_kvd_op], 5
        test eax, 0x20
        jz .o4
        mov dword [lx_kvd_op], 6
.o4:    mov [lx_kvd_ext], eax
        test eax, 0x10
        jz .len
        test eax, 0x400
        jz .imr
        lodsb
        movsx rax, al
        jmp .im
.rs2:   cmp dword [lx_kvd_op], 2
        jne .len
.imr:   mov ecx, [lx_kvd_size]
        cmp ecx, 1
        jne .i2
        lodsb
        movzx eax, al
        jmp .im
.i2:    cmp ecx, 2
        jne .i4
        lodsw
        movzx eax, ax
        jmp .im
.i4:    lodsd
        movsxd rax, eax
.im:    mov [lx_kvd_imm], rax
.len:   lea rax, [lx_kvi]
        sub rsi, rax
        mov [lx_kvd_len], esi
        clc
        jmp .r
.no:    stc
.r:     pop r14
        pop r13
        pop r12
        pop rbx
        ret

; lx_kvmfin: rax = what the memory held: into the register lx_kvdec found, as wide as
; the instruction says. Changes rax rcx rdx r8.
lx_kvmfin:
        mov ecx, [lx_kvd_size]
        mov edx, [lx_kvd_ext]
        mov r8, rax
        cmp ecx, 8
        je .st
        mov r8d, eax
        cmp ecx, 4
        je .st
        cmp ecx, 2
        jne .s1
        movzx r8d, ax
        cmp edx, 2
        jne .st
        movsx r8, ax
        jmp .st
.s1:    movzx r8d, al
        cmp edx, 2
        jne .st
        movsx r8, al
.st:    mov eax, [lx_kvd_reg]
        lea rdx, [lx_kvcpu]
        add rdx, rax
        mov ecx, [lx_kvd_dsize]
        cmp ecx, 1
        jne .w2
        mov [rdx], r8b
        ret
.w2:    cmp ecx, 2
        jne .w4
        mov [rdx], r8w
        ret
.w4:    cmp ecx, 4
        jne .w8
        mov r8d, r8d
.w8:    mov [rdx], r8
        ret

; KVALU: one sum, as wide as ecx says, with the guest's carry going in.
%macro KVALU 1
        cmp ecx, 2
        jb %%b
        je %%w
        cmp ecx, 4
        je %%d
        bt dword [lx_kvcpu + 136], 0
        %1 rax, r8
        jmp lx_kvalu.fl
%%d:    bt dword [lx_kvcpu + 136], 0
        %1 eax, r8d
        jmp lx_kvalu.fl
%%w:    bt dword [lx_kvcpu + 136], 0
        %1 ax, r8w
        jmp lx_kvalu.fl
%%b:    bt dword [lx_kvcpu + 136], 0
        %1 al, r8b
        jmp lx_kvalu.fl
%endmacro

; lx_kvalu: rax = rax (sum edx: 0 ADD, 1 OR, 2 ADC, 3 SBB, 4 AND, 5 SUB, 6 XOR, 7 CMP,
; 8 TEST) r8, ecx bytes wide; the guest's flags follow. Changes rdx.
lx_kvalu:
        cmp edx, 1
        jb .add
        je .or
        cmp edx, 3
        jb .adc
        je .sbb
        cmp edx, 5
        jb .and
        je .sub
        cmp edx, 7
        jb .xor
        je .cmp
        KVALU test
.add:   KVALU add
.or:    KVALU or
.adc:   KVALU adc
.sbb:   KVALU sbb
.and:   KVALU and
.sub:   KVALU sub
.xor:   KVALU xor
.cmp:   KVALU cmp
.fl:    pushfq
        pop rdx
        and edx, 0x8D5          ; carry, parity, half carry, zero, sign, overflow
        and qword [lx_kvcpu + 136], -0x8D6
        or [lx_kvcpu + 136], rdx
        ret

; lx_kvrfin: rax = what the memory held: lx_kvmfin's work, or the sum lx_kvdec found.
; rax = what the memory shall hold when lx_kvd_op is 5. Changes rcx rdx r8.
lx_kvrfin:
        cmp dword [lx_kvd_op], 4
        jb lx_kvmfin
        mov edx, [lx_kvd_ext]
        mov r8, [lx_kvd_imm]
        test edx, 0x10
        jnz .h
        mov ecx, [lx_kvd_reg]
        lea r8, [lx_kvcpu]
        mov r8, [r8 + rcx]
.h:     test edx, 0x20
        jz .f
        xchg rax, r8
.f:     mov ecx, [lx_kvd_size]
        and edx, 15
        call lx_kvalu
        cmp dword [lx_kvd_op], 6
        je lx_kvmfin
        ret

; lx_kvfin: at KVM_RUN: what the program answered to the guest's read goes into the guest.
; CF = 1: the guest changes that memory in place, and kvm_run now has the write for the
; program.
lx_kvfin:
        xor eax, eax
        xchg al, [lx_kvmpend]
        cmp al, 2
        je .s
        mov rsi, [lx_kvcpu + KV_RUN]
        mov rax, [rsi + 40]
        call lx_kvrfin
        cmp dword [lx_kvd_op], 5
        jne .c
        mov rsi, [lx_kvcpu + KV_RUN]
        mov [rsi + 40], rax
        mov byte [rsi + 52], 1
        mov dword [rsi + 8], 6  ; KVM_EXIT_MMIO
        stc
        ret
.s:     call lx_kvsfin
.c:     clc
        ret

; lx_kvsfin: the bytes the program read from a port for the guest's INS go into the
; guest's memory.
lx_kvsfin:
        push rbx
        push rbp
        push r13
        push r14
        push r15
        mov r14d, [lx_kvs_n]
        mov r15d, [lx_kvs_bytes]
        mov ebp, [lx_kvs_asz]
        mov r13d, [lx_kvs_qual]
        mov rbx, [lx_kvcpu + KV_RUN]
        mov rax, [lx_kvs_gla]
        lea rdi, [rbx + 4096]
        mov ecx, r15d
        mov edx, 1
        call lx_kvgcopy
        lea rdi, [lx_kvcpu + 40]
        call lx_kvsadv
        pop r15
        pop r14
        pop r13
        pop rbp
        pop rbx
        ret

; lx_kvsadv: after a string port instruction moved r14 items of r15 bytes in all: the
; guest's rsi or rdi (at rdi) moves on, its rcx counts down if it repeats (r13d bit 5),
; and its rip passes the instruction when all is done. ebp = how wide its addresses are
; (0 16-bit, 1 32-bit, 2 64-bit). Changes rax rdi.
lx_kvsadv:
        mov rax, r15
        test byte [lx_kvcpu + 137], 4   ; backwards
        jz .a1
        neg rax
.a1:    add rax, [rdi]
        call .put
        bt r13d, 5
        jnc .rip
        lea rdi, [lx_kvcpu + 16]
        mov rax, [rdi]
        sub rax, r14
        call .put
        mov rax, [rdi]
        cmp ebp, 1
        ja .t
        mov eax, eax
        je .t
        movzx eax, ax
.t:     test rax, rax
        jnz .r
.rip:   mov eax, [lx_kvcpu + KV_ILEN]
        add [lx_kvcpu + 128], rax
.r:     ret
.put:   cmp ebp, 1
        jb .p16
        ja .p64
        mov eax, eax
.p64:   mov [rdi], rax
        ret
.p16:   mov [rdi], ax
        ret

; lx_kvapicp: ZF = 1 if guest address r12 is in the local APIC kept here. Changes rax rcx.
lx_kvapicp:
        mov rax, r12
        and rax, -4096
        mov ecx, 0xFEE00000
        cmp rax, rcx
        jne .r
        cmp byte [lx_kvsplit], 1
.r:     ret

; lx_kvemul: do the instruction the guest stopped at (KV_WHY: 30 a string port, else
; memory at KV_GPA). rax = 0: done, the guest goes on; 1: kvm_run has a stop for the
; program.
lx_kvemul:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        cmp dword [lx_kvcpu + KV_WHY], 30
        je .sio
        call lx_kvdec
        jc .bad
        mov eax, [lx_kvd_len]
        add [lx_kvcpu + 128], rax
        mov r12, [lx_kvcpu + KV_GPA]
        mov r13d, [lx_kvd_size]
        cmp dword [lx_kvd_op], 3
        jae .rd
        mov rdx, [lx_kvd_imm]
        cmp dword [lx_kvd_op], 2
        je .wv
        mov eax, [lx_kvd_reg]
        lea rcx, [lx_kvcpu]
        mov rdx, [rcx + rax]
.wv:    call lx_kvapicp
        jne .wm
        mov eax, r12d           ; a register of the local APIC the CPU left to us
        and eax, 0xFFC
        lea rcx, [lx_kvcpu + KV_LAPIC]
        mov [rcx + rax], edx
        mov [lx_kvcpu + KV_QUAL], rax
        call lx_kvapw
        jmp .done
.wm:    cmp dword [lx_kvnioev], 0
        je .wp
        push rdx
        mov rax, r12
        mov ecx, r13d
        mov r8, rdx
        xor edx, edx
        call lx_kvioevhit       ; an eventfd waits for that write: the guest goes on
        pop rdx
        test eax, eax
        jnz .done
.wp:    mov rsi, [lx_kvcpu + KV_RUN]
        mov byte [rsi + 52], 1
        jmp .mm
.rd:    call lx_kvapicp
        jne .rm
        mov eax, r12d
        and eax, 0xFFC
        cmp eax, 0x390          ; the timer's count now
        jne .rp
        call lx_kvtcur
        jmp .rf
.rp:    lea rcx, [lx_kvcpu + KV_LAPIC]
        mov eax, [rcx + rax]
.rf:    call lx_kvrfin
        cmp dword [lx_kvd_op], 5
        jne .done
        mov rdx, rax            ; changed in place: the new value is written
        jmp .wv
.rm:    mov rsi, [lx_kvcpu + KV_RUN]
        mov byte [rsi + 52], 0
        mov byte [lx_kvmpend], 1
        xor edx, edx
.mm:    mov dword [rsi + 8], 6  ; KVM_EXIT_MMIO
        mov [rsi + 32], r12
        mov [rsi + 40], rdx
        mov [rsi + 48], r13d
        jmp .exit

.sio:   mov r13, [lx_kvcpu + KV_QUAL]
        mov r12d, r13d
        and r12d, 7
        inc r12d                ; an item's size
        mov ebp, [lx_kvcpu + KV_INFO]
        shr ebp, 7
        and ebp, 7
        mov r14d, 1
        bt r13d, 5
        jnc .c1
        mov r14, [lx_kvcpu + 16]
        cmp ebp, 1
        ja .c0
        mov r14d, r14d
        je .c0
        movzx r14d, r14w
.c0:    test r14, r14
        jnz .c1
        mov eax, [lx_kvcpu + KV_ILEN]   ; it repeats 0 times
        add [lx_kvcpu + 128], rax
        jmp .done
.c1:    test byte [lx_kvcpu + 137], 4   ; backwards: one at a time
        jz .fw
        mov r14d, 1
.fw:    mov eax, [lx_kvcpu + KV_GLA]    ; as many as end in this page of the guest's
        and eax, 0xFFF
        mov ecx, 4096
        sub ecx, eax
        mov eax, ecx
        xor edx, edx
        div r12d
        test eax, eax
        jnz .fit
        mov eax, 1              ; or the one that lies across two
.fit:   cmp r14, rax
        jbe .cnt
        mov r14, rax
.cnt:   mov r15d, r14d
        imul r15d, r12d
        mov rbx, [lx_kvcpu + KV_RUN]
        mov dword [rbx + 8], 2  ; KVM_EXIT_IO
        mov [rbx + 33], r12b
        mov eax, r13d
        shr eax, 16
        mov [rbx + 34], ax
        mov [rbx + 36], r14d
        mov qword [rbx + 40], 4096
        bt r13d, 3
        jc .ins
        mov byte [rbx + 32], 1
        mov rax, [lx_kvcpu + KV_GLA]
        lea rdi, [rbx + 4096]
        mov ecx, r15d
        xor edx, edx
        call lx_kvgcopy
        jc .bad
        lea rdi, [lx_kvcpu + 32]
        call lx_kvsadv
        jmp .exit
.ins:   mov byte [rbx + 32], 0
        mov [lx_kvs_n], r14d
        mov [lx_kvs_bytes], r15d
        mov [lx_kvs_asz], ebp
        mov [lx_kvs_qual], r13d
        mov rax, [lx_kvcpu + KV_GLA]
        mov [lx_kvs_gla], rax
        mov byte [lx_kvmpend], 2
.exit:  mov eax, 1
        jmp .r
.done:  xor eax, eax
.r:     pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        ret
.bad:   lea rdi, [lx_ftxt]      ; one this brick cannot do: the log has its bytes, the
        mov dword [rdi], 'kvm!' ; program hears KVM's internal error, "emulation"
        mov byte [rdi + 4], ' '
        add rdi, 5
        mov eax, [lx_kvi]
        bswap eax
        mov ecx, 8
        call lx_hex
        mov eax, [lx_kvi + 4]
        bswap eax
        mov ecx, 8
        call lx_hex
        mov byte [rdi], 10
        lea rsi, [lx_ftxt]
        mov edx, 22
        call print
        mov rsi, [lx_kvcpu + KV_RUN]
        mov dword [rsi + 8], 17
        mov dword [rsi + 32], 1
        mov dword [rsi + 36], 0
        jmp .exit

; lx_kvwhat: a /dev/kvm call this brick does not know (esi) goes in the log, so the next
; program's missing call has a name. Cold: it runs only for such a call.
lx_kvwhat:
        push rsi
        lea rdi, [lx_ftxt]
        mov dword [rdi], 'kvm?'
        mov byte [rdi + 4], ' '
        add rdi, 5
        mov eax, esi
        mov ecx, 8
        call lx_hex
        mov byte [rdi], 10
        lea rsi, [lx_ftxt]
        mov edx, 14
        call print
        pop rsi
        jmp lx_einval

; lx_pkvm: on loan, the first lines of /proc/calls while a VM is there: what a guest
; that went deaf stands in. Line one: KVM_RUN calls, window stops, signal returns,
; interrupts handed over (hex), the vCPU in use, the mask of those that wait for their
; turn. Then a line for each vCPU: MP, STATE, the interrupt that waits, 1 if its timer
; runs, what waits for its local APIC, IRR, ISR (each all words as one), TPR, rflags,
; the hold, the event it was taking, kvm_run's "interrupts on", "can take one" and
; "tell me" bytes, rip. Changes rax rcx rdx rsi r8 r9.
lx_pkvm:
        cmp qword [lx_kvpd], 0
        je .r
        push rbx
        mov dword [rdi], 'kvm '
        add rdi, 4
        xor r8d, r8d
.c:     mov eax, [lx_kvdb + r8 * 4]
        mov ecx, 8
        call lx_hex
        mov al, ' '
        stosb
        inc r8d
        cmp r8d, 4
        jb .c
        mov eax, [lx_kvcurn]
        mov ecx, 1
        call lx_hex
        mov eax, [lx_kvwantm]
        mov ecx, 1
        call lx_hex
        mov al, 10
        stosb
        xor r8d, r8d
.v:     lea rbx, [lx_kvcpu]
        cmp r8d, [lx_kvcurn]
        je .h
        mov eax, r8d
        imul eax, eax, KVX
        lea rbx, [lx_kvstore]
        add rbx, rax
.h:     mov dword [rdi], 'cpu '
        add rdi, 4
        mov eax, [rbx + KV_MP]
        mov ecx, 1
        call lx_hex
        mov eax, [rbx + KV_STATE]
        mov ecx, 1
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rbx + KV_INTR]
        mov ecx, 3
        call lx_hex
        xor eax, eax
        cmp qword [rbx + lx_kvtdl - lx_kvcpu], 0
        setne al
        mov ecx, 1
        call lx_hex
        mov r9d, lx_kvpend - lx_kvcpu
        mov esi, 4
        call .or
        mov r9d, KV_LAPIC + 0x200
        mov esi, 16
        call .or
        mov r9d, KV_LAPIC + 0x100
        mov esi, 16
        call .or
        mov al, ' '
        stosb
        mov eax, [rbx + KV_LAPIC + 0x80]
        mov ecx, 2
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rbx + 136]
        mov ecx, 5
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rbx + KV_ISTATE]
        mov ecx, 1
        call lx_hex
        mov al, ' '
        stosb
        mov eax, [rbx + KV_REINJ]
        mov ecx, 8
        call lx_hex
        mov al, ' '
        stosb
        mov rsi, [rbx + KV_RUN]
        xor eax, eax
        test rsi, rsi
        jz .nr
        movzx eax, word [rsi + 12]
        shl eax, 8
        mov al, [rsi]
.nr:    mov ecx, 6
        call lx_hex
        mov al, ' '
        stosb
        mov rax, [rbx + 128]
        mov ecx, 16
        call lx_hex
        mov al, 10
        stosb
        inc r8d
        cmp r8d, KVM_CPUS
        jb .v
        pop rbx
.r:     ret
.or:    mov al, ' '
        stosb
        xor eax, eax
        mov ecx, 8
.o:     or eax, [rbx + r9]
        add r9, rsi
        dec ecx
        jnz .o
        mov ecx, 8
        jmp lx_hex

; lx_kvmine: ZF = 1 if the running program is the one that made the VM.
lx_kvmine:
        push rcx
        mov rcx, [lx_cur]
        mov rcx, [rcx + P_PD]
        cmp rcx, [lx_kvpd]
        pop rcx
        ret

lx_kvvm:                        ; ioctl on the VM
        call lx_kvmine
        jne .eio
        cmp esi, 0x4020AE46     ; KVM_SET_USER_MEMORY_REGION
        je lx_kvslot
        cmp esi, 0xAE41         ; KVM_CREATE_VCPU
        je lx_kvnew
        cmp esi, 0xAE47         ; KVM_SET_TSS_ADDR, KVM_SET_IDENTITY_MAP_ADDR: the CPU
        je lx_zero              ; runs a 16-bit guest itself (the unrestricted guest)
        cmp esi, 0x4008AE48
        je lx_zero
        cmp esi, 0x4068AEA3     ; KVM_ENABLE_CAP
        je .ecap
        cmp esi, 0x4008AE6A     ; KVM_SET_GSI_ROUTING
        je lx_kvroute
        cmp esi, 0xC008AE67     ; KVM_IRQ_LINE_STATUS
        je lx_kvline
        cmp esi, 0x4008AE61     ; KVM_IRQ_LINE
        je lx_kvline
        cmp esi, 0x4020AEA5     ; KVM_SIGNAL_MSI
        je lx_kvsmsi
        cmp esi, 0x4040AE79     ; KVM_IOEVENTFD
        je lx_kvioeventfd
        cmp esi, 0x4020AE76     ; KVM_IRQFD
        je lx_kvirqfd
        cmp esi, 0x4030AE7B     ; KVM_SET_CLOCK
        je lx_zero
        cmp esi, 0x8030AE7C     ; KVM_GET_CLOCK: ns since the start
        je .clk
        cmp esi, 0x4010AE42     ; KVM_GET_DIRTY_LOG
        je lx_kvdirty
        jmp lx_kvwhat
.clk:   GARG 48
        mov rsi, rdx
        call lx_fine
        mov [rsi], rax
        xor eax, eax
        mov [rsi + 8], rax
        mov [rsi + 16], rax
        mov [rsi + 24], rax
        mov [rsi + 32], rax
        mov [rsi + 40], rax
        ret
.eio:   mov rax, -5             ; EIO: another program's VM, as KVM says
        ret
.ecap:  GARG 104                ; the split chip is the one switch; the rest of what
        cmp dword [rdx], 121    ; was offered needs none
        jne lx_zero
        call lx_kvapicv
        test eax, eax
        jz lx_einval
        cmp qword [lx_kvapacc], 0       ; a page to stand for the APIC's place in the
        jne .on                 ; guest's memory: made once, kept
        call lx_pdpage
        test rax, rax
        jz .nom
        mov [lx_kvapacc], rax
.on:    mov byte [lx_kvsplit], 1
        jmp lx_zero
.nom:   mov rax, -12
        ret

lx_kvslot:                      ; struct kvm_userspace_memory_region at rdx
        GARG 32
        mov ecx, [rdx]          ; the slot, in address space 0
        cmp ecx, KVM_SLOTS
        jae lx_einval
        mov r11d, [rdx + 4]     ; flags: 2 = read only (1, "tell me what was written", is
        and r11d, 2             ; answered by "all of it")
        mov r8, [rdx + 8]       ; the guest's address
        mov r9, [rdx + 16]      ; the length: 0 takes the slot away
        mov r10, [rdx + 24]     ; the program's address
        mov eax, r8d
        or eax, r9d
        or eax, r10d
        test eax, 0xFFF         ; whole pages
        jnz lx_einval
        lea rax, [r10 + r9]
        cmp rax, r10
        jb lx_einval
        cmp rax, [lx_utop]      ; in the program's room
        ja lx_einval
        lea rax, [r8 + r9]
        cmp rax, r8
        jb lx_einval
        shr rax, 48             ; in what four tables deep can reach
        jnz lx_einval
        imul ecx, ecx, KS_LEN
        lea rdi, [lx_kvslots]
        add rdi, rcx
        mov [rdi + KS_GPA], r8
        mov [rdi + KS_SIZE], r9
        mov [rdi + KS_UA], r10
        mov [rdi + KS_FLAGS], r11d
        call lx_kvforget        ; the guest maps it all again, from the slots as they are
        jmp lx_zero

lx_kvnew:                       ; KVM_CREATE_VCPU(n)
        cmp rdx, KVM_CPUS
        jae lx_einval
        bt dword [lx_kvhave], edx
        jc .exist
        push rdx
        mov ecx, edx
        call lx_kvuse           ; its block is the one in use from here
        mov eax, FT_KVM
        call lx_fnew
        test rax, rax
        jz .enf
        mov r10, rax
        lea rax, [lx_mems]      ; kvm_run's memory: shared, so the program can map it
        mov ecx, LX_MEMS
.f:     cmp dword [rax + MO_REFS], 0
        je .got
        add rax, MO_LEN
        dec ecx
        jnz .f
        jmp .nofile
.got:   mov r9, rax
        call lx_chunk
        test rax, rax
        jz .nofile
        mov dword [r9 + MO_REFS], 1
        mov qword [r9 + MO_SIZE], 8192
        mov [r9 + MO_PC], rax
        mov rax, [lx_kveptp]    ; the root of the guest's page tables: one for all
        test rax, rax           ; its CPUs
        jnz .root
        call lx_pdpage
        test rax, rax
        jz .nomo
        or rax, 0x1E            ; four deep, cached
        mov [lx_kveptp], rax
.root:  mov [lx_kvcpu + KV_EPTP], rax
        mov rax, [r9 + MO_PC]
        mov rcx, PHYS
        add rax, rcx
        mov [lx_kvcpu + KV_RUN], rax
        call lx_kvreset
        lea rdi, [lx_kvcpu + KV_SIZE]   ; and nothing waits for it
        mov ecx, (KVX - KV_SIZE) / 8
        xor eax, eax
        rep stosq
        mov [lx_kvmo], r9
        pop rdx
        bts dword [lx_kvhave], edx
        mov eax, edx
        shl eax, 24
        mov [lx_kvcpu + KV_LAPIC + 0x20], eax   ; which CPU its local APIC is
        test edx, edx
        jz .bsp
        mov dword [lx_kvcpu + KV_SREGS + 272], 0xFEE00800       ; one that is started
.bsp:   inc dword [lx_kvrefs]
        add edx, 2
        mov [r10 + F_A], rdx
        mov rax, r10
        mov esi, 1 << 19
        jmp lx_install
.nomo:  mov rax, r9
        call mo_unref
.nofile:
        mov dword [r10 + F_TYPE], 0
        pop rdx
        mov rax, -12            ; ENOMEM
        ret
.enf:   pop rdx
        jmp lx_enfile
.exist: mov rax, -17            ; EEXIST
        ret

; KSEG off, selector, base, type, s: a kvm_segment of the vCPU as after a reset
%macro KSEG 5
        mov word [lx_kvcpu + KV_SREGS + %1 + 12], %2
        mov dword [lx_kvcpu + KV_SREGS + %1], %3
        mov dword [lx_kvcpu + KV_SREGS + %1 + 8], 0xFFFF
        mov byte [lx_kvcpu + KV_SREGS + %1 + 14], %4
        mov byte [lx_kvcpu + KV_SREGS + %1 + 15], 1
        mov byte [lx_kvcpu + KV_SREGS + %1 + 18], %5
%endmacro

; lx_kvregs0: the vCPU's registers as a PC starts, into a block where they are 0: at
; 0xFFFF0, 16-bit, no paging. Changes nothing.
lx_kvregs0:
        KSEG 0, 0xF000, 0xFFFF0000, 11, 1       ; cs
        KSEG 24, 0, 0, 3, 1                     ; ds
        KSEG 48, 0, 0, 3, 1                     ; es
        KSEG 72, 0, 0, 3, 1                     ; fs
        KSEG 96, 0, 0, 3, 1                     ; gs
        KSEG 120, 0, 0, 3, 1                    ; ss
        KSEG 144, 0, 0, 11, 0                   ; tr
        KSEG 168, 0, 0, 2, 0                    ; ldt
        mov word [lx_kvcpu + KV_SREGS + 200], 0xFFFF    ; both tables 64 KiB
        mov word [lx_kvcpu + KV_SREGS + 216], 0xFFFF
        mov dword [lx_kvcpu + KV_SREGS + 224], 0x60000010       ; CR0: cache off, ET
        mov qword [lx_kvcpu + 128], 0xFFF0      ; rip
        mov qword [lx_kvcpu + 136], 2           ; rflags
        mov qword [lx_kvcpu + 24], 0x600        ; rdx: which CPU this is
        ret

; lx_kvreset: the vCPU as a PC starts, with the values KVM gives. Keeps KV_RUN and
; KV_EPTP. Changes rax rcx rdi.
lx_kvreset:
        push qword [lx_kvcpu + KV_RUN]
        push qword [lx_kvcpu + KV_EPTP]
        lea rdi, [lx_kvcpu]
        mov ecx, KV_SIZE / 8
        xor eax, eax
        rep stosq
        pop qword [lx_kvcpu + KV_EPTP]
        pop qword [lx_kvcpu + KV_RUN]
        call lx_kvregs0
        mov dword [lx_kvcpu + KV_SREGS + 272], 0xFEE00900       ; the APIC's base
        mov qword [lx_kvcpu + KV_XCR0], 1
        mov dword [lx_kvcpu + KV_DR + 32], 0xFFFF0FF0   ; DR6, DR7 as a reset leaves them
        mov dword [lx_kvcpu + KV_DR + 40], 0x400
        mov word [lx_kvcpu + KV_FPU], 0x37F     ; x87 and SSE as FNINIT leaves them
        mov dword [lx_kvcpu + KV_FPU + 24], 0x1F80
        mov dword [lx_kvcpu + KV_LAPIC + 0x30], 0x50014 ; the local APIC as a reset
        mov dword [lx_kvcpu + KV_LAPIC + 0xE0], -1      ; leaves it: off, all masked
        mov dword [lx_kvcpu + KV_LAPIC + 0xF0], 0xFF
        mov eax, 0x320
.lvt:   mov dword [lx_kvcpu + KV_LAPIC + rax], 0x10000
        add eax, 16
        cmp eax, 0x370
        jbe .lvt
        inc dword [lx_kvgen]
        mov eax, [lx_kvgen]
        mov [lx_kvcpu + KV_FLUSH], eax
        ret

lx_kvcpu_ctl:                   ; ioctl on a vCPU: rcx = its F_A, 2 + its number
        call lx_kvmine
        jne lx_kvvm.eio
        sub rcx, 2
        cmp rcx, KVM_CPUS
        jae lx_einval
        push rcx                ; lx_kvrun reads it at [rsp + 8]
        call .do
        pop rcx
        ret
.do:    cmp esi, 0xAE80         ; KVM_RUN
        je lx_kvrun
        mov ecx, [rsp + 8]
        call lx_kvuse
        cmp dword [lx_kvcpu + KV_STATE], 1
        je .busy                ; the guest runs: its registers are the CPU's
        lea rcx, [lx_kvcalls]
.find:  cmp dword [rcx], 0
        je lx_kvwhat
        cmp esi, [rcx]
        je .call
        add rcx, 12
        jmp .find
.call:  jmp [rcx + 4]
.glap:  GARG 1024
        push rdx
        call lx_kvmerge
        call lx_kvtcur
        mov [lx_kvcpu + KV_LAPIC + 0x390], eax
        pop rdi
        lea rsi, [lx_kvcpu + KV_LAPIC]
        mov ecx, 128
        rep movsq
        jmp lx_zero
.slap:  GARG 1024
        mov rsi, rdx
        lea rdi, [lx_kvcpu + KV_LAPIC]
        mov ecx, 128
        rep movsq
        call lx_kvtarm
        jmp lx_zero
.greg:  GARG 144
        mov rdi, rdx
        lea rsi, [lx_kvcpu + KV_REGS]
        mov ecx, 144
        rep movsb
        jmp lx_zero
.sreg:  GARG 144
        mov rsi, rdx
        lea rdi, [lx_kvcpu + KV_REGS]
        mov ecx, 144
        rep movsb
        jmp lx_zero
.gsr:   GARG 312
        lea rdi, [lx_kvcpu + KV_SREGS + 280]    ; the bitmap: the interrupt that waits
        xor eax, eax
        mov ecx, 4
        rep stosq
        mov eax, [lx_kvcpu + KV_INTR]
        test eax, eax
        jz .gs1
        movzx eax, al
        bts [lx_kvcpu + KV_SREGS + 280], rax
.gs1:   mov rdi, rdx
        lea rsi, [lx_kvcpu + KV_SREGS]
        mov ecx, 312
        rep movsb
        jmp lx_zero
.ssr:   GARG 312
        mov rsi, rdx
        lea rdi, [lx_kvcpu + KV_SREGS]
        mov ecx, 312
        rep movsb
        and qword [lx_kvcpu + KV_SREGS + 264], 0xD01    ; EFER: what a guest may set
        mov dword [lx_kvcpu + KV_INTR], 0
        xor ecx, ecx
.ss1:   mov rax, [lx_kvcpu + KV_SREGS + 280 + rcx * 8]
        bsf rax, rax
        jnz .ss2
        inc ecx
        cmp ecx, 4
        jb .ss1
        jmp lx_zero
.ss2:   shl ecx, 6
        add eax, ecx
        or eax, 0x100
        mov [lx_kvcpu + KV_INTR], eax
        jmp lx_zero
.busy:  mov rax, -16            ; EBUSY
        ret
.cpuid: GARG 8                  ; KVM_SET_CPUID2: what CPUID says in the guest
        mov eax, [rdx]
        cmp eax, 100
        ja lx_kve2big
        imul r8d, eax, 40
        lea rcx, [rdx + r8 + 8]
        UPTR rcx, lx_efault
        mov [lx_kvcpu + KV_NCPUID], eax
        lea rsi, [rdx + 8]
        lea rdi, [lx_kvcpu + KV_CPUID]
        mov ecx, r8d
        rep movsb
        jmp lx_zero
.gmsr:  xor r11d, r11d          ; KVM_GET_MSRS, KVM_SET_MSRS: struct kvm_msrs at rdx
        jmp .msr
.smsr:  mov r11d, 1
.msr:   GARG 8
        mov eax, [rdx]
        cmp eax, 256
        ja lx_kve2big
        mov ecx, eax
        shl ecx, 4
        lea rcx, [rdx + rcx + 8]
        UPTR rcx, lx_efault
        push rbx
        push r12
        push r13
        push r14
        lea rbx, [lx_kvcpu]
        lea r12, [rdx + 8]
        mov r13d, eax
        mov r14d, eax
        test r13d, r13d
        jz .md
.ml:    mov ecx, [r12]
        test r11d, r11d
        jnz .ms
        call lx_kv_msrget
        mov [r12 + 8], rax
        jmp .mn
.ms:    mov rax, [r12 + 8]
        push r11
        call lx_kv_msrset
        pop r11
.mn:    add r12, 16
        dec r13d
        jnz .ml
.md:    mov eax, r14d           ; all of them done
        pop r14
        pop r13
        pop r12
        pop rbx
        ret
.gxs:   GARG 4096               ; KVM_GET_XSAVE: x87, SSE and AVX, as XSAVE keeps them
        mov rdi, rdx
        lea rsi, [lx_kvcpu + KV_FPU]
        mov ecx, 128
        rep movsq
        xor eax, eax
        mov ecx, 384
        rep stosq
        jmp lx_zero
.sxs:   GARG 4096
        mov rsi, rdx
        lea rdi, [lx_kvcpu + KV_FPU]
        mov ecx, 128
        rep movsq
        ; what XRSTOR would fault on, in ring 0, must not come in: MXCSR's unused bits,
        ; parts this CPU does not keep, the compact form
        and dword [lx_kvcpu + KV_FPU + 24], 0xFFFF
        call lx_kvxmask
        and [lx_kvcpu + KV_FPU + 512], rax
        xor eax, eax
        lea rdi, [lx_kvcpu + KV_FPU + 520]
        mov ecx, 7
        rep stosq
        jmp lx_zero
.gxc:   GARG 392                ; KVM_GET_XCRS: XCR0
        mov rdi, rdx
        xor eax, eax
        mov ecx, 49
        rep stosq
        mov dword [rdx], 1
        mov rax, [lx_kvcpu + KV_XCR0]
        mov [rdx + 16], rax
        jmp lx_zero
.sxc:   GARG 392
        cmp dword [rdx], 0
        je lx_zero
        cmp dword [rdx + 8], 0
        jne lx_einval
        mov r8, [rdx + 16]
        call lx_kvxmask
        not rax
        test r8, rax
        jnz lx_einval
        test r8b, 1             ; x87 always; AVX only with SSE
        jz lx_einval
        mov eax, r8d
        and eax, 6
        cmp eax, 4
        je lx_einval
        mov [lx_kvcpu + KV_XCR0], r8
        jmp lx_zero
.gev:   GARG 64                 ; KVM_GET_VCPU_EVENTS: what waits to go into the guest
        mov rdi, rdx
        xor eax, eax
        mov ecx, 8
        rep stosq
        mov eax, [lx_kvcpu + KV_ISTATE]
        and eax, 3
        setnz byte [rdx + 11]   ; interrupts held back for one instruction
        mov eax, [lx_kvcpu + KV_NMI]
        mov [rdx + 13], al
        mov eax, [lx_kvcpu + KV_INTR]
        test eax, eax
        jz .ge1
        mov byte [rdx + 8], 1
        mov [rdx + 9], al
.ge1:   mov eax, [lx_kvcpu + KV_REINJ]
        test eax, eax
        jns lx_zero
        mov ecx, eax
        shr ecx, 8
        and ecx, 7
        cmp ecx, 3              ; a fault
        je .gex
        cmp ecx, 2
        je .gen
        mov byte [rdx + 8], 1   ; an interrupt, or INT n (4)
        mov [rdx + 9], al
        cmp ecx, 4
        sete byte [rdx + 10]
        jmp lx_zero
.gen:   mov byte [rdx + 12], 1
        jmp lx_zero
.gex:   mov byte [rdx], 1
        mov [rdx + 1], al
        bt eax, 11
        setc byte [rdx + 2]
        mov eax, [lx_kvcpu + KV_REINJ + 4]
        mov [rdx + 4], eax
        jmp lx_zero
.sev:   GARG 64
        xor eax, eax
        mov [lx_kvcpu + KV_INTR], eax
        movzx ecx, byte [rdx + 13]
        and ecx, 1
        mov [lx_kvcpu + KV_NMI], ecx
        movzx ecx, byte [rdx + 11]
        and ecx, 1
        add ecx, ecx            ; "as after MOV SS": that one needs no interrupts on
        mov [lx_kvcpu + KV_ISTATE], ecx
        cmp byte [rdx], 0
        jne .sex
        cmp byte [rdx + 8], 0
        je .se0
        cmp byte [rdx + 10], 0  ; an INT n in flight stays as it was, if it is the same
        jne .ses
        movzx eax, byte [rdx + 9]
        or eax, 0x100
        mov [lx_kvcpu + KV_INTR], eax
.se0:   mov dword [lx_kvcpu + KV_REINJ], 0
        jmp lx_zero
.ses:   mov eax, [lx_kvcpu + KV_REINJ]
        cmp al, [rdx + 9]
        je lx_zero
        jmp .se0
.sex:   movzx eax, byte [rdx + 1]
        or eax, 0x80000300
        cmp byte [rdx + 2], 0
        je .sx1
        or eax, 0x800
.sx1:   mov [lx_kvcpu + KV_REINJ], eax
        mov eax, [rdx + 4]
        mov [lx_kvcpu + KV_REINJ + 4], eax
        mov dword [lx_kvcpu + KV_REINJ + 8], 0
        jmp lx_zero
.gmp:   GARG 4
        mov eax, [lx_kvcpu + KV_MP]
        mov [rdx], eax
        jmp lx_zero
.smp:   GARG 4
        mov eax, [rdx]
        mov [lx_kvcpu + KV_MP], eax
        jmp lx_zero
.gdr:   GARG 128                ; KVM_GET_DEBUGREGS: DR0 to DR3, DR6, DR7
        mov rdi, rdx
        lea rsi, [lx_kvcpu + KV_DR]
        mov ecx, 6
        rep movsq
        xor eax, eax
        mov ecx, 10
        rep stosq
        jmp lx_zero
.sdr:   GARG 128
        mov rsi, rdx
        lea rdi, [lx_kvcpu + KV_DR]
        mov ecx, 6
        rep movsq
        jmp lx_zero
.int:
        inc dword [lx_kvdb + 12]
        GARG 4                  ; KVM_INTERRUPT: this one goes in when the guest can take it
        mov eax, [rdx]
        cmp eax, 255
        ja lx_einval
        or eax, 0x100
        mov [lx_kvcpu + KV_INTR], eax
        jmp lx_zero
.nmi:   mov dword [lx_kvcpu + KV_NMI], 1
        jmp lx_zero

; lx_kvxmask: rax = the parts of XSAVE a guest may have here: x87, SSE and AVX of what
; this CPU keeps; all of them when XSAVE is off (FXRSTOR reads no list).
lx_kvxmask:
        mov rax, cr4
        bt eax, 18
        mov eax, 7
        jnc .r
        push rcx
        push rdx
        xor ecx, ecx
        xgetbv
        and eax, 7
        pop rdx
        pop rcx
.r:     ret

; The vCPU's calls: the number, where it goes.
%macro KC 2
        dd %1
        dq %2
%endmacro
lx_kvcalls:
        KC 0x8090AE81, lx_kvcpu_ctl.greg        ; KVM_GET_REGS
        KC 0x4090AE82, lx_kvcpu_ctl.sreg        ; KVM_SET_REGS
        KC 0x8138AE83, lx_kvcpu_ctl.gsr         ; KVM_GET_SREGS
        KC 0x4138AE84, lx_kvcpu_ctl.ssr         ; KVM_SET_SREGS
        KC 0x4008AE90, lx_kvcpu_ctl.cpuid       ; KVM_SET_CPUID2
        KC 0xC008AE88, lx_kvcpu_ctl.gmsr        ; KVM_GET_MSRS
        KC 0x4008AE89, lx_kvcpu_ctl.smsr        ; KVM_SET_MSRS
        KC 0x9000AEA4, lx_kvcpu_ctl.gxs         ; KVM_GET_XSAVE
        KC 0x5000AEA5, lx_kvcpu_ctl.sxs         ; KVM_SET_XSAVE
        KC 0x8188AEA6, lx_kvcpu_ctl.gxc         ; KVM_GET_XCRS
        KC 0x4188AEA7, lx_kvcpu_ctl.sxc         ; KVM_SET_XCRS
        KC 0x8040AE9F, lx_kvcpu_ctl.gev         ; KVM_GET_VCPU_EVENTS
        KC 0x4040AEA0, lx_kvcpu_ctl.sev         ; KVM_SET_VCPU_EVENTS
        KC 0x8004AE98, lx_kvcpu_ctl.gmp         ; KVM_GET_MP_STATE
        KC 0x4004AE99, lx_kvcpu_ctl.smp         ; KVM_SET_MP_STATE
        KC 0x8080AEA1, lx_kvcpu_ctl.gdr         ; KVM_GET_DEBUGREGS
        KC 0x4080AEA2, lx_kvcpu_ctl.sdr         ; KVM_SET_DEBUGREGS
        KC 0x4004AE86, lx_kvcpu_ctl.int         ; KVM_INTERRUPT
        KC 0x0000AE9A, lx_kvcpu_ctl.nmi         ; KVM_NMI
        KC 0x8400AE8E, lx_kvcpu_ctl.glap        ; KVM_GET_LAPIC
        KC 0x4400AE8F, lx_kvcpu_ctl.slap        ; KVM_SET_LAPIC
        KC 0x4008AE93, lx_zero                  ; KVM_SET_VAPIC_ADDR
        KC 0xC028AE92, lx_zero                  ; KVM_TPR_ACCESS_REPORTING
        KC 0x4004AE8B, lx_zero                  ; KVM_SET_SIGNAL_MASK
        KC 0x0000AECE, lx_einval                ; KVM_KVMCLOCK_CTRL: no such clock here
        KC 0x4008AE9C, lx_zero                  ; KVM_X86_SETUP_MCE
        dd 0

; lx_kvdirty: KVM_GET_DIRTY_LOG: which pages of a slot the guest wrote. This brick keeps
; no count, so the answer is "all of them": right, and the program copies more than it must.
lx_kvdirty:
        GARG 16
        mov ecx, [rdx]
        cmp ecx, KVM_SLOTS
        jae lx_einval
        imul ecx, ecx, KS_LEN
        lea rax, [lx_kvslots]
        mov r8, [rax + rcx + KS_SIZE]
        shr r8, 12
        add r8, 63
        shr r8, 6               ; 64 pages to a word
        mov rdi, [rdx + 8]
        lea rcx, [rdi + r8 * 8]
        UPTR rcx, lx_efault
        mov rcx, r8
        mov rax, -1
        rep stosq
        jmp lx_zero

; lx_kvrun: KVM_RUN. The vmx brick runs the guest (GUEST n = 2) while this thread
; sleeps; GUESTED wakes it (lx_kvdone). kvm_run then says why the guest stopped.
lx_kvrun:
        inc dword [lx_kvdb]
.w:     mov ecx, [rsp + 8]      ; after each sleep another vCPU's block may be in use
        call lx_kvuse
        mov eax, [lx_kvcpu + KV_STATE]
        cmp eax, 1
        je .wait
        cmp eax, 2
        je .stop
        cmp eax, 3
        je .map
        cmp eax, 4
        je .emu
        cmp byte [lx_kvmpend], 0        ; the program's answer to a read of the guest's
        je .np
        call lx_kvfin
        jc lx_zero
.np:    mov rsi, [lx_kvcpu + KV_RUN]
        cmp byte [rsi + 1], 0   ; immediate_exit: the program wants it back at once
        jne .intr
        call lx_sigready
        jnz .intr
        cmp byte [lx_kvsplit], 0
        je .run
        call lx_kvstart         ; an INIT or a start address another CPU sent it
        mov eax, [lx_kvcpu + KV_MP]
        dec eax
        cmp eax, 1              ; not started yet: this thread sleeps until one comes
        ja .mp3
        xor eax, eax
        jmp .nap
.mp3:   cmp dword [lx_kvcpu + KV_MP], 3 ; the guest waits in HLT: this thread sleeps
        jne .run                ; until an interrupt waits for it or its timer is due
        call lx_kvmerge
        call lx_kvwakes
        jnz .unh
        mov rsi, [lx_kvcpu + KV_RUN]
        cmp byte [rsi], 0       ; the program asked to hear when it can take one
        je .slp
        test byte [lx_kvcpu + 137], 2
        jz .slp
        mov dword [rsi + 8], 7  ; KVM_EXIT_IRQ_WINDOW_OPEN
        call lx_kvready
        inc dword [lx_kvdb + 4]
        jmp lx_zero
.slp:   mov rax, [lx_kvtdl]
        test rax, rax
        jz .nap
        xor edx, edx
        mov ecx, 1000000
        div rcx
        inc rax                 ; the timer's time in ms, rounded up
.nap:   mov ecx, KVM_CH - 1
        sub ecx, [lx_kvcurn]
        mov edx, 1
        shl rdx, cl
        mov [lx_wmask], rdx
        call lx_nap
        jmp .w
.unh:   mov dword [lx_kvcpu + KV_MP], 0
.run:   cmp byte [lx_kvyld], 0  ; another thread can run (the program's own, with a
        jne .go1                ; disk's answer for this guest, say): it goes first,
        mov rdx, [lx_cur]       ; once. On one core the guest else kept it from the
        call lx_kvothers        ; CPU until the next tick, 10 ms for each answer.
        jz .go1
        mov byte [lx_kvyld], 1
        call lx_yield
        jmp .w
.go1:   mov byte [lx_kvyld], 0
        mov rsi, [lx_kvcpu + KV_RUN]
        movzx eax, byte [rsi + 16]      ; the program keeps the APIC: its CR8 comes in
        and eax, 15
        mov [lx_kvcpu + KV_SREGS + 256], rax
        mov byte [lx_kvhalt], 0
        mov dword [lx_kvcpu + KV_STATE], 1
        call lx_kvgo
        test eax, eax
        jz .w
        mov dword [lx_kvcpu + KV_STATE], 0
        mov rsi, [lx_kvcpu + KV_RUN]
        call lx_kvready
        jmp lx_eagain           ; the message queue is full: the program asks again
.wait:  call lx_sigready
        jz .ws
        mov byte [lx_kvhalt], 1 ; a signal: the guest stops at the next interrupt for
.ws:    mov eax, KVM_CH - 1     ; this machine, and then the program hears of it
        sub eax, [lx_kvcurn]
        call lx_sleepch
        jmp .w
.intr:  mov rsi, [lx_kvcpu + KV_RUN]    ; a signal: the guest goes on, the program
        mov dword [rsi + 8], 10         ; hears KVM_EXIT_INTR
        call lx_kvready
        inc dword [lx_kvdb + 8]
        mov rax, -4             ; EINTR
        ret
.stop:  mov dword [lx_kvcpu + KV_STATE], 0
        mov rsi, [lx_kvcpu + KV_RUN]
        cmp dword [rsi + 8], 10
        je .intr
        jmp lx_zero
.map:   mov dword [lx_kvcpu + KV_STATE], 0
        call lx_kvmap
        test rax, rax
        jz .w
        js .r
        jmp .em1                ; no slot has that address: a device's (MMIO)
.emu:   mov dword [lx_kvcpu + KV_STATE], 0
.em1:   call lx_kvemul
        test rax, rax
        jz .w
        jmp lx_zero
.r:     ret

; lx_kvready: rsi = kvm_run. Bytes 12 and 13 say whether the guest takes interrupts and
; whether one can go in right now, as vmx's .sync writes them after each stop. A return
; without a stop (EINTR, EAGAIN, the window exit) left the old bytes: QEMU then sent a
; second KVM_INTERRUPT over one that still waited, and the first never reached the guest.
; Its PIC kept that IRQ in service for good, so the guest never heard it again.
lx_kvready:
        mov word [rsi + 12], 0
        test byte [lx_kvcpu + 137], 2
        jz .r
        mov byte [rsi + 13], 1
        test dword [lx_kvcpu + KV_ISTATE], 3
        jnz .r
        cmp dword [lx_kvcpu + KV_INTR], 0
        jne .r
        cmp dword [lx_kvcpu + KV_REINJ], 0
        jl .r
        mov byte [rsi + 12], 1
.r:     ret

; lx_kvothers: ZF = 0 if a thread other than rdx (0: any) can run now. Changes rcx.
lx_kvothers:
        lea rcx, [lx_procs]
.l:     cmp rcx, [lx_pend]
        jae .no
        cmp dword [rcx + P_STATE], RUN
        jne .n
        cmp rcx, rdx
        je .n
        test byte [rcx + P_FLAGS], 32 | LX_AWAY
        jz .yes
.n:     add rcx, P_SIZE
        jmp .l
.yes:   or ecx, 1               ; ZF = 0
        ret
.no:    xor ecx, ecx
        ret

; lx_kvgo: send the vmx brick the vCPU to run. eax = 0, or -1 if the queue was full.
lx_kvgo:
        call lx_kvmerge
        mov eax, [lx_kvgen]
        mov [lx_kvcpu + KV_FLUSH], eax
        movzx eax, byte [lx_kvsplit]
        mov [lx_kvcpu + KV_APIC], eax
        mov rax, [lx_kvapacc]
        mov [lx_kvcpu + KV_APACC], rax
        mov edi, GUEST
        mov esi, 2
        lea rdx, [lx_kvcpu]
        xor ecx, ecx
        xor r8d, r8d
        jmp send

; lx_kvdone: GUESTED, the vmx brick's answer: the guest stopped (n = a KX_).
lx_kvdone:
        cmp byte [lx_kvdead], 0
        jne .free
        mov rsi, [rdi + 8]      ; the vmx brick's copy of the block, 0 if it never ran:
        test rsi, rsi           ; the guest's registers come back from it. KV_RUN,
        jz .nc                  ; KV_EPTP, KV_STATE and KV_FLUSH stay ours.
        push rdi
        push rsi
        lea rdi, [lx_kvcpu]
        mov ecx, KV_RUN / 8
        rep movsq
        pop rsi
        mov rax, [rsi + KV_GPA]
        mov [lx_kvcpu + KV_GPA], rax
        mov eax, [rsi + KV_IN]
        mov [lx_kvcpu + KV_IN], eax
        add rsi, KV_FPU
        lea rdi, [lx_kvcpu + KV_FPU]
        mov ecx, (KV_BACK - KV_FPU) / 8
        rep movsq
        add rsi, KV_LAPIC - KV_BACK
        lea rdi, [lx_kvcpu + KV_LAPIC]
        mov ecx, 128
        rep movsq
        pop rdi
.nc:
        mov eax, [rdi + 4]
        cmp eax, KX_APICW
        jne .nw
        call lx_kvapw           ; a write to its local APIC: done, it goes on
        jmp .on
.nw:    cmp eax, KX_HLT
        jne .nh
        mov dword [lx_kvcpu + KV_MP], 3 ; it waits for an interrupt: its thread looks
        xor ecx, ecx            ; (lx_kvrun) and sleeps
        jmp .set
.nh:    cmp eax, KX_EMUL
        jne .ni
        mov ecx, 4              ; an instruction its thread does for it (lx_kvemul)
        jmp .set
.ni:    cmp eax, KX_INTR
        jne .st
.on:
        mov rsi, [lx_kvcpu + KV_RUN]    ; an interrupt for this machine: the guest goes
        cmp byte [rsi + 1], 0           ; on, unless the program wants it back
        jne .back
        cmp byte [lx_kvhalt], 0
        jne .back
        cmp dword [lx_kvwantm], 0       ; another CPU of the guest waits for its turn,
        jne .gv
        cmp word [lx_kvxinit], 0        ; or one sent this CPU an INIT or a start,
        jne .gv
        xor edx, edx
        call lx_kvothers        ; or a thread can run: the vCPU's thread wakes and
        jz .og                  ; gives way (lx_kvrun), then the guest goes on
.gv:    xor ecx, ecx
        jmp .set
.og:    call lx_kvgo
        test eax, eax
        jz .r
        mov rsi, [lx_kvcpu + KV_RUN]
.back:  mov dword [rsi + 8], 10         ; KVM_EXIT_INTR
        mov eax, KX_DONE
.st:    cmp eax, KX_DONE
        jne .s2
        cmp dword [lx_kvnioev], 0
        je .s2
        mov rsi, [lx_kvcpu + KV_RUN]
        cmp dword [rsi + 8], 2  ; a port
        jne .s2
        cmp byte [rsi + 32], 1  ; it wrote
        jne .s2
        push rax
        movzx eax, word [rsi + 34]
        movzx ecx, byte [rsi + 33]
        mov edx, 2
        mov r8d, [rsi + 4096]
        call lx_kvioevhit       ; an eventfd waits for that write: the guest goes on
        test eax, eax
        pop rax
        jnz .on
.s2:    mov ecx, 2              ; stopped,
        cmp eax, KX_EPT
        jne .set
        mov ecx, 3              ; or wants memory
.set:   mov [lx_kvcpu + KV_STATE], ecx
        cmp dword [lx_kvwantm], 0
        je .sw
        mov eax, KVM_CH         ; the CPUs that wait for their turn
        call lx_wakek
.sw:    mov eax, KVM_CH - 1     ; and this one's own thread
        sub eax, [lx_kvcurn]
        jmp lx_wakek
.free:  mov byte [lx_kvdead], 0
        mov dword [lx_kvcpu + KV_STATE], 0
        jmp lx_kvfree_all
.r:     ret

; lx_kvclose: rdi = a FT_KVM file that closes, rcx = its F_A. When the VM and the vCPU
; are both closed, all goes back; while the guest runs, when it stops.
lx_kvclose:
        dec rcx                 ; 1 the VM, 2 and up a vCPU
        cmp rcx, KVM_CPUS
        ja .r
        dec dword [lx_kvrefs]
        jnz .r
        cmp dword [lx_kvcpu + KV_STATE], 1
        jne lx_kvfree_all
        mov byte [lx_kvdead], 1
.r:     ret

; lx_kvfree_all: the VM, its vCPU, its tables and kvm_run's memory go back.
lx_kvfree_all:
        push rdi
        push rsi
        mov rsi, [lx_kveptp]
        test rsi, rsi
        jz .mo
        and rsi, -4096
        mov rax, PHYS
        lea rdi, [rsi + rax]
        mov ecx, 3
        call lx_kvfree
        mov rax, [lx_pdfree]    ; the root goes back on the list too
        mov [rdi], rax
        mov [lx_pdfree], rdi
.mo:    xor esi, esi
.m:     mov eax, esi
        call lx_kvxp
        mov rax, [rax + lx_kvmo - lx_kvcpu]
        test rax, rax
        jz .mn
        push rsi
        call mo_unref
        pop rsi
.mn:    inc esi
        cmp esi, KVM_CPUS
        jb .m
        xor eax, eax
        mov [lx_kvsplit], al
        mov [lx_kvnroute], eax
        lea rdi, [lx_kvioev]
        mov ecx, (lx_kvevend - lx_kvioev) / 8
        rep stosq
        lea rdi, [lx_kvcpu]     ; every vCPU's block, and which there are
        mov ecx, (lx_kvvmend - lx_kvcpu) / 8
        rep stosq
        mov [lx_kvpd], rax
        pop rsi
        pop rdi
        ret

; lx_kvforget: empty the guest's page tables but for their root, which stays: the guest
; maps its memory again as it touches it. Changes nothing.
lx_kvforget:
        cmp qword [lx_kveptp], 0
        je .r
        push rax
        push rcx
        push rdx
        push rdi
        mov rdi, [lx_kveptp]
        and rdi, -4096
        mov rax, PHYS
        add rdi, rax
        mov ecx, 3
        call lx_kvfree
        inc dword [lx_kvgen]    ; and the CPU forgets what it kept (lx_kvgo)
        pop rdi
        pop rdx
        pop rcx
        pop rax
.r:     ret

; lx_kvlose: the running program lets memory go. If its VM's guest has tables, they
; empty. Changes nothing.
lx_kvlose:
        cmp qword [lx_kvpd], 0
        je .r
        push rax
        mov rax, [lx_cur]
        mov rax, [rax + P_PD]
        call lx_kvlosepd
        pop rax
.r:     ret
; lx_kvlosepd: the same for rax = a program's P_PD. Changes nothing.
lx_kvlosepd:
        cmp rax, [lx_kvpd]
        jne .r
        jmp lx_kvforget
.r:     ret

; lx_kvfree: rdi = an EPT table, as bricks reach it, and ecx = the levels of tables
; below it (3 for the root, 0 for a table of pages). It empties, and the tables below
; it go back on lx_pdfree, empty. Changes rax rdx.
lx_kvfree:
        xor edx, edx
.e:     mov rax, [rdi + rdx * 8]
        test rax, rax
        jz .n
        mov qword [rdi + rdx * 8], 0
        test ecx, ecx
        jz .n
        push rdi
        push rdx
        push rcx
        mov rdi, KVM_EPTMASK
        and rdi, rax
        mov rax, PHYS
        add rdi, rax
        dec ecx
        call lx_kvfree
        mov rax, [lx_pdfree]
        mov [rdi], rax
        mov [lx_pdfree], rdi
        pop rcx
        pop rdx
        pop rdi
.n:     inc edx
        cmp edx, 512
        jb .e
        ret

; lx_kvept: rax = a guest address. rax = its entry in the last of the guest's page
; tables, as bricks reach it, making the tables on the way, or 0 when the machine has no
; memory left. Changes rcx rdx r11.
lx_kvept:
        mov r11, rax
        mov rdx, [lx_kvcpu + KV_EPTP]
        and rdx, -4096
        mov ecx, 39
.l:     mov rax, PHYS
        add rdx, rax
        mov rax, r11
        shr rax, cl
        and eax, 511
        lea rdx, [rdx + rax * 8]
        cmp ecx, 12
        je .leaf
        mov rax, [rdx]
        test rax, rax
        jnz .dn
        call lx_pdpage          ; it keeps rcx and rdx
        test rax, rax
        jz .r
        or rax, 7               ; read, write, run
        mov [rdx], rax
.dn:    mov rdx, KVM_EPTMASK
        and rdx, rax
        sub ecx, 9
        jmp .l
.leaf:  mov rax, rdx
.r:     ret

; lx_kvmap: the guest touched its address KV_GPA, which has no page yet. Its tables get
; the part of that slot that lies in the same 2 MiB piece of the program's room, giving
; the piece memory if need be, as a page fault there would. rax = 0, 1 when no slot has
; that address, or an error.
lx_kvmap:
        push rbx
        push r12
        push r13
        push r14
        mov rax, [lx_kvcpu + KV_GPA]
        lea rbx, [lx_kvslots]
        mov ecx, KVM_SLOTS
.f:     mov rdx, rax
        sub rdx, [rbx + KS_GPA]
        jb .n
        cmp rdx, [rbx + KS_SIZE]
        jb .got
.n:     add rbx, KS_LEN
        dec ecx
        jnz .f
        cmp byte [lx_kvsplit], 0        ; the local APIC's place: the page that stands
        je .none                ; for it, which the CPU knows by its address
        and rax, -4096
        mov edx, 0xFEE00000
        cmp rax, rdx
        jne .none
        call lx_kvept
        test rax, rax
        jz .nomem
        mov rdx, [lx_kvapacc]
        or rdx, 0x77
        mov [rax], rdx
        xor eax, eax
        jmp .r
.none:  mov eax, 1
        jmp .r
.got:   test byte [rbx + KS_FLAGS], 2
        jz .rw
        test byte [lx_kvcpu + KV_QUAL], 2
        jz .rw
        mov eax, 1              ; a write to memory it may only read: the program's to do
        jmp .r
.rw:    mov rdi, [rbx + KS_UA]
        add rdi, rdx            ; the program's address it stands for
        cmp rdi, LX_VIRT        ; room the program set aside, as for lx_pf
        jb .bad
        mov rax, LX_STK
        cmp rdi, rax
        jae .stk
        call lx_owner           ; it changes rax rcx rdx
        cmp rdi, [rcx + P_BRK]
        jb .map
        jmp .bad
.stk:   mov rax, LX_TOP
        cmp rdi, rax
        jae .bad
.map:   call lx_map
        test rax, rax
        jz .nomem
        call lx_pdfor
        test rax, rax
        jz .nomem
        mov r12, [rax]          ; the piece's page entry
        test r12d, 0x80
        jz .bad
        mov rax, 0x000FFFFFFFE00000
        and r12, rax            ; where the piece is
        mov r13, rdi            ; the window: this piece's part of the slot
        and r13, -0x200000
        lea r14, [r13 + 0x200000]
        mov rax, [rbx + KS_UA]
        cmp r13, rax
        cmovb r13, rax
        add rax, [rbx + KS_SIZE]
        cmp r14, rax
        cmova r14, rax
.p:     mov rax, r13
        sub rax, [rbx + KS_UA]
        add rax, [rbx + KS_GPA]
        call lx_kvept
        test rax, rax
        jz .nomem
        mov rdx, r13
        and edx, 0x1FFFFF
        add rdx, r12
        or rdx, 0x75            ; read, run; cached, whatever the guest's PAT says
        test byte [rbx + KS_FLAGS], 2
        jnz .ro
        or rdx, 2               ; and write
.ro:    mov [rax], rdx
        add r13, 4096
        cmp r13, r14
        jb .p
        xor eax, eax
        jmp .r
.bad:   mov rax, -14            ; EFAULT
        jmp .r
.nomem: mov byte [lx_over], 0   ; the program goes on; the call fails
        mov rax, -12            ; ENOMEM
.r:     pop r14
        pop r13
        pop r12
        pop rbx
        ret

lx_kvmmap:                      ; mmap of a vCPU: its kvm_run, shared
        mov r8, [rax + F_A]
        sub r8, 2
        cmp r8, KVM_CPUS
        jae lx_enodev
        test r9, r9
        jnz lx_einval
        cmp rsi, 8192
        ja lx_einval
        mov eax, r8d
        call lx_kvxp
        mov r8, [rax + lx_kvmo - lx_kvcpu]
        jmp lx_shmo

; lx_gdone: GPUDONE: a batch ended (n = 0), did not run (1), or the engine stood still
; (2: nothing the chip may still read is freed after that).
lx_gdone:
        cmp dword [rdi + 4], 2
        jne .ok
        mov byte [lx_gleak], 1
.ok:    movzx eax, byte [rdi + 8]
        mov edx, [rdi + 12]
        mov [lx_gfin], edx      ; batches end in the order they were handed in
        cmp eax, GP_CTXS
        jae .s
        shl eax, 4
        lea rcx, [lx_gqs]
        add rcx, rax
        cmp [rcx + G_B], edx
        jne .s
        mov dword [rcx + G_BUSY], 0
.s:     lea rcx, [lx_gsyn]
        mov eax, LX_GSYN
.y:     cmp [rcx + G_B], edx
        jne .n
        cmp dword [rcx + G_A], 0
        je .n
        mov dword [rcx + G_B], 0
        mov dword [rcx + G_SIG], 1
.n:     add rcx, 16
        dec eax
        jnz .y
        call lx_gsweep
        mov eax, 62             ; only who may wait for the chip looks again: waking all
        jmp lx_wakek            ; the 100 threads of a desktop for each batch cost a third
                                ; of the CPU while a page scrolled
lx_gcap:                        ; GET_CAP: dumb buffers (1), sync objects (0x13), sharing (5)
        GARG 16
        xor eax, eax
        cmp qword [rdx], 1
        je .yes
        cmp qword [rdx], 0x13
        je .yes
        cmp qword [rdx], 5      ; objects as files, both ways (PRIME): 3
        jne .put
        mov eax, 2
.yes:   inc eax
.put:   mov [rdx + 8], rax
        jmp lx_zero

lx_gver:                        ; VERSION: the driver's name is "xe", as Mesa looks for
        GARG 64
        push rdx                ; only with the chip's facts in place: until then a
        lea rdi, [lx_gqp2]      ; program sees no driver's name, and draws with the CPU
        call lx_findr
        pop rdx
        test rax, rax
        jz lx_zero
        mov dword [rdx], 1      ; 1.1.0
        mov dword [rdx + 4], 1
        mov dword [rdx + 8], 0
        mov rcx, [rdx + 16]     ; room for the name
        mov rdi, [rdx + 24]
        mov qword [rdx + 16], 2
        mov qword [rdx + 32], 0 ; no date, no description
        mov qword [rdx + 48], 0
        cmp rcx, 2
        jb lx_zero
        lea rax, [rdi + 2]
        UPTR rax, lx_efault
        mov word [rdi], "xe"
        jmp lx_zero

; DEVICE_QUERY: what the chip is like. The answers are this laptop's own facts, so they
; are files, /lib/gpu/q0 to q9 (one for each question's number), in the layout the call
; hands out. A question with no file fails, and Mesa then draws with the CPU as before.
; Asked with size 0, the call says how long the answer is.
lx_gquery:
        GARG 40
        mov eax, [rdx + 8]
        cmp eax, 9
        ja lx_einval
        mov rcx, [lx_gqp]       ; the path, with the question's digit at its end
        mov [lx_gqb], rcx
        mov ecx, [lx_gqp + 8]
        mov [lx_gqb + 8], ecx
        add [lx_gqb + 10], al
        push rdx
        lea rdi, [lx_gqb]
        call lx_findr
        pop rdx
        test rax, rax
        jz lx_einval
        mov ecx, [rax + 16]
        and ecx, 0xF000
        cmp ecx, 0x8000         ; a plain file
        jne lx_einval
        mov rcx, [rax + 8]
        cmp dword [rdx + 12], 0
        jne .data
        mov [rdx + 12], ecx
        jmp lx_zero
.data:  cmp [rdx + 12], ecx
        jne lx_einval
        mov rdi, [rdx + 16]
        lea r8, [rdi + rcx]
        UPTR r8, lx_efault
        mov esi, [rax + 20]
        add rsi, rax
        cld
        rep movsb
        jmp lx_zero
lx_gqp:   db "/lib/gpu/q0", 0     ; 12 bytes
lx_gqp2:  db "/lib/gpu/q2", 0

lx_gscreate:                    ; SYNCOBJ_CREATE
        GARG 8
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gnew
        test eax, eax
        jz .full
        mov dword [rdi + G_A], 1
        mov ecx, [rdx + 4]
        and ecx, 1              ; made as already told
        mov [rdi + G_SIG], ecx
        mov dword [rdi + G_B], 0
        mov [rdx], eax
        jmp lx_zero
.full:  mov rax, -12
        ret

lx_gsdestroy:                   ; SYNCOBJ_DESTROY
        GARG 8
        mov eax, [rdx]
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gget
        jz lx_enoent
        mov qword [rdi], 0
        mov qword [rdi + 8], 0
        jmp lx_zero

; SYNCOBJ_HANDLE_TO_FD: Mesa asks for a file to hand to other programs after each batch,
; and closes it. It gets one that is always ready: nobody else draws into these objects.
lx_gstofd:
        GARG 16
        mov eax, [rdx]
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gget
        jz lx_enoent
        push rdx
        mov eax, FT_NULL
        call lx_fnew
        mov esi, 0x80000        ; O_CLOEXEC
        call lx_install
        pop rdx
        test rax, rax
        js .r
        mov [rdx + 8], eax
        xor eax, eax
.r:     ret

; SYNCOBJ_FD_TO_HANDLE, a sync file into a sync object: those files are always ready
; here, so the object is told at once.
lx_gsfromfd:
        GARG 16
        test dword [rdx + 4], 1 ; only that form
        jz lx_einval
        mov eax, [rdx]
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gget
        jz lx_enoent
        mov dword [rdi + G_SIG], 1
        mov dword [rdi + G_B], 0
        call lx_wake
        jmp lx_zero

lx_gsreset:                     ; SYNCOBJ_RESET: these are not told any more
        xor r8d, r8d
        jmp lx_gsset
lx_gssignal:                    ; SYNCOBJ_SIGNAL: these are told, whatever they waited for
        mov r8d, 1
lx_gsset:
        GARG 16
        mov ecx, [rdx + 8]
        dec ecx
        cmp ecx, 16
        jae lx_einval
        mov rsi, [rdx]
        UPTR rsi, lx_efault
        lea rax, [rsi + 64]
        UPTR rax, lx_efault
        mov edx, [rdx + 8]
.h:     mov eax, [rsi]
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gget
        jz lx_enoent
        mov [rdi + G_SIG], r8d
        mov dword [rdi + G_B], 0
        add rsi, 4
        dec edx
        jnz .h
        call lx_wake
        jmp lx_zero

; SYNCOBJ_TIMELINE_WAIT: the same call with a list of points after the list of objects.
; These objects have one point each, so the points are not read.
lx_gstwait:
        GARG 48
        mov r10, rdx            ; r10: where the list of objects is named
        add rdx, 8              ; rdx: the other words, as SYNCOBJ_WAIT has them
        jmp lx_gswait.go
lx_gswait:                      ; SYNCOBJ_WAIT: until all of them are told, or a time
        GARG 40
        mov r10, rdx
.go:    mov ecx, [rdx + 16]
        dec ecx
        cmp ecx, 64
        jae lx_einval
        mov rsi, [r10]
        UPTR rsi, lx_efault
        lea rax, [rsi + 256]
        UPTR rax, lx_efault
.again: mov rsi, [r10]          ; read and checked again after each sleep: another
        UPTR rsi, lx_efault     ; thread may have changed both meanwhile
        lea rax, [rsi + 256]
        UPTR rax, lx_efault
        mov r8d, [rdx + 16]
        lea eax, [r8 - 1]
        cmp eax, 64
        jae lx_einval
.h:     mov eax, [rsi]
        lea rdi, [lx_gsyn]
        mov ecx, LX_GSYN
        call lx_gget
        jz lx_enoent
        cmp dword [rdi + G_SIG], 0
        je .wait
        add rsi, 4
        dec r8d
        jnz .h
        mov dword [rdx + 24], 0
        jmp lx_zero
.wait:  mov rax, [rdx + 8]      ; the time to give up: ns since boot
        test rax, rax
        jle .late
        push rdx
        add rax, 999999
        xor edx, edx
        mov ecx, 1000000
        div rcx
        push rax
        call lx_fresh
        pop rax
        pop rdx
        cmp rax, [lx_now]
        jbe .late
        push rdx
        push r10
        call lx_nap
        pop r10
        pop rdx
        jmp .again
.late:  mov rax, -62
        ret

; lx_greap: edi = a program that ended. What it made for the chip is no program's now.
; lx_gsweep: free what is no program's, unless one of its batches still runs: then
; lx_gdone comes here again. Changes rax rcx rdx rsi.
lx_greap:
        lea rax, [lx_gobj]
        mov ecx, LX_GOBJ + LX_GVMS + GP_CTXS + LX_GSYN
.o:     cmp [rax + G_OWN], edi
        jne .n
        cmp qword [rax + G_A], 0
        je .n
        mov dword [rax + G_OWN], -1
.n:     add rax, 16
        dec ecx
        jnz .o
lx_gsweep:
        cmp byte [lx_gleak], 0
        jne .r
        lea rax, [lx_gqs]
        mov ecx, GP_CTXS
.b:     cmp dword [rax + G_BUSY], 0     ; any batch may still read what was closed
        jne .r
        add rax, 16
        dec ecx
        jnz .b
        lea rsi, [lx_gobj]
        mov ecx, LX_GOBJ + LX_GVMS + GP_CTXS + LX_GSYN
        xor edx, edx
.f:     cmp dword [rsi + G_OWN], -1
        jne .fn
        cmp qword [rsi + G_A], 0
        je .fn
        cmp edx, LX_GOBJ
        jae .vm
        mov rax, [rsi + G_A]
        call mo_unref
        jmp .z
.vm:    cmp edx, LX_GOBJ + LX_GVMS
        jae .z
        mov rax, [rsi + G_A]
        shr rax, 21
        bts [lx_free], rax
.z:     mov qword [rsi], 0
        mov qword [rsi + 8], 0
.fn:    add rsi, 16
        inc edx
        dec ecx
        jnz .f
.r:     ret


lx_dres:
        mov rcx, [rdx + 8]
        test rcx, rcx
        jz .c1
        UPTR rcx, lx_efault
        cmp dword [rdx + 36], 1
        jb .c1
        mov dword [rcx], LX_CRTC
.c1:    mov rcx, [rdx + 16]
        test rcx, rcx
        jz .c2
        UPTR rcx, lx_efault
        cmp dword [rdx + 40], 1
        jb .c2
        mov dword [rcx], LX_CONN
.c2:    mov rcx, [rdx + 24]
        test rcx, rcx
        jz .c3
        UPTR rcx, lx_efault
        cmp dword [rdx + 44], 1
        jb .c3
        mov dword [rcx], LX_ENC
.c3:    mov dword [rdx + 32], 0         ; framebuffers, CRTCs, connectors, encoders
        mov dword [rdx + 36], 1
        mov dword [rdx + 40], 1
        mov dword [rdx + 44], 1
        mov dword [rdx + 48], 1         ; sizes it takes
        mov dword [rdx + 52], 8192
        mov dword [rdx + 56], 1
        mov dword [rdx + 60], 8192
        jmp lx_zero

lx_dconn:
        mov rcx, [rdx + 8]
        test rcx, rcx
        jz .m
        UPTR rcx, lx_efault
        cmp dword [rdx + 32], 1
        jb .m
        push rdx
        mov rdi, rcx
        call lx_mode
        pop rdx
.m:     mov rcx, [rdx]
        test rcx, rcx
        jz .e
        UPTR rcx, lx_efault
        cmp dword [rdx + 40], 1
        jb .e
        mov dword [rcx], LX_ENC
.e:     mov dword [rdx + 32], 1         ; modes
        mov dword [rdx + 36], 0         ; properties
        mov dword [rdx + 40], 1         ; encoders
        mov dword [rdx + 44], LX_ENC
        mov dword [rdx + 52], 14        ; eDP: a laptop panel
        mov dword [rdx + 56], 1
        mov dword [rdx + 60], 1         ; connected
        mov dword [rdx + 64], 300       ; mm
        mov dword [rdx + 68], 190
        mov dword [rdx + 72], 0
        jmp lx_zero

lx_denc:
        mov dword [rdx], LX_ENC
        mov dword [rdx + 4], 2
        mov dword [rdx + 8], LX_CRTC
        mov dword [rdx + 12], 1
        mov dword [rdx + 16], 0
        jmp lx_zero

; WAIT_VBLANK: sleep until the screen's next picture, counted from the clock: lx_hz
; pictures a second since boot. WebKit paces its drawing by this call and falls back to
; a 60 Hz timer of its own without it. The call's words: dd type (bit 0: the sequence
; counts from now), dd sequence; back come the sequence reached and the time. A wait is a
; second at most. Its cost: one wake a picture, and only while a program waits.
lx_dvbl:
        test dword [rdx], 0x04000000    ; an event on the fd instead: not here
        jnz lx_einval
        push rbx
        push r12
        push r13
        mov r12, rdx
        call .cur
        mov r13d, ecx
        mov ebx, [r12 + 4]
        test dword [r12], 1
        jnz .rel
        sub ebx, eax            ; a sequence of its own: how many from now
        jns .rel
        xor ebx, ebx
.rel:   cmp ebx, r13d
        jbe .n
        mov ebx, r13d
.n:     test ebx, ebx
        jz .now
        add rbx, rax            ; the picture to wait for, and when it comes (ms, rounded up)
        imul rax, rbx, 1000
        lea rax, [rax + r13 - 1]
        xor edx, edx
        div r13
        mov rbx, rax
.w:     cmp [lx_now], rbx
        jae .now
        mov rax, 1 << 63        ; no channel wakes it, only its time or a signal
        mov [lx_wmask], rax
        mov rax, rbx
        call lx_nap
        call lx_sigready
        jz .w
        mov rax, -4
        jmp .r
.now:   call .cur
        mov [r12 + 4], eax
        mov rax, [lx_now]
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov [r12 + 8], rax
        imul rdx, rdx, 1000
        mov [r12 + 16], rdx
        xor eax, eax
.r:     pop r13
        pop r12
        pop rbx
        ret
.cur:   mov ecx, [lx_hz]        ; rax = pictures since boot, ecx = pictures a second
        test ecx, ecx
        jnz .c1
        mov ecx, 60
.c1:    mov rax, [lx_now]
        mul rcx
        mov r8d, 1000
        div r8
        ret

lx_dgetcrtc:
        mov dword [rdx + 8], 0
        mov dword [rdx + 12], LX_CRTC
        mov eax, [lx_fbshown]
        mov [rdx + 16], eax
        mov qword [rdx + 20], 0
        mov dword [rdx + 28], 0
        mov dword [rdx + 32], 1
        lea rdi, [rdx + 36]
        call lx_mode
        jmp lx_zero

lx_dsetcrtc:
        mov edi, [rdx + 16]
        jmp lx_show
; PAGE_FLIP: show the picture. With flag 1 the program wants word when the panel has it:
; one event to read on the screen's file, at the panel's next beat (its picture counter
; went on). frame paces every program's drawing by it. The wait costs one or two short
; timer waits a picture, and only while a flip is on its way. No Intel panel: no word.
lx_dflip:
        test dword [rdx + 8], 1
        jz .show
        mov rcx, [lx_cur]
        mov ecx, [rcx + P_TGID]
        cmp [lx_flw], ecx       ; it never looked for the word: none is kept
        jne .show
        call lx_dregs
        cmp rax, 1
        jbe .show
        mov rcx, [rdx + 16]
        mov [lx_flud], rcx      ; the program's own word, handed back
        mov ecx, [rax + 0x70040]
        mov [lx_flc], ecx
        push rdx
        call lx_fresh
        pop rdx
        add rax, 18             ; a panel leaving self refresh does not count: enough then
        mov [lx_flt], rax
        mov rcx, [lx_cur]
        mov ecx, [rcx + P_TGID]
        mov [lx_flq], ecx
        mov edi, [rdx + 4]
        lea eax, [edi - 1]
        cmp eax, LX_DUMBS
        jae lx_zero
        imul eax, edi, DB_SIZE
        lea rsi, [lx_dumb + rax]
        cmp dword [rsi + DB_USED], 0
        je lx_zero
        call lx_f2can           ; it waits, so the panel may read its picture itself
        jne lx_show
        mov [lx_fbshown], edi
        call lx_f2show
        jmp lx_shown
.show:  mov edi, [rdx + 4]
        jmp lx_show

; lx_eppwant: ecx = the energy setting + 1 for the charger as it is. Changes rax.
lx_eppwant:
        mov al, [lx_bflag]
        and al, 3
        mov ecx, 129
        cmp al, 1               ; a battery, and no charger
        jne .r
        mov ecx, 193
.r:     ret

; lx_dregs: rax = the screen chip's registers, through PHYS, or 1 when it is not Intel's
; Meteor Lake or Arrow Lake at 00:02.0 (as the screen brick's sc_find). Keeps the rest.
lx_dregs:
        mov rax, [lx_dreg]
        test rax, rax
        jnz .r
        push rbx
        push rcx
        push rdx
        mov ebx, 2
        xor ecx, ecx
        call pci
        cmp ax, 0x8086
        jne .no
        shr eax, 24
        cmp al, 0x7D
        jne .no
        mov ecx, 0x14
        call pci
        shl rax, 32
        push rax
        mov ecx, 0x10
        call pci
        pop rcx
        and eax, -16
        or rax, rcx
        mov rcx, PHYS
        add rax, rcx
        jmp .set
.no:    mov eax, 1
.set:   mov [lx_dreg], rax
        pop rdx
        pop rcx
        pop rbx
.r:     ret

; lx_fldone: eax = 1 when the flip on its way is on the panel, else 0. Keeps the rest.
lx_fldone:
        push rcx
        push rdx
        call lx_dregs
        mov ecx, [rax + 0x70040]
        cmp ecx, [lx_flc]
        je .late
        mov ecx, [rax + 0x701AC]        ; and the picture it shows is the one asked for
        cmp ecx, [rax + 0x7019C]
        je .y
.late:  call lx_fresh
        cmp rax, [lx_flt]
        jae .y
        xor eax, eax
        jmp .r
.y:     mov eax, 1
.r:     pop rdx
        pop rcx
        ret

; lx_flnext: rax = when to look again (ms): the panel's next beat, from its scan line.
; 1200 lines show and 69 do not; a line takes 6.57 us. Changes rcx rdx.
lx_flnext:
        call lx_dregs
        mov ecx, [rax + 0x70000]
        and ecx, 0xFFFFF
        mov eax, 1200
        sub eax, ecx
        jns .us
        add eax, 1269
.us:    imul eax, eax, 6728     ; lines to 1/1024 us
        shr eax, 10
        xor edx, edx
        mov ecx, 1000
        div ecx
        mov ecx, eax
        call lx_fresh
        lea rax, [rax + rcx + 1]
        ret

; lx_drmread: the event, 32 bytes: a flip is done.
lx_drmread:
        cmp rdx, 32
        jb lx_einval
        mov rcx, [lx_cur]
        mov ecx, [rcx + P_TGID]
        cmp [lx_flq], ecx
        jne lx_eagain
        call lx_fldone
        test eax, eax
        jz lx_eagain
        mov dword [lx_flq], 0
        call lx_f2clean
        mov rcx, [lx_dreg]      ; a panel just going into self refresh may have missed the
        mov dword [rcx + 0x700AC], 0    ; first word
        mov dword [rsi], 2      ; FLIP_COMPLETE
        mov dword [rsi + 4], 32
        mov rax, [lx_flud]
        mov [rsi + 8], rax
        mov rax, [lx_now]
        xor edx, edx
        mov ecx, 1000
        div rcx
        mov [rsi + 16], eax     ; the time: s, us
        imul edx, edx, 1000
        mov [rsi + 20], edx
        mov eax, [lx_flc]
        inc eax
        mov [rsi + 24], eax
        mov dword [rsi + 28], LX_CRTC
        mov eax, 32
        ret


; The panel can read a program's picture where it lies, so nothing is copied: the chip's own
; table gets the picture's pages, and a write to the plane's surface register puts it on
; at the panel's next beat. The pointer is then painted in the picture itself, and what was
; under it is kept, to be put back before the program draws there again. Only for a program
; that waits for the beat (lx_dflip), on an Intel panel set up as lx_f2can checks. Any other
; picture goes to the screen brick, which copies it.
LX_FSURF equ 0x7019C            ; plane 1, pipe A: the picture's address in the chip's table
LX_FGGTT equ 0x800000           ; that table, 8 MiB into the registers
LX_FGA  equ 0x50000000          ; three addresses there, 16 MiB apart; the gpu brick's start at
LX_FFN  equ 3                   ; 0x60000000
LX_FPMAX equ 64                 ; the largest pointer kept
LX_FULEN equ 32 + LX_FPMAX * LX_FPMAX * 4

; lx_f2can: rsi = a picture. ZF = 1 when it can be shown without a copy. Keeps rsi rdi.
lx_f2can:
        call lx_dregs
        mov rcx, rax
        cmp dword [lx_f2ok], 0
        jne .set
        mov dword [lx_f2ok], 2
        mov dword [lx_f2now], -1
        cmp rcx, 1
        jbe .set
        mov eax, [rcx + LX_FSURF]
        mov [lx_f2ga0], eax
        mov eax, [rcx + 0x70180]        ; on, 32 bits a dot, not tiled
        and eax, 0x8F801C00
        cmp eax, 0x84000000
        jne .set
        mov eax, [rcx + 0x70188]        ; its lines are as long as fb_base's, in 64 bytes
        shl eax, 4
        cmp eax, [fb_pitch]
        jne .set
        mov eax, [fb_h]         ; its size, less one each way
        dec eax
        shl eax, 16
        add eax, [fb_w]
        dec eax
        cmp eax, [rcx + 0x70190]
        jne .set
        mov eax, [fb_pitch]
        imul eax, [fb_h]
        cmp eax, 0xF00000 / 4
        ja .set
        mov dword [lx_f2ok], 1
.set:   cmp dword [lx_f2ok], 1
        jne .r
        mov eax, [fb_w]         ; the picture fits the panel, line for line
        cmp eax, [rsi + DB_W]
        jne .r
        mov eax, [fb_h]
        cmp eax, [rsi + DB_H]
        jne .r
        mov eax, [fb_pitch]
        shl eax, 2
        cmp eax, [rsi + DB_PITCH]
.r:     ret

; lx_f2show: put picture rsi (one lx_f2can took) on the panel. Keeps rsi rdi.
lx_f2show:
        push rbx
        mov rax, [rsi + DB_PHYS]
        lea rcx, [lx_f2ph]
        xor ebx, ebx
.find:  cmp [rcx + rbx * 8], rax
        je .got
        inc ebx
        cmp ebx, LX_FFN
        jb .find
        mov ebx, [lx_f2nx]      ; a new one: its pages go in the table
        cmp ebx, [lx_f2now]
        jne .slot
        call .succ
.slot:  push rax
        mov eax, ebx
        call lx_f2back          ; the picture named there until now is left clean
        pop rax
        lea rcx, [lx_f2ph]
        mov [rcx + rbx * 8], rax
        push rbx
        call .succ
        mov [lx_f2nx], ebx
        pop rbx
        mov ecx, ebx
        shl ecx, 24 - 12 + 3
        add rcx, LX_FGGTT + (LX_FGA >> 12) * 8
        add rcx, [lx_dreg]
        mov edx, [fb_pitch]
        imul edx, [fb_h]
        shl edx, 2
        add edx, 0xFFF
        shr edx, 12
        add edx, 64             ; the panel reads ahead: 256 KiB more, in the same piece
        or rax, 1
.pte:   mov [rcx], rax
        add rcx, 8
        add rax, 4096
        dec edx
        jnz .pte
        mov rcx, [lx_dreg]
        mov dword [rcx + 0x101008], 1   ; the table changed
        mov eax, [rcx + 0x101008]
.got:   mov eax, ebx
        call lx_f2back          ; shown twice in a row: the old pointer goes first
        mov eax, ebx
        call lx_f2put
        mov [lx_f2now], ebx
        mov eax, ebx
        shl eax, 24
        add eax, LX_FGA
        sfence
        mov rcx, [lx_dreg]
        mov dword [rcx + 0x700AC], 0    ; out of self refresh, as the screen brick does it
        mov [rcx + LX_FSURF], eax
        pop rbx
        ret
.succ:  inc ebx
        cmp ebx, LX_FFN
        jb .s
        xor ebx, ebx
.s:     ret

; lx_f2clean: the pointer leaves every picture but the one on the panel: a program draws in
; those next, or they are freed. Keeps rax rdx rsi rdi.
lx_f2clean:
        cmp dword [lx_f2ok], 0
        je .r
        push rax
        push rdx
        push rbx
        xor ebx, ebx
.n:     cmp ebx, [lx_f2now]
        je .k
        mov eax, ebx
        call lx_f2back
.k:     inc ebx
        cmp ebx, LX_FFN
        jb .n
        pop rbx
        pop rdx
        pop rax
.r:     ret

; lx_f2home: the firmware's picture on the panel again, for the screen brick to copy to; the
; pointer leaves the program's. Keeps rax rdx rsi rdi.
lx_f2home:
        cmp dword [lx_f2ok], 0
        je .r
        cmp dword [lx_f2now], -1
        je .r
        mov dword [lx_f2now], -1
        call lx_f2clean
        push rax
        mov rcx, [lx_dreg]
        mov eax, [lx_f2ga0]
        mov [rcx + LX_FSURF], eax
        pop rax
.r:     ret

; lx_f2ptr: the pointer moved, changed or went: the same in the picture on the panel.
lx_f2ptr:
        cmp dword [lx_f2ok], 0
        je .r
        mov eax, [lx_f2now]
        cmp eax, -1
        je .r
        push rax
        call lx_f2back
        pop rax
        call lx_f2put
        mov rcx, [lx_dreg]
        mov dword [rcx + 0x700AC], 0
.r:     ret

; lx_f2piece: r8 = slot eax's kept piece. Changes rcx.
lx_f2piece:
        mov ecx, eax
        imul ecx, LX_FULEN
        lea r8, [lx_f2u]
        add r8, rcx
        ret

; lx_f2spot: r9 = the dot at column rdx, line r10 of slot eax's picture. Changes rcx.
lx_f2spot:
        mov r9d, [fb_pitch]
        imul r9, r10
        add r9, rdx
        shl r9, 2
        lea rcx, [lx_f2ph]
        add r9, [rcx + rax * 8]
        mov rcx, PHYS
        add r9, rcx
        ret

; lx_f2back: slot eax gets back what was under the pointer.
lx_f2back:
        call lx_f2piece
        cmp dword [r8], 0
        je .r
        mov dword [r8], 0
        push rsi
        push rdi
        mov edx, [r8 + 4]
        mov r10d, [r8 + 8]
        call lx_f2spot
        lea rsi, [r8 + 32]
        mov edx, [r8 + 16]
        cld
.row:   mov rdi, r9
        mov ecx, [r8 + 12]
        rep movsd
        call lx_f2out
        dec edx
        jnz .row
        sfence
        pop rdi
        pop rsi
.r:     ret

; lx_f2out: write the dots from r9 up to rdi out to memory, where the panel reads them.
; r9 = the next line. Changes rax.
lx_f2out:
        mov rax, r9
        and rax, -64
.l:     clflushopt [rax]
        add rax, 64
        cmp rax, rdi
        jb .l
        mov eax, [fb_pitch]
        lea r9, [r9 + rax * 4]
        ret

; lx_f2put: keep what is under the pointer in slot eax's picture, and paint it there.
lx_f2put:
        call lx_f2piece
        push rbx
        push rsi
        push rdi
        push r12
        push r13
        push r14
        push r15
        mov ecx, [lx_curbo]
        lea edx, [ecx - 1]
        cmp edx, LX_DUMBS
        jae .r                  ; hidden
        imul ecx, ecx, DB_SIZE
        lea rbx, [lx_dumb + rcx]
        cmp dword [rbx + DB_USED], 0
        je .r
        xor r12d, r12d          ; the pointer's first dot and line that are on the panel
        xor r13d, r13d
        mov edx, [lx_curx]
        mov r14d, [rbx + DB_W]
        cmp r14d, LX_FPMAX
        ja .r
        test edx, edx
        jns .x
        sub r12d, edx
        add r14d, edx
        xor edx, edx
.x:     mov ecx, [fb_w]
        sub ecx, edx
        cmp r14d, ecx
        cmovg r14d, ecx
        test r14d, r14d
        jle .r
        mov r10d, [lx_cury]
        mov r15d, [rbx + DB_H]
        cmp r15d, LX_FPMAX
        ja .r
        test r10d, r10d
        jns .y
        sub r13d, r10d
        add r15d, r10d
        xor r10d, r10d
.y:     mov ecx, [fb_h]
        sub ecx, r10d
        cmp r15d, ecx
        cmovg r15d, ecx
        test r15d, r15d
        jle .r
        mov [r8 + 4], edx
        mov [r8 + 8], r10d
        mov [r8 + 12], r14d
        mov [r8 + 16], r15d
        mov dword [r8], 1
        call lx_f2spot
        lea r11, [r8 + 32]      ; the kept dots
        mov esi, [rbx + DB_PITCH]
        push rsi
        imul rsi, r13
        lea rax, [rsi + r12 * 4]
        add rax, [rbx + DB_PHYS]
        mov rbx, PHYS
        add rbx, rax            ; the pointer's own
.row:   mov rdi, r9
        xor r8d, r8d
.dot:   mov esi, [rdi]          ; what is there now
        mov [r11], esi
        add r11, 4
        mov eax, [rbx + r8 * 4]
        mov ecx, eax
        shr ecx, 24             ; alpha
        jz .next
        cmp ecx, 255
        je .put
        neg ecx
        add ecx, 256
        mov edx, esi            ; what shows through: red and blue, then green
        and edx, 0x00FF00FF
        and esi, 0x0000FF00
        imul rdx, rcx
        imul rsi, rcx
        shr rdx, 8
        shr rsi, 8
        and edx, 0x00FF00FF
        and esi, 0x0000FF00
        add eax, edx
        add eax, esi
.put:   mov [rdi], eax
.next:  add rdi, 4
        inc r8d
        cmp r8d, r14d
        jb .dot
        call lx_f2out
        add rbx, [rsp]
        dec r15d
        jnz .row
        sfence
        pop rsi
.r:     pop r15
        pop r14
        pop r13
        pop r12
        pop rdi
        pop rsi
        pop rbx
        ret


lx_dcreate:                     ; CREATE_DUMB: height, width, bpp in; handle, pitch, size out
        cmp dword [rdx + 8], 32 ; 32 bits a dot, and 1 to 8192 dots each way: a size of 0
        jne lx_einval           ; (asked for, or wrapped to) once gave the program a piece
        mov eax, [rdx]          ; of memory another program had used, not wiped
        dec eax
        cmp eax, 8192
        jae lx_einval
        mov eax, [rdx + 4]
        dec eax
        cmp eax, 8192
        jae lx_einval
        mov ecx, 1
.f:     imul eax, ecx, DB_SIZE
        lea rdi, [lx_dumb + rax]
        cmp dword [rdi + DB_USED], 0
        je .got
        inc ecx
        cmp ecx, LX_DUMBS
        jbe .f
        mov rax, -12
        ret
.got:   mov eax, [rdx + 4]
        imul eax, [rdx + 8]
        shr eax, 3              ; bytes per line
        mov [rdi + DB_PITCH], eax
        mov r8d, [rdx + 4]
        mov [rdi + DB_W], r8d
        mov r8d, [rdx]
        mov [rdi + DB_H], r8d
        imul rax, r8
        add rax, 0xFFF
        and rax, -0x1000
        lea r8, [lx_mems]       ; its memory: shared, so frame maps it, and in one
        mov r9d, LX_MEMS        ; block, so the screen brick copies it in one go
.m:     cmp dword [r8 + MO_REFS], 0
        je .mo
        add r8, MO_LEN
        dec r9d
        jnz .m
        mov ecx, 4
        call lx_full
        jmp .nomem
.mo:    push rdx
        push rcx
        push rax
        lea rcx, [rax + 0x1FFFFF]
        shr rcx, 21             ; in 2 MiB pieces
        cmp ecx, MO_N
        ja .none
        mov r9d, ecx
        call lx_block
        test rax, rax
        jz .none
        mov [rdi + DB_PHYS], rax
        mov [rdi + DB_MO], r8
        mov dword [r8 + MO_REFS], 1     ; the picture's own hold on it
        mov rdx, [rsp]
        mov [r8 + MO_SIZE], rdx
        xor edx, edx
.pc:    mov [r8 + MO_PC + rdx * 8], rax
        add rax, 0x200000
        inc edx
        cmp edx, r9d
        jb .pc
        pop rax
        pop rcx
        pop rdx
        mov dword [rdi + DB_USED], 1
        mov r9, [lx_cur]
        mov r9d, [r9 + P_TGID]
        mov [rdi + DB_OWN], r9d
        mov [rdx + 16], ecx
        mov r8d, [rdi + DB_PITCH]
        mov [rdx + 20], r8d
        mov [rdx + 24], rax
        jmp lx_zero
.none:  add rsp, 24
.nomem: mov rax, -12
        ret

lx_dmap:                        ; MAP_DUMB: the offset mmap wants for it
        mov eax, [rdx]
        dec eax
        cmp eax, LX_DUMBS
        jae lx_einval
        inc eax
        shl rax, 28
        mov [rdx + 8], rax
        jmp lx_zero

lx_daddfb:                      ; ADDFB: a picture's framebuffer number is its handle
        mov eax, [rdx + 24]
        mov [rdx], eax
        jmp lx_zero

; lx_show: edi = a picture. The screen brick shows it, lent with PICTURE.
lx_show:
        lea eax, [edi - 1]
        cmp eax, LX_DUMBS
        jae lx_zero
        imul eax, edi, DB_SIZE
        lea rsi, [lx_dumb + rax]
        cmp dword [rsi + DB_USED], 0
        je lx_zero
        mov [lx_fbshown], edi
        call lx_f2home
        mov rdx, [rsi + DB_PHYS]
        mov rcx, [rsi + DB_W]   ; and its height
        mov esi, [rsi + DB_PITCH]
        mov edi, PICTURE
        call send
lx_shown:
        xor eax, eax            ; a freed picture the screen showed until now
        xchg rax, [lx_fbdead]
        test rax, rax
        jz lx_zero
        call lx_f2clean
        call mo_unref
        jmp lx_zero

lx_ddestroy:                    ; DESTROY_DUMB: a picture its program is done with
        mov edi, [rdx]
        mov rax, [lx_cur]
        mov eax, [rax + P_TGID]
        lea ecx, [edi - 1]
        cmp ecx, LX_DUMBS
        jae lx_einval
        imul ecx, edi, DB_SIZE
        cmp dword [lx_dumb + rcx + DB_USED], 0
        je lx_einval
        cmp [lx_dumb + rcx + DB_OWN], eax
        jne lx_einval           ; only its own program frees a picture
        call lx_dfree
        jmp lx_zero

; lx_dreap: edi = a program that ended. The pictures it made are freed, so the
; greeter and the next frame find room.
lx_dreap:
        cmp [lx_flq], edi
        jne .fl
        mov dword [lx_flq], 0
.fl:
        push rbx
        push r12
        mov r12d, edi
        mov ebx, 1
.p:     imul eax, ebx, DB_SIZE
        cmp dword [lx_dumb + rax + DB_USED], 0
        je .n
        cmp [lx_dumb + rax + DB_OWN], r12d
        jne .n
        mov edi, ebx
        call lx_dfree
.n:     inc ebx
        cmp ebx, LX_DUMBS
        jbe .p
        pop r12
        pop rbx
        ret

; lx_dfree: edi = a picture in use. Its number is free again; its memory goes back
; once nothing maps it. The picture on the screen keeps its memory until another
; is shown, as the screen brick still reads it; the pointer's picture hides the
; pointer first.
lx_dfree:
        imul eax, edi, DB_SIZE
        lea rsi, [lx_dumb + rax]
        mov dword [rsi + DB_USED], 0
        call lx_f2clean
        cmp edi, [lx_curbo]
        jne .nc
        mov dword [lx_curbo], 0
        push rsi
        push rdi
        call lx_f2ptr
        xor edx, edx            ; no picture: hidden
        mov rcx, [lx_curx]
        mov edi, POINTER
        call send
        pop rdi
        pop rsi
.nc:    mov rax, [rsi + DB_MO]
        cmp edi, [lx_fbshown]
        jne .un
        mov dword [lx_fbshown], 0       ; its number may go to a new picture, and freeing
        xchg rax, [lx_fbdead]   ; that one must not free this; one freed before it goes now
        test rax, rax
        jz .r
.un:    call mo_unref
.r:     ret

; CURSOR: the pointer's picture (a 64x64 dumb buffer, flag 1) or its place (flag 2).
; The screen brick draws it over the picture, as a graphics card's cursor plane would.
lx_dcursor:
        test dword [rdx], 1
        jz .mv
        mov eax, [rdx + 24]     ; 0 hides it
        mov [lx_curbo], eax
.mv:    test dword [rdx], 2
        jz .say
        mov eax, [rdx + 8]
        mov [lx_curx], eax
        mov eax, [rdx + 12]
        mov [lx_cury], eax
.say:   call lx_f2ptr
        xor edx, edx            ; no picture: hidden
        mov eax, [lx_curbo]
        lea ecx, [eax - 1]
        cmp ecx, LX_DUMBS
        jae .go
        imul eax, eax, DB_SIZE
        lea rax, [lx_dumb + rax]
        cmp dword [rax + DB_USED], 0
        je .go
        cmp dword [rax + DB_W], 256     ; a pointer is small: a bigger picture stays
        ja .go                          ; hidden, as the screen brick paints it dot by dot
        cmp dword [rax + DB_H], 256
        ja .go
        mov rdx, [rax + DB_PHYS]
        mov esi, [rax + DB_PITCH]
        mov r8, [rax + DB_W]    ; and its height
.go:    mov rcx, [lx_curx]      ; and lx_cury
        mov edi, POINTER
        call send
        jmp lx_zero

; lx_mode: write the one mode (struct drm_mode_modeinfo, 68 bytes) at rdi.
lx_mode:
        push rdi
        mov ecx, 68 / 4
        xor eax, eax
        rep stosd
        pop rdi
        mov eax, [fb_w]
        mov [rdi + 4], ax       ; hdisplay, hsync start and end, htotal
        lea ecx, [eax + 16]
        mov [rdi + 6], cx
        lea ecx, [eax + 48]
        mov [rdi + 8], cx
        lea r8d, [eax + 160]
        mov [rdi + 10], r8w
        mov edx, [fb_h]
        mov [rdi + 14], dx      ; vdisplay, vsync start and end, vtotal
        lea ecx, [edx + 3]
        mov [rdi + 16], cx
        lea ecx, [edx + 9]
        mov [rdi + 18], cx
        lea r9d, [edx + 30]
        mov [rdi + 20], r9w
        mov ecx, [lx_hz]        ; pictures a second: 60, or what "rN" to /dev/backlight said
        test ecx, ecx
        jnz .hz
        mov ecx, 60
.hz:    mov [rdi + 24], ecx
        imul r8d, r9d
        imul r8d, ecx
        mov eax, r8d
        xor edx, edx
        mov ecx, 1000
        div ecx
        mov [rdi], eax          ; clock, kHz
        mov dword [rdi + 32], 0x48      ; preferred, from the driver
        push rdi
        add rdi, 36             ; its name: WxH
        mov eax, [fb_w]
        call lx_dec
        mov al, 'x'
        stosb
        mov eax, [fb_h]
        call lx_dec
        pop rdi
        ret

; ---- Data ----
%ifndef SWAPPED                 ; tools/swap: a new linux brick keeps the old one's data
        align 4096, db 0        ; the one part of the image the base leaves writable
lx_data:

lx_noroom:      db "linux: no memory for programs", 10
lx_noroom_len   equ $ - lx_noroom
lx_dgone:       db "linux: the disk failed, so files are not saved from now on", 10
lx_dgone_len    equ $ - lx_dgone
lx_nodisk:      db "linux: the files on the disk will not load, so it stays as it is", 10
lx_nodisk_len   equ $ - lx_nodisk
lx_dcut:        db "linux: a file on the disk is damaged (a save cut short?), so it and those saved after it are gone", 10
lx_dcut_len     equ $ - lx_dcut
lx_dskip:       db "linux: a damaged file on the disk is dropped, and those after it stay: "
lx_dskip_len    equ $ - lx_dskip
lx_dondisk:     db "linux: on the disk, entry at ", 0
lx_dinmem:      db "linux: in memory, entry at ", 0
lx_dnotem:      db "linux: that list was damaged in memory before it was saved: entry at ", 0
lx_dw1:         db " of ", 0
lx_dw2:         db " fails check ", 0
lx_dlast:       db "linux: the last whole file before it is "
lx_dlast_len    equ $ - lx_dlast
                db 10
lx_nostart:     db "linux: cannot start a program", 10
lx_nostart_len  equ $ - lx_nostart
lx_pre:         db "linux: ", 0
dh_nsline:      db "nameserver ", 0
lx_broke:       db " broke: CPU fault ", 0
lx_sigend:      db " ended by signal ", 0
lx_fat:         db " at 0x", 0
lx_fip:         db " ip 0x", 0
lx_fcode:       db " code ", 0
lx_rdyes:       db "linux: random bytes come from the CPU (RDRAND)", 10
lx_rdyes_n      equ $ - lx_rdyes
lx_rdno:        db "linux: no RDRAND; random bytes come from the clock, which is weak", 10
lx_rdno_n       equ $ - lx_rdno
lx_greedy:      db " had half the memory, the most one program may have, and was ended", 0
lx_nomem:       db " found no free memory and was ended", 0
lx_fullt:       db " found every slot for programs and threads taken, all ", 0
lx_fullf:       db " found every open file taken, all ", 0
lx_fulld:       db " has all the open files one program may have, ", 0
lx_fullc:       db " found every pipe and socket taken, all ", 0
lx_fullm:       db " found every piece of shared memory taken, all ", 0
lx_fullg:       db " found every object for the graphics chip taken, all ", 0
lx_ended:       db " has ended]", 10, 0
lx_cpr:         db 27, "[1;1R"
lx_cpr_len      equ $ - lx_cpr
lx_kbname:      db "Brix OS keyboard", 0
lx_kbname_len   equ $ - lx_kbname
lx_tio0:        dd 0x500, 5, 0xBF, 0x8A3B       ; a new terminal's settings, as Linux's
                db 0, 3, 0x1C, 0x7F, 0x15, 4, 0, 1
                times 12 db 0
lx_sdans:       dd 48000, 1, SD_BUF, 0x10, 2    ; OSS: speed, stereo, block, format, channels
lx_nl:          db 13, 10       ; a typed Enter, shown
lx_rub:         db 8, " ", 8    ; a typed byte taken back, rubbed out
lx_e0keys:      db 0x1C, 96, 0x1D, 97, 0x35, 98, 0x37, 99, 0x38, 100, 0x47, 102
                db 0x48, 103, 0x49, 104, 0x4B, 105, 0x4D, 106, 0x4F, 107, 0x50, 108
                db 0x51, 109, 0x52, 110, 0x53, 111, 0x5B, 125, 0x5C, 126, 0x5D, 127
                db 0x20, 113, 0x2E, 114, 0x30, 115      ; mute, quieter, louder
                db 0x05, 224, 0x06, 225                 ; a Dell's darker and brighter
                db 0x10, 165, 0x19, 163, 0x22, 164      ; the song before, the next one, play
                db 0, 0
lx_cols:        dw 80
lx_rows:        dw 24

%ifdef DESK
  %define LX_HOME "HOME=/home/brix"
  %define LX_PATH "PATH=/bin:/usr/bin:/home/brix/bin"   ; gaze and the rest of ~/bin, as on Linux
%else
  %define LX_HOME "HOME=/"
  %define LX_PATH "PATH=/bin:/usr/bin"
%endif
%define LX_ENV LX_HOME, 0, LX_PATH, 0, "TERM=xterm-256color", 0, "USER=brix", 0, "SHELL=/bin/bare", 0, "DISPLAY=:7", 0, LX_KEEP_MAX, 0, LX_GTK
; files live in memory here, so a Simpler tool (rm, mv, cp) keeps no undo copy of a file over 1 MB
%define LX_KEEP_MAX "SIMPLER_KEEP_MAX=1048576"
%define LX_GTK "GSK_RENDERER=cairo", 0, "GDK_BACKEND=x11", 0, "NO_AT_BRIDGE=1", 0, "XDG_RUNTIME_DIR=/tmp", 0, "WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1", 0, "GIGACAGE_ENABLED=no", 0, "LIBGL_ALWAYS_SOFTWARE=1", 0, "XCURSOR_PATH=/usr/share/chasm/xcursors", 0, "WEBKIT_DISABLE_COMPOSITING_MODE=1", 0, "INTEL_DEBUG=noccs,nofc", 0
LX_ENVC  equ 17                 ; how many settings LX_ENV has; GTK draws with cairo, WebKit without GL
lx_boot:                        ; what starts at boot, as lx_args keeps it
%ifdef DESK
                dd 3, LX_ENVC   ; brix-greet; once you prove who you are, its
                db "/bin/brix-greet", 0, "--tz", 0  ; greet-session starts frame and tile
lx_boot_tz      equ $ - lx_boot ; where the clock's offset stands: lx_tzfix writes it
                db "+0000", 0
                db LX_ENV
lx_boot_len     equ $ - lx_boot
lx_tzp:         db "/etc/localtime", 0
lx_tzsay:       db "linux: the login screen's clock is at "
lx_tzsay_len    equ $ - lx_tzsay
%else
                dd 1, LX_ENVC
                db "/bin/bare", 0
                db LX_ENV
lx_boot_len     equ $ - lx_boot
%endif
lx_rcboot:      dd 2, LX_ENVC   ; and /etc/rc, if there is one
                db "/bin/sh", 0
lx_rcp:         db "/etc/rc", 0
lx_wifip:       db "/etc/wifi", 0
lx_alp:         db "/etc/alias", 0
                db LX_ENV
lx_rcboot_len   equ $ - lx_rcboot

; The files, built in. An entry: dq the distance to the next entry, dq its size
; (for a device: what it is), dd its mode, dd where its data starts, then its path
; and a 0. Mode 0: another name; the size is then the distance to the real entry.
%macro LXF 2-3                  ; mode, path [, the file in this repo]
%%e:    dq %%next - %%e
        dq %%end - %%data
        dd %1
        dd %%data - %%e
        db %2, 0
%%data:
  %if %0 = 3
        incbin %3
  %endif
%%end:  align 8, db 0
%%next:
%endmacro
%macro LXTXT 2                  ; path, its text
%%e:    dq %%next - %%e
        dq %%end - %%data
        dd TXT
        dd %%data - %%e
        db %1, 0
%%data: db %2
%%end:  align 8, db 0
%%next:
%endmacro
%macro LXDEV 2                  ; what it is (FT_...), path
%%e:    dq %%next - %%e
        dq %1
        dd DEV, 0
        db %2, 0
        align 8, db 0
%%next:
%endmacro
%macro LXALIAS 2                ; path, the label of the entry it names
%%e:    dq %%next - %%e
        dq %2 - %%e
        dd 0, 0
        db %1, 0
        align 8, db 0
%%next:
%endmacro
        align 8, db 0
lx_ppe5: LXDEV FT_PROC + 5 * 256, "/proc/N/comm"        ; what lx_ppfind finds; not in
lx_ppe6: LXDEV FT_PROC + 6 * 256, "/proc/N/stat"        ; the list, so never listed
lx_ppe7: LXDEV FT_PROC + 7 * 256, "/proc/N/cmdline"
lx_ppe8: LXDEV FT_PROC + 8 * 256, "/proc/N/status"
lx_ppe9: LXDEV FT_PROC + HW_KIDS * 256, "/proc/N/task/N/children"
lx_files:
        LXF DIR, "/"
        LXF DIR, "/bin"
lx_bare:
        LXF EXE, "/bin/bare", "programs/bare"
lx_sh:  LXALIAS "/bin/sh", lx_bare      ; dash instead, when the boot disk brings it
        LXF EXE, "/bin/show", "programs/show"
        LXF EXE, "/bin/scribe", "programs/scribe"
        LXF EXE, "/bin/pointer", "programs/pointer"
        LXF EXE, "/bin/roam", "programs/roam"   ; Fe2O3's wifi picker, on /dev/wifi and /etc/wifi
        LXF EXE, "/bin/ferry", "programs/ferry" ; Fe2O3's file sync, through a relay it is told of
        LXF EXE, "/bin/ext4", "programs/ext4"   ; reads a Linux disk's files from /dev/nvme
        LXF EXE, "/bin/fat", "programs/fat"     ; reads a FAT stick's files from /dev/stick
        LXF EXE, "/bin/tfs", "programs/tfs"     ; keeps files with tags in one image file
        LXF EXE, "/bin/tfsd", "build/tfsd"      ; shows such an image as a folder of views
        LXF EXE, "/bin/bareconf", "programs/bareconf"
        LXF EXE, "/bin/glassconf", "programs/glassconf"
        LXF EXE, "/bin/tileconf", "programs/tileconf"
        LXF EXE, "/bin/stripconf", "programs/stripconf"
        ; the tools, in Simpler (userland/); they use the glibc in \files
        LXF EXE, "/bin/cat", "programs/cat"
        LXF EXE, "/bin/cp", "programs/cp"
        LXF EXE, "/bin/date", "programs/date"
        LXF EXE, "/bin/echo", "programs/echo"
        LXF EXE, "/bin/free", "programs/free"
        LXF EXE, "/bin/grep", "programs/grep"
        LXF EXE, "/bin/head", "programs/head"
        LXF EXE, "/bin/ls", "programs/ls"
        LXF EXE, "/bin/mv", "programs/mv"
        LXF EXE, "/bin/ps", "programs/ps"
        LXF EXE, "/bin/rm", "programs/rm"
        LXF EXE, "/bin/sleep", "programs/sleep"
        LXF EXE, "/bin/tail", "programs/tail"
        LXF EXE, "/bin/touch", "programs/touch"
        LXF EXE, "/bin/uptime", "programs/uptime"
        LXF EXE, "/bin/top", "programs/top"
        LXF EXE, "/bin/dmesg", "programs/dmesg"
        LXF EXE, "/bin/wc", "programs/wc"
        LXF EXE, "/bin/basename", "programs/basename"
        LXF EXE, "/bin/cut", "programs/cut"
        LXF EXE, "/bin/dirname", "programs/dirname"
        LXF EXE, "/bin/false", "programs/false"
        LXF EXE, "/bin/find", "programs/find"
        LXF EXE, "/bin/rmdir", "programs/rmdir"
        LXF EXE, "/bin/seq", "programs/seq"
        LXF EXE, "/bin/sort", "programs/sort"
        LXF EXE, "/bin/tee", "programs/tee"
        LXF EXE, "/bin/tr", "programs/tr"
        LXF EXE, "/bin/true", "programs/true"
        LXF EXE, "/bin/uniq", "programs/uniq"
        LXF EXE, "/bin/which", "programs/which"
        LXF EXE, "/bin/mkdir", "build/mkdir"    ; Simpler cannot make a folder (userland/mkdir.asm)
        LXF EXE, "/bin/kill", "build/kill"      ; nor send a signal (userland/kill.asm)
        LXF EXE, "/bin/aplay", "build/aplay"    ; plays sound piped to it (userland/aplay.asm)
        LXF EXE, "/bin/gputest", "build/gputest"        ; runs a batch of its own on the graphics chip
        LXF EXE, "/bin/df", "build/df"          ; the room left for files
        LXF EXE, "/bin/brightnessctl", "build/brightnessctl"    ; the backlight
        LXF EXE, "/bin/sync", "build/sync"      ; wait until the disk has the files (userland/*.asm)
        LXF EXE, "/bin/reboot", "build/reboot"  ; save the files, start again
lx_poweroff_f:
        LXF EXE, "/bin/poweroff", "build/poweroff"
        LXALIAS "/bin/shutdown", lx_poweroff_f  ; the names a Linux hand types
        LXALIAS "/bin/halt", lx_poweroff_f
lx_uname_f:
        LXF EXE, "/bin/uname", "build/uname"
        LXALIAS "/bin/hostname", lx_uname_f     ; uname prints the machine's name when called so
        LXF EXE, "/bin/env", "build/env"
        LXF EXE, "/bin/ping", "build/ping"      ; does a machine answer?
        LXF EXE, "/usr/bin/ping", "build/ping"  ; where bits-ping looks
        LXF EXE, "/bin/bits-ping", "programs/bits-ping"         ; the same for the status bar
        LXF EXE, "/bin/watts", "programs/watts" ; a dash script: where the power goes
        LXF EXE, "/bin/wifi", "programs/wifi"   ; a dash script: which network, and join another
        LXF EXE, "/bin/netwait", "programs/netwait" ; Python: a command waits for the network (gaze)
        LXF EXE, "/usr/bin/env", "build/env"   ; where scripts look for it: #!/usr/bin/env
        LXF EXE, "/bin/clear", "build/clear"
        LXF EXE, "/bin/welcome", "build/welcome" ; the first glass says the version, then bare
        LXF EXE, "/bin/yes", "build/yes"
        LXF EXE, "/bin/twin", "build/twin"      ; a test of the second core (/dev/cores)
        LXDEV FT_PROC + HW_CALLS * 256, "/proc/calls"
        LXF EXE, "/bin/xargs", "build/xargs"
        LXF EXE, "/bin/dd", "build/dd"
        LXF EXE, "/bin/timeout", "build/timeout"
        LXF EXE, "/bin/mktemp", "build/mktemp"
        LXF EXE, "/bin/realpath", "build/realpath"
        LXF EXE, "/bin/readlink", "build/realpath"      ; the same program, by its name
        LXF EXE, "/bin/nohup", "build/nohup"
        LXF EXE, "/bin/nice", "build/nohup"             ; the same program, by its name
        LXF EXE, "/bin/setsid", "build/nohup"           ; and by this one
        LXF EXE, "/bin/stat", "build/stat"
        LXF EXE, "/bin/truncate", "build/truncate"
        LXF EXE, "/bin/shuf", "build/shuf"
        LXF EXE, "/bin/stty", "build/stty"
        LXF EXE, "/bin/tty", "build/tty"
        LXF EXE, "/bin/unlock", "build/unlock"          ; the hardware files, for the passphrase
        LXF EXE, "/bin/cmp", "programs/cmp"
        LXF EXE, "/bin/diff", "programs/diff"
        LXF EXE, "/bin/du", "programs/du"
        LXF EXE, "/bin/nl", "programs/nl"
        LXF EXE, "/bin/rev", "programs/rev"
        LXF EXE, "/bin/tac", "programs/tac"
        LXF EXE, "/bin/xxd", "programs/xxd"
        LXF EXE, "/bin/sha256sum", "programs/sha256sum"
        LXF EXE, "/bin/pgrep", "programs/pgrep"
        LXF EXE, "/bin/pkill", "programs/pkill"
        LXF EXE, "/bin/wpctl", "programs/wpctl"
        LXF EXE, "/bin/sed", "programs/sed"
        LXF EXE, "/bin/paste", "programs/paste"
        LXF EXE, "/bin/fold", "programs/fold"
        LXF EXE, "/bin/comm", "programs/comm"
        LXF EXE, "/bin/awk", "programs/awk"
        LXF EXE, "/bin/tar", "programs/tar"
        LXF EXE, "/bin/base64", "programs/base64"
        LXF EXE, "/bin/md5sum", "programs/md5sum"
        LXF EXE, "/bin/cal", "programs/cal"
        LXF EXE, "/bin/nproc", "programs/nproc"
        LXF EXE, "/bin/expand", "programs/expand"
        LXF EXE, "/bin/id", "programs/id"
        LXF EXE, "/bin/printenv", "programs/printenv"
        LXF EXE, "/bin/factor", "programs/factor"
        LXF EXE, "/bin/strings", "programs/strings"
        LXF EXE, "/bin/chmod", "build/chmod"    ; Simpler cannot set a mode (userland/chmod.asm)
        LXF EXE, "/bin/sha1sum", "programs/sha1sum"
        LXF EXE, "/bin/whoami", "programs/whoami"
        LXF EXE, "/bin/lspci", "programs/lspci"
        LXF EXE, "/bin/split", "programs/split"
        LXF EXE, "/bin/expr", "programs/expr"
        LXF EXE, "/bin/od", "programs/od"
        LXF EXE, "/bin/cksum", "programs/cksum"
%ifdef BARE
        LXF EXE, "/bin/bigmem", "build/bigmem"  ; a test of program memory (test/bigmem.asm)
        LXF EXE, "/bin/share", "build/share"    ; a test of fd passing, memfd, eventfd, unlink
        LXF EXE, "/bin/net", "build/net"        ; a test of TCP (test/net.asm)
        LXF EXE, "/bin/tone", "build/tone"      ; a test of sound: 1 s of 440 Hz
        LXF EXE, "/bin/wall", "build/wall"      ; a test of the wall around programs
        LXF EXE, "/bin/remap", "build/remap"    ; a test of a piece of a file mapped again over the whole
        LXF EXE, "/bin/churn", "build/churn"    ; a test of room a deleted file gives back
        LXF EXE, "/bin/sig", "build/sig"        ; a test of signal handlers
        LXF EXE, "/bin/orphan", "build/orphan"  ; a test of a vfork child whose parent dies
        LXF EXE, "/bin/slots", "build/slots"    ; a test of how many programs run at once
        LXF EXE, "/bin/poll", "build/poll"      ; a test of poll on a /proc file
        LXF EXE, "/bin/excl", "build/excl"      ; a test of open with O_EXCL
        LXF EXE, "/bin/inot", "build/inot"      ; a test of inotify
        LXF EXE, "/bin/holes", "build/holes"    ; a test of mmap after munmap (ho_add)
        LXF EXE, "/bin/utime", "build/utime"    ; a test of setting a file's times
        LXF EXE, "/bin/alarm", "build/alarm"    ; a test of alarm and setitimer
        LXF EXE, "/bin/atcalls", "build/atcalls"        ; a test of the *at calls
        LXF EXE, "/bin/segv", "build/segv"      ; a test of a fault's signal
        LXF EXE, "/bin/edge", "build/edge"      ; a test of epoll's EPOLLET
        LXF EXE, "/bin/naps", "build/naps"      ; a test of short sleeps
        LXF EXE, "/bin/still", "build/still"    ; does the clock stand still?
        LXF EXE, "/bin/first", "build/first"    ; a test of input first
        LXF EXE, "/bin/modes", "build/modes"    ; a test of umask, chmod and open's mode
        LXF EXE, "/bin/creds", "build/creds"    ; a test of user ids and chroot
        LXF EXE, "/bin/chld", "build/chld"      ; a test of SIGCHLD's handler and ppoll's mask
        LXF EXE, "/bin/ptyname", "build/ptyname"        ; a test of openpty and ttyname
        LXF EXE, "/bin/aslr", "build/aslr"      ; a test of random addresses at execve
        LXF EXE, "/bin/secc", "build/secc"      ; a test of seccomp filters
        LXF EXE, "/bin/lo", "build/lo"          ; a test of connections by 127.0.0.1
        LXF EXE, "/bin/many", "build/many"      ; a test of many pipes and connections
        LXF EXE, "/bin/flood", "build/flood"    ; a test of forged SYNs
        LXF EXE, "/bin/probe", "build/probe"    ; a test of a quiet other end
        LXF EXE, "/bin/unix", "build/unix"      ; a test of Unix socket names
        LXF EXE, "/bin/nlink", "build/nlink"    ; a test of netlink
        LXF EXE, "/bin/herd", "build/herd"      ; a pipe round trip among sleepers
        LXF EXE, "/bin/crange", "build/crange"  ; a test of close_range
        LXF EXE, "/bin/mremap", "build/mremap"  ; a test of mremap
        LXF EXE, "/bin/elfs", "build/elfs"      ; a test of program files that lie
        LXF EXE, "/bin/fifo", "build/fifo"      ; a test of named pipes
        LXF EXE, "/bin/clock", "build/clock"      ; a test of the time a program reads
        LXF EXE, "/bin/kvm", "build/kvm"          ; a test of /dev/kvm
        LXF EXE, "/bin/memfds", "build/memfds"    ; a test of 600 memfds at once
%endif
%ifdef DESK
lx_greet_f: LXF EXE, "/bin/brix-greet", "build/brix-greet"
        LXALIAS "/bin/slop-greet", lx_greet_f   ; its name before 0.0.340, for a saved line that has it
        LXF EXE, "/usr/local/bin/greet-session", "build/greet-session"
        LXF EXE, "/usr/local/bin/bolt-greet-auth", "build/greet-auth"
        LXF EXE, "/usr/local/bin/bolt", "programs/bolt"         ; the screen lock
        LXF EXE, "/usr/local/bin/bolt-auth", "build/greet-auth" ; and its gate
        LXF TXT, "/etc/greet-pass", "programs/greet-pass"
        LXF EXE, "/bin/frame", "programs/frame"
        LXF EXE, "/bin/tile", "programs/tile"
        LXF EXE, "/bin/tile-strip", "programs/tile-strip"
        LXF EXE, "/bin/glass", "programs/glass"
        LXF EXE, "/bin/tock", "programs/tock"
        LXF EXE, "/bin/astro", "programs/astro"
        LXF EXE, "/bin/launch", "programs/launch"
        LXF EXE, "/bin/funkeys", "programs/funkeys"     ; the funkey games' launcher
        LXF EXE, "/bin/bigger", "programs/bigger"       ; a funkey game
        LXF EXE, "/bin/bits-moonphase", "programs/bits-moonphase"
        LXF EXE, "/bin/bits-cpu", "programs/bits-cpu"
        LXF EXE, "/bin/bits-mem", "programs/bits-mem"
        LXF EXE, "/bin/bits-battery", "programs/bits-battery"
        LXF EXE, "/bin/bits-disk", "programs/bits-disk"
        LXF EXE, "/bin/bits-net", "programs/bits-net"   ; reads /dev/wifi; curl for the IP
        LXF EXE, "/bin/bits-mailbox-multi", "programs/bits-mailbox-multi"
%ifdef GLUON
        LXF EXE, "/bin/gluon", "build/gluon"    ; mail, calendar and tasks: make gluon
%endif
%endif
        LXF DIR, "/dev"
        LXDEV FT_NULL, "/dev/null"
        LXDEV FT_RAND, "/dev/urandom"
        LXDEV FT_RAND, "/dev/random"
        LXDEV FT_RAND + 256, "/dev/zero"
        LXDEV FT_DSP, "/dev/dsp"
        LXDEV FT_PROC + HW_MEM * 256, "/dev/mem"
        LXDEV FT_PROC + HW_MSR * 256, "/dev/msr"
        LXDEV FT_PROC + HW_PORT * 256, "/dev/port"
        LXDEV FT_PROC + HW_BOOT * 256, "/dev/boot"
        LXDEV FT_PROC + HW_PCI * 256, "/dev/pci"
        LXDEV FT_PROC + HW_BRICK * 256, "/dev/brick"
        LXDEV FT_PROC + HW_WIFI * 256, "/dev/wifi"
        LXDEV FT_PROC + HW_TICK * 256, "/dev/tick"
        LXDEV FT_PROC + HW_NVME * 256, "/dev/nvme"
        LXDEV FT_PROC + HW_STORE * 256, "/dev/store"
        LXDEV FT_PROC + HW_STICK * 256, "/dev/stick"
        LXDEV FT_PROC + HW_VOL * 256, "/dev/volume"
        LXDEV FT_PROC + HW_UNLK * 256, "/dev/unlock"
        LXDEV FT_PROC + HW_LIGHT * 256, "/dev/backlight"
        LXDEV FT_PROC + HW_PROBE * 256, "/dev/probe"
        LXDEV FT_PROC + HW_CORES * 256, "/dev/cores"
        LXDEV FT_PROC + HW_GPU * 256, "/dev/gpu"
        LXDEV FT_PROC + HW_VMX * 256, "/dev/vmx"
        LXDEV FT_KVM, "/dev/kvm"
        LXDEV FT_FUSED, "/dev/fuse"
        LXDEV FT_TTY, "/dev/tty"
        LXDEV FT_PTM, "/dev/ptmx"
        LXDEV FT_DUP, "/dev/stdin"
        LXDEV FT_DUP + 256, "/dev/stdout"
        LXDEV FT_DUP + 512, "/dev/stderr"
        LXF DIR, "/dev/pts"
        LXF DIR, "/dev/shm"             ; pictures a program hands glass by name
        LXF DIR, "/proc"                ; glibc finds the main thread's stack here
lx_pself:
        LXF DIR, "/proc/self"
        LXTXT "/proc/self/maps", {"ffe000000-1000000000 rw-p 00000000 00:00 0 [stack]", 10}
        LXF DIR, "/proc/sys"            ; Bun's compiled code asks where a program may map:
        LXF DIR, "/proc/sys/vm"         ; without the answer Claude Code does not start
        LXTXT "/proc/sys/vm/mmap_min_addr", {"65536", 10}
        LXDEV FT_PROC + 0 * 256, "/proc/meminfo"
        LXDEV FT_PROC + 1 * 256, "/proc/stat"
        LXDEV FT_PROC + 2 * 256, "/proc/loadavg"
        LXDEV FT_PROC + 3 * 256, "/proc/uptime"
        LXDEV FT_PROC + 4 * 256, "/proc/ps"
        LXDEV FT_PROC + 10 * 256, "/proc/bricks"
        LXDEV FT_PROC + 11 * 256, "/proc/log"
        LXDEV FT_PROC + 12 * 256, "/proc/pci"
        LXDEV FT_PROC + 23 * 256, "/proc/power"
        LXDEV FT_PROC + 24 * 256, "/proc/interrupts"
        LXF DIR, "/proc/net"
        LXDEV FT_PROC + 14 * 256, "/proc/net/arp"
        LXF DIR, "/sys"                 ; the one screen, which astro sizes the wallpaper to
        LXF DIR, "/sys/class"
        LXF DIR, "/sys/class/drm"
        LXF DIR, "/sys/class/drm/card0-eDP-1"
        LXTXT "/sys/class/drm/card0-eDP-1/status", {"connected", 10}
        LXDEV FT_PROC + 9 * 256, "/sys/class/drm/card0-eDP-1/modes"
        LXF DIR, "/sys/dev"             ; the graphics chip as a PCI card (lx_pgsys)
        LXF DIR, "/sys/dev/char"
        LXF DIR, "/sys/dev/char/226:128"
        LXF DIR, "/sys/dev/char/226:128/device"
        LXF DIR, "/sys/dev/char/226:128/device/drm"
        LXDEV FT_PROC + 46 * 256, "/sys/dev/char/226:128/device/uevent"
        LXDEV FT_PROC + 47 * 256, "/sys/dev/char/226:128/device/vendor"
        LXDEV FT_PROC + 48 * 256, "/sys/dev/char/226:128/device/device"
        LXDEV FT_PROC + 49 * 256, "/sys/dev/char/226:128/device/revision"
        LXDEV FT_PROC + 50 * 256, "/sys/dev/char/226:128/device/subsystem_vendor"
        LXDEV FT_PROC + 51 * 256, "/sys/dev/char/226:128/device/subsystem_device"
        LXF DIR, "/sys/dev/char/226:0"          ; the same card under its other node:
        LXF DIR, "/sys/dev/char/226:0/device"   ; WebKit looks for the screen there
        LXF DIR, "/sys/dev/char/226:0/device/drm"
        LXDEV FT_PROC + 46 * 256, "/sys/dev/char/226:0/device/uevent"
        LXDEV FT_PROC + 47 * 256, "/sys/dev/char/226:0/device/vendor"
        LXDEV FT_PROC + 48 * 256, "/sys/dev/char/226:0/device/device"
        LXDEV FT_PROC + 49 * 256, "/sys/dev/char/226:0/device/revision"
        LXDEV FT_PROC + 50 * 256, "/sys/dev/char/226:0/device/subsystem_vendor"
        LXDEV FT_PROC + 51 * 256, "/sys/dev/char/226:0/device/subsystem_device"
        LXF DIR, "/sys/class/power_supply"      ; a laptop's battery, as Linux shows it
        LXF DIR, "/sys/class/power_supply/BAT0"
        LXDEV FT_PROC + 16 * 256, "/sys/class/power_supply/BAT0/capacity"
        LXDEV FT_PROC + 17 * 256, "/sys/class/power_supply/BAT0/status"
        LXDEV FT_PROC + 18 * 256, "/sys/class/power_supply/BAT0/charge_now"
        LXDEV FT_PROC + 19 * 256, "/sys/class/power_supply/BAT0/current_now"
        LXDEV FT_PROC + 20 * 256, "/sys/class/power_supply/BAT0/voltage_now"
        LXF DIR, "/sys/class/power_supply/AC"
        LXDEV FT_PROC + 21 * 256, "/sys/class/power_supply/AC/online"
        LXF DIR, "/sys/class/thermal"   ; the CPU's heat, which the bar's cpu segment shows
        LXF DIR, "/sys/class/thermal/thermal_zone0"
        LXTXT "/sys/class/thermal/thermal_zone0/type", {"x86_pkg_temp", 10}
        LXDEV FT_PROC + HW_TEMP * 256, "/sys/class/thermal/thermal_zone0/temp"
%ifdef DESK
        LXDEV FT_PROC + 22 * 256, "/dev/vault"
%endif
        LXTXT "/etc/hostname", {"brix", 10}     ; as uname says; bare's prompt reads it
%ifdef DESK                             ; the one user, as HOME and USER say (ssh needs it)
        LXTXT "/etc/passwd", {"brix:x:0:0:brix:/home/brix:/bin/bare", 10}
%else
        LXTXT "/etc/passwd", {"brix:x:0:0:brix:/:/bin/bare", 10}
%endif
        LXTXT "/etc/group", {"brix:x:0:", 10}
        LXTXT "/etc/hosts", {"127.0.0.1 localhost", 10, "::1 localhost", 10}
        LXTXT "/etc/nsswitch.conf", {"hosts: files dns", 10}
        LXDEV FT_PROC + 13 * 256, "/etc/resolv.conf"
        LXF DIR, "/tmp"
%ifdef TEST
        LXF DIR, "/lib/gpu"     ; a made-up chip's answer to question 2, for the test
        LXTXT "/lib/gpu/q2", {5, 0, 0, 0, 0, 0, 0, 0, 0x34, 0x12, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x10, 0, 0, 0, 0, 0, 0, 48, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
%endif
%ifdef TEST
%ifndef DESK
        LXF DIR, "/dev/dri"             ; test/elfs.asm asks the screen for pictures of
        LXDEV FT_DRM, "/dev/dri/card0"  ; sizes that make no sense
        LXDEV FT_DRM, "/dev/dri/renderD128"
        LXF DIR, "/dev/input"           ; and test/run.sh reads a laptop's special keys
        LXDEV FT_KBD, "/dev/input/event0"
%endif
%endif
%ifdef DESK
        LXF DIR, "/dev/dri"
        LXDEV FT_DRM, "/dev/dri/card0"
        LXDEV FT_DRM, "/dev/dri/renderD128"
        LXF DIR, "/dev/input"
        LXDEV FT_KBD, "/dev/input/event0"
        LXF DIR, "/home"
        LXF DIR, "/home/brix"
        LXF TXT, "/home/brix/.framerc", "programs/framerc"
        LXF TXT, "/home/brix/.tilerc", "programs/tilerc"
        LXF TXT, "/home/brix/.striprc", "programs/striprc"
        LXF TXT, "/home/brix/.glassrc", "programs/glassrc"
        LXF TXT, "/home/brix/.launch", "programs/launchlist"
        LXF TXT, "/home/brix/.launchrc", "programs/launchrc"
        LXF DIR, "/home/brix/.astro"
        LXF TXT, "/home/brix/.astro/config.yml", "programs/astro.yml"
%ifdef GLUON
        LXF DIR, "/home/brix/.gluon"
        LXF TXT, "/home/brix/.gluon/bridge"     ; empty: gluon's Home dressed as LCARS
%endif
        LXF DIR, "/home/brix/.tasks"
        LXF TXT, "/home/brix/.tasks/todo.hl", "programs/todo.hl"
        LXF DIR, "/tmp/.X11-unix"
        LXF DIR, "/usr"
        LXF DIR, "/usr/local"
        LXF DIR, "/usr/local/bin"
        LXALIAS "/usr/local/bin/bare", lx_bare  ; glass's shell when it cannot run its command
        LXF DIR, "/usr/share"
        LXF DIR, "/usr/share/fonts"
        LXF DIR, "/usr/share/fonts/truetype"
        LXF DIR, "/usr/share/fonts/truetype/dejavu"
        LXF TXT, "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf", "programs/DejaVuSansMono.ttf"
        LXF TXT, "/usr/share/fonts/truetype/dejavu/LICENSE", "programs/DejaVu-LICENSE"
        LXF DIR, "/usr/share/chasm"     ; frame's one pointer shape, the hand that GTK and
        LXF DIR, "/usr/share/chasm/xcursors"    ; WebKit show over a link (XCURSOR_PATH)
        LXF DIR, "/usr/share/chasm/xcursors/default"
        LXF DIR, "/usr/share/chasm/xcursors/default/cursors"
        LXF TXT, "/usr/share/chasm/xcursors/default/cursors/hand", "programs/xcursor-hand"
%endif
        LXF TXT, "/README.md", "README.md"
lx_fend: dq lx_ram - lx_fend    ; then the files from the boot disk, then the files made
        dq 0, 0, 0              ; with no name of its own
        align 4096, db 0
lx_data_end:
%endif

section .bss
        alignb 64
lx_procs:       resb LX_PROCS * P_SIZE
lx_fpu0:        resb FX_SIZE    ; the SSE registers a new program starts with
lx_xsave:       resb 1          ; 1: the CPU has XSAVE, and AVX is on if it has AVX
        alignb 8
lx_ofiles:      resb LX_FILES * F_SIZE
lx_ptn:         resb 16         ; readlink: /dev/pts/N
lx_floor:       resq 1          ; lx_find: .. goes no lower in lx_pbuf than this
lx_omode:       resd 1          ; open's mode, for a file it makes
lx_fseen:       resw LX_FILES   ; each file's ready bits epoll's EPOLLET has said
lx_epuse:       resb EP_SETS    ; 1 for each epoll set in use
        alignb 8
lx_epool:       resb EP_SETS * EP_N * 16        ; the sets' entries
lx_dhs:         resd 1          ; the sector of the files' place with this brick's first
                                ; sector: 0, or 1 in a ciphered place
lx_vwait:       resb 1          ; ciphered files wait for the greeter's passphrase
lx_vbusy:       resb 1          ; a write to /dev/vault waits for its answer,
lx_vres:        resd 1          ; which is this: 0 none yet, 1 yes, else an error
lx_vpw:         resb 64         ; the passphrase meanwhile: a count, then the bytes
lx_bflag:       resb 1          ; the battery: BATTERY's n (lx_battery)
lx_dcr:         resb 1          ; the files' place is ciphered: the crypt brick is asked
lx_dlock:       resb 1          ; it asks for the passphrase: keys go to no program
                alignb 8
lx_ram_used:    resq 1
lx_dname:       resb 16         ; a pid as a name, for getdents of /proc
lx_nent:        resb RAM_HDR    ; a new entry, before it has a place
                alignb 4096
lx_rampd:       resq LX_PCS     ; the page directories of lx_ram,
lx_rampdpt:     resq 512        ; and the table that names them
lx_chans:       resb LX_CHANS * 16
lx_ptys:        resb LX_PTYS * PT_SIZE
lx_lsn:         resb LX_LSN * LS_SIZE
lx_dumb:        resb (LX_DUMBS + 1) * DB_SIZE
                alignb 8
lx_gobj:        resb LX_GOBJ * 16       ; made for the chip, side by side (lx_greap):
lx_gvms:        resb LX_GVMS * 16       ; objects, address spaces,
lx_gqs:         resb GP_CTXS * 16       ; queues, each with a context in the gpu brick,
lx_gsyn:        resb LX_GSYN * 16       ; and sync objects
lx_grun:        resd 1          ; the last run's number
lx_gqeng:       resb GP_CTXS            ; each queue's engine: 0 render, 1 copy
                alignb 4
lx_shuc:        resb 1          ; lx_shmo maps a chip object: 1 not cached, 2 cached, 3 gathering writes
lx_gqb:         resb 12         ; DEVICE_QUERY's path
lx_gleak:       resb 1          ; the engine stood still once: nothing more is freed
                alignb 8
lx_fbdead:      resq 1          ; a freed picture still on the screen: its memory
lx_side:        resb 1          ; lx_spawn starts /etc/rc, not the first program
                alignb 8
lx_bootat:      resq 1          ; when the desk's first program started (lx_now)
lx_again:       resb 1          ; it ended: lx_run starts it again
lx_over:        resb 1          ; lx_map found the program had its whole share (1) or none was left (2)
        alignb 8
lx_ending:      resq 1          ; the program lx_end closes the files of
lx_kevs:        resb 128 * 24   ; input events from the keyboard
lx_free:        resq 32768 / 64 ; a bit per free 2 MiB of memory
lx_rings:       resq LX_CHANS / 32  ; where the channels' bytes are, 2 MiB each
lx_now:         resq 1          ; ms since boot
lx_gfin:        resd 1          ; the run's number of the last batch the chip ended
                alignb 8
lx_tbase:       resq 1          ; added to each TICK's time: lx_now when the timer broke
lx_total:       resq 1          ; how many 2 MiB pieces there were at start
lx_epoch:       resq 1          ; seconds since 1970 at boot
lx_cur:         resq 1          ; the program running now, 0 for none
lx_host_rsp:    resq 1
lx_rnext:       resq 1          ; lx_run: where a stopped round goes on, from lx_procs
lx_fsnow:       resq 1          ; the FS base loaded now
lx_seed:        resq 1          ; getrandom's state
lx_args_end:    resq 1
lx_hz:          resd 1          ; pictures a second the screen is said to show; 0: 60
lx_scp:         resq 1          ; where lx_args goes on after the words lx_script put there,
lx_scn:         resd 1          ; and how many those are
lx_ib:          resq 1          ; where lx_load put a program's loader
lx_aslr:        resq 1          ; and the random bits it placed the program by
lx_nx:          resq 1          ; bit 63 if the CPU can mark memory as holding no code
lx_pdfree:      resq 1          ; free page-directory pages, a list through their first word
lx_kvpd:        resq 1          ; the P_PD of the program whose VM it is (/dev/kvm), 0 for none
lx_kvslots:     resb KVM_SLOTS * KS_LEN ; the VM's memory slots
lx_kvrefs:      resd 1          ; the VM's open files: the VM and its vCPU
lx_kvgen:       resd 1          ; counts each time pages left the guest's tables
lx_kvsplit:     resb 1          ; 1: the VM's local APIC is kept here (the split chip)
lx_kvnroute:    resd 1          ; entries at lx_kvroutes
                alignb 8
lx_kvioev:      resb KVM_IOEVS * 32     ; KVM_IOEVENTFD: dq where, dq the value, dd how wide,
                                        ; dd flags, dq the eventfd's file (0: free)
lx_kvirqfds:    resb KVM_IRQFDS * 16    ; KVM_IRQFD: dq the eventfd's file, dd its line
lx_kvnioev:     resd 1          ; how many of each are in use
lx_kvnirqfd:    resd 1
lx_kvevend:
lx_kvapacc:     resq 1          ; the page that stands for the APIC's place in a guest
lx_kvroutes:    resb KVM_ROUTES * 12    ; line, address, data of each message line
lx_kvtmp:       resb 16 * 40    ; a CPUID list in the making
lx_kvdead:      resb 1          ; 1: all closed while the guest ran: free it when it stops
                alignb 64
lx_kvcpu:       resb KV_SIZE    ; the vCPU in use (types.inc, KV_), which the vmx brick runs
                                ; From here to lx_kvxend: what else is one vCPU's own.
lx_kvpend:      resd 8          ; interrupts that wait to go into the guest's local APIC,
lx_kvpendl:     resd 8          ; and which of them are "level" (right after lx_kvpend)
lx_kvtdl:       resq 1          ; when the APIC timer is due (ns since boot), 0 for never
lx_kvtper:      resq 1          ; its period in ns
lx_kvmo:        resq 1          ; the MO_ entry of its kvm_run
lx_kvtsh:       resd 1          ; the APIC timer's divider, as a shift
lx_kvmpend:     resb 1          ; the program owes the guest an answer: 1 memory it read, 2 a string port
lx_kvi:         resb 16         ; the guest's instruction lx_kvdec reads
lx_kvd_op:      resd 1          ; what lx_kvdec found (see there)
lx_kvd_size:    resd 1
lx_kvd_dsize:   resd 1
lx_kvd_ext:     resd 1
lx_kvd_reg:     resd 1
lx_kvd_len:     resd 1
lx_kvd_imm:     resq 1
lx_kvs_n:       resd 1          ; an INS the program reads for: items, bytes, address width,
lx_kvs_bytes:   resd 1          ; the CPU's word on it, and where in the guest they go
lx_kvs_asz:     resd 1
lx_kvs_qual:    resd 1
lx_kvs_gla:     resq 1
lx_kvhalt:      resb 1          ; 1: a signal waits for the vCPU's thread: stop the guest
lx_kvyld:       resb 1          ; the vCPU's thread gave way once before this run
lx_kvpnmi:      resb 1          ; 1: an NMI waits for it
lx_kvxinit:     resb 1          ; 1: another CPU sent it an INIT (lx_kvstart),
lx_kvxsipi:     resb 1          ; 1: and a start address (right after lx_kvxinit),
lx_kvxvec:      resb 1          ; which is this, in pages
                resb KVX - ($ - lx_kvcpu)
lx_kvxend:
lx_kvstore:     resb KVM_CPUS * KVX     ; the vCPUs that are not in use just now
lx_kveptp:      resq 1          ; the guest's page tables (EPT), | 0x1E: one for all its CPUs
lx_kvcurn:      resd 1          ; which vCPU's block is in lx_kvcpu
lx_kvhave:      resd 1          ; a bit for each vCPU there is
lx_kvwantm:     resd 1          ; a bit for each vCPU whose thread waits to bring it in
                resd 1
lx_kvvmend:
lx_passseq:     resd 1          ; the order fds were passed in
                alignb 8
lx_pass:        resb LX_PASS * PS_SIZE
lx_mems:        resb LX_MEMS * MO_LEN
                alignb 8
lx_dfail:       resb 1          ; 1: the disk in use failed, and sync says EIO
lx_dnext:       resq 1          ; when to save the files that changed, 0 for no disk
lx_saves:       resd 1          ; how many saves have ended
lx_swant:       resd 1          ; the last save a sync waits for
lx_dused:       resq 1          ; the bytes of lx_ram in use, as the disk has it
lx_dbase:       resq 1          ; the files' first sector on the disk
lx_dsize:       resq 1          ; the disk's sectors
lx_dwhen:       resq 1          ; where to go on when the disk says DONE, 0 for nowhere
lx_downer:      resq DK_DRIVES  ; the brick each disk is on, from its DRIVE
lx_drives:      resq DK_DRIVES  ; each disk's sectors, as its DRIVE said, until tried
lx_dparts:      resq 8          ; the table of partitions being looked through
lx_dpart:       resd 1          ; the next one in it
lx_ddrive:      resd 1          ; the disk in use, 0 for none
lx_drmn:        resb 1          ; the failed DRM calls named in the log so far
alignb 4
lx_drmlc:       resd 1          ; the last one named: its call
lx_drmle:       resd 1          ; and its result
lx_dlost:       resd 1          ; the disk in use when its brick broke and was started again
lx_dlist:       resb 1          ; 1 at start, until all the disks have said so
lx_fbusy:       resb 1          ; 1 while a save runs
lx_bout:        resb 1          ; a program's disk call has a request out: lx_bdone ends it
lx_fbgone:      resb 1          ; its holder ended while the disk worked: lx_bdone lets go
lx_fbown:       resq 1          ; the program whose disk call set lx_fbusy, if one did
lx_fp:          resd 1          ; the next piece it looks at
lx_dplace:      resq 1          ; the sectors of the files' place
lx_droff:       resq 1          ; where the region in use starts in it: 0 or DK_REG
lx_dtoff:       resq 1          ; and the region this save writes to
lx_dnow:        resd 1          ; the page entry bits that make this save write a piece
lx_dpp:         resb 1          ; 1: the place has two regions
lx_dwrote:      resb 1          ; 1: this save wrote a piece, so the first sector goes too
%ifdef TEST
lx_dhold:       resb 1          ; Ctrl-G: 1 holds the saves, 2 cuts the next one short
%endif
                alignb 512      ; so a USB transfer of it stays inside 64 KiB
lx_dsec:        resb 512        ; the first sector of the files' place
lx_wifib:       resb 4096       ; /etc/wifi's bytes, as lx_nets hands them to the wifi brick
lx_alfrom:      resb 104        ; /etc/alias: another name for a folder,
lx_alto:        resb 104        ; and the folder
lx_aln:         resd 1          ; the other name's length, 0 when there is none,
lx_alm:         resd 1          ; and the folder's
lx_secn:        resd 1          ; seccomp filters in use: 0 means no call is checked
                alignb 8
lx_secf:        resb LX_SECF * SECF_SIZE        ; seccomp filters (lx_secset)
                alignb 4
lx_chtcb:       resb LX_CHANS   ; a channel's socket in lx_socks + 1, or 0
                alignb 64
lx_socks:       resb LK_SOCKS * SK_SIZE         ; the sockets: SK_ in types.inc
lx_dgs:         resb LX_DGS * DG_SIZE           ; datagrams out, for the tcpip brick to read
lx_dgn:         resd 1          ; how many of those it has yet to read,
lx_dgw:         resd 1          ; and how many there were, ever
lx_skgen:       resd 1          ; the last SK_GEN given
                alignb 8
lx_tcp:         resq 1          ; the tcpip brick's TI_ block, 0 without that brick
lx_ti:          resb TI_NBS     ; and its first words, copied when they change: our address
lx_spon:        resb 1          ; 1: a TCP socket listened, so rings are kept ready (sk_spares)
lx_sklost:      resb 1          ; 1: a LINK found the queue full, so the next TICK asks again
lx_nextpid:     resd 1
lx_pppid:       resq 1          ; the N of the last /proc/N/... found
lx_ptxt:        resb 8192       ; a /proc file as it is read (/proc/ps: 128 lines)
                alignb 8
lx_load3:       resq 3          ; the load averages, in 2048ths
lx_lnext:       resq 1          ; when to work them out next (ms since boot)
lx_anext:       resq 1          ; when the first alarm is due (ms since boot), 0 for none
lx_kb_head:     resd 1
lx_kb_tail:     resd 1
lx_kev_head:    resd 1
lx_kev_tail:    resd 1
lx_fbshown:     resd 1
lx_curbo:       resd 1          ; the pointer's picture, 0 for none
lx_curx:        resd 1          ; where its corner is on the screen
lx_cury:        resd 1
lx_mbtn:        resb 1          ; the mouse buttons held
lx_mx:          resd 1
lx_rpend:       resb 1          ; a RESUME is on its way
lx_inev:        resb 1          ; an input event came since the last round
lx_cut:         resb 1          ; a program ran through a tick in this round
lx_utl:         resq 1          ; lx_preempt: the time (ms) of the last tick of CPU time counted
lx_cores:       resb 1          ; /dev/cores: 1 = a second core may run programs
lx_epp:         resd 1          ; the energy setting + 1, 0 while it is as each core started
lx_eppman:      resb 1          ; 1: "eN" to /dev/cores set it, and lx_dimchk leaves it
wk_try:         resb 1          ; lx_wkmore: how often the core asked for now did not come
wk_ex:          resb 1          ; bit 0: no more cores of this core's sort come, bit 1: of the other
wk_stay:        resb 1          ; lx_wkone: 1 = it left every thread where it is
wk_askk:        resb 1          ; the sort asked for now (0 this core's, 1 the other)
wk_kind0:       resb 1          ; this core's sort (lx_kind)
wk_done:        resb 1          ; 1: no more cores are asked for
lx_kthr: resb 1                 ; lx_kill: 1 = the signal is for one thread
wk_ext:         resq 1          ; when wk_ex last changed, in lx_now's ms
wk_askt:        resq 1          ; and when, in lx_now's ms
lx_wksafe:      resb LX_NSYS    ; 1: this call leaves a thread on the second core be
                alignb 8
wk_runs:        resq 1          ; how many times a thread went to another core
wk_delta:       resq 1          ; add to an address of ours for the same place in PHYS
wk_n:           resd 1          ; the cores asked for so far: their places in wk_area
wk_naway:       resd 1          ; the threads that run on them now
wk_runo:        resd 1          ; threads given to a core of the other sort
wk_asking:      resd 1          ; the one asked for and not here yet, plus 1; 0 none
wk_xcr0:        resd 1          ; the SSE and AVX state they save, as this core
wk_idtr:        resb 10
                alignb 4096
wk_low:         resb 4096
wk_idt:         resb 4096
wk_area:        resb WK_SZ * WK_MAX
lx_last:        resb 1          ; the last byte written to the console
lx_e0:          resb 1          ; the last scan code was 0xE0
lx_crlf:        resb 2
lx_down:        resb 16         ; not used any more (lx_held); kept so what follows stays put
lx_kb:          resb LX_KB      ; typed keys for the console
lx_ldc:         resb 1          ; the typed byte line mode works on
lx_sdon:        resb 1          ; there is a sound card: its ROOM came
lx_sdwait:      resb 1          ; a program waits for room in its ring
                alignb 4
lx_mrf:         resd 1          ; mremap's flags, kept across its calls
lx_lmprot:      resd 1          ; the protection an mmap of a file asked for
lx_lm:          resq 5          ; the note of the last file map (lx_lmhit); 0: none
lx_sdfree:      resd 1          ; buffers a writer may fill: not lent to the card
lx_sdw:         resd 1          ; the buffer being filled
lx_sdn:         resd 1          ; bytes in it
                alignb 4096
lx_sdbuf:       resb SD_BUFS * SD_BUF
                alignb 8
lx_cline:       resb LN_SIZE    ; the console's line being typed
lx_plines:      resb LX_PTYS * LN_SIZE  ; each terminal's
lx_termios:     resb 36
lx_pbuf:        resb 256        ; a whole path, made by lx_find
lx_inq:         resb IN_QS * IN_QSZ     ; inotify: each queue's events, as programs read them
lx_inqn:        resd IN_QS      ; the bytes in each
lx_inquse:      resb IN_QS      ; 1 while an inotify has it
lx_inqov:       resb IN_QS      ; 1 once it overflowed, until it was read empty
lx_inw:         resb IW_N * IW_SIZE     ; the watches
lx_inwn:        resd 1          ; how many are in use: 0 and the hooks do nothing
lx_inwd:        resd 1          ; the newest watch's number
lx_incook:      resd 1          ; the newest rename's number
lx_slash:       resb 1          ; lx_find's path ended in /
lx_notdir:      resb 1          ; and named a file, which it then did not find
lx_toolong:     resb 1          ; lx_find's path was over 255 bytes
lx_hwrand:      resb 1          ; 1: the CPU has RDRAND
lx_nbuf:        resb 112        ; a socket name
lx_line:        resb 128        ; a message being put together
lx_kvdb:        resd 4          ; on loan (lx_pkvm): KVM_RUN calls, window stops, signal
                                ; returns, interrupts the program handed over
lx_ftxt:        resb 96         ; a crash line's text
lx_fcr2:        resq 1          ; what a page fault touched
lx_msrfix:      resq 1          ; where to go on if the next rdmsr faults, 0 for nowhere
lx_bp1:         resq 1          ; /dev/boot's first sector on the disk
lx_bp1n:        resq 1          ; and its sectors, 0 until the partition table is read
lx_bst:         resd 1          ; what the disk said to /dev/boot: 0 if it went well
lx_braw:        resb 1          ; /dev/boot waits for a DONE, past the crypt brick
lx_swtxt:       resb 64         ; what a read of /dev/brick gives
lx_stsize:      resq 1          ; the store's sectors, 0 while there is none
lx_sksize:      resd 1          ; a USB stick's sectors, 0 while none was seen
lx_stwait:      resb 1          ; /dev/store or /dev/stick waits for the disk's DONE
                alignb 4
lx_stoff:       resd 1          ; /dev/store: where a step starts in its first sector
lx_stspan:      resd 1          ; and the bytes of the whole sectors it lies in
lx_bgot:        resb 1          ; and it came
        alignb 4096
lx_hwpdpt:      resq 512        ; /dev/mem's window (lx_hwmap): one entry used
lx_bbk:         resb LX_BOOTB   ; /dev/boot's sectors, lent to the disk
lx_holes:       resb LX_PROCS * HO_SZ   ; each program's holes (ho_add)
lx_pds:         resb LX_PROCS * 4096    ; each program's table of page directories
lx_args:        resb LX_ARGS    ; dd words, dd settings, then the strings
                resb 8192       ; a stack for execve and endings, off the program's own
lx_kstack_top:
        alignb 16
lx_tstacks:     resb LX_PROCS * KST     ; a kernel stack for each slot
lx_ursp:        resq 1          ; a program's stack pointer, between syscall and its push
lx_ctab:        resq LX_NSYS    ; each system call's handler, or 0
lx_atb:         resb 256        ; an *at call's path, put after its folder's
                alignb 8
lx_fuses:       resb LX_FUSES * FC_SIZE ; the FUSE connections
lx_fent:        resb 24 + 256   ; lx_find's entry for a FUSE program's file (lx_findf)
lx_fattr:       resb 88         ; all the program said of it,
lx_fnode:       resq 1          ; its node,
lx_fconn:       resq 1          ; its connection
lx_fgen:        resd 1          ; and that one's FC_GEN
lx_fnml:        resd 1          ; fuse_par: the last name's length,
lx_fnm:         resb 256        ; and that name
lx_fusen:       resd 1          ; mounted connections: 0 keeps all of this cold
lx_fpaths:      resb LX_FPATHS * 256    ; the paths of open FUSE folders
lx_fuseok:      resb 1          ; lx_findf: this lx_find may hand back lx_fent
lx_atb2:        resb 256        ; and renameat's second one
lx_cmask:       resb LX_NSYS    ; and which of its arguments are addresses
lx_wnet:        resb 33         ; the wifi network's name, as /dev/wifi gives it,
lx_wnetn:       resb 1          ; and its length: 0 when the card is on none
lx_woff:        resb 1          ; 1: "off" was written to /dev/wifi: the card sleeps
lx_bigr:        resq LX_CHANS - LX_BIGC ; where the big channels' rings are, 0 until first used
                alignb 4
                alignb 8
lx_shold:       resb 1          ; 1 while a save writes again what changed under it: no program runs
lx_dslow:       resb 1          ; test: 1 the next save waits after a piece, 2 it waits, 3 it ends
                alignb 8
lx_tzline:      resb 64         ; the log line that says the login screen's clock
                alignb 8
lx_tlast:       resq 1          ; the last TICK's time, where lx_now is the time now
lx_batn:        resq 1          ; its numbers, BATTERY's a, four words
lx_batat:       resq 1          ; and when they came (ms since boot)
lx_bwho:        resd 1          ; the brick that sent them; 0, the serial brick, for none
lx_ptfg:        resd LX_PTYS    ; the group in front on each made terminal (TIOCSPGRP)
lx_held:        resb 32         ; keys held down, a bit each
lx_vol:         resb 1          ; the volume in percent + 1; 0: not set, so 30
lx_voff:        resb 1          ; 1: muted
lx_hwlock:      resb 1          ; 1: a ciphered files' place was found, so the hardware
                alignb 4        ; files need its passphrase (P_HW)
lx_lnow:        resd 1          ; the backlight's level, and full: 0 with no brick for it
lx_lfull:       resd 1
lx_dimms:       resd 1          ; ms with nobody at the laptop until the screen dims,
lx_darkms:      resd 1          ; and until it goes dark (kept together: "dN M")
lx_lsave:       resd 1          ; the level from before it dimmed
lx_inlast:      resq 1          ; the last key, pointer move, finger or sound (ms)
lx_dimst:       resb 1          ; 0 lit, 1 dimmed, 2 dark
lx_dimset:      resb 1          ; 1: the two times are set
                alignb 4
lx_wsig:        resb 1          ; the wifi network's signal (-dBm), 0 when not known
lx_wany:        resb 1          ; poll looked at a file that is not a channel
                alignb 8
lx_wmask:       resq 1          ; the next lx_nap's P_WMASK, then 0
lx_wacc:        resq 1          ; the channels poll looked at, a bit each
lx_fulled:      resb 1          ; the tables lx_full has said are full, a bit each
lx_pend:        resq 1          ; past the last slot ever used: where loops over them stop
lx_tid:         resb 5          ; each touchpad slot's contact number + 1, 0 = free
lx_tcur:        resb 1          ; the slot the last ABS_MT_SLOT named
lx_tcnt:        resb 1          ; fingers down
lx_tbtn:        resb 1          ; the button under the pad
lx_ttrk:        resd 5          ; each slot's tracking number
lx_tx:          resd 5
lx_ty:          resd 5
lx_tnext:       resd 1          ; the next tracking number
lx_tax:         resd 1          ; ABS_X and ABS_Y as last sent
lx_tay:         resd 1
                alignb 8
lx_fnamed:      resq 1          ; how often an entry got a name,
lx_fmoved:      resq 1          ; and how often one went away or a load came (lx_find)
lx_fmemo:       resb FM_N * FM_SIZE     ; lx_find's last answers
                alignb 8
lx_dreg:        resq 1          ; the screen chip's registers (lx_dregs): 0 not looked, 1 none
lx_flt:         resq 1          ; a flip on its way: when it counts as done at the latest (ms)
lx_flud:        resq 1          ; the word its program gave with it
lx_flc:         resd 1          ; the panel's picture counter when it was asked for
lx_flq:         resd 1          ; the program that waits for it, 0 for none
lx_flw:         resd 1          ; the program that last looked for such a word
lx_f2was:       resd 1          ; unused since 38; the old build's flag stood here
lx_f2now:       resd 1          ; the slot on the panel, or on its way there; -1 none
lx_f2ga0:       resd 1          ; the firmware's own picture in the chip's table
                resd 1          ; unused since 38
lx_f2nx:        resd 1          ; the slot to name anew next
lx_f2ph:        resq LX_FFN     ; the picture in each slot (physical), 0 none
lx_f2u:         resb LX_FFN * LX_FULEN  ; each slot's kept piece: dd used, x, y, w, h, dots at 32
lx_f2ok:        resd 1          ; pictures shown without a copy: 0 not looked, 1 yes, 2 no
                alignb 8
lx_fifos:       resb FI_N * FI_SIZE     ; the named pipes
lx_fifon:       resd 1          ; how many there are
lx_chfifo:      resb LX_BIGC    ; the slot (+ 1) of the named pipe each channel is in use for
                alignb 8
lx_flast:       resq 1          ; the last time lx_fine gave
lx_rback:       resb 1          ; how often this RESUME stood back for what waited in the queue
section .text
