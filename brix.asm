; Brix OS: the base the bricks sit on.
; It boots from UEFI, sets up interrupts, and hands every message to every brick.
; Build: nasm -f bin brix.asm -o brix.efi

bits 64
default rel

VBASE   equ 0xFFFFFFFF80000000  ; where we run: our own page tables map us here
PHYS    equ 0xFFFF800000000000  ; all memory is also here: physical address a is at PHYS + a
IMG_MAX equ 64                  ; the image may be up to this many times 2 MiB
CODE_SEL equ 0x08               ; our code segment; data is the next one, 0x10
USER_SEL equ 0x23               ; programs' data is 0x28, their code 0x30, both ring 3
Q_LEN   equ 4096                ; messages the queue can hold (a power of two)
WD_TICKS equ 1000               ; a brick that runs this many 10 ms ticks at once has hung
%define RESTART 1               ; in bricks.inc: start the brick again when it breaks (3 times)
%define RING3 2                 ; in bricks.inc: the brick runs in ring 3, behind real walls
R3_STACK equ 8192               ; a ring 3 brick's stack, at the start of its memory
R3_DOORS equ 0xF802FF           ; the doors it may go through: print to tick_want, tick_gone,
                                ; and pci_own to bootfile
WIN_PAGES equ 16                ; a ring 3 brick's window on its card's registers: the pages
WIN     equ VBASE + IMG_MAX * 0x200000 - WIN_PAGES * 4096      ; and where, past the image
KLOG     equ 8192               ; bytes of the log of what the base and the bricks print
MM_MAX  equ 65536               ; room for UEFI's memory map

%include "types.inc"
%ifndef SWAP_ROOM
SWAP_ROOM  equ 0x200000         ; room for bricks swapped in while Brix OS runs (tools/swap)
%endif
SWAP_SLOTS equ 16               ; and how many may lie there at once
SWAP_SLACK equ 16384            ; memory each brick has past its own, so one swapped in may grow
SW_HEAD    equ 80               ; the header a swapped-in brick starts with (brick_swap)
SW_BASE    equ 0x100            ; in swap_due: a new base waits to take over,
SW_STAYS   equ 0x101            ; its trial went well,
SW_BACK    equ 0x102            ; or it broke, and the old one is back
TR_MS      equ 1000             ; how long that trial lasts,
TR_STUCK   equ 300              ; and how long the new base may leave messages lying
%ifndef BASE_AT
BUILD_STAMP equ __?UTC_DATE_NUM?__ * 1000000 + __?UTC_TIME_NUM?__ ; this build, for tools/swap
%endif
%ifdef SWAPMAP
[map symbols SWAPMAP]           ; for test/run.sh's image, and for a new base
%elifdef DESK
[map symbols build/desk.map]    ; the addresses tools/swap builds a brick against
%endif

%assign NBRICKS 0               ; count the bricks
%macro BRICK 1-2 0
  %assign %1_id NBRICKS         ; its number, for a brick that must know another's
%1_no equ NBRICKS               ; the same, in the map for tools/swap
  %assign NBRICKS NBRICKS + 1
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

%ifdef BASE_AT                  ; tools/swap base: the base alone, for a place in the swap room.
%include BASE_INC               ; All that stays where it is comes from the running build's map
        org BASE_AT
section .bss nobits start=OLD_STATE
section .text
swap_head:
        db "SLOPBRIK"
        dq BUILD_STAMP
        dd SW_BASE - 1, 1
        dq swap_head, base_go, base_state_end, base_state, stubs, new_doors, new_end
        times SW_HEAD - ($ - swap_head) db 0

; base_go: the new base's first steps, interrupts off: each door that can be tried with no
; harm. If one breaks, the old base is back before any message or brick met the new one.
base_go:
        cld
        lea rsi, [bg_text]
        mov edx, bg_text_end - bg_text
        call b_print
        call b_tick_gone
        xor ebx, ebx
        xor ecx, ecx
        call b_pci
        lea rax, [image]
        call b_phys
        mov edi, BUS_SHOWN      ; a message no brick hears: the loop must take it
        xor esi, esi
        call b_send
        jmp bus_loop
bg_text:        db "base: a new base takes over", 10
bg_text_end:
%else
        org VBASE
image:
; ---- The header UEFI reads: an MZ stub that points at a PE32+ header ----
        db "MZ"
        times 0x3c - ($ - image) db 0
        dd pe - image
pe:     db "PE", 0, 0
        dw 0x8664               ; x86-64
        dw 1                    ; one section
        dd 0, 0, 0
        dw opt_end - opt
        dw 0x0022               ; runs, any address size
opt:    dw 0x020b               ; PE32+
        db 0, 0
        dd code_end - code      ; size of the code
        dd 0, 0
        dd start - image        ; where UEFI jumps in
        dd code - image
        dq 0                    ; load us anywhere; nothing to fix up
        dd 0x1000, 0x1000       ; section and file alignment
        dw 0, 0, 0, 0, 0, 0
        dd 0
        dd image_end - image    ; size in memory
        dd code - image         ; size of the headers
        dd 0
        dw 10                   ; an EFI application
        dw 0
        dq 0x10000, 0x10000, 0, 0
        dd 0
        dd 16
        times 16 dq 0           ; no tables: no relocations, no imports
opt_end:
        db ".text", 0, 0, 0
        dd image_end - code     ; size in memory, the zeroed part included
        dd code - image
        dd code_end - code      ; size in the file
        dd code - image
        dd 0, 0
        dw 0, 0
        dd 0xE0000060           ; code and data; read, write, run
        align 0x1000, db 0
code:

; ---- Boot: take the screen and the memory map from UEFI, then leave it ----
; Until our page tables are on, we run where UEFI put us: only rip-relative addresses here.
start:                          ; rcx = our handle, rdx = UEFI's system table
        push rbx                ; UEFI wants rbx back if we return
        sub rsp, 48             ; room for UEFI's calls, keeps the stack 16-aligned
        mov [efi_handle], rcx
        mov [efi_table], rdx
        mov eax, 0x80000001
        cpuid
        mov rax, 0x8000000000000003     ; EFI_UNSUPPORTED
        bt edx, 26              ; 1 GiB pages, which our page tables use
        jnc .fail
        mov rdx, [efi_table]
        mov rcx, [rdx + 104]    ; UEFI's list of tables: find ACPI's, for the bricks
        mov rsi, [rdx + 112]
        mov rax, 0x11d3e4f18868e871     ; the ACPI 2.0 GUID
        mov r8, 0x81883cc7800022bc
.rsdp:  sub rcx, 1
        jb .nordsp
        add rsi, 24
        cmp [rsi - 24], rax
        jne .rsdp
        cmp [rsi - 16], r8
        jne .rsdp
        mov rax, [rsi - 8]
        mov [acpi_rsdp], rax
.nordsp:
        mov rbx, [rdx + 96]     ; boot services
        call next_in            ; the image that started us may have read the files
        jnc .have
        call files_load
        call next_try           ; a newer image in the files' place goes first
.have:
        lea rcx, [gop_guid]
        xor edx, edx
        lea r8, [gop]
        call [rbx + 320]        ; LocateProtocol: the screen
        test rax, rax
        jnz .map
        mov rax, [gop]
        mov rax, [rax + 24]     ; its mode
        mov rdx, [rax + 8]      ; the mode's details
        mov ecx, [rdx + 12]
        cmp ecx, 2              ; 0 and 1 are 32-bit pixels we can write
        jae .map
        mov [fb_fmt], ecx
        mov ecx, [rdx + 4]
        mov [fb_w], ecx
        mov ecx, [rdx + 8]
        mov [fb_h], ecx
        mov ecx, [rdx + 32]
        mov [fb_pitch], ecx
        mov rcx, [rax + 24]
        mov [fb_base], rcx
.map:   mov qword [mm_size], MM_MAX
        lea rcx, [mm_size]
        lea rdx, [mm_buf]
        lea r8, [mm_key]
        lea r9, [mm_dsize]
        lea rax, [mm_ver]
        mov [rsp + 32], rax
        call [rbx + 56]         ; GetMemoryMap
        test rax, rax
        jnz .fail
        mov rcx, [efi_handle]
        mov rdx, [mm_key]
        call [rbx + 232]        ; ExitBootServices
        test rax, rax
        jnz .map                ; the map changed under us: read it again
        cli                     ; the machine is ours now
        lea rdi, [pd_low]       ; the first 512 GiB stay where they are: the first GiB
        mov eax, 0x83           ; in 2 MiB pages, which a brick may move, the rest in 1 GiB pages
        xor ecx, ecx
.pd:    mov [rdi + rcx * 8], rax
        add rax, 0x200000
        inc ecx
        cmp ecx, 512
        jb .pd
        lea rdi, [pdpt_low]
        mov ecx, 1
.low:   mov [rdi + rcx * 8], rax
        add rax, 0x40000000
        inc ecx
        cmp ecx, 512
        jb .low
        lea rax, [pd_low]
        or rax, 3
        mov [pdpt_low], rax
        lea rax, [pdpt_low]
        or rax, 3
        mov [pml4], rax
        lea rdi, [pdpt_phys]    ; and all of it again at PHYS, which no brick moves
        mov eax, 0x83
        xor ecx, ecx
.phys:  mov [rdi + rcx * 8], rax
        add rax, 0x40000000
        inc ecx
        cmp ecx, 512
        jb .phys
        lea rax, [pdpt_phys]
        or rax, 3
        mov [pml4 + 256 * 8], rax
        lea rax, [pdpt_high]    ; and we go at VBASE, in 4 KiB pages (2 MiB at most)
        or rax, 3
        mov [pml4 + 511 * 8], rax
        lea rax, [pd_high]
        or rax, 3
        mov [pdpt_high + 510 * 8], rax
        lea rax, [pt_high]
        or rax, 3
        lea rdi, [pd_high]      ; an index rules out rip-relative, and VBASE is not mapped yet
        xor ecx, ecx
.pts:   mov [rdi + rcx * 8], rax
        add rax, 4096
        inc ecx
        cmp ecx, IMG_MAX
        jb .pts
        lea rdi, [pt_high]
        lea rax, [image]
        mov [img_phys], rax     ; where UEFI put us, for bricks that need a physical address
        or rax, 3
        mov ecx, image_end - image
        shr ecx, 12
.us:    mov [rdi], rax
        add rdi, 8
        add rax, 4096
        dec ecx
        jnz .us
        lea rax, [pml4]
        mov cr3, rax
        mov rax, .high
        jmp rax
.high:  lea rsp, [stack_top]
        push rbx                ; UEFI's boot services, still needed
        xor ebx, ebx            ; the bricks' memory: read-only until wall opens it
.ro:    mov eax, ebx
        xor edx, edx
        call wall_set
        inc ebx
        cmp ebx, NBRICKS
        jb .ro
        pop rbx
        mov dword [wall_open], -1
        mov rax, cr3
        mov cr3, rax
        mov rax, cr0            ; read-only pages hold for the base and the bricks too,
        bts rax, 16             ; not only for programs (WP)
        mov cr0, rax
        lgdt [gdtr]             ; our own segments, so a system call finds them
        mov eax, CODE_SEL + 8
        mov ds, eax
        mov es, eax
        mov ss, eax
        push CODE_SEL
        lea rax, [.cs]
        push rax
        retfq
.cs:    lea rax, [tss]          ; a task segment, only for its interrupt stack: an
        lea rdi, [gdt + 24]     ; interrupt then never writes below a program's stack
        mov word [rdi], 103
        mov [rdi + 2], ax
        shr rax, 16
        mov [rdi + 4], al
        mov byte [rdi + 5], 0x89
        mov [rdi + 7], ah
        shr rax, 16
        mov [rdi + 8], eax
        lea rax, [irq_stack_top]
        mov [tss + 36], rax     ; IST1
        mov word [tss + 102], 104
        mov eax, 0x18
        ltr ax
        lea rdi, [pt_high]      ; the code and the data that never change are read-only
        xor ecx, ecx            ; from here on, so a stray write breaks where it is made
        mov edx, code_end - image
        shr edx, 12
%ifdef LINUX
        mov r8d, lx_data - image        ; but for the linux brick's data part, which
        shr r8d, 12                     ; keeps the built-in files' list
        mov r9d, lx_data_end - image
        shr r9d, 12
%else
        xor r8d, r8d
        xor r9d, r9d
%endif
.rx:    cmp ecx, r8d
        jb .rxo
        cmp ecx, r9d
        jb .rxn
.rxo:   and byte [rdi + rcx * 8], ~2
.rxn:   inc ecx
        cmp ecx, edx
        jb .rx
        call r3_setup
        mov rax, cr3
        mov cr3, rax
        cmp qword [fb_base], 0  ; reach the screen through PHYS, since programs
        je .nofb                ; get the low addresses as their own
        mov rax, PHYS
        add [fb_base], rax
.nofb:  call mw_setup
        call idt_setup
        call mc_setup
        call pic_setup
        mov dword [current], -1
        mov edi, START
        xor esi, esi
        call send
        call mw_say
        jmp bus_loop
.fail:  add rsp, 48
        pop rbx
        ret                     ; rax = the error, for UEFI
%endif

; mw_setup: HLT lets the CPU nap lightly (C1). MWAIT with the deepest C-state the CPU
; lists in CPUID 5 lets it sleep deeply between interrupts, as Linux's idle loop does.
mw_setup:
        push rbx
        mov eax, 1
        cpuid
        bt ecx, 3               ; MONITOR and MWAIT
        jnc .r
        mov eax, 5
        cpuid
        shr edx, 4              ; past C0: four bits per C-state, its sub-states
        xor ecx, ecx
        xor esi, esi            ; the hint for the deepest one with sub-states
.c:     mov eax, edx
        and eax, 15
        jz .n
        dec eax
        mov esi, ecx
        shl esi, 4
        or esi, eax
        mov byte [mw_on], 1
.n:     shr edx, 4
        inc ecx
        cmp ecx, 7
        jb .c
        mov [mw_hint], esi
.r:     pop rbx
        ret

; mw_say: say once at boot how the CPU sleeps when there is nothing to do.
mw_say: lea rsi, [mw_txt]
        lea rdi, [mw_line]
        mov ecx, mw_txt_end - mw_txt
        cld
        rep movsb
        cmp byte [mw_on], 0
        jne .mw
        mov rax, 'HLT, a l'
        stosq
        mov rax, 'ight one'
        stosq
        jmp .say
