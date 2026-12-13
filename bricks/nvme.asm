; nvme: the laptop's own disk, an NVMe one. It only reads: a DISK message that asks it
; to write gets DONE with n = 1. At START it only notes where the disk is; the quiet
; brick may then put it to sleep. The first DISK for DK_NVME wakes the disk and its port,
; starts the controller with two small queues (one for setup, one for reads) and reads
; the disk's size; that takes about half a second, once. A read goes in steps of 64 KiB
; at most. One request at a time. Idle, it does nothing.
NV_STEP equ 65536               ; the most one command reads
NV_WAIT equ 1000                ; TICKs to wait for the disk before giving up (10 s)
NV_MMIO equ 0xFFFF828000000000  ; where the disk's registers show

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
nvme_hears equ bit(START) | bit(DISK) | bit(TICK)
nvme_sends equ bit(DONE) | bit(TEXT)
nvme_lines equ 0
nvme:   push rbx
        push r12
        mov r12, [nv_regs]
        call .do
        pop r12
        pop rbx
        ret
.do:    mov eax, [rdi]
        cmp eax, TICK
        je .tick
        cmp eax, DISK
        je nv_ask
        cmp eax, START
        je nv_start
        ret
.tick:  cmp byte [nv_busy], 0
        je .r
        dec dword [nv_n]        ; a wait runs: is it over?
        jz .go
        mov eax, 10
        jmp tick_want
.go:    jmp [nv_go]
.r:     ret

; nv_start: note where the disk is (bus * 32 + slot, as pci takes it), and the port on
; bus 0 that leads to its bus. Nothing is written to either.
nv_start:
        xor ebx, ebx
.slot:  mov ecx, 8
        call pci
        shr eax, 8
        cmp eax, 0x010802       ; a disk, solid state, NVMe
        je .found
        inc ebx
        cmp ebx, 32 * 256
        jb .slot
        ret
.found: mov [nv_dev], ebx
        mov dword [nv_port], -1
        mov byte [nv_have], 1
        mov r8d, ebx
        shr r8d, 5              ; its bus
        jz .r
        xor ebx, ebx
.br:    mov ecx, 0x0C
        call pci
        shr eax, 16
        and al, 0x7F
        cmp al, 1               ; a bridge
        jne .next
        mov ecx, 0x18
        call pci
        movzx eax, ah           ; the bus right under it
        cmp eax, r8d
        jne .next
        mov [nv_port], ebx
        ret
.next:  inc ebx
        cmp ebx, 32
        jb .br
.r:     ret

; nv_ask: a DISK message. If it is for this disk, start the read.
nv_ask: mov eax, [rdi + 4]
        mov ecx, eax
        shr ecx, 1
        cmp ecx, DK_NVME
        jne nvme.r
        test al, 1              ; a write: never
        jnz nv_no
        cmp byte [nv_have], 0
        je nv_no
        cmp byte [nv_busy], 0
        jne nv_no
        mov rax, [rdi + 8]
        mov [nv_lba], rax
        mov rax, [rdi + 16]
        mov [nv_mem], rax
        mov eax, [rdi + 24]
        test eax, 511           ; whole sectors only
        jnz nv_no
        mov [nv_left], eax
        mov byte [nv_busy], 1
        cmp byte [nv_up], 0
        jne nv_io
        cmp dword [nv_port], 0  ; first the port: the disk does not answer behind a
        jl nv_dev0              ; sleeping one
        mov ebx, [nv_port]
        call nv_d0
        lea rax, [nv_dev0]
        mov ecx, 30             ; 0.3 s for the link to come up
        jmp nv_later
nv_no:  mov esi, 1
nv_say: mov byte [nv_busy], 0
        mov edi, DONE
        mov edx, DK_NVME
        jmp send
nv_fail:
        mov byte [nv_up], 0     ; the next request starts the controller anew
        jmp nv_no

; nv_later: go on at rax after ecx TICKs.
nv_later:
        mov [nv_go], rax
        mov [nv_n], ecx
        mov eax, 10
        jmp tick_want

; nv_again: go on at rax at the next TICK, unless the disk has taken too long.
nv_again:
        dec dword [nv_to]
        jz nv_fail
        mov ecx, 1
        jmp nv_later

; nv_d0: wake the card in slot ebx (power state D0), if it can sleep. Changes rax rcx rdx r8.
nv_d0:  mov ecx, 4
        call pci
        bt eax, 20              ; it has a list of abilities
        jnc .r
        mov ecx, 0x34
        call pci
        movzx r8d, al
.cap:   and r8d, 0xFC
        jz .r
        mov ecx, r8d
        call pci
        cmp al, 1               ; power management
        je .pm
        shr eax, 8
        movzx r8d, al
        jmp .cap
.pm:    lea ecx, [r8 + 4]
        call pci
        and eax, ~3
        out dx, ax
.r:     ret

; nv_dev0: the port is awake. Wake the disk, then let it reach memory and find its registers.
nv_dev0:
        mov ebx, [nv_dev]
        call nv_d0
        lea rax, [nv_regs0]
        mov ecx, 10
        jmp nv_later
nv_regs0:
        mov ebx, [nv_dev]
        mov ecx, 4
        call pci
        or eax, 6               ; it answers at its memory addresses, and reaches memory
        out dx, ax
        mov ecx, 0x14
        call pci
        mov r12d, eax
        shl r12, 32
        mov ecx, 0x10
        call pci
        and eax, ~0xF
        or r12, rax
        jz nv_fail              ; no address: not ours to give it one
        mov rax, r12            ; show the GiB they are in at NV_MMIO, uncached: firmware
        and rax, -0x40000000    ; may put them above the 512 GiB that PHYS shows
        or rax, 0x9B
        mov [nv_pdpt], rax
        lea rax, [nv_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 261 * 8], rax
        and r12d, 0x3FFFFFFF
        mov rax, NV_MMIO
        add r12, rax
        mov [nv_regs], r12
        test byte [r12 + 4], 0xF        ; doorbells 4 bytes apart is all this brick knows
        jnz nv_fail
        mov dword [r12 + 0x14], 0       ; stop the controller the firmware left running
        mov dword [nv_to], NV_WAIT
; nv_off: wait until it has stopped. Then hand it the setup queues and start it.
nv_off: test dword [r12 + 0x1C], 1
        jz .set
        lea rax, [nv_off]
        jmp nv_again
.set:   lea rdi, [nv_q]
        mov ecx, (nv_qend - nv_q) / 8
        xor eax, eax
        cld
        rep stosq
        mov [nv_tail], ax       ; both queues start at 0,
        mov [nv_head], ax
        mov word [nv_phase], 0x0101     ; and the disk marks its first answers with 1
        mov dword [r12 + 0x24], 0x00010001      ; two entries in each setup queue
        lea rax, [nv_asq]
        call phys
        mov [r12 + 0x28], rax
        lea rax, [nv_acq]
        call phys
        mov [r12 + 0x30], rax
        mov dword [r12 + 0x14], 0x00460001      ; start: commands of 64 bytes, answers of 16
        mov dword [nv_to], NV_WAIT
; nv_on: wait until it runs. Then ask for the queue that answers reads.
nv_on:  mov eax, [r12 + 0x1C]
        test al, 2              ; it says it broke
        jnz nv_fail
        test al, 1
        jnz .up
        lea rax, [nv_on]
        jmp nv_again
.up:    call nv_new
        mov byte [nv_cmd], 5    ; make an answer queue:
        mov dword [nv_cmd + 40], 0x00010001     ; number 1, two entries,
        mov dword [nv_cmd + 44], 1              ; in one piece of memory
        lea rax, [nv_icq]
        call phys
        mov [nv_cmd + 24], rax
        xor edx, edx
        call nv_sub
        mov dword [nv_to], NV_WAIT
; nv_a1: that queue is made. Ask for the queue that takes reads.
nv_a1:  xor ecx, ecx
        call nv_poll
        jnc .ok
        lea rax, [nv_a1]
        jmp nv_again
.ok:    test eax, eax
        jnz nv_fail
        call nv_new
        mov byte [nv_cmd], 1    ; make a command queue:
        mov dword [nv_cmd + 40], 0x00010001     ; number 1, two entries,
        mov dword [nv_cmd + 44], 0x00010001     ; answered on queue 1, in one piece
        lea rax, [nv_isq]
        call phys
        mov [nv_cmd + 24], rax
        xor edx, edx
        call nv_sub
        mov dword [nv_to], NV_WAIT
; nv_a2: both queues are there. Ask the disk about itself.
nv_a2:  xor ecx, ecx
        call nv_poll
        jnc .ok
        lea rax, [nv_a2]
        jmp nv_again
.ok:    test eax, eax
        jnz nv_fail
        call nv_new
        mov byte [nv_cmd], 6    ; identify: the first (and only) part of the disk
        mov dword [nv_cmd + 4], 1
        lea rax, [nv_id]
        call phys
        mov [nv_cmd + 24], rax
        xor edx, edx
        call nv_sub
        mov dword [nv_to], NV_WAIT
; nv_a3: the disk's size, and its sector size, which must be 512 bytes.
nv_a3:  xor ecx, ecx
        call nv_poll
        jnc .ok
        lea rax, [nv_a3]
        jmp nv_again
.ok:    test eax, eax
        jnz nv_fail
        movzx eax, byte [nv_id + 26]
        and eax, 0xF
        cmp byte [nv_id + 128 + rax * 4 + 2], 9
        jne nv_fail
        mov rax, [nv_id]
        mov [nv_size], rax
        mov byte [nv_up], 1
        lea rsi, [nv_text]
        mov edx, nv_text_len
        call print
; nv_io: read the next step of the request, or say it is done.
nv_io:  mov eax, [nv_left]
        test eax, eax
        jnz .more
        xor esi, esi
        jmp nv_say
