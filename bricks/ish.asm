; ish: Intel's sensor hub (ISH), a small computer inside Meteor Lake and Arrow Lake chips
; that reads the light sensor, the lid's angle and more. On the Dell the touch row above
; the keys follows the room's light only while the system has greeted the hub: with
; Linux's driver taken off, the row keeps one dim light (tried 2026-12-17). This brick
; greets it as that driver does. Both ends reset their link, the hub's bus starts, the
; brick lists the hub's clients and asks each what it is, and it answers the hub's
; question whether the system sleeps: no. It reads no sensor. Then it waits on the hub's
; interrupt, which comes when the hub resets: no timer and no polling. On a machine with
; no such hub it does nothing at all.

; Its registers, in BAR 0 (facts from Intel's ISH documents as Linux names them)
IH_PIMR  equ 0x08               ; which interrupts reach the host: bit 0 the hub's messages
IH_PISR  equ 0x0C               ; which came: written back to clear them
IH_FWSTS equ 0x34               ; the hub's state: bit 0 it runs, bit 1 its bus is ready
IH_COMM  equ 0x38               ; the host's state: bit 7 it is ready
IH_IN    equ 0x48               ; the doorbell to the hub: bit 31 busy until the hub has it
IH_OUT   equ 0x54               ; the doorbell from the hub: bit 31 a message waits
IH_OMSG  equ 0x60               ; that message, 128 bytes
IH_IMSG  equ 0xE0               ; and the one to the hub
IH_RMP2  equ 0x368              ; 1: the hub may copy to memory itself (Linux sets it)
; A doorbell: the message's bytes (bits 0-9), its kind at bit 10 (1 the hub's bus, 3 the
; link itself), for the link a command at bit 16, and bit 31. A bus message starts with a
; dword: the hub's client (bits 0-7), ours (8-15), the bytes after it (16-24), bit 31.
IH_RESET equ 0x80030C04         ; the link: start again, with a dword (1)
IH_ACK   equ 0x80040C04         ; the link: I start again too, with the hub's dword
IH_BUS   equ 0x80000408         ; a 4-byte message to the bus itself (client 0)
IH_BUSH  equ 0x80040000         ; and its first dword
IH_STATE equ 13                 ; the hub's client that asks whether the system sleeps
IH_WAITS equ 10000              ; ms the hub may take to answer the reset, as Linux waits
IH_STEPS equ 5000               ; and each step after it
IH_QN    equ 4                  ; messages that may wait for the doorbell
IH_IO    equ 0xFFFF840000000000 ; where the hub's registers show, uncached (PML4 slot 264)

; ih_state: what the brick waits for
IH_NONE  equ 0                  ; nothing: there is no hub, or it gave up
IH_RST   equ 1                  ; the hub's answer to the reset
IH_FW    equ 2                  ; the hub to say that it and its bus run
IH_PAUSE equ 3                  ; 300 ms more, as Linux waits, before the bus starts
IH_START equ 4                  ; the bus's answer to the start
IH_ENUM  equ 5                  ; the list of the hub's clients
IH_PROPS equ 6                  ; what each one is
IH_ON    equ 7                  ; nothing: done, until the hub resets

ish_hears equ bit(START) | bit(TICK) | bit(IRQ)
ish_sends equ bit(TEXT)
ish_lines equ bit(16)           ; the hub's own message (MSI)
ish:    mov eax, [rdi]
        cmp eax, IRQ
        je ih_irq
        cmp eax, TICK
        je ih_tick
        cmp eax, START
        je ih_start
.r:     ret

; ih_start: find the hub on bus 0, wake it, take its interrupt, and send the reset.
ih_start:
        mov byte [ih_state], IH_NONE
        push rbx
        push r12
        xor ebx, ebx
.slot:  xor ecx, ecx
        call pci
        cmp eax, 0x7E458086     ; Meteor Lake's hub
        je .found
        cmp eax, 0x77458086     ; Arrow Lake's, as in the Dell XPS 14
        je .found
        inc ebx
        cmp ebx, 32
        jb .slot
        jmp .out                ; no hub: nothing to do, ever
.found: mov [ih_slot], ebx
        mov r10d, 1             ; awake (D0), if it slept
        call ih_cap
        test eax, eax
        jz .d0
        lea ecx, [rax + 4]
        call pci
        test al, 3
        jz .d0
        and eax, ~3
        call ih_out
        mov ecx, 10
        call ih_ms
.d0:    mov ecx, 4
        call pci
        or eax, 6               ; it answers at its registers and sends its interrupts
        call ih_outw
        mov ecx, 0x10           ; BAR 0, 64 bits wide
        call pci
        mov esi, eax
        and esi, -16
        and eax, 6
        cmp eax, 4
        mov eax, 0
        jne .b32
        mov ecx, 0x14
        call pci
.b32:   shl rax, 32
        or rax, rsi
        jz .out
        call ih_window
        mov [ih_regs], rax
        call ih_msi
        mov r12, [ih_regs]
        or dword [r12 + IH_COMM], 0x80          ; the host is ready
        mov eax, [r12 + IH_PIMR]
        or eax, 1                               ; the hub's messages interrupt,
        and eax, ~0x100                         ; and it says when it took ours
        mov [r12 + IH_PIMR], eax
        mov dword [r12 + IH_RMP2], 1
        call ih_reset
.out:   pop r12
        pop rbx
        ret

; ih_reset: start the link again: empty the queue, clear the hub's doorbell, send the
; reset, and wait for the answer. r12 = the registers.
ih_reset:
        mov dword [ih_qn], 0
        mov dword [r12 + IH_OUT], 0
        mov eax, [r12 + IH_FWSTS]
        lea rsi, [ih_mrst]
        call ih_put
        mov byte [ih_state], IH_RST
        mov qword [ih_due], 0
        jmp ih_want

; ih_msi: let the hub interrupt with a message (MSI): it gets the address and the value
; the base names. ih_msion = 1 if that went well; else the TICKs look while it starts.
; ebx = its slot. Changes rax rcx rdx rsi r8 r10.
ih_msi: mov byte [ih_msion], 0
        mov r10d, 5
        call ih_cap
        test eax, eax
        jz .r
        mov r8d, eax
        call msi_on
        cmp eax, -1
        je .r
        mov esi, edx
        push rax
        lea ecx, [r8 + 4]
        call pci
        pop rax
        call ih_out             ; the address,
        mov ecx, r8d
        call pci
        mov r10d, 8             ; the value: at 8, or at 12 after the address's high half
        bt eax, 23
        jnc .v
        lea ecx, [r8 + 8]       ; that high half: 0
        call pci
        xor eax, eax
        call ih_out
        mov r10d, 12
.v:     lea ecx, [r8 + r10]
        call pci
        mov eax, esi
        call ih_out
        mov ecx, r8d
        call pci
        and eax, ~(0x7F << 16)  ; one message, not masked, and on
        bts eax, 16
        call ih_out
        mov byte [ih_msion], 1
.r:     ret

; ih_cap: eax = where the hub keeps capability r10b, 0 for none. ebx = its slot.
; Changes rcx rdx r9.
ih_cap: mov ecx, 4
        call pci
        bt eax, 20              ; it has a list of capabilities
        jnc .no
        mov ecx, 0x34
        call pci
        movzx r9d, al
        mov edx, 48             ; no list is longer
.c:     and r9d, 0xFC
        jz .no
        mov ecx, r9d
        push rdx
        call pci
        pop rdx
        cmp al, r10b
        je .yes
        shr eax, 8
        movzx r9d, al
        dec edx
        jnz .c
.no:    xor eax, eax
        ret
.yes:   mov eax, r9d
        ret

%ifndef ISHPLAY                ; test/ishplay.asm brings its own four: a program on Linux
                                ; may touch neither ports nor page tables
; ih_window: rax = the registers' physical address. rax = where to reach them: their GiB
; shows at IH_IO, uncached. Changes rsi.
ih_window:
        mov rsi, rax
        and rax, -0x40000000
        or rax, 0x9B            ; present, writable, uncached, 1 GiB
        mov [ih_pdpt], rax
        lea rax, [ih_pdpt]
        call phys
        or rax, 3
        mov [pml4 + 264 * 8], rax
        and esi, 0x3FFFFFFF
        mov rax, IH_IO
        add rax, rsi
        invlpg [rax]            ; started again: the CPU may remember the old page
        ret

; ih_out, ih_outw: write eax (ax) to the setting the last pci call named.
ih_out: out dx, eax
        ret
ih_outw:
        out dx, ax
        ret

; ih_ms: wait about ecx ms: port 0x80 takes about a microsecond to answer. Changes al ecx.
ih_ms:  imul ecx, ecx, 1000
.w:     in al, 0x80
        dec ecx
        jnz .w
        ret
%endif

; ih_irq: a card's own message came (line 16). The hub's? Its PISR says.
ih_irq: cmp dword [rdi + 4], 16
        jne ish.r
        cmp byte [ih_state], IH_NONE
        je ish.r
        push r12
        mov r12, [ih_regs]
        mov eax, [r12 + IH_PISR]
        test eax, eax
        jz .r                   ; another card's
        mov [r12 + IH_PISR], eax
        call ih_take
.r:     pop r12
        ret