.mw:    mov rax, 'MWAIT 0x'
        stosq
        mov eax, [mw_hint]
        mov edx, eax
        shr eax, 4
        add al, '0'             ; C-states go up to 7: one digit each
        stosb
        mov eax, edx
        and eax, 15             ; the sub-state
        add al, '0'
        cmp al, '9'
        jbe .d
        add al, 'a' - '9' - 1
.d:     stosb
.say:   mov al, 10
        stosb
        lea rsi, [mw_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print
mw_txt: db "idle: the CPU sleeps by "
mw_txt_end:

; ---- The loop: take the oldest message and hand it to every brick ----
bus_loop:
        cli
        cmp dword [swap_due], 0 ; a brick waits to be swapped in
        jne swap_apply
        mov eax, [q_head]
        cmp eax, [q_tail]
        jne .take
        cmp byte [mw_on], 0
        je .hlt
        lea rax, [q_tail]       ; nothing to do: sleep as deep as the CPU can,
        xor ecx, ecx            ; until an interrupt
        xor edx, edx
        monitor
        mov eax, [mw_hint]
        sti
        mwait                   ; the timer counts idle by where it wakes
.mwnap: jmp bus_loop
.hlt:   sti
        hlt                     ; a CPU without MWAIT: a light sleep
.nap:   jmp bus_loop
.take:  shl eax, 5
        lea rsi, [queue + rax]
        lea rdi, [msg]
        mov ecx, 4
        rep movsq
%ifdef TEST
        cmp dword [msg], KEY    ; test/run.sh breaks the base itself with Ctrl-Y
        jne .real
        cmp dword [msg + 4], 0x19
        jne .real
        ud2
.real:
%endif
        mov eax, [q_head]
        inc eax
        and eax, Q_LEN - 1
        mov [q_head], eax
        sti
        xor ebx, ebx
.next:  cmp byte [unplugged + rbx], 0
        jne .skip
        mov eax, ebx
        shl eax, 5
        mov rax, [manifests + rax]      ; the types it hears
        mov ecx, [msg]
        bt rax, rcx
        jnc .skip
        mov [current], ebx
        mov dword [wd_ticks], 0
        call wall
        lea rdi, [msg]
        cmp byte [pr_on], 0     ; /dev/probe: time it
        jne .timed
        call brick_call
.skip:  mov dword [current], -1
        cmp byte [refused], 0
        jne .say
.on:    cmp byte [booted], 0    ; at boot: show what the bricks started so far said
        jne .nx
        call boot_show
.nx:    inc ebx
        cmp ebx, NBRICKS
        jb .next
        mov byte [booted], 1    ; the first message, START, has been to every brick
        jmp bus_loop
.say:   call refuse_say
        jmp .on
.timed: call probe_call
        jmp .skip

; probe_call: hand msg to brick ebx, as the loop does, and count what it took in the TSC's
; ticks: per brick the messages, the ticks and the most one took, per type the messages
; and the ticks. The linux brick turns this on and off, and shows it, in /dev/probe.
probe_call:
        mov eax, [msg]
        mov ecx, 39             ; pr_kind has room for 40 types
        cmp eax, ecx
        cmova eax, ecx
        mov [pr_type], eax
        rdtsc
        shl rdx, 32
        or rax, rdx
        mov [pr_t], rax
        lea rdi, [msg]
        call brick_call
        cmp byte [pr_on], 0     ; switched off while it ran: that message stays out
        je .r
        rdtsc
        shl rdx, 32
        or rax, rdx
        sub rax, [pr_t]
        lea rcx, [rbx + rbx * 2]        ; 24 bytes a brick
        inc qword [pr_brick + rcx * 8]
        add [pr_brick + rcx * 8 + 8], rax
        cmp rax, [pr_brick + rcx * 8 + 16]
        jbe .type
        mov [pr_brick + rcx * 8 + 16], rax
.type:  mov ecx, [pr_type]
        shl ecx, 4
        inc qword [pr_kind + rcx]
        add [pr_kind + rcx + 8], rax
.r:     ret

; ---- Bricks in ring 3 ----
; A brick whose line in bricks.inc says RING3 runs in the CPU's ring 3, on tables of its
; own (r3_pml4) where only its own pages are open: its code, and its memory while the wall
; has it open. Reading or writing anything else, a port, or an instruction ring 3 may not
; use, faults; the base then unplugs it as any brick that breaks. Its doors are the same
; calls as ever: ring 3 may not run them, so each call faults, and r3_trap goes through
; the door for it, after checking that what it points at is its own. Its ret faults the
; same way on r3_back, which brings the base back from r3_call.

; brick_call: hand the message at rdi to brick ebx, in ring 0 or in ring 3.
brick_call:
        mov eax, ebx
        shl eax, 5
        test byte [manifests + rax + 20], RING3
        jnz r3_call
        jmp [bricks + rbx * 8]

; r3_call: run brick ebx in ring 3 on the message at rdi. It gets a copy of the message at
; the top of its stack, with r3_back as its way back. Keeps rbx rbp r12 to r15.
r3_call:
        push rbx
        push rbp
        push r12
        push r13
        push r14
        push r15
        mov [r3_ksp], rsp
        cmp dword [rdi], START  ; it may take cards as its own at START only
        sete [r3_start]
        call win_show
        mov rsi, rdi
        mov rdi, [brick_mem + rbx * 8]
        add rdi, R3_STACK - 32
        mov rdx, rdi
        mov ecx, 4
        cld
        rep movsq
        lea rax, [r3_back]
        mov [r3_way], rax       ; in the state every base shares: a new base on trial that
        mov [rdx - 8], rax      ; breaks leaves the brick's return to the old one
        sub rdx, 8
        mov [r3_rsp], rdx
        mov rax, [bricks + rbx * 8]
        mov [r3_rip], rax
        lea rdi, [r3_regs]      ; its registers: nothing of ours, and rdi the message
        mov ecx, 15
        xor eax, eax
        rep stosq
        add rdx, 8
        mov [r3_regs + 40], rdx
        mov ecx, 0xC0000100     ; FS's base, to put back after it
        rdmsr
        shl rdx, 32
        or rax, rdx
        mov [r3_fs], rax
        mov rax, cr3
        mov [r3_main], rax
                                ; on to r3_go
; r3_go: into ring 3 at r3_rip, with its stack at r3_rsp and its registers from r3_regs.
r3_go:  lea rsi, [pml4 + 256 * 8]       ; the top half as ours: a brick may have shown a
        lea rdi, [r3_pml4 + 256 * 8]    ; card's registers there since
        mov ecx, 256
        cld
        rep movsq
        or byte [r3_pml4 + 511 * 8], 4  ; and where Brix OS lies open to ring 3, down to
        lea rax, [r3_pml4]              ; the pages that are
        lea rcx, [image]
        sub rax, rcx
        add rax, [img_phys]
        cli
        push USER_SEL + 8
        push qword [r3_rsp]
        push 0x202              ; interrupts on, and no ports
        push USER_SEL + 16
        push qword [r3_rip]
        mov cr3, rax
        mov byte [r3_in], 1
        mov rax, [r3_regs]
        mov rbx, [r3_regs + 8]
        mov rcx, [r3_regs + 16]
        mov rdx, [r3_regs + 24]
        mov rsi, [r3_regs + 32]
        mov rdi, [r3_regs + 40]
        mov rbp, [r3_regs + 48]
        mov r8, [r3_regs + 56]
        mov r9, [r3_regs + 64]
        mov r10, [r3_regs + 72]
        mov r11, [r3_regs + 80]
        mov r12, [r3_regs + 88]
        mov r13, [r3_regs + 96]
        mov r14, [r3_regs + 104]
        mov r15, [r3_regs + 112]
        iretq

; win_show: the window shows brick ebx's card, or nothing if it has none. Ring 3 sees it
; from the next r3_go on, which forgets what the CPU kept. Changes rax rcx rdx r8.
win_show:
        lea eax, [rbx + 1]
        cmp eax, [win_for]
        je .r
        mov [win_for], eax
        mov ecx, [win_n + rbx * 4]
        mov rax, [win_phys + rbx * 8]
        or rax, 0x17            ; there, written, for ring 3, never cached
        lea rdx, [pt_high + (IMG_MAX * 512 - WIN_PAGES) * 8]
        xor r8d, r8d
.pg:    cmp r8d, ecx
        jb .on
        mov qword [rdx + r8 * 8], 0
        jmp .next
.on:    mov [rdx + r8 * 8], rax
        add rax, 4096
.next:  inc r8d
        cmp r8d, WIN_PAGES
        jb .pg
.r:     ret

; r3_back: where a brick in ring 3 returns to. Ring 3 may not run it, so it never runs.
r3_back:
        ud2

; r3_trap: a fault in a brick in ring 3, on the interrupt stack with interrupts off:
; [rsp] the fault, +8 its code, +16 where, +40 the brick's stack. A page fault on the
; very place it ran is a call: of r3_back, it has returned; of a door it may use, r3_door.
; Anything else, it broke.
r3_trap:
        cld                     ; a brick may come back with the direction flag set
        mov [r3_regs], rax
        mov [r3_regs + 8], rbx
        mov [r3_regs + 16], rcx
        mov [r3_regs + 24], rdx
        mov [r3_regs + 32], rsi
        mov [r3_regs + 40], rdi
        mov [r3_regs + 48], rbp
        mov [r3_regs + 56], r8
        mov [r3_regs + 64], r9
        mov [r3_regs + 72], r10
        mov [r3_regs + 80], r11
        mov [r3_regs + 88], r12
        mov [r3_regs + 96], r13
        mov [r3_regs + 104], r14
        mov [r3_regs + 112], r15
        call r3_out
        cmp qword [rsp], 14
        jne .bad
        mov rax, cr2
        cmp rax, [rsp + 16]
        jne .bad
        cmp rax, [r3_way]       ; the way back of the base that called it
        je .back
        lea rcx, [print]        ; the doors, 8 bytes each, print the first
        sub rax, rcx
        cmp rax, 32 * 8
        jae .bad
        test eax, 7
        jnz .bad
        shr eax, 3
        mov ecx, R3_DOORS
        bt ecx, eax
        jnc .bad
        jmp r3_door
.back:  mov rsp, [r3_ksp]
        pop r15
        pop r14
        pop r13
        pop r12
        pop rbp
        pop rbx
        sti
        ret
.bad:   mov rax, [r3_regs]      ; as they were, for the fault path
        mov rcx, [r3_regs + 16]
        jmp fault.go

; r3_door: the brick in ring 3 calls door eax. Its way back is on top of its stack, which
; must be its own; so must the text print shows and the address phys turns physical. Then
; the door runs on the base's stack, with interrupts on, and the brick goes on after it.
r3_door:
        lea rcx, [doors]
        mov rcx, [rcx + rax * 8]
        mov [r3_dest], rcx
        mov r8d, eax
        mov rsi, [rsp + 40]
        mov edx, 8
        call r3_ok
        jc r3_trap.bad
        mov rcx, [rsi]
        mov [r3_rip], rcx
        add rsi, 8
        mov [r3_rsp], rsi
        cmp r8d, 1              ; print and print_out: rsi, rdx bytes
        ja .phys
        mov rsi, [r3_regs + 32]
        mov rdx, [r3_regs + 24]
        jmp .ok
.phys:  cmp r8d, 4              ; phys: the address in rax
        jne .file
        mov rsi, [r3_regs]
        mov edx, 1
        jmp .ok
.file:  cmp r8d, 23             ; bootfile: rcx bytes of room at rdi
        jne .go
        mov rsi, [r3_regs + 40]
        mov rdx, [r3_regs + 16]
.ok:    call r3_ok
        jc r3_trap.bad
.go:    mov rsp, [r3_ksp]
        mov rax, [r3_regs]
        mov rbx, [r3_regs + 8]
        mov rcx, [r3_regs + 16]
        mov rdx, [r3_regs + 24]
        mov rsi, [r3_regs + 32]
        mov rdi, [r3_regs + 40]
        mov rbp, [r3_regs + 48]
        mov r8, [r3_regs + 56]
        mov r9, [r3_regs + 64]
        mov r10, [r3_regs + 72]
        mov r11, [r3_regs + 80]
        mov r12, [r3_regs + 88]
        mov r13, [r3_regs + 96]
        mov r14, [r3_regs + 104]
        mov r15, [r3_regs + 112]
        sti
        call [r3_dest]
        cli
        mov [r3_regs], rax
        mov [r3_regs + 8], rbx
        mov [r3_regs + 16], rcx
        mov [r3_regs + 24], rdx
        mov [r3_regs + 32], rsi
        mov [r3_regs + 40], rdi
        mov [r3_regs + 48], rbp
        mov [r3_regs + 56], r8
        mov [r3_regs + 64], r9
        mov [r3_regs + 72], r10
        mov [r3_regs + 80], r11
        mov [r3_regs + 88], r12
        mov [r3_regs + 96], r13
        mov [r3_regs + 104], r14
        mov [r3_regs + 112], r15
        jmp r3_go

; r3_out: back on the usual tables, with FS's base as it was, if a brick ran in ring 3.
; Changes rax rcx rdx.
r3_out: cmp byte [r3_in], 0
        je .r
        mov byte [r3_in], 0
        mov rax, [r3_main]
        mov cr3, rax
        mov ecx, 0xC0000100
        rdmsr
        shl rdx, 32
        or rax, rdx
        cmp rax, [r3_fs]
        je .r
        mov rax, [r3_fs]
        mov rdx, rax
        shr rdx, 32
        wrmsr
.r:     ret

; r3_ok: may the brick in ring 3 read rdx bytes at rsi itself? CF = 1 if not: some page
; of them is not open to ring 3. Changes rax rcx rdi.
r3_ok:  mov rax, rsi
        mov rcx, VBASE
        sub rax, rcx
        jc .no
        mov rcx, rax
        add rcx, rdx
        jc .no
        cmp rcx, IMG_MAX * 0x200000
        ja .no
        shr rax, 12
        dec rcx
        shr rcx, 12
        lea rdi, [pt_high]
.pg:    cmp rax, rcx
        ja .yes
        test byte [rdi + rax * 8], 4
        jz .no
        inc rax
        jmp .pg
.yes:   clc
        ret
.no:    stc
        ret

; r3_setup: at boot. Ring 3 may pass the tables above the image's pages, and the code of
; each brick in ring 3. The top entry of pml4 keeps it out of all of it, so programs stay
; out; only r3_pml4's lets it in. Changes rax rcx rdx rdi r8.
r3_setup:
        lea rdi, [pdpt_high]
        or byte [rdi + 510 * 8], 4
        lea rdi, [pd_high]
        mov ecx, IMG_MAX
.pd:    or byte [rdi + rcx * 8 - 8], 4
        dec ecx
        jnz .pd
        xor r8d, r8d
        lea rdi, [pt_high]
.brick: mov eax, r8d
        shl eax, 5
        test byte [manifests + rax + 20], RING3
        jz .next
        mov eax, r8d
        shl eax, 4
        lea rdx, [brick_code]
        mov rcx, [rdx + rax + 8]
        mov rax, [rdx + rax]
        lea rdx, [image]
        sub rax, rdx
        sub rcx, rdx
        shr eax, 12
        shr ecx, 12
.pg:    or byte [rdi + rax * 8], 4
        inc eax
        cmp eax, ecx
        jb .pg
.next:  inc r8d
        cmp r8d, NBRICKS
        jb .brick
        ret

brick_code:                     ; where each brick's code starts and ends
%macro BRICK 1-2 0
        dq %1_text, %1_text_end
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

; boot_show: at boot, when brick ebx has started. The lines the bricks print while they
; start wait in the queue behind START, so on a slow start the screen stayed empty for
; seconds and then showed them all at once. This hands the TEXT messages in the queue to
; the bricks that have started and hear them, now, and marks them as shown. Then it draws
; one toy brick along the screen's bottom for each brick started so far.
BUS_SHOWN equ 63                ; a message type no brick hears, or may send
boot_show:
        push rbx
        push r12
        push r13
        mov r12d, ebx
        mov r13d, [q_head]
.more:  cli
        cmp r13d, [q_tail]
        je .draw
        mov eax, r13d
        inc r13d
        and r13d, Q_LEN - 1
        shl eax, 5
        lea rsi, [queue + rax]
        cmp dword [rsi], TEXT
        jne .more
        lea rdi, [msg2]
        mov ecx, 4
        cld
        rep movsq
        mov dword [rsi - 32], BUS_SHOWN
        sti
        xor ebx, ebx
.next:  cmp byte [unplugged + rbx], 0
        jne .skip
        mov eax, ebx
        shl eax, 5
        mov rax, [manifests + rax]
        bt rax, TEXT
        jnc .skip
        mov [current], ebx
        mov dword [wd_ticks], 0
        call wall
        lea rdi, [msg2]
        call brick_call
.skip:  mov dword [current], -1
        inc ebx
        cmp ebx, r12d
        jbe .next
        jmp .more
.draw:  sti
        cmp qword [fb_base], 0
        je .r
        mov eax, [fb_w]         ; each brick's width: the screen's, shared by all
        xor edx, edx
        mov ecx, NBRICKS
        div ecx
        mov r13d, eax
        cmp eax, 16
        jb .r
        xor ebx, ebx
.one:   mov eax, ebx            ; its colour, one of six in turn
        xor edx, edx
        mov ecx, 6
        div ecx
        lea rax, [boot_inks]
        mov eax, [rax + rdx * 4]
        cmp dword [fb_fmt], 0
        jne .ink
        bswap eax               ; this screen wants red in the low byte
        shr eax, 8
.ink:   mov r8d, r13d           ; the body: half as high as wide, a gap of 2 at each side
        imul r8d, ebx
        add r8d, 2
        lea r10d, [r13 - 4]
        mov r11d, r13d
        shr r11d, 1
        mov r9d, [fb_h]
        sub r9d, r11d
        call .fill
        mov r8d, r13d           ; the stud on top: half as wide, a fifth as high
        imul r8d, ebx
        mov ecx, r13d
        shr ecx, 2
        add r8d, ecx
        mov r10d, r13d
        shr r10d, 1
        mov r11d, r13d
        shr r11d, 1
        mov r9d, [fb_h]
        sub r9d, r11d
        mov r11d, r13d
        mov ecx, 10
        push rax
        mov eax, r11d
        xor edx, edx
        div ecx
        mov r11d, eax
        pop rax
        sub r9d, r11d
        call .fill
        inc ebx
        cmp ebx, r12d
        jbe .one
.r:     pop r13
        pop r12
        pop rbx
        ret
.fill:  mov edi, r9d            ; r11d lines of r10d pixels in colour eax, from r8d, r9d
        imul edi, [fb_pitch]
        add edi, r8d
        mov rcx, [fb_base]
        lea rdi, [rcx + rdi * 4]
        mov ecx, r10d
        cld
        rep stosd
        inc r9d
        dec r11d
        jnz .fill
        ret
boot_inks:      dd 0xD01012, 0xF5CD2F, 0x0055BF, 0x237841, 0xFE8A18, 0xF4F4F4

; swap_apply: brick swap_due - 1 takes over, as brick_swap took it in: its entry and its
; manifest from the header, then START with its memory back to zeros, or SWAP with its
; memory as it was, for it alone. Between two messages, so no brick runs.
swap_apply:
        mov ebx, [swap_due]
        mov dword [swap_due], 0
        cmp ebx, SW_BASE
        jae base_apply
        dec ebx
        mov rsi, [swap_hdr]
        mov rax, cr0            ; the tables are read-only, as the code is
        btr rax, 16
        mov cr0, rax
        mov rax, [rsi + 32]
        mov [bricks + rbx * 8], rax
        mov eax, ebx
        shl eax, 5
        mov rcx, [rsi + 56]
        mov [manifests + rax], rcx
        mov rcx, [rsi + 64]
        mov [manifests + rax + 8], rcx
        mov ecx, [rsi + 72]
        mov [manifests + rax + 16], ecx
        mov rax, cr0
        bts rax, 16
        mov cr0, rax
        mov byte [unplugged + rbx], 0
        mov byte [restarts + rbx], 0
        call swap_say
        mov [current], ebx
        mov dword [wd_ticks], 0
        call wall
        sti
        mov rsi, [swap_hdr]
        lea rdi, [swap_msg]
        test byte [rsi + 20], 1 ; its memory kept
        jnz .go
        mov qword [catchers + rbx * 8], 0
        mov rdi, [brick_mem + rbx * 8]
        mov rcx, [brick_mem + rbx * 8 + 8]
        sub rcx, rdi
        xor eax, eax
        cld
        rep stosb
        lea rdi, [start_msg]
.go:    mov qword [swap_hdr], 0
        mov dword [msg], BUS_SHOWN      ; no brick hears it: should the new brick break, the
        call brick_call         ; fault path hands the bricks after it nothing old
        mov dword [current], -1
        jmp bus_loop

; base_apply: a new base takes over between two messages (ebx = SW_BASE): the doors lead to
; its routines, and the CPU goes on in its loop. It starts on trial. For TR_MS all the CPU's
; interrupts and faults come to trial_in first, here in the old base, which goes back to
; work if the new one breaks or stops taking messages. The other values of ebx come from
; there: say how the trial went. The trial cannot see a new base that stops with interrupts
; off: then only the power key is left.
base_apply:
        cmp ebx, SW_BASE
        jne .how
        mov rbx, [swap_hdr]
        mov qword [swap_hdr], 0
        lea rsi, [doors]
        lea rdi, [tr_doors]
        mov ecx, 32
        cld
        rep movsq
        mov rsi, [rbx + 64]
        call doors_set
        mov rax, [rbx + 56]
        mov [tr_new], rax
        mov [tr_lo], rbx
        mov rax, [rbx + 72]
        mov [tr_hi], rax
        mov eax, [q_head]
        mov [tr_head], eax
        xor eax, eax
        mov [tr_ms], eax
        mov [tr_stuck], eax
        mov byte [trial], 1
        lea rsi, [trial_stubs]
        call idt_fill
        lea rsp, [stack_top]
        jmp [rbx + 32]
.how:   lea rsi, [tr_stays]
        mov edx, tr_stays_end - tr_stays
        cmp ebx, SW_STAYS
        je .say
        lea rdi, [tr_line]      ; "base: the new base broke: CPU fault 0E at 0x...; ..."
        lea rsi, [tr_back]
        mov ecx, tr_back_n - tr_back
        cld
        rep movsb
        mov rdx, [tr_why - 7]   ; the fault in the top byte
        lea rdi, [tr_line + tr_back_n - tr_back - 2]
        mov ecx, 2
        call fault.hex
        cmp dword [tr_why], 256
        jne .at
        lea rdi, [tr_line + tr_back_w - tr_back]
        lea rsi, [tr_hung]
        mov ecx, tr_hung_end - tr_hung
        rep movsb
.at:    lea rsi, [tr_at]
        mov ecx, tr_at_n - tr_at
        rep movsb
        mov rdx, [tr_rip]
        mov ecx, 16
        call fault.hex
        lea rsi, [tr_old]
        mov ecx, tr_old_end - tr_old
        rep movsb
        lea rsi, [tr_line]
        mov rdx, rdi
        sub rdx, rsi
.say:   call print
        jmp bus_loop
tr_stays:       db "base: the new base stays", 10
tr_stays_end:
tr_back:        db "base: the new base "
tr_back_w:      db "broke: CPU fault 00"
tr_back_n:
tr_hung:        db "hung"
tr_hung_end:
tr_at:          db " at 0x"
tr_at_n:
tr_old:         db "; the old one goes on", 10
tr_old_end:

; doors_set: the doors lead where the 32 addresses at rsi say. The table is read-only but
; for this. Changes rax rcx rsi rdi.
doors_set:
        mov rax, cr0
        btr rax, 16
        mov cr0, rax
        lea rdi, [doors]
        mov ecx, 32
        cld
        rep movsq
        bts rax, 16
        mov cr0, rax
        ret

; trial_in: an interrupt or a fault while a new base is on trial; [rsp] = its number, then
; what the CPU pushed. It goes on to the new base's entry for it, as if it had come there
; first, unless the new base broke: a fault in its own code, or in no brick; or it hung: for
; TR_STUCK ms the timer found the same message waiting, and the CPU in the base's code.
; Then the doors and the interrupts are the old base's again. If the new base broke inside
; an interrupt, the old base takes that interrupt from its start, and nothing is lost.
trial_in:
        mov [tr_now], rax       ; every register, to give each back as it was
        lea rax, [tr_now]
        mov [rax + 8], rcx
        mov [rax + 16], rdx
        mov [rax + 24], rbx
        mov [rax + 32], rbp
        mov [rax + 40], rsi
        mov [rax + 48], rdi
        mov [rax + 56], r8
        mov [rax + 64], r12
        mov [rax + 72], r13
        cld
        pop rbx                 ; the number
        mov r12, rsp            ; r12 = the CPU's frame, past an error code
        cmp ebx, 32
        jae .irq
        mov eax, 0x60227D00     ; the faults that push one
        bt eax, ebx
        jnc .flt
        add r12, 8
.flt:   cmp ebx, 18             ; broken hardware is not the new base's doing
        je .old
        test byte [r12 + 8], 3  ; from ring 3: a brick there calls a door or comes back by
        jnz .on                 ; a fault at an address in the base, which no base broke on
        mov rax, [r12]
        cmp dword [current], 0
        jl .broke
        cmp rax, [tr_lo]
        jb .on
        cmp rax, [tr_hi]
        jae .on
        cmp ebx, 14             ; a page of a program's that is not loaded yet, in text it
        jne .broke              ; prints: the linux brick gives it
        mov rcx, cr2
        test rcx, rcx
        jns .on
.broke: mov [tr_why], ebx
        call .undo
        mov rax, [r12 + 24]     ; its stack: was it in an interrupt already?
        lea rcx, [irq_stack]
        sub rax, rcx
        cmp rax, irq_stack_top - irq_stack
        jbe .again
        cmp dword [current], 0  ; in a brick that came in by a door: the brick pays
        jge .old
        lea rsp, [stack_top]
        jmp bus_loop
.again: mov rsp, [tr_frame]     ; the interrupt it was in, as it came
        lea rsi, [tr_copy]
        mov rdi, rsp
        mov ecx, 6
        rep movsq
        lea rsi, [tr_regs]
        lea rdi, [tr_now]
        mov ecx, 10
        rep movsq
        mov ebx, [tr_vec]
        mov r12, rsp
        mov eax, 0x60227D00
        cmp ebx, 32
        jae .where
        bt eax, ebx
        jnc .where
        add r12, 8
.where: cmp dword [current], 0  ; and after it to the old base's loop, not the new one's
        jl .home
        jmp .old
.irq:   jne .on                 ; 32 is the timer
        mov eax, [tick_step]
        add [tr_ms], eax
        mov ecx, [q_head]
        cmp ecx, [tr_head]
        mov [tr_head], ecx
        jne .moved
        mov rcx, [r12]
        cmp dword [current], 0
        jl .stuck
        cmp rcx, [tr_lo]
        jb .moved
        cmp rcx, [tr_hi]
        jae .moved
.stuck: add [tr_stuck], eax
        cmp dword [tr_stuck], TR_STUCK
        jb .on
        mov dword [tr_why], 256
        mov rax, rcx
        call .undo
        mov dword [wd_ticks], WD_TICKS  ; a brick stuck behind a door has hung: out it goes
        cmp dword [current], 0
        jge .old
.home:  lea rax, [bus_loop]     ; else this interrupt ends in the old base's loop
        mov [r12], rax
        mov qword [r12 + 16], 2
        lea rax, [stack_top]
        mov [r12 + 24], rax
.old:   lea rax, [stubs]
        jmp .go
.moved: mov dword [tr_stuck], 0
        cmp dword [tr_ms], TR_MS
        jb .on
        mov rsi, [tr_new]       ; the trial is over: the new base is the base
        call idt_fill
        call .end
        mov dword [swap_due], SW_STAYS
        mov rax, [tr_new]
        jmp .go
.on:    lea rsi, [tr_now]       ; keep it, for .again
        lea rdi, [tr_regs]
        mov ecx, 10
        rep movsq
        mov [tr_vec], ebx
        mov [tr_frame], rsp
        mov rsi, rsp
        lea rdi, [tr_copy]
        mov ecx, 6
        rep movsq
        mov rax, [tr_new]
.go:    shl ebx, 4              ; rax = the entries to go on with
        add rax, rbx
        mov [tr_to], rax
        lea rax, [tr_now]
        mov rcx, [rax + 8]
        mov rdx, [rax + 16]
        mov rbx, [rax + 24]
        mov rbp, [rax + 32]
        mov rsi, [rax + 40]
        mov rdi, [rax + 48]
        mov r8, [rax + 56]
        mov r12, [rax + 64]
        mov r13, [rax + 72]
        mov rax, [rax]
        jmp [tr_to]
.undo:  mov [tr_rip], rax       ; the old base is the base again
        lea rsi, [tr_doors]
        call doors_set
        lea rsi, [stubs]
        call idt_fill
        mov dword [swap_due], SW_BACK
        cmp dword [current], 0  ; a brick runs: the loop that called it was the new one's,
        jl .end                 ; and it must return to the old one's
        lea rax, [bus_loop.skip]
        mov [stack_top - 8], rax
.end:   mov byte [trial], 0     ; no trial: nothing here points at either base any more
        lea rdi, [tr_doors]
        mov ecx, 32
        xor eax, eax
        rep stosq
        ret
        align 16, db 0xcc
trial_stubs:
%assign v 0
%rep 49
        push v
        jmp near trial_in
        align 16, db 0xcc
  %assign v v + 1
%endrep

; swap_say: "base: brick NAME swapped in", for brick ebx. Keeps rbx.
swap_say:
        lea rsi, [brick_names]
        mov ecx, ebx
.f:     movzx eax, byte [rsi]
        jrcxz .got
        lea rsi, [rsi + rax + 1]
        dec ecx
        jmp .f
.got:   lea rdi, [sw_line]
        push rsi
        lea rsi, [sw_text]
        mov ecx, 12
        rep movsb
        pop rsi
        movzx ecx, byte [rsi]
        inc rsi
        rep movsb
        lea rsi, [sw_text + 12]
        mov ecx, 12
        rep movsb
        lea rsi, [sw_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; wall: brick ebx may write its own memory and no other brick's; the one that could
; before is read-only again. A stray write into another brick's memory then breaks the
; brick that made it, which the base unplugs, and the other brick never sees it.
; Changes nothing but the page tables.
wall:   cmp ebx, [wall_open]
        je .r
        pushfq
        cli
        push rax
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        mov eax, ebx            ; open this brick's pages: writable, and to ring 3 for
        shl eax, 5              ; a brick that runs there
        mov edx, [manifests + rax + 20]
        and edx, RING3
        lea edx, [rdx * 2 + 2]
        mov eax, ebx
        call wall_set
        mov r8, rsi
        mov r9d, ecx
        xor ecx, ecx
        mov eax, [wall_open]
        mov [wall_open], ebx
        test eax, eax
        js .flush
        xor edx, edx            ; and close the last one's
        call wall_set
.flush: lea eax, [rcx + r9]     ; the CPU must forget both: a read-only copy it kept
        cmp eax, 32             ; would fault on the first write, even inside an
        ja .all                 ; interrupt, and a writable one would let a stray
        call .pages             ; write through
        mov rsi, r8
        mov ecx, r9d
        call .pages
        jmp .done
.all:   mov rax, cr3            ; many pages: forget them all at once
        mov cr3, rax
.done:  pop r9
        pop r8
        pop rdi
        pop rsi
        pop rdx
        pop rcx
        pop rax
        popfq
.r:     ret
.pages: jrcxz .pr               ; rsi = the first page, ecx = how many
.pg:    invlpg [rsi]
        add rsi, 4096
        dec ecx
        jnz .pg
.pr:    ret

; wall_set: the pages of brick eax become writable (edx = 2), writable and open to ring 3
; (edx = 6), or read-only (edx = 0).
; A whole 2 MiB of them goes in one write, to its page directory entry; the CPU obeys
; the stricter of the two, and their page entries stay writable. That makes the linux
; brick's 839 pages two writes. rsi = its first page, ecx = how many. Changes rax rdi.
wall_set:
        mov rsi, [brick_mem + rax * 8]
        mov rcx, [brick_mem + rax * 8 + 8]
        sub rcx, rsi
        shr ecx, 12
        jz .r
        mov rax, rsi
        lea rdi, [image]
        sub rax, rdi
        shr rax, 12             ; its first page's number in the image
        push rcx
        push r10
.p:     test eax, 511
        jnz .pte
        cmp ecx, 512
        jb .pte
        mov r10d, eax           ; 512 pages on a 2 MiB line: the directory entry
        shr r10d, 9
        lea rdi, [pd_high]
        and byte [rdi + r10 * 8], ~2
        or [rdi + r10 * 8], dl
        add eax, 512
        sub ecx, 512
        jnz .p
        jmp .end
.pte:   lea rdi, [pt_high]
        and byte [rdi + rax * 8], ~6
        or [rdi + rax * 8], dl
        inc eax
        dec ecx
        jnz .p
.end:   pop r10
        pop rcx
.r:     ret

; ---- What the base offers bricks ----

; brick_swap: take in a brick tools/swap built against this very build: rsi = its bytes
; (a header of SW_HEAD bytes, then its code), rdx = how many. They go to the swap room
; now, at the place they were built for; the bus loop lets the brick take over before
; the next message (swap_apply). Its memory stays where the old one's is.
; The place is the one swap_gap gave last, which serves once. eax = 0, -EINVAL (built
; for another build or place, or too big), -ENOSPC (bigger than the gap), or -EBUSY (a
; swap waits still). Changes rcx rdx rsi rdi r8 r9.
b_brick_swap:
        cmp dword [swap_due], 0
        jne .busy
        cmp byte [trial], 0
        jne .busy
        cmp rdx, SW_HEAD
        jb .inval
        mov rax, 'SLOPBRIK'
        cmp [rsi], rax
        jne .inval
        mov rax, BUILD_STAMP
        cmp [rsi + 8], rax
        jne .inval
        mov eax, [rsi + 16]     ; which brick
        cmp eax, NBRICKS
        jb .brick
        cmp eax, SW_BASE - 1    ; or a new base, which has no manifest
        je .at
        jmp .inval
.brick:
        mov r8d, eax            ; a brick in ring 3 has its stack first in its memory: the
        shl r8d, 5              ; header's bit 1 says that it was built so
        mov r8b, [manifests + r8 + 20]
        xor r8b, [rsi + 20]
        test r8b, RING3
        jnz .inval
.at:    mov rdi, [swap_at]
        test rdi, rdi
        jz .inval
        cmp [rsi + 24], rdi     ; built for this place
        jne .inval
        mov ecx, [swap_left]
        cmp rdx, rcx
        ja .full
        mov rcx, [rsi + 32]     ; its entry, inside what it brings
        sub rcx, rdi
        cmp rcx, rdx
        jae .inval
        cmp eax, SW_BASE - 1
        je .base
        mov r8, [rsi + 48]      ; its memory starts where the old one's does
        cmp r8, [brick_mem + rax * 8]
        jne .inval
        mov r8, [rsi + 40]      ; and ends before the next brick's
        cmp r8, [brick_mem + rax * 8 + 8]
        ja .inval
.in:    mov [swap_hdr], rdi
        mov qword [swap_at], 0
        lea r8, [swap_slots - 8]        ; a free slot: swap_gap saw that there is one
.slot:  add r8, 8
        cmp dword [r8 + 4], 0
        jne .slot
        lea ecx, [rdx + 4095]
        and ecx, -4096
        mov [r8 + 4], ecx
        lea rcx, [swap_room]
        sub rcx, rdi
        neg rcx
        mov [r8], ecx
        mov ecx, 2              ; its pages: written now,
        call .pages
        push rdi
        mov rcx, rdx
        cld
        rep movsb
        pop rdi
        cmp eax, SW_BASE - 1
        je .due
        mov r8d, eax
        shl r8d, 5
        test byte [manifests + r8 + 20], RING3
        jz .due
        mov ecx, 4              ; and then, for a brick in ring 3, read and run by it alone
        call .pages
.due:   inc eax
        mov [swap_due], eax
        xor eax, eax
        ret
.base:  lea r8, [base_state]    ; a base finds its state where the old one left it
        cmp [rsi + 48], r8
        jne .inval
        lea r8, [swap_room]
        cmp [rsi + 40], r8
        ja .inval
        jmp .in
; the pages of the rdx bytes at rdi, in the swap room: cl = 2 to write, or 4 to be read by
; ring 3 and written by nobody. Changes rcx r8 r9.
.pages: push rax
        push rdi
        mov r8, rdi
        lea rax, [image]
        sub r8, rax
        shr r8, 12              ; the first one's number in the image
        lea r9, [rdx + 4095]
        shr r9, 12              ; and how many
        lea rax, [pt_high]
        lea r8, [rax + r8 * 8]
.pg:    and byte [r8], ~6
        or [r8], cl
        invlpg [rdi]
        add r8, 8
        add rdi, 4096
        dec r9
        jnz .pg
        pop rdi
        pop rax
        ret
.busy:  mov eax, -16
        ret
.full:  mov eax, -28
        ret
.inval: mov eax, -22
        ret

; swap_gap: where the next brick may go: rax = the start of the swap room's biggest gap,
; edx = its bytes. A brick that was swapped out gives its place back here, once no address
; inside it is left in the tables, the bricks' memory or the base's: a program asleep in a
; system call goes on in the code it fell asleep in. Reads 20 MB, some ms, and only when
; a swap is near. The base's own stacks are left out: between two messages nothing on them
; is older than the brick that runs. Changes rcx rsi rdi r8 to r11.
b_swap_gap:
        push rbx
        xor ebx, ebx            ; a bit for each slot that something points into
        lea rdi, [swap_room]
        lea rsi, [doors]        ; on an 8-byte line, which base_keep need not be: from there
        lea rcx, [base_keep_end]        ; it once saw no door and no brick's entry
        call .scan
        mov rsi, [brick_mem]
        lea rcx, [swap_at]      ; swap_at and the slots come last in the base's state
        call .scan
        xor ecx, ecx            ; nothing points there: the slot is free
.free:  bt ebx, ecx
        jc .kept
        lea rax, [swap_slots]
        mov qword [rax + rcx * 8], 0
.kept:  inc ecx
        cmp ecx, SWAP_SLOTS
        jb .free
        xor r8d, r8d            ; r8 = the biggest gap's start, edx = its size
        xor edx, edx
        lea rsi, [swap_slots]
        xor ebx, ebx            ; a free slot to put the brick in?
        mov ecx, SWAP_SLOTS
        xor edi, edi            ; a gap starts at the room's start or where a brick ends,
        call .gap
.s:     mov edi, [rsi + rcx * 8 - 4]
        test edi, edi
        jz .open
        add edi, [rsi + rcx * 8 - 8]
        call .gap
        jmp .n
.open:  inc ebx
.n:     dec ecx
        jnz .s
        test ebx, ebx
        jnz .got
        xor edx, edx
.got:   lea rax, [swap_room]
        add rax, r8
        mov [swap_at], rax
        mov [swap_left], edx
        pop rbx
        ret
.gap:   mov r9d, SWAP_ROOM      ; and ends at the next brick or the room's end
        xor r10d, r10d
.g:     cmp dword [rsi + r10 * 8 + 4], 0
        je .gn
        mov eax, [rsi + r10 * 8]
        cmp eax, edi
        jb .gn
        cmp eax, r9d
        cmovb r9d, eax
.gn:    inc r10d
        cmp r10d, SWAP_SLOTS
        jb .g
        sub r9d, edi
        cmp r9d, edx
        jbe .gr
        mov edx, r9d
        mov r8d, edi
.gr:    ret
.scan:  mov r11d, SWAP_ROOM     ; each aligned 8 bytes from rsi to rcx: into the room?
.q:     mov rax, [rsi]
        sub rax, rdi
        cmp rax, r11
        jb .in
.qn:    add rsi, 8
        cmp rsi, rcx
        jb .q
        ret
.in:    lea r9, [swap_slots]    ; yes: which slot
        xor r10d, r10d
.i:     mov r8d, eax
        sub r8d, [r9 + r10 * 8]
        cmp r8d, [r9 + r10 * 8 + 4]
        jae .in2
        bts ebx, r10d
.in2:   inc r10d
        cmp r10d, SWAP_SLOTS
        jb .i
        jmp .qn

; send: put a message on the queue for the bricks that hear its type. A brick may send
; only the types its manifest names; the base refuses the rest and says so.
; edi = type, esi = n, rdx, rcx, r8 = the three data words.
; eax = 0, or -1 if the message was refused, or lost on a full queue. Changes r9, r10.
b_send: cmp edi, TEXT
        jne .ty
        lea eax, [rsi - 1]      ; a TEXT holds 1 to 24 bytes: the bricks that print
        cmp eax, 24             ; count on it
        jae .no
.ty:    mov eax, [current]
        test eax, eax
        js post                 ; the base sends what it needs to
        cmp edi, 63             ; 63 is the base's own (BUS_SHOWN)
        jae .no
        shl eax, 5
        mov rax, [manifests + rax + 8]
        bt rax, rdi
        jc post
.no:    xor eax, eax            ; 0: a message
        jmp refuse

; post: send without a check, for the base: an interrupt's IRQ comes while any brick runs.
post:   pushfq
        cli
        mov eax, [q_tail]
        lea r9d, [eax + 1]
        and r9d, Q_LEN - 1
        cmp r9d, [q_head]
        je .full
        shl eax, 5
        lea r10, [queue + rax]
        mov [r10], edi
        mov [r10 + 4], esi
        mov [r10 + 8], rdx
        mov [r10 + 16], rcx
        mov [r10 + 24], r8
        mov [q_tail], r9d
        xor eax, eax
        popfq
        ret
.full:  inc dword [q_lost]
        or eax, -1
        popfq
        ret

; print: send rdx bytes from rsi as TEXT messages, 24 bytes each, and keep them in the log.
b_print:
        call log_add
b_print_out:                    ; the same for a program's output: shown, not kept
        push rbx
        push r12
        mov rbx, rsi
        mov r12, rdx
.chunk: test r12, r12
        jz .done
        mov esi, 24
        cmp r12, rsi
        cmovb esi, r12d
        mov rdx, [rbx]
        mov rcx, [rbx + 8]
        mov r8, [rbx + 16]
        add rbx, rsi
        sub r12, rsi
        mov edi, TEXT
        call send
        jmp .chunk
.done:  pop r12
        pop rbx
        ret

; log_add: keep rdx bytes from rsi in the log, the last KLOG bytes the base and the bricks
; printed, for the linux brick's /proc/log. Keeps rsi and rdx.
log_add:
        push rsi
        push rdx
        mov rdi, [klog_end]
.b:     test rdx, rdx
        jz .r
        mov al, [rsi]
        inc rsi
        mov ecx, edi
        and ecx, KLOG - 1
        mov [klog + rcx], al
        inc rdi
        dec rdx
        jmp .b
.r:     mov [klog_end], rdi
        pop rdx
        pop rsi
        ret

; pci: eax = PCI setting ecx (a dword) of slot ebx on bus 0. dx = the data port.
b_pci:  mov eax, ebx
        shl eax, 11
        mov edx, ecx            ; the setting, with the card's part (0 to 7) times 256
        and edx, 0x7FF          ; above it: more would name another slot
        or eax, edx
        bts eax, 31
        mov edx, 0xCF8
        out dx, eax
        mov dl, 0xFC
        in eax, dx
        ret

; own_has: is slot ebx the running brick's own (pci_own)? CF = 1 if not. Changes eax edx.
own_has:
        mov eax, [current]
        test eax, eax
        js .no
        lea edx, [rbx + 1]
        cmp [own_slot + rax * 8], edx
        je .yes
        cmp [own_slot + rax * 8 + 4], edx
        je .yes
.no:    stc
        ret
.yes:   clc
        ret

; pci_own: the running brick takes slot ebx (as pci counts) as its own card: pci_put and
; window work on a brick's own cards only. No two bricks own one card, a brick owns two
; at most, and a brick in ring 3 may take one only while it handles START: later, what
; came in from outside may have taken it over. eax = 1 if the card is its own now, else 0.
b_pci_own:
        push rcx
        push rdx
        mov eax, [current]
        test eax, eax
        js .no
        mov ecx, eax
        shl ecx, 5
        test byte [manifests + rcx + 20], RING3
        jz .any
        cmp byte [r3_start], 0
        je .no
.any:   lea edx, [rbx + 1]
        xor ecx, ecx
.scan:  cmp [own_slot + rcx * 4], edx
        jne .next
        shr ecx, 1              ; taken: by this brick, or by another
        cmp ecx, eax
        je .yes
        jmp .no
.next:  inc ecx
        cmp ecx, 64
        jb .scan
        cmp dword [own_slot + rax * 8], 0
        jne .two
        mov [own_slot + rax * 8], edx
        jmp .yes
.two:   cmp dword [own_slot + rax * 8 + 4], 0
        jne .no
        mov [own_slot + rax * 8 + 4], edx
.yes:   mov eax, 1
        jmp .r
.no:    xor eax, eax
.r:     pop rdx
        pop rcx
        ret

; pci_put: write ax to PCI setting ecx of slot ebx, if the card is the running brick's
; own; else nothing is written. Changes edx.
b_pci_put:
        cmp ecx, 0x7FF          ; a setting and a part (0 to 7) times 256: more would
        ja .r                   ; name another slot
        push rax
        call own_has
        pop rax
        jc .r
        push rax
        mov eax, ebx
        shl eax, 11
        or eax, ecx
        and al, 0xFC
        bts eax, 31
        mov edx, 0xCF8
        out dx, eax
        pop rax
        mov dl, 0xFC
        out dx, ax
.r:     ret

; window: show edx pages (WIN_PAGES at most) of the registers that PCI setting ecx (0x10
; to 0x24) of slot ebx names, if the card is the running brick's own. rax = where they
; show, 0 if they cannot. A brick has one window; in ring 3 it is the only way to a card,
; and only that brick's card shows there while it runs.
b_window:
        push rcx
        push rdx
        push r8
        push r9
        mov r8d, edx
        call own_has
        jc .no
        dec r8d
        cmp r8d, WIN_PAGES - 1
        ja .no
        inc r8d
        cmp ecx, 0x10
        jb .no
        cmp ecx, 0x24
        ja .no
        test cl, 3
        jnz .no
        call b_pci
        test al, 1              ; ports, not memory
        jnz .no
        mov edx, eax
        and edx, 6
        and eax, ~0xF
        mov r9, rax
        cmp edx, 4              ; a 64-bit address: its top half is the next setting
        jne .have
        add ecx, 4
        call b_pci
        shl rax, 32
        or r9, rax
.have:  test r9, r9
        jz .no
        mov eax, [current]
        mov rdx, r9
        and rdx, -4096
        mov [win_phys + rax * 8], rdx
        mov [win_n + rax * 4], r8d
        mov dword [win_for], 0
        push rbx
        mov ebx, eax
        call win_show
        pop rbx
        and r9d, 4095
        mov rax, WIN
        add rax, r9
        jmp .r
.no:    xor eax, eax
.r:     pop r9
        pop r8
        pop rdx
        pop rcx
        ret

; nap: wait ecx microseconds (a tenth of a second at most), for a brick that may not
; read port 0x80 itself. ecx = 0 after.
b_nap:  push rax
        mov eax, 100000
        cmp ecx, eax
        cmova ecx, eax
        jecxz .r
.us:    in al, 0x80             ; about a microsecond
        dec ecx
        jnz .us
.r:     pop rax
        ret

; bootfile: copy a file the base loaded from the boot disk into rcx bytes of room at rdi:
; eax = 0 for \brixmap, 1 for \brixstore. rax = its bytes, 0 if there is none or it does
; not fit. Changes rcx rdi.
b_bootfile:
        push rsi
        mov rsi, [map_at]
        test eax, eax
        mov rax, [map_n]
        jz .have
        mov rsi, [store_at]
        mov rax, [store_n]
.have:  test rsi, rsi
        jz .no
        test rax, rax
        jz .no
        cmp rax, rcx
        ja .no
        mov rcx, PHYS
        add rsi, rcx
        mov rcx, rax
        cld
        rep movsb
        jmp .r
.no:    xor eax, eax
.r:     pop rsi
        ret

; phys: rax = an address in the image. rax = where that is in memory, for a card.
b_phys: push rcx
        lea rcx, [image]
        sub rax, rcx
        add rax, [img_phys]
        pop rcx
        ret

; irq_on: let hardware interrupt line edi (0 to 15) through, if the brick's manifest
; names it. eax = -1 if refused.
b_irq_on:
        mov eax, [current]
        test eax, eax
        js .on
        cmp edi, 16
        jae .no
        shl eax, 5
        mov eax, [manifests + rax + 16]
        bt eax, edi
        jc .on
.no:    mov eax, 1              ; 1: an interrupt line
        jmp refuse
.on:    mov ecx, edi
        mov edx, 0x21
        cmp ecx, 8
        jb .m
        mov edx, 0xA1
        sub ecx, 8
.m:     in al, dx
        btr eax, ecx
        out dx, al
        ret

; msi_on: a card may interrupt with a message of its own (MSI or MSI-X), if its brick's
; manifest names line 16. eax = the address the card must write to, edx = the value; the
; brick puts both in the card. The interrupt then comes as IRQ with n = 16. eax = -1 if
; refused, or if this CPU has no APIC to take it. Changes rcx.
b_msi_on:
        mov eax, [current]
        test eax, eax
        js .on
        shl eax, 5
        mov eax, [manifests + rax + 16]
        bt eax, 16
        jc .on
        mov edi, 16
        jmp b_irq_on.no
.on:    cmp qword [apic_at], 0
        je .none
        mov ecx, 0x20
        call apic_rd            ; this CPU's number: the card names it in the address
        cmp qword [apic_at], 1
        je .x2
        shr eax, 24
.x2:    cmp eax, 255
        jae .none
        shl eax, 12
        or eax, 0xFEE00000
        mov edx, 48             ; vector 48, sent to this one CPU
        ret
.none:  or eax, -1
        ret

; refuse: the brick running asked for what its manifest does not name: a message of
; type edi (al = 0) or interrupt line edi (al = 1). The bus loop says so once the brick
; returns. eax = -1.
refuse: mov [rf_kind], al
        mov [rf_what], edi
        mov eax, [current]
        mov [rf_who], eax
        mov byte [refused], 1
        or eax, -1
        ret

; refuse_say: say what was refused, as "refused: crash may not send a message of type 1".
refuse_say:
        mov byte [refused], 0
        cld
        lea rdi, [rf_line]
        lea rsi, [rf_txt]
        mov ecx, rf_txt_len
        rep movsb
        lea rsi, [brick_names]  ; the brick's name
        mov eax, [rf_who]
.find:  movzx ecx, byte [rsi]
        inc rsi
        test eax, eax
        jz .name
        add rsi, rcx
        dec eax
        jmp .find
.name:  rep movsb
        lea rsi, [rf_msg]
        mov ecx, rf_msg_len
        cmp byte [rf_kind], 0
        je .k
        lea rsi, [rf_irq]
        mov ecx, rf_irq_len
.k:     rep movsb
        mov eax, [rf_what]      ; the number, in decimal
        mov ecx, 10
        xor r8d, r8d
.dig:   xor edx, edx
        div ecx
        add edx, '0'
        push rdx
        inc r8d
        test eax, eax
        jnz .dig
.out:   pop rax
        stosb
        dec r8d
        jnz .out
        mov al, 10
        stosb
        lea rsi, [rf_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print
; fault_say: say on a line of its own that brick ecx broke or hung, and ", started
; again" if r8d is not 0. The base says it, so it is said even when the brick that
; runs the console is the one that broke.
fault_say:
        call screen_wake
        cld
        lea rdi, [fs_line]
        mov byte [rdi], 10
        mov dword [rdi + 1], 'bric'
        mov word [rdi + 5], 'k '
        add rdi, 7
        call brick_why
        mov al, 10
        stosb
        lea rsi, [fs_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

; screen_wake: the screen brick draws text again, over the picture a program shows:
; for a line the user must see. Without it a broken brick under the desktop looks like
; a machine that froze. The next picture a program shows takes the screen back.
screen_wake:
        push rax
        push rcx
        lea rax, [sc_off]
        call phys
        mov rcx, PHYS
        mov byte [rax + rcx], 0
        pop rcx
        pop rax
        ret

; brick_why: write brick ecx's name at rdi and, if the base unplugged it, why: " broke: CPU
; fault 6 at 0x..." or " hung at 0x...", then ", started again" if r8d is not 0. rdi =
; the end. For fault_say and the linux brick's /proc/bricks.
b_brick_why:
        push rbx
        cld
        mov ebx, ecx
        lea rsi, [brick_names]  ; a length byte, then the name
        xor edx, edx
.find:  movzx ecx, byte [rsi]
        inc rsi
        cmp edx, ebx
        je .name
        add rsi, rcx
        inc edx
        jmp .find
.name:  rep movsb
        test r8d, r8d
        jnz .why
        cmp byte [unplugged + rbx], 0
        je .out
.why:   mov eax, [unplug_why + rbx * 4]
        cmp eax, 256
        je .hung
        lea rsi, [bw_broke]
        mov ecx, bw_broke_len
        rep movsb
        xor ecx, ecx            ; the fault, in decimal
.dig:   xor edx, edx
        div dword [bw_ten]
        add edx, '0'
        push rdx
        inc ecx
        test eax, eax
        jnz .dig
.dout:  pop rax
        stosb
        dec ecx
        jnz .dout
        jmp .at
.hung:  mov dword [rdi], ' hun'
        mov byte [rdi + 4], 'g'
        add rdi, 5
.at:    mov dword [rdi], ' at '
        mov word [rdi + 4], '0x'
        add rdi, 6
        mov rdx, [unplug_at + rbx * 8]
        mov ecx, 16
.hex:   rol rdx, 4
        mov eax, edx
        and eax, 15
        add eax, '0'
        cmp eax, '9'
        jbe .d
        add eax, 'a' - '9' - 1
.d:     stosb
        dec ecx
        jnz .hex
        test r8d, r8d
        jz .out
        lea rsi, [bw_again]
        mov ecx, bw_again_len
        rep movsb
.out:   pop rbx
        ret
bw_broke:       db " broke: CPU fault "
bw_broke_len    equ $ - bw_broke
bw_again:       db ", started again"
bw_again_len    equ $ - bw_again
bw_ten:         dd 10

rf_txt: db "refused: "
rf_txt_len equ $ - rf_txt
rf_msg: db " may not send a message of type "
rf_msg_len equ $ - rf_msg
rf_irq: db " may not open interrupt line "
rf_irq_len equ $ - rf_irq

; power: reboot (edi = 0) or switch off (edi = 2). First the way ACPI's tables give: a
; laptop's firmware broke in its own call here, since it reads memory that was only its
; own until Brix OS started. UEFI's runtime services come last, for a machine with no tables.
b_power:
        cli
        mov ebp, edi
        call acpi_fadt          ; rdi = ACPI's fixed table
        test rdi, rdi
        jz .efi
        test ebp, ebp
        jnz .off
        mov edx, 0xCF9          ; start again: the reset port of most PCs, and its byte,
        mov al, 6               ; unless the table names another port and byte
        cmp dword [rdi + 4], 129
        jb .rst
        test dword [rdi + 112], 1 << 10
        jz .rst
        cmp byte [rdi + 116], 1 ; an I/O port
        jne .rst
        mov edx, [rdi + 120]
        mov al, [rdi + 128]
.rst:   out dx, al
        jmp .wait
.off:   call acpi_s5            ; eax, ecx = what to write to say "off"
        jc .efi
        mov esi, eax
        mov r8d, [rdi + 64]     ; the port that takes it
        test r8d, r8d
        jz .efi
        mov edx, r8d
        in ax, dx
        test al, 1              ; ACPI is on already, as UEFI leaves it
        jnz .slp
        mov edx, [rdi + 48]     ; else ask the firmware to switch it on
        test edx, edx
        jz .slp
        mov al, [rdi + 52]
        out dx, al
        mov edx, r8d
        mov r9d, 100000
.on:    in ax, dx
        test al, 1
        jnz .slp
        dec r9d
        jnz .on
.slp:   mov edx, r8d            ; as Linux writes it (acpi_hw_legacy_sleep): the port's
        in ax, dx               ; other bits stay as they are, the number goes in first,
        and eax, ~0x3C00        ; and "sleep now" in a second write. A Dell stayed on
        mov r9d, esi            ; when one write gave both and cleared the rest
        and r9d, 0x1C00
        or eax, r9d
        out dx, ax
        or eax, 1 << 13
        out dx, ax
        mov edx, [rdi + 68]     ; some machines have a second port
        test edx, edx
        jz .wait
        in ax, dx
        and eax, ~0x3C00
        and ecx, 0x1C00
        or eax, ecx
        out dx, ax
        or eax, 1 << 13
        out dx, ax
.wait:  mov ecx, 20000000       ; it takes a moment
.w:     pause
        dec ecx
        jnz .w
.efi:   mov edi, ebp
        lea rcx, [image]        ; the low addresses as UEFI left them, for its code there
        lea rax, [pdpt_low]
        sub rax, rcx
        add rax, [img_phys]
        or rax, 3
        mov [pml4], rax
        lea rax, [pd_low]
        sub rax, rcx
        add rax, [img_phys]
        or rax, 3
        mov [pdpt_low], rax
        mov rax, cr3
        mov cr3, rax
        mov ecx, edi
        xor edx, edx
        xor r8d, r8d
        xor r9d, r9d
        and rsp, -16
        sub rsp, 32
        mov rax, [efi_table]
        mov rax, [rax + 88]     ; runtime services
        call [rax + 104]        ; ResetSystem
.stuck: hlt
        jmp .stuck

; acpi_fadt: rdi = ACPI's fixed table (FACP) at PHYS, 0 if the firmware gave none.
; Changes rax, rcx and rsi.
acpi_fadt:
        mov rax, PHYS
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .no
        mov rsi, [rsi + rax + 24]       ; the XSDT lists the tables
        test rsi, rsi
        jz .no
        add rsi, rax
        mov ecx, [rsi + 4]
        sub ecx, 36
        jbe .no
        shr ecx, 3
        jz .no
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'FACP'
        je .r
        add rsi, 8
        dec ecx
        jnz .t
.no:    xor edi, edi
.r:     ret

; acpi_s5: rdi = the fixed table. eax and ecx = the words that switch the machine off,
; for its first and second port: the two numbers the DSDT names \_S5, each with the
; "sleep now" bit. CF if the DSDT has none. Changes rdx and rsi.
acpi_s5:
        mov rax, PHYS
        mov esi, [rdi + 40]     ; the DSDT, or its 64-bit address if there is one
        cmp dword [rdi + 4], 148
        jb .d
        mov rdx, [rdi + 140]
        test rdx, rdx
        cmovnz rsi, rdx
.d:     test rsi, rsi
        jz .no
        add rsi, rax
        cmp dword [rsi], 'DSDT'
        jne .no
        mov ecx, [rsi + 4]
        sub ecx, 36 + 16        ; so a find near the end reads nothing past it
        jbe .no
        add rsi, 36
.s:     cmp dword [rsi], '_S5_'
        jne .n
        cmp byte [rsi + 4], 0x12        ; a package
        je .f
.n:     inc rsi
        dec ecx
        jnz .s
.no:    stc
        ret
.f:     movzx eax, byte [rsi + 5]       ; its length takes 1 to 4 bytes
        shr eax, 6
        lea rsi, [rsi + rax + 7]        ; past the length and the count
        cld
        call .one
        mov edx, eax
        call .one
        mov ecx, eax
        mov eax, edx
        clc
        ret
.one:   lodsb                   ; a number: 0, 1, or 0x0A and a byte
        cmp al, 0x0A
        jne .v
        lodsb
.v:     and eax, 7
        shl eax, 10
        or eax, 1 << 13
        ret

; ---- Interrupts ----

; One 16-byte entry point per vector: 0-31 are CPU faults, 32-47 hardware lines, 48 a
; card's own message (MSI), which comes as line 16.
%macro STUB 1
%%s:
  %if !(%1 = 8 || (%1 >= 10 && %1 <= 14) || %1 = 17 || %1 = 21 || %1 = 29 || %1 = 30)
        push 0                  ; no error code from the CPU: push one
  %endif
        push %1
  %if %1 < 32
        jmp fault
  %else
        jmp irq
  %endif
        times 16 - ($ - %%s) db 0xcc
%endmacro
stubs:
%assign v 0
%rep 49
        STUB v
  %assign v v + 1
%endrep

idt_setup:
        lea rsi, [stubs]
        call idt_fill
        lidt [idtr]
        ret
; idt_fill: the CPU's 49 entries lead to the 16-byte ones at rsi. Changes rax rcx rsi rdi r8.
idt_fill:
        lea rdi, [idt]
        mov r8w, cs
        xor ecx, ecx
.e:     mov rax, rsi
        mov [rdi], ax
        mov [rdi + 2], r8w
        mov word [rdi + 4], 0x8E01      ; present, interrupt gate, on the interrupt stack
        shr rax, 16
        mov [rdi + 6], ax
        shr rax, 16
        mov [rdi + 8], rax
        add rdi, 16
        add rsi, 16
        inc ecx
        cmp ecx, 49
        jb .e
        ret

; The two 8259 chips: lines 0-15 become vectors 32-47, all off but the link between them.
pic_setup:
        mov al, 0x11
        out 0x20, al
        out 0xA0, al
        mov al, 32
        out 0x21, al
        mov al, 40
        out 0xA1, al
        mov al, 4
        out 0x21, al
        mov al, 2
        out 0xA1, al
        mov al, 1
        out 0x21, al
        out 0xA1, al
        mov al, 0xFB
        out 0x21, al
        mov al, 0xFF
        out 0xA1, al
                                ; on to apic_wire
; apic_wire: the CPU's local APIC passes the 8259's line on only if its LINT0 says so
; (ExtINT). Most firmware leaves it so; set it anyway, with the APIC on, so no firmware
; can keep the timer and the keyboard from us. Its own timer and error line go off, so
; nothing the firmware left running fires at a vector we have no entry for.
apic_wire:
        mov ecx, 0x1B           ; where the APIC is, and how it is on
        rdmsr
        bt eax, 11
        jnc .r                  ; switched off: the 8259 reaches the CPU straight
        bt eax, 10
        jc .x2
        and eax, 0xFFFFF000
        shl rdx, 32
        or rax, rdx
        mov rdx, PHYS
        add rax, rdx
        mov [apic_at], rax
%ifdef TEST
        mov dword [rax + 0x350], 0x10700 ; the test starts with LINT0 shut, as some firmware leaves it
%endif
        mov edx, [rax + 0xF0]
        mov dl, 39              ; a stray APIC interrupt comes as the 8259's own stray line 7
        or edx, 0x100           ; the APIC on
        mov [rax + 0xF0], edx
        mov dword [rax + 0x80], 0       ; no task priority
        mov dword [rax + 0x320], 0x10000 ; its timer off
        mov dword [rax + 0x370], 0x10000 ; its error line off
        mov dword [rax + 0x350], 0x700  ; LINT0: the 8259
        mov dword [rax + 0x360], 0x400  ; LINT1: NMI
.r:     ret
.x2:                            ; x2APIC: the same, through MSRs
        mov byte [apic_at], 1
%ifdef TEST
        mov ecx, 0x835
        mov eax, 0x10700
        xor edx, edx
        wrmsr
%endif
        mov ecx, 0x80F
        rdmsr
        mov al, 39
        or eax, 0x100
        wrmsr
        xor edx, edx
        lea rsi, [apic_x2]
.w:     mov ecx, [rsi]
        jrcxz .r
        mov eax, [rsi + 4]
        wrmsr
        add rsi, 8
        jmp .w
apic_x2: dd 0x808, 0, 0x832, 0x10000, 0x837, 0x10000, 0x835, 0x700, 0x836, 0x400, 0

; apic_wr, apic_rd: write eax to, or read eax from, the local APIC's register at offset
; ecx, by memory or by MSR as this CPU has it. Only once apic_wire has set apic_at.
b_apic_wr:
        push rdx
        mov rdx, [apic_at]
        cmp rdx, 1
        je .x2
        mov [rdx + rcx], eax
        pop rdx
        ret
.x2:    push rcx
        shr ecx, 4
        add ecx, 0x800
        xor edx, edx
        wrmsr
        pop rcx
        pop rdx
        ret
b_apic_rd:
        push rdx
        mov rdx, [apic_at]
        cmp rdx, 1
        je .x2
        mov eax, [rdx + rcx]
        pop rdx
        ret
.x2:    push rcx
        shr ecx, 4
        add ecx, 0x800
        rdmsr
        pop rcx
        pop rdx
        ret

; tick_want: a brick needs the timer within eax ms. The timer's period grows to tick_max
; ms when no brick asks for less; this cuts a longer one short at once. A TICK comes for
; each 10 ms that passed. Under 10 ms the timer brick says SOON when the time is up and
; no TICK is due; the period goes back to 10 ms or more by itself. With the PIT or the
; HPET ticking, the period is always 10 ms. Changes nothing.
b_tick_want:
        mov byte [tick_oth], 1  ; tick_own may not lengthen the period now
        cmp byte [tick_apic], 0
        je .r
        pushfq
        cli
        cmp eax, [tick_ask]
        jae .a
        mov [tick_ask], eax
.a:     cmp eax, [tick_step]
        jae .p
        push rax
        push rcx
        push rdx
        call tick_set
        pop rdx
        pop rcx
        pop rax
.p:     popfq
.r:     ret

; tick_own: the linux brick's own ask, eax ms from now; each new one replaces its last. So
; the period can grow again as soon as no program runs, with no interrupt in between: a
; program's short sleep costs one wake-up of the CPU, not three. When another brick asked
; since the last timer interrupt, it only cuts, as tick_want does. A TICK still comes
; within tick_max of the last one.
b_tick_own:
        cmp byte [tick_apic], 0
        je .r
        pushfq
        cli
        push rax
        push rcx
        push rdx
        push rbx
        mov ebx, eax
        cmp eax, 10             ; a program runs and the period is the shortest already:
        ja .ask                 ; the common case while the CPU is busy
        cmp dword [tick_step], 10
        jne .ask
        mov [tick_ask], eax
        jmp .done
.ask:   call tick_run
        mov ecx, [tick_max]
        sub ecx, [tick_due]
        sub ecx, eax            ; the last moment for the next TICK
        jns .m
        xor ecx, ecx
.m:     cmp ebx, ecx
        cmova ebx, ecx
        mov ecx, [tick_step]
        sub ecx, eax            ; what is left of the running period
        mov eax, ebx            ; in whole tens, 10 at least
        add eax, 9
        xor edx, edx
        mov ebx, 10
        div ebx
        imul eax, eax, 10
        cmp eax, ebx
        cmovb eax, ebx
        cmp byte [tick_oth], 0
        jne .cut
        mov [tick_ask], eax
        lea edx, [rcx + 10]     ; longer, but never for a program that runs (10 ms): its
        cmp eax, edx            ; asks come so often that the interrupt would never fire
        jg .set
.cut:   cmp eax, [tick_ask]
        jae .c
        mov [tick_ask], eax
.c:     cmp eax, ecx
        jge .done
.set:   call tick_set
.done:  pop rbx
        pop rdx
        pop rcx
        pop rax
        popfq
.r:     ret

; tick_gone: eax = the ms since the last TICK the timer sent. Changes nothing else.
b_tick_gone:
        xor eax, eax
        cmp byte [tick_apic], 0
        je .r
        pushfq
        cli
        push rcx
        push rdx
        call tick_run
        add eax, [tick_due]
        pop rdx
        pop rcx
        popfq
.r:     ret

; tick_run: eax = the ms gone of the running period, edx = the tenths of a count left over.
; Interrupts off. Changes rcx.
tick_run:
        mov ecx, 0x390
        call apic_rd            ; the counts left of it
        mov ecx, eax
        mov eax, [tick_step]
        push rcx
        call tick_cnts          ; of this many
        pop rcx
        mov edx, [tick_frac]    ; what the last cut left over
        sub rax, rcx
        jbe .none
        lea rax, [rax + rax * 4]
        add rax, rax            ; the counts gone, times 10,
        add rax, rdx
        xor edx, edx
        mov ecx, [tick_cnt]
        div rcx                 ; are this many ms
        ret
.none:  xor eax, eax
        ret

; tick_cnts: rax = the APIC timer's counts in eax ms. Changes rcx, rdx.
tick_cnts:
        mov eax, eax
        mov ecx, [tick_cnt]
        imul rax, rcx
        xor edx, edx
        mov ecx, 10
        div rcx
        ret

; tick_set: the timer's period becomes eax ms (1 at least) from now. What
; has passed of the running period goes to tick_due, so no time is lost. Interrupts off.
; When the running period has just ended and its interrupt waits, that one comes first.
; Changes rax, rcx, rdx.
b_tick_set:
        push rax
        call .due
        pop rax
        jnz .r
        test eax, eax
        jnz .w
        inc eax
.w:     push rax
        call tick_run
        mov [tick_frac], edx
        add [tick_due], eax
        pop rax
        mov [tick_step], eax
        call tick_cnts
        mov ecx, 0x380
        call apic_wr
        call .due               ; it ended in the moment between: its interrupt would add
        jz .r                   ; the new period's ms, which have not passed, so that one
        mov byte [tick_skip], 1 ; adds nothing. tick_due itself never goes below 0: a
.r:     ret                     ; reader with interrupts off took that for 49 days
.due:   mov ecx, 0x210          ; the interrupts that wait, from 32 on: 32 is the timer
        call apic_rd
        test al, 1
        ret

; A hardware line fired: say so with an IRQ message, and tell the 8259 we heard it. The
; timer's tick may come from the APIC's own timer instead (tick_apic); then tell the APIC.
irq:    push rax
        push rcx
        push rdx
        push rsi
        push rdi
        push r8
        push r9
        push r10
        push r11
        mov esi, [rsp + 72]
        sub esi, 32
        lea rax, [irq_cnt]      ; count it by line, for /proc/interrupts
        inc dword [rax + rsi * 4]
        mov edi, IRQ
        call post
        test esi, esi
        jz .tm
        cmp esi, 16
        je .msi
        mov eax, 10             ; a device spoke: the bricks get their next tick soon
        call tick_want
        jmp .pic
.msi:   mov ecx, 0xB0           ; a card's own message came through the APIC, not the
        xor eax, eax            ; 8259: tell the APIC we heard it. Its brick asks for a
        call apic_wr            ; tick itself if it wants one
        jmp .t
.tm:    xor eax, eax            ; the timer: this many ms have passed, or none if
        xchg al, [tick_skip]    ; tick_set counted them already
        dec eax
        and eax, [tick_step]
        add [tick_due], eax
        inc dword [tick_irqs]
        cmp byte [tick_apic], 0
        je .pic
        mov ecx, 0xB0
        xor eax, eax
        call apic_wr
        jmp .t
.pic:   mov al, 0x20
        cmp esi, 8
        jb .m
        out 0xA0, al
.m:     out 0x20, al
.t:     test esi, esi           ; the timer: count where it found the CPU, for /proc/stat
        jnz .back
        mov eax, [tick_step]    ; a long tick counts as the 10 ms ticks it stands for,
        add eax, [tick_wr]      ; a short one waits until 10 ms have come together
        xor edx, edx
        mov ecx, 10
        div ecx
        mov [tick_wr], edx
        mov ecx, eax
        add [cpu_ticks], rcx
        lea rax, [bus_loop.nap]
        cmp [rsp + 88], rax     ; asleep in the loop, after HLT
        je .idle
        lea rax, [bus_loop.mwnap]
        cmp [rsp + 88], rax     ; or after MWAIT
        jne .u
.idle:  add [cpu_idle], rcx
.u:     test byte [rsp + 95], 0x80      ; in a program: a low address, not the base's
        jnz .k
        add [cpu_user], rcx
        mov dword [wd_ticks], 0         ; a program runs, so its brick is not stuck
        jmp .h
.k:     cmp dword [current], 0          ; in a brick: has it run too long?
        jl .h
        add [wd_ticks], ecx
        cmp dword [wd_ticks], WD_TICKS
        jae hung
.h:     cmp qword [tick_hook], 0        ; and a brick may take the CPU back from a program
        je .back
        call [tick_hook]
.back:  pop r11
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

; A CPU fault. In a brick: unplug it, report it, go on. In the base: stop.
; A brick that set catchers[its number] handles its own faults there instead.
fault:  cmp qword [rsp], 18     ; a machine check: the CPU itself found a fault
        je mcheck
        test byte [rsp + 24], 3 ; in ring 3, at a high address: a brick there, which
        jz .r0                  ; calls a door, comes back, or broke
        test byte [rsp + 23], 0x80
        jz .r0
        cmp byte [r3_in], 0     ; only while a brick runs there: a Linux program that
        jne r3_trap             ; jumps to a high address is no brick
.r0:    cmp qword [rsp], 14     ; a page fault: a brick may give the page and go on
        jne .go
        cmp qword [pf_hook], 0
        je .go
        jmp [pf_hook]
.go:    mov [fault_rax], rax    ; a program's rax and rcx, which the lines below change,
        mov [fault_rcx], rcx    ; for its own handler (the linux brick's signals)
        mov eax, [current]      ; stack: fault number, error code, address
        test eax, eax
        js .base
        mov rcx, [catchers + rax * 8]
        test rcx, rcx
        jz .unplug
        jmp rcx
.unplug:
        call r3_out             ; a fault in ring 0 while a brick's tables were in use
        mov eax, [current]      ; (its syscall instruction lands in the linux brick)
        mov esi, [rsp]
        mov rcx, [rsp + 16]
.out:   mov byte [unplugged + rax], 1   ; eax = the brick, esi = why, rcx = where
        mov [unplug_why + rax * 4], esi ; kept, for the linux brick's /proc/bricks
        mov [unplug_at + rax * 8], rcx
        mov dword [current], -1         ; so the watchdog does not count the loop's naps
        lea rsp, [stack_top]
        mov ebx, eax
        xor r8d, r8d                    ; c = 1 if it is started again
        shl eax, 5
        test byte [manifests + rax + 20], RESTART
        jz .post
        cmp byte [restarts + rbx], 3    ; three times at most, so a brick that always
        jae .post                       ; breaks stays out
        inc byte [restarts + rbx]
        inc r8d
.post:  mov r12d, r8d
        mov ecx, ebx
        call fault_say                  ; the base says it: the brick that runs the
        mov r8d, r12d                   ; console may be the one that broke
        mov esi, [unplug_why + rbx * 4]
        mov rcx, [unplug_at + rbx * 8]
        mov edi, FAULT
        mov edx, ebx
        call post
        test r8d, r8d
        jz .on
        call wall                       ; its memory may be written
        mov rdi, [brick_mem + rbx * 8]  ; started again: its memory back to zeros, as
        mov rcx, [brick_mem + rbx * 8 + 8]      ; at boot,
        sub rcx, rdi
        xor eax, eax
        cld
        rep stosb
        mov byte [unplugged + rbx], 0
        mov [current], ebx              ; then START, for it alone
        mov dword [wd_ticks], 0
        sti
        lea rdi, [start_msg]
        call brick_call
.on:    sti                             ; the message it broke on goes on to the bricks
        jmp bus_loop.skip               ; after it: ebx is still the brick that broke

.base:  cli
        cmp byte [base_down], 0 ; broke again while it said so: stop at once
        jne .stop
        mov byte [base_down], 1
        mov r12d, [rsp]         ; the fault, and where
        mov r13, [rsp + 16]
        lea rsp, [stack_top]
        cld
        lea rsi, [base_broke]   ; the line, in memory the base may write
        lea rdi, [base_line]
        mov ecx, base_broke_len + 1
        rep movsb
        lea rdi, [base_line + base_at - base_broke]     ; "NN at 0x................"
        mov rdx, r12
        shl rdx, 56
        mov ecx, 2
        call .hex
        add rdi, 6
        mov rdx, r13
        mov ecx, 16
        call .hex
        lea r12, [base_line]
        mov r13d, base_broke_len
.tell:  mov rsi, r12            ; r12 = the line, ending in a 0, r13d = its length
        mov edx, 0x3F8
.say:   lodsb
        test al, al
        jz .show
        out dx, al
        jmp .say
.show:  cmp qword [fb_base], 0  ; on the screen too: a laptop has no serial port. The
        je .stop                ; screen brick draws it, called from here
        call screen_wake
        mov ebx, screen_id
        mov [current], ebx
        call wall
.chunk: mov ecx, 24
        cmp r13d, ecx
        cmovb ecx, r13d
        mov dword [msg], TEXT
        mov [msg + 4], ecx
        mov rax, [r12]
        mov [msg + 8], rax
        mov rax, [r12 + 8]
        mov [msg + 16], rax
        mov rax, [r12 + 16]
        mov [msg + 24], rax
        add r12, rcx
        sub r13d, ecx
        lea rdi, [msg]
        call [bricks + rbx * 8]
        test r13d, r13d
        jnz .chunk
.stop:  cli
        hlt
        jmp .stop
.hex:   rol rdx, 4              ; ecx hex digits of rdx, from its top, to rdi
        mov eax, edx
        and eax, 15
        add eax, '0'
        cmp eax, '9'
        jbe .hd
        add eax, 'a' - '9' - 1
.hd:    stosb
        dec ecx
        jnz .hex
        ret

; mc_setup: let the CPU raise a machine check as fault 18. Without it the CPU just stops
; when it finds broken hardware, or a register read from a part that is switched off,
; and a laptop then only blinks its fault light.
mc_setup:
        push rbx
        mov eax, 1
        cpuid
        pop rbx
        and edx, 1 << 7 | 1 << 14       ; machine check, and its banks
        cmp edx, 1 << 7 | 1 << 14
        jne .r
        mov rax, cr4
        bts rax, 6
        mov cr4, rax
.r:     ret

; mcheck: a machine check came. Say which bank of the CPU reported it and the bank's
; status word, on the serial line and the screen, and stop: nothing after it is safe.
mcheck: cli
        cmp byte [base_down], 0
        jne fault.stop
        mov byte [base_down], 1
        lea rsp, [stack_top]
        cld
        lea rsi, [mc_text]
        lea rdi, [mc_line]
        mov ecx, mc_len + 1
        rep movsb
        mov ecx, 0x179          ; how many banks there are
        rdmsr
        movzx r8d, al
        xor r9d, r9d
.bank:  cmp r9d, r8d            ; the first bank with its "valid" bit set
        jae .say
        lea ecx, [r9 * 4 + 0x401]
        rdmsr
        bt edx, 31
        jc .got
        inc r9d
        jmp .bank
.got:   shl rdx, 32
        mov eax, eax
        or rdx, rax
        mov r10, rdx
        lea rdi, [mc_line + mc_bank - mc_text]
        mov rdx, r9
        shl rdx, 56
        mov ecx, 2
        call fault.hex
        lea rdi, [mc_line + mc_stat - mc_text]
        mov rdx, r10
        mov ecx, 16
        call fault.hex
.say:   lea r12, [mc_line]
        mov r13d, mc_len
        jmp fault.tell

; hung: the timer found one brick running for WD_TICKS ticks, with no program running
; for it: a loop that never ends, or hardware that never answers. Unplug it like a
; brick that broke, with 256 as the fault, so the rest runs on.
hung:   call r3_out
        mov eax, [current]
        mov esi, 256
        mov rcx, [rsp + 88]             ; where it was
        jmp fault.out

; files_load: rbx = UEFI's boot services. Read \files from the disk we booted from into
; memory UEFI marks as ours (files_at, files_n bytes). No such file: files_n stays 0.
; Then the same for \brixmap (map_at, map_n): where the nvme brick's files' place is.
files_load:
        push r12
        push r13
        push r14
        lea r12, [files_name]
        lea r13, [files_at]
        lea r14, [files_n]
        call file_load
        lea r12, [map_name]
        lea r13, [map_at]
        lea r14, [map_n]
        call file_load
        cmp qword [map_n], 0
        jne .store
        lea r12, [map_old]              ; a boot disk written before 0.0.343
        call file_load
.store: lea r12, [store_name]
        lea r13, [store_at]
        lea r14, [store_n]
        call file_load
        cmp qword [store_n], 0
        jne .done
        lea r12, [store_old]
        call file_load
.done:
        pop r14
        pop r13
        pop r12
        ret
; file_load: the file named at r12 (UTF-16), into new memory: its address to [r13], its
; size to [r14], which stays 0 if there is no such file. UEFI keeps r12 to r14.
file_load:
        push rbp
        mov rbp, rsp
        sub rsp, 48
        and rsp, -16
        mov rcx, [efi_handle]
        lea rdx, [li_guid]
        lea r8, [fl_p]
        call [rbx + 152]        ; HandleProtocol: how we were loaded
        test rax, rax
        jnz .r
        mov rax, [fl_p]
        mov rcx, [rax + 24]     ; the disk we came from
        lea rdx, [sfs_guid]
        lea r8, [fl_p]
        call [rbx + 152]        ; HandleProtocol: its file system
        test rax, rax
        jnz .r
        mov rcx, [fl_p]
        lea rdx, [fl_root]
        call [rcx + 8]          ; OpenVolume
        test rax, rax
        jnz .r
        mov rcx, [fl_root]
        lea rdx, [fl_file]
        mov r8, r12
        mov r9d, 1              ; for reading
        mov qword [rsp + 32], 0
        call [rcx + 8]          ; Open
        test rax, rax
        jnz .root
        mov rcx, [fl_file]
        mov rdx, -1
        call [rcx + 56]         ; SetPosition: the end
        mov rcx, [fl_file]
        mov rdx, r14
        call [rcx + 48]         ; GetPosition: its size
        mov rcx, [fl_file]
        xor edx, edx
        call [rcx + 56]         ; SetPosition: back to the start
        mov r8, [r14]
        add r8, 0xFFF
        shr r8, 12
        xor ecx, ecx            ; any pages
        mov edx, 2              ; EfiLoaderData, which no brick takes as free
        mov r9, r13
        call [rbx + 40]         ; AllocatePages
        test rax, rax
        jnz .no
        mov rcx, [fl_file]
        mov rdx, r14
        mov r8, [r13]
        call [rcx + 32]         ; Read
        test rax, rax
        jz .close
.no:    mov qword [r14], 0
.close: mov rcx, [fl_file]
        call [rcx + 16]         ; Close
.root:  mov rcx, [fl_root]
        call [rcx + 16]
.r:     mov rsp, rbp
        pop rbp
        ret

%include "next.asm"

; ---- The base's data ----
li_guid:                        ; EFI_LOADED_IMAGE_PROTOCOL
        dd 0x5B1B31A1
        dw 0x9562, 0x11d2
        db 0x8E, 0x3F, 0x00, 0xA0, 0xC9, 0x69, 0x72, 0x3B
sfs_guid:                       ; EFI_SIMPLE_FILE_SYSTEM_PROTOCOL
        dd 0x964E5B22
        dw 0x6459, 0x11d2
        db 0x8E, 0x39, 0x00, 0xA0, 0xC9, 0x69, 0x72, 0x3B
files_name:
        dw __utf16__('\files'), 0
map_name:
        dw __utf16__('\brixmap'), 0
store_name:
        dw __utf16__('\brixstore'), 0
map_old:
        dw __utf16__('\slopmap'), 0
store_old:
        dw __utf16__('\slopstore'), 0
gop_guid:
        dd 0x9042a9de
        dw 0x23dc, 0x4a38
        db 0x96, 0xfb, 0x7a, 0xde, 0xd0, 0x80, 0x51, 0x6a
gdtr:   dw 55
        dq gdt
idtr:   dw 49 * 16 - 1
        dq idt
start_msg:      times 32 db 0   ; START, as the base hands it to a brick started again
swap_msg:       dd SWAP         ; SWAP, to a brick swapped in with its memory kept
                times 28 db 0
sw_text:        db "base: brick  swapped in", 10
base_broke:
        db 13, 10, "Brix OS: the base broke: CPU fault 0x"
base_at:
        db "00 at 0x0000000000000000. Hold the power key to switch off.", 13, 10
base_broke_len  equ $ - base_broke
        db 0
mc_text:
        db 13, 10, "Brix OS: machine check, bank 0x"
mc_bank:
        db "00, status 0x"
mc_stat:
        db "0000000000000000. Hold the power key to switch off.", 13, 10
mc_len  equ $ - mc_text
        db 0

; ---- The doors: the only way from a brick into the base ----
; A brick calls the base through these short jumps, each through a place in doors. A base
; that takes over while Brix OS runs writes its own routines there, and every brick, with
; its code unchanged, calls the new one. So this part (base_keep to base_keep_end) stays
; where it is as long as Brix OS runs, with the tables bricks read and the CPU's segments.
; test/doors.py checks that no brick goes around it. New doors go last. A door costs one
; jump.
%macro DOORS 0
        DOOR print, b_print
        DOOR print_out, b_print_out
        DOOR send, b_send
        DOOR pci, b_pci
        DOOR phys, b_phys
        DOOR irq_on, b_irq_on
        DOOR msi_on, b_msi_on
        DOOR tick_want, b_tick_want
        DOOR tick_own, b_tick_own
        DOOR tick_gone, b_tick_gone
        DOOR tick_set, b_tick_set
        DOOR apic_rd, b_apic_rd
        DOOR apic_wr, b_apic_wr
        DOOR brick_swap, b_brick_swap
        DOOR brick_why, b_brick_why
        DOOR power, b_power
        DOOR fault_go, fault.go         ; a fault that is not the linux brick's own goes on
        DOOR fault_unplug, fault.unplug ; and one that is the brick's end
        DOOR swap_gap, b_swap_gap
        DOOR pci_own, b_pci_own
        DOOR pci_put, b_pci_put
        DOOR window, b_window
        DOOR nap, b_nap
        DOOR bootfile, b_bootfile
%endmacro
%ifdef BASE_AT
        align 8, db 0
new_doors:
%macro DOOR 2
        dq %2
%endmacro
        DOORS
        times 32 - ($ - new_doors) / 8 dq 0
%unmacro DOOR 2
new_end:
section .bss
%else
%ifdef TEST
        align 8, db 0           ; the test has base_keep off the 8-byte line
        db 0
%endif
base_keep:
        align 8, db 0
doors:
%macro DOOR 2
doors_%1: dq %2
%endmacro
        DOORS
        times 32 - ($ - doors) / 8 dq 0         ; room for more
%unmacro DOOR 2
%macro DOOR 2
        align 8
%1:     jmp [doors_%1]
%endmacro
        DOORS
        times 32 * 8 - ($ - print) db 0xCC
%unmacro DOOR 2
        align 16, db 0          ; a descriptor across a cache line makes the CPU's write of
gdt:    dq 0                    ; its accessed bit a split lock, which KVM traps (0.0.48)
        dq 0x00AF9B000000FFFF   ; 0x08: 64-bit code
        dq 0x00CF93000000FFFF   ; 0x10: data
        dq 0, 0                 ; 0x18: the task segment, filled in at boot
        dq 0x00CFF3000000FFFF   ; 0x28: programs' data, ring 3
        dq 0x00AFFB000000FFFF   ; 0x30: programs' code, ring 3
                                ; each accessed bit is set already, so the CPU never
                                ; writes this table, which is read-only after boot
bricks:                         ; every brick's handler, in bricks.inc order
%macro BRICK 1-2 0
        dq %1
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

manifests:                      ; each brick's manifest: the types it hears, the types it
%macro BRICK 1-2 0              ; sends, the interrupt lines it may open, and RESTART if
        dq %1_hears, %1_sends                   ; bricks.inc says so
        dd %1_lines, %2, 0, 0
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

brick_names:                    ; a length byte, then the name
%macro BRICK 1-2 0
  %defstr _name %1
  %strlen _len _name
        db _len, _name
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

brick_mem:                      ; where each brick's memory starts, then where the last ends
%macro BRICK 1-2 0
        dq %1_mem
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0
        dq bricks_end
base_keep_end:

; ---- The bricks ----
%macro BRICK 1-2 0
  %defstr _name %1
  %strcat _file "bricks/", _name, ".asm"
section .bss align=0x200000     ; aligned as the image is, so alignb below is too
%ifidn %1, linux
        alignb 0x200000         ; linux's 839 pages start on a 2 MiB line and end on one,
%elifdef AFTER_BIG              ; so wall_set moves most of them in two writes
        alignb 0x200000
%else
        alignb 4096             ; on pages of its own, which wall opens and closes
%endif
  %undef AFTER_BIG
%1_mem:
%if (%2) & RING3
        resb R3_STACK           ; its stack, with the message it is handed on top
%endif
section .text
%if (%2) & RING3
        align 4096, db 0xCC     ; its code on pages of its own, which ring 3 may run
%endif
%1_text:
  %include _file
%1_text_end:                    ; for tools/swap: where its code ends
%if (%2) & RING3
        align 4096, db 0xCC
%endif
section .bss
        alignb 4096
        resb SWAP_SLACK         ; room to grow, for a brick swapped in
section .text
%ifidn %1, linux
  %define AFTER_BIG
%endif
%endmacro
%include "bricks.inc"
%unmacro BRICK 1-2 0

%include "font.inc"

        align 0x1000, db 0
code_end:

section .bss
%ifdef AFTER_BIG
        alignb 0x200000         ; linux came last
%else
        alignb 4096
%endif
  %undef AFTER_BIG
bricks_end:                     ; the bricks' memory ends here, the base's starts
%endif
; What the base knows while it runs, up to base_state_end. A base that takes over finds
; it all here, so nothing in it may move: new variables go at its end, in the room there.
base_state:
efi_handle:     resq 1
efi_table:      resq 1
gop:            resq 1
files_at:       resq 1          ; \files from the boot disk: its physical address
files_n:        resq 1          ; and size, 0 if there was none
map_at:         resq 1          ; \brixmap from the boot disk, the same way: where the
map_n:          resq 1          ; nvme brick's files' place is on the laptop's own disk
store_at:       resq 1          ; \brixstore: where that disk's store is, the file both
store_n:        resq 1          ; Linux and Brix OS keep mail and messages in
fl_p:           resq 1
fl_root:        resq 1
fl_file:        resq 1
fb_base:        resq 1          ; the screen's memory, 0 if there is no screen
acpi_rsdp:      resq 1          ; where ACPI's tables start (physical), 0 for none
fb_w:           resd 1          ; pixels across
fb_h:           resd 1          ; pixels down
fb_pitch:       resd 1          ; pixels from one line to the next
fb_fmt:         resd 1          ; 0: red in the low byte, 1: blue in the low byte
mm_size:        resq 1          ; bytes in the memory map
mm_key:         resq 1
mm_dsize:       resq 1          ; bytes per memory map entry
mm_ver:         resq 1
q_head:         resd 1
q_tail:         resd 1
q_lost:         resd 1          ; messages dropped on a full queue
current:        resd 1          ; the brick running now, -1 for the base
wall_open:      resd 1          ; the brick whose memory may be written, -1 for none
wd_ticks:       resd 1          ; ticks the brick running now has run, for hung
rf_who:         resd 1          ; the brick the base refused something,
rf_what:        resd 1          ; the message type or interrupt line it asked for,
rf_kind:        resb 1          ; 0 for a message, 1 for a line,
refused:        resb 1          ; and 1 until the bus loop has said so
rf_line:        resb 96         ; what refuse_say says
fs_line:        resb 96         ; and fault_say
base_down:      resb 1          ; the base broke, and says so
base_line:      resb base_broke_len + 25       ; what it says, with the fault filled in
mc_line:        resb mc_len + 1         ; and what a machine check says
unplugged:      resb NBRICKS    ; 1 for a brick that broke
restarts:       resb NBRICKS    ; the times it was started again
        alignb 8
klog_end:       resq 1          ; the bytes ever put in the log
klog:           resb KLOG       ; the last of them, at klog_end modulo KLOG
        alignb 8
unplug_at:      resq NBRICKS    ; where it was when it broke
unplug_why:     resd NBRICKS    ; the CPU fault, or 256 if it hung
catchers:       resq NBRICKS    ; where a brick catches its own faults, 0 for none
pf_hook:        resq 1          ; a brick that gives memory on a page fault (it goes on
                                ; to fault.go when the fault is not its own), 0 for none
tick_hook:      resq 1          ; a brick called on each timer tick, interrupts off, 0 for none
img_phys:       resq 1          ; the physical address of image
cpu_ticks:      resq 1          ; timer ticks (10 ms) since boot,
cpu_idle:       resq 1          ; those that found the CPU asleep,
cpu_user:       resq 1          ; and those that found it in a program
apic_at:        resq 1          ; the local APIC: 0 none, 1 by MSR (x2APIC), else its address
tick_apic:      resb 1          ; 1 once the timer brick lets the APIC's own timer tick
tick_oth:       resb 1          ; 1: a brick other than linux asked since the last timer interrupt
tick_skip:      resb 1          ; 1: the timer interrupt that waits adds no ms (see tick_set)
                alignb 4
tick_step:      resd 1          ; the timer's period now, in ms: 10, or more while all is quiet
tick_wr:        resd 1          ; ms of short periods that no 10 ms tick has counted yet
tick_max:       resd 1          ; the longest period it may have (/dev/tick; 500 at start): 10 keeps it fixed
tick_ask:       resd 1          ; the shortest wait a brick asked for since the last tick
tick_due:       resd 1          ; ms that passed and are not sent as TICKs yet
tick_cnt:       resd 1          ; the APIC timer's counts in 10 ms
tick_frac:      resd 1          ; what a cut period left over, in tenths of a count
tick_irqs:      resd 1          ; how often the timer has woken the CPU
irq_cnt:        resd 17         ; how often each line has fired: 0 to 15, and a card's own
mw_hint:        resd 1          ; what MWAIT is told: the deepest C-state
mw_on:          resb 1          ; 1 when the CPU has MWAIT
mw_line:        resb 48         ; what mw_say says
tss:            resb 104
fault_rax:      resq 1          ; rax and rcx when the last fault came
fault_rcx:      resq 1
swap_hdr:       resq 1          ; the header of the brick that waits to take over, else 0
swap_due:       resd 1          ; that brick plus 1, 0 for none
sw_line:        resb 48         ; what swap_say says
        alignb 8
msg:            resb 32         ; the message being handed out
msg2:           resb 32         ; and the line boot_show hands out meanwhile
booted:         resb 1          ; 1 once START has been to every brick
trial:          resb 1          ; 1 while a new base is on trial
        alignb 8
tr_doors:       resq 32         ; then the old base's doors
        alignb 8                ; swap_gap looks for addresses up to here
swap_at:        resq 1          ; the gap it gave last, 0 once a brick took it
swap_left:      resd 1          ; and that gap's bytes
        alignb 8
swap_slots:     resq SWAP_SLOTS ; the bricks in the swap room: start and bytes (dd each), 0 for none
tr_new:         resq 1          ; the new base's 49 entries,
tr_lo:          resq 1          ; and where its code starts
tr_hi:          resq 1          ; and ends
tr_now:         resq 10         ; trial_in: the registers as they came,
tr_regs:        resq 10         ; and those of the interrupt the new base has in hand,
tr_copy:        resq 6          ; its frame,
tr_frame:       resq 1          ; where that was,
tr_to:          resq 1          ; and the entry to go on with
tr_rip:         resq 1          ; where the new base broke
                resd 1
tr_why:         resd 1          ; and why: the CPU fault, or 256 if it hung
tr_vec:         resd 1          ; the number of the interrupt it has in hand
tr_ms:          resd 1          ; how long the trial has lasted
tr_stuck:       resd 1          ; how long the new base has left the same message lying
tr_head:        resd 1          ; and which
tr_line:        resb 96
pr_on:          resb 1          ; 1: the loop times each brick's messages (/dev/probe)
        alignb 8
pr_type:        resd 1          ; the type of the message it times now
                resd 1
pr_t:           resq 1          ; and when that brick was called (TSC)
pr_brick:       resq 3 * 32     ; per brick: messages, TSC ticks, the most one took
pr_kind:        resq 2 * 40     ; per message type: messages, TSC ticks
own_slot:       resd 2 * 32     ; per brick: the two cards it owns (pci_own), slot + 1
win_phys:       resq 32         ; per brick: where its window's registers are,
win_n:          resd 32         ; and how many pages of them
win_for:        resd 1          ; the brick whose window shows now, + 1
r3_start:       resb 1          ; 1: the brick in ring 3 handles START
                alignb 8
r3_way:         resq 1          ; where the brick in ring 3 returns to: the r3_back of the base that called it
; next.asm's, all of them used only before we leave UEFI
nx_buf:         resq 1          ; a page for one sector,
nx_img:         resq 1          ; and the image as read
nx_bio:         resq 1          ; the disk
nx_list:        resq 1          ; all disks,
nx_count:       resq 1          ; and how many
nx_head:        resq 1          ; the head's sector on the disk
nx_new:         resq 1          ; the image as UEFI loaded it
nx_dev:         resq 1          ; the disk we came from
nx_pass:        resb NX_PASS    ; what the new image is given: a word, then files_at to store_n
nx_crc:         resd 1
nx_own:         resb 1          ; 1: do not look
        alignb 8
%if NBRICKS > 32
  %error "pr_brick has room for 32 bricks"
%endif
base_state_end:
%ifdef BASE_AT
        resb OLD_ROOM - OLD_STATE - ($ - base_state)
%else
        resb SWAP_SLACK         ; room for more. The big tables below never change shape
%endif
        alignb 4096
swap_room:      resb SWAP_ROOM  ; bricks swapped in; swap_gap finds where the next one fits
        alignb 4096
pml4:           resq 512        ; our page tables
pdpt_low:       resq 512
pdpt_high:      resq 512
pdpt_phys:      resq 512
pd_high:        resq 512
pt_high:        resq 512 * IMG_MAX
pd_low:         resq 512
r3_pml4:        resq 512        ; the tables a brick in ring 3 runs on (r3_go)
r3_regs:        resq 15         ; its registers, rax rbx rcx rdx rsi rdi rbp r8 to r15
r3_rip:         resq 1          ; where it goes on
r3_rsp:         resq 1          ; and its stack
r3_ksp:         resq 1          ; the base's stack, where r3_call left it
r3_dest:        resq 1          ; the door it goes through
r3_main:        resq 1          ; the CPU's usual tables (CR3)
r3_fs:          resq 1          ; and FS's base, which a brick in ring 3 could change
r3_in:          resq 1          ; 1 while it runs in ring 3 on r3_pml4 (a byte)
queue:          resb Q_LEN * 32
idt:            resb 49 * 16
mm_buf:         resb MM_MAX
irq_stack:      resb 16384
irq_stack_top:
stack:          resb 65536
stack_top:
        alignb 0x1000
image_end:
