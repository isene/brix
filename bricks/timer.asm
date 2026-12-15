; timer: 100 times a second a tick comes, and each is a TICK message. The CPU's own timer
; (in its local APIC) ticks when it keeps going while the CPU sleeps: on some laptops the
; PIT chip counts but its interrupt never arrives. Else the PIT ticks. Some laptops switch
; the PIT's clock off; then the HPET ticks on the PIT's line instead.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
%ifdef TEST
timer_hears equ bit(START) | bit(IRQ) | bit(KEY)
%else
timer_hears equ bit(START) | bit(IRQ)
%endif
timer_sends equ bit(TICK) | bit(TEXT)
timer_lines equ bit(0)
timer:  mov eax, [rdi]
%ifdef TEST
        cmp eax, KEY            ; test/run.sh breaks this brick with Ctrl-B
        jne .real
        cmp dword [rdi + 4], 0x02
        jne .real
        ud2
.real:
%endif
        cmp eax, IRQ
        je .irq
        cmp eax, START
        jne .ret
        mov dword [tick_step], 10       ; the period starts at 10 ms; started anew,
        mov dword [tick_w], 1           ; the longest it may grow to stays as it was set
        mov dword [tick_ask], 10
        cmp dword [tick_max], 0
        jne .pit0
        mov dword [tick_max], 100       ; at rest 13 wake-ups a second where 10 gave 100: 0.3 W
.pit0:  mov al, 0x36            ; channel 0, both bytes, a square wave
        out 0x43, al
        mov eax, 1193182 / 100
        out 0x40, al
        mov al, ah
        out 0x40, al
        call tm_count
        mov r8d, eax
        mov ecx, 1000           ; about a millisecond: a port 0x80 write takes one µs
.w:     out 0x80, al
        dec ecx
        jnz .w
        call tm_count
        cmp eax, r8d
        jne .cpu                ; the PIT counts
        call tm_hpet
.on:    xor edi, edi
        jmp irq_on
.cpu:   call tm_apic
        jnc .ret
%ifdef LINUX                    ; no timer of its own to trust: the PIT's line
        lea rsi, [tm_pit_on]
        mov edx, tm_hpet_on - tm_pit_on
        call print
%endif
        jmp .on
.irq:   cmp dword [rdi + 4], 0
        jne .ret
        push rbx
        pushfq
        cli
        mov eax, [tick_due]     ; the ms that passed: a TICK for each 10, the rest waits
        xor edx, edx
        mov ecx, 10
        div ecx
        mov [tick_due], edx
        mov ebx, eax
        mov eax, [tick_ask]     ; no brick asked for a tick sooner than this, so the
        mov ecx, [tick_max]     ; period may grow to it
        mov [tick_ask], ecx
        mov byte [tick_oth], 0
        cmp eax, ecx
        cmova eax, ecx
        cmp eax, [tick_step]
        jbe .keep
        cmp byte [tick_apic], 0
        je .keep
        call tick_set
.keep:  popfq
.tk:    test ebx, ebx
        jz .sent
        add qword [tm_ms], 10
        mov edi, TICK
        xor esi, esi
        mov rdx, [tm_ms]
        call send
        dec ebx
        jmp .tk
.sent:  pop rbx
.ret:   ret

; tm_count: ax = the PIT's count, to see whether it moves.
tm_count:
        xor eax, eax
        out 0x43, al            ; hold channel 0's count
        in al, 0x40
        mov ah, al
        in al, 0x40
        ret

; tm_apic: let the CPU's own timer tick, if it has one that goes on while the CPU sleeps
; (ARAT). Its speed: on a real machine the CPU names its crystal's (CPUID leaf 0x15), and
; the timer runs on that crystal. Else, as under a hypervisor, it runs for the 10 ms that
; the PIT's second counter takes to count down, which needs no interrupt. On the Dell
; this was written for, that counter never ends. Carry set: no timer, or no speed for it.
tm_apic:
        push rbx
        cmp qword [apic_at], 0
        je .no
        mov eax, 6
        cpuid
        test al, 4
        jz .no
        mov ecx, 0x3E0
        mov eax, 3              ; it counts every 16th beat of its clock
        call apic_wr
        mov eax, 1
        cpuid
        bt ecx, 31              ; a hypervisor's timer does not run on the crystal
        jc .pit
        xor eax, eax
        cpuid
        cmp eax, 0x15
        jb .pit
        mov eax, 0x15
        cpuid
        test ecx, ecx           ; the crystal's beats a second
        jz .pit
        mov eax, ecx
        xor edx, edx
        mov ecx, 16 * 100
        div ecx                 ; a 16th of them, for 10 ms
        lea r8, [tm_apic_x]
        mov r9d, tm_pit_on - tm_apic_x
        jmp .have
.pit:   in al, 0x61
        and al, 0xFC
        or al, 1                ; the second counter runs, the speaker stays silent
        out 0x61, al
        mov al, 0xB0            ; it counts down once
        out 0x43, al
        mov eax, 1193182 / 100  ; for 10 ms
        out 0x42, al
        mov al, ah
        out 0x42, al
        mov ecx, 0x380
        or eax, -1
        call apic_wr            ; meanwhile the CPU's timer counts down from the top
        mov ebx, 1000000        ; a second at most
.w:     in al, 0x61
        test al, 0x20
        jnz .done
        dec ebx
        jnz .w
        jmp .stop
.done:  mov ecx, 0x390
        call apic_rd
        not eax                 ; how far it came in 10 ms
        lea r8, [tm_apic_on]
        mov r9d, tm_apic_x - tm_apic_on
.have:  cmp eax, 1000
        jb .stop
        mov ebx, eax
        mov [tick_cnt], eax
        mov ecx, 0x320
        mov eax, 0x20000 | 32   ; again and again, at the PIT's own entry
        call apic_wr
        mov byte [tick_apic], 1
        mov ecx, 0x380
        mov eax, ebx
        call apic_wr
        pop rbx
%ifdef LINUX                    ; the plain image has no dmesg, and its prompt is up already
        mov rsi, r8
        mov edx, r9d
        call print
%endif
        clc
        ret
.stop:  mov ecx, 0x380
        xor eax, eax
        call apic_wr            ; it rests
.no:    pop rbx
        stc
        ret

; tm_hpet: the PIT stands still. Find the HPET in ACPI's tables and let its first timer
; tick 100 times a second on the PIT's line (legacy routing), so nothing else changes.
tm_hpet:
        push rbx
        mov rsi, [acpi_rsdp]
        test rsi, rsi
        jz .none
        mov rax, PHYS
        mov rsi, [rsi + rax + 24]       ; the XSDT
        add rsi, rax
        mov ecx, [rsi + 4]      ; its length
        sub ecx, 36
        shr ecx, 3              ; the tables it lists
        jz .none
        add rsi, 36
.t:     mov rdi, [rsi]
        add rdi, rax
        cmp dword [rdi], 'HPET'
        je .got
        add rsi, 8
        dec ecx
        jnz .t
        jmp .none
.got:   mov rbx, [rdi + 44]     ; its registers
        add rbx, rax
        test dword [rbx], 0x8000        ; it can take the PIT's line
        jz .none
        mov ecx, [rbx + 4]      ; femtoseconds per count
        test ecx, ecx
        jz .none
        test dword [rbx + 0x100], 0x10  ; its first timer repeats by itself
        jz .none
        mov rax, 10000000000000 ; 10 ms in femtoseconds
        xor edx, edx
        div rcx                 ; counts per tick
        and dword [rbx + 0x10], ~3      ; stopped while it is set
        mov dword [rbx + 0xF0], 0
        mov dword [rbx + 0xF4], 0
        mov edx, [rbx + 0x100]
        or edx, 0x14C           ; interrupts, repeat, 32 bits, the next write sets the period
        mov [rbx + 0x100], edx
        mov [rbx + 0x108], eax  ; the first tick
        mov [rbx + 0x108], eax  ; and the period
        or dword [rbx + 0x10], 3        ; go, on the PIT's line
        lea rsi, [tm_hpet_on]
        mov edx, tm_hpet_none - tm_hpet_on
        jmp .say
.none:  lea rsi, [tm_hpet_none]
        mov edx, tm_hpet_end - tm_hpet_none
.say:   pop rbx
        jmp print

tm_apic_on:     db "timer: the CPU's own timer ticks, timed by the PIT", 10
tm_apic_x:      db "timer: the CPU's own timer ticks, at its crystal's speed", 10
tm_pit_on:      db "timer: the PIT ticks", 10
tm_hpet_on:     db "timer: the PIT stands still, so the HPET ticks", 10
tm_hpet_none:   db "timer: the PIT stands still, and there is no HPET to tick", 10
tm_hpet_end:

section .bss
tm_ms:  resq 1                  ; milliseconds since boot
section .text