; ih_tick: while the hub starts, look at it every 100 ms, and give up after a while.
; Once it runs, this is one compare.
ih_tick:
        movzx eax, byte [ih_state]
        cmp eax, IH_NONE
        je ish.r
        cmp eax, IH_ON
        je ish.r
        push r12
        mov r12, [ih_regs]
        mov rdx, [rdi + 8]      ; ms since boot
        mov [ih_now], rdx
        cmp qword [ih_due], 0
        jne .look
        mov ecx, IH_WAITS       ; the clock of this step starts now
        cmp eax, IH_RST
        je .due
        mov ecx, IH_STEPS
.due:   add rcx, rdx
        mov [ih_due], rcx
.look:  call ih_take            ; a message the interrupt did not bring
        cmp byte [ih_state], IH_FW
        jne .pause
        mov eax, [r12 + IH_FWSTS]
        and eax, 3
        cmp eax, 3
        jne .late
        mov byte [ih_state], IH_PAUSE
        mov rax, [ih_now]
        add rax, 300
        mov [ih_due], rax
        jmp .more
.pause: cmp byte [ih_state], IH_PAUSE
        jne .late
        mov rax, [ih_now]
        cmp rax, [ih_due]
        jb .more
        lea rsi, [ih_mstart]
        call ih_put
        mov byte [ih_state], IH_START
        mov qword [ih_due], 0
        jmp .more
.late:  cmp byte [ih_state], IH_ON
        je .r
        mov rax, [ih_now]
        cmp rax, [ih_due]
        jb .more
        call ih_fail
        jmp .r
.more:  call ih_push
        call ih_want
.r:     pop r12
        ret

ih_want:
        mov eax, 100
        jmp tick_want

; ih_take: if a message from the hub waits, read it and answer it, then let the hub
; send the next one. r12 = the registers.
ih_take:
        mov edx, [r12 + IH_OUT]
        bt edx, 31
        jnc ih_push             ; none: the hub may have taken ours
        mov eax, edx
        shr eax, 10
        and eax, 15
        cmp eax, 1
        je .bus
        cmp eax, 3
        jne .done
        shr edx, 16             ; the link
        and edx, 15
        cmp edx, 2              ; it took our message: the next may go
        je .done
        cmp edx, 3
        je .rst
        cmp edx, 4
        jne .done
        mov dword [ih_qn], 0    ; the link starts again: what waited goes
.fw:    mov byte [ih_state], IH_FW
        mov qword [ih_due], 0
        call ih_want
        jmp .done
.rst:   inc byte [ih_resets]    ; the hub reset itself: say so too, with its number
        cmp byte [ih_resets], 10
        ja .dead
        mov dword [ih_qn], 0
        or dword [r12 + IH_COMM], 0x80
        movzx eax, word [r12 + IH_OMSG]
        mov dword [ih_msg], IH_ACK
        mov [ih_msg + 4], eax
        lea rsi, [ih_msg]
        call ih_put
        jmp .fw
.dead:  call ih_fail
        jmp .done
.bus:   mov eax, [r12 + IH_OMSG]
        test ax, ax
        jnz .cl                 ; to or from a client
        movzx eax, byte [r12 + IH_OMSG + 4]
        cmp eax, 0x81           ; the bus started
        je .started
        cmp eax, 0x84           ; the clients
        je .list
        cmp eax, 0x85           ; one client's properties
        jne .done
        cmp byte [ih_state], IH_PROPS
        jne .done
        call ih_prop
        jmp .done
.started:
        cmp byte [ih_state], IH_START
        jne .done
        cmp byte [r12 + IH_OMSG + 5], 0
        je .dead                ; it does not speak version 1.0
        lea rsi, [ih_menum]
        call ih_put
        lea rsi, [ih_mquery]    ; who wants to know whether the system sleeps?
        call ih_put
        mov byte [ih_state], IH_ENUM
        mov qword [ih_due], 0
        jmp .done
.list:  cmp byte [ih_state], IH_ENUM
        jne .done
        mov rax, [r12 + IH_OMSG + 8]
        mov [ih_map], rax
        mov rax, [r12 + IH_OMSG + 16]
        mov [ih_map + 8], rax
        mov rax, [r12 + IH_OMSG + 24]
        mov [ih_map + 16], rax
        mov rax, [r12 + IH_OMSG + 32]
        mov [ih_map + 24], rax
        mov dword [ih_next], 0
        mov byte [ih_state], IH_PROPS
        mov qword [ih_due], 0
        call ih_prop
        jmp .done
.cl:    cmp al, IH_STATE
        jne .done
        test ah, ah
        jnz .done
        cmp dword [r12 + IH_OMSG + 4], 1        ; it subscribes
        jne .done
        lea rsi, [ih_mawake]                    ; the system does not sleep
        call ih_put
        cmp byte [ih_said], 0
        jne .done
        mov byte [ih_said], 1
        lea rsi, [ih_okm]
        mov edx, ih_okm_n
        call print
.done:  mov dword [r12 + IH_OUT], 0
        mov eax, [r12 + IH_FWSTS]
        jmp ih_push