.more:  mov ecx, NV_STEP
        cmp eax, ecx
        cmova eax, ecx
        mov r8d, eax            ; this step's bytes
        call nv_new
        mov byte [nv_cmd], 2    ; read
        mov dword [nv_cmd + 4], 1
        mov rax, [nv_lba]
        mov [nv_cmd + 40], rax
        mov eax, r8d
        shr eax, 9
        add [nv_lba], rax
        dec eax
        mov [nv_cmd + 48], eax  ; sectors, less 1
        mov rax, [nv_mem]
        mov [nv_cmd + 24], rax  ; the memory: its first page,
        mov edx, eax
        and edx, 4095
        mov ecx, 4096
        sub ecx, edx            ; which takes this many bytes
        mov edx, r8d
        add [nv_mem], rdx
        sub [nv_left], edx
        sub edx, ecx
        jbe .sub                ; all of it
        add rax, rcx            ; the next page
        cmp edx, 4096
        ja .list
        mov [nv_cmd + 32], rax  ; one more page: named in the command,
        jmp .sub
.list:  lea rdi, [nv_prp]       ; more: in a list of pages
.page:  mov [rdi], rax
        add rdi, 8
        add rax, 4096
        sub edx, 4096
        ja .page
        lea rax, [nv_prp]
        call phys
        mov [nv_cmd + 32], rax
.sub:   mov edx, 1
        call nv_sub
        mov dword [nv_to], NV_WAIT
        mov ebx, 20000          ; a read takes about 0.1 ms: look for a while before
.spin:  mov ecx, 1              ; waiting for a TICK
        call nv_poll
        jnc nv_iow.ok
        pause
        dec ebx
        jnz .spin
; nv_iow: wait for the read's answer.
nv_iow: mov ecx, 1
        call nv_poll
        jnc .ok
        lea rax, [nv_iow]
        jmp nv_again
.ok:    test eax, eax
        jz nv_io
        jmp nv_fail

; nv_new: an empty command.
nv_new: lea rdi, [nv_cmd]
        mov ecx, 8
        xor eax, eax
        cld
        rep stosq
        ret

; nv_sub: hand the command to queue edx (0 for setup, 1 for reads) and ring its bell.
nv_sub: lea rdi, [nv_asq]
        test edx, edx
        jz .q
        lea rdi, [nv_isq]
.q:     movzx eax, byte [nv_tail + rdx]
        shl eax, 6
        add rdi, rax
        lea rsi, [nv_cmd]
        mov ecx, 8
        cld
        rep movsq
        xor byte [nv_tail + rdx], 1
        movzx eax, byte [nv_tail + rdx]
        mov [r12 + 0x1000 + rdx * 8], eax
        ret

; nv_poll: has queue ecx's command been answered? CF if not yet; else eax = 0 if it went
; well, and the answer is taken off the queue. Changes rdx rsi.
nv_poll:
        lea rsi, [nv_acq]
        test ecx, ecx
        jz .q
        lea rsi, [nv_icq]
.q:     movzx edx, byte [nv_head + rcx]
        shl edx, 4
        mov eax, [rsi + rdx + 12]
        mov edx, eax
        shr edx, 16
        and edx, 1
        cmp dl, [nv_phase + rcx]        ; the disk flips this mark each time round
        jne .no
        shr eax, 17             ; how it went
        xor byte [nv_head + rcx], 1
        jnz .bell
        xor byte [nv_phase + rcx], 1    ; round the queue: the next mark is the other
.bell:  movzx edx, byte [nv_head + rcx]
        mov [r12 + 0x1004 + rcx * 8], edx
        clc
        ret
.no:    stc
        ret
nv_text:        db "nvme: the laptop's own disk is awake, for reading only", 10
nv_text_len     equ $ - nv_text

section .bss
nv_regs:        resq 1          ; the controller's registers
nv_go:          resq 1          ; where to go on when the wait is over
nv_lba:         resq 1          ; the request: its next sector,
nv_mem:         resq 1          ; the memory (physical),
nv_size:        resq 1          ; the disk's sectors
nv_cmd:         resq 8          ; a command
nv_left:        resd 1          ; and the bytes still to read
nv_dev:         resd 1          ; where the disk is: bus * 32 + slot,
nv_port:        resd 1          ; and the port on bus 0 that leads there, -1 for none
nv_n:           resd 1          ; TICKs the wait still runs
nv_to:          resd 1          ; TICKs until the disk has taken too long
nv_tail:        resb 2          ; each queue's next command,
nv_head:        resb 2          ; next answer,
nv_phase:       resb 2          ; and the mark that answer has
nv_have:        resb 1          ; there is such a disk
nv_up:          resb 1          ; its controller runs
nv_busy:        resb 1          ; a request runs
                alignb 4096
nv_pdpt:        resq 512        ; the page table that shows the disk's registers
nv_q:
nv_asq:         resb 4096       ; setup: commands,
nv_acq:         resb 4096       ; and answers
nv_isq:         resb 4096       ; reads: commands,
nv_icq:         resb 4096       ; and answers
nv_qend:
nv_prp:         resb 4096       ; a read's list of pages
nv_id:          resb 4096       ; what the disk says about itself
section .text