; ih_prop: ask the next client in ih_map what it is, or, with none left, be done.
ih_prop:
        mov eax, [ih_next]
.f:     cmp eax, 256
        jae .end
        bt [ih_map], eax
        jc .ask
        inc eax
        jmp .f
.ask:   lea ecx, [rax + 1]
        mov [ih_next], ecx
        shl eax, 8
        or eax, 5
        mov dword [ih_msg], IH_BUS
        mov dword [ih_msg + 4], IH_BUSH
        mov [ih_msg + 8], eax
        lea rsi, [ih_msg]
        mov qword [ih_due], 0
        jmp ih_put
.end:   mov byte [ih_state], IH_ON
        mov byte [ih_resets], 0 ; it came up: the ten count resets in a row
        ret

; ih_put: queue the message at rsi: its doorbell, then its bytes. ih_push sends it.
ih_put: mov eax, [ih_qn]
        cmp eax, IH_QN
        jae .r                  ; full: cannot be, four at most wait
        inc dword [ih_qn]
        shl eax, 5
        lea rdi, [ih_q + rax]
        mov ecx, 8
        cld
        rep movsd
.r:     ret

; ih_push: if the hub took the last message, send the first that waits. r12 = the
; registers. Changes rax rcx rdx rsi rdi.
ih_push:
        cld
        cmp dword [ih_qn], 0
        je .r
        test dword [r12 + IH_IN], 1 << 31
        jnz .r                  ; the hub has not taken the last one
        mov edx, [ih_q]
        mov ecx, edx
        and ecx, 0x3FF
        add ecx, 3
        shr ecx, 2              ; its dwords
        lea rsi, [ih_q + 4]
        lea rdi, [r12 + IH_IMSG]
.w:     lodsd
        stosd
        dec ecx
        jnz .w
        mov [r12 + IH_IN], edx  ; the doorbell last
        mov eax, [r12 + IH_FWSTS]
        dec dword [ih_qn]
        lea rdi, [ih_q]
        lea rsi, [ih_q + 32]
        mov ecx, (IH_QN - 1) * 8
        rep movsd
.r:     ret

; ih_fail: the hub did not answer in time, or reset too often: say at which step, and
; what its state was. Then the brick does nothing until it is started again.
ih_fail:
        lea rsi, [ih_badm]
        lea rdi, [ih_line]
        mov ecx, ih_badm_n
        cld
        rep movsb
        mov al, [ih_state]
        add al, '0'
        stosb
        mov eax, ' (FW'
        stosd
        mov eax, 'STS '
        stosd
        mov edx, [r12 + IH_FWSTS]
        mov ecx, 8
.h:     rol edx, 4
        mov eax, edx
        and eax, 15
        mov al, [ih_hex + rax]
        stosb
        dec ecx
        jnz .h
        mov ax, `)\n`
        stosw
        mov byte [ih_state], IH_NONE
        lea rsi, [ih_line]
        mov rdx, rdi
        sub rdx, rsi
        jmp print

ih_mrst:   dd IH_RESET, 1, 0, 0, 0, 0, 0, 0
ih_mstart: dd IH_BUS, IH_BUSH, 0x01000001, 0, 0, 0, 0, 0        ; start, version 1.0
ih_menum:  dd IH_BUS, IH_BUSH, 4, 0, 0, 0, 0, 0                 ; the clients?
ih_mquery: dd 0x8000040C, (1 << 31) | (8 << 16) | IH_STATE, 3, 0, 0, 0, 0, 0
ih_mawake: dd 0x80000414, (1 << 31) | (16 << 16) | IH_STATE, 2, 0, 3, 0, 0, 0
ih_hex:    db "0123456789ABCDEF"
ih_okm:    db "ish: the sensor hub hears that the system is awake", 10
ih_okm_n   equ $ - ih_okm
ih_badm:   db "ish: no link with the sensor hub, at step "
ih_badm_n  equ $ - ih_badm

section .bss
        alignb 4096
ih_pdpt:   resq 512             ; the window onto the registers: one entry used
ih_regs:   resq 1               ; the hub's registers, 0 until found
ih_due:    resq 1               ; when the step waited for ends (ms), 0: at the next TICK
ih_now:    resq 1
ih_map:    resb 32              ; the hub's clients, a bit each
ih_q:      resd IH_QN * 8       ; messages that wait: doorbell, then 7 dwords
ih_qn:     resd 1
ih_next:   resd 1               ; the next client to ask about
ih_slot:   resd 1
ih_msg:    resd 8
ih_line:   resb 80
ih_state:  resb 1
ih_msion:  resb 1               ; 1: the hub interrupts
ih_resets: resb 1               ; resets the hub asked for: more than 10 and the brick stops
ih_said:   resb 1               ; 1: it said the hub runs
section .text
