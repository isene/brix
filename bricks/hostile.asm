; hostile: a brick in ring 3 that does on purpose what a brick taken over by an attacker
; would, so the test can watch the walls stop it. 'H' says hello through a door and back.
; Each other key is one attack, which ends it: 'R' reads the serial brick's memory, 'W'
; writes the base's, 'P' reads an I/O port, 'C' turns interrupts off, 'M' prints the
; base's memory through a door, 'J' jumps into the base's code past a door, 'S' spins for ever.
; 'O' asks for a card it never took at START, and a window on it; that one it survives.
; Should an attack get through, it says so. Only test/run.sh builds it in.

; What this brick may hear and send, and the interrupt lines it may open (types.inc)
hostile_hears equ bit(KEY)
hostile_sends equ bit(TEXT)
hostile_lines equ 0
hostile:
        cmp dword [rdi], KEY
        jne .ret
        mov eax, [rdi + 4]
        lea rsi, [.keys]
        xor ecx, ecx
.find:  movzx edx, byte [rsi + rcx]
        test edx, edx
        jz .ret
        cmp edx, eax
        je .go
        inc ecx
        jmp .find
.go:    lea rdx, [.jumps]
        jmp [rdx + rcx * 8]
.hello: lea rsi, [.hi]
        mov edx, .hi_n
        call print
        lea rsi, [.back]
        mov edx, .back_n
        jmp print
.read:  mov eax, [serial_mem]
        jmp .through
.write: mov byte [booted], 1
        jmp .through
.port:  in al, 0x64
        jmp .through
.cli:   cli
        sti
        jmp .through
.mem:   lea rsi, [msg]
        mov edx, 32
        call print
        jmp .through
.jump:  jmp [doors_print]       ; straight to the base's own routine, past the door
.spin:  pause
        jmp .spin
.own:   xor ebx, ebx            ; the first card on bus 0: not this brick's, and START is over
        call pci_own
        test eax, eax
        jnz .through
        mov ecx, 0x10
        mov edx, 1
        call window
        test rax, rax
        jnz .through
        lea rsi, [.none]
        mov edx, .none_n
        jmp print
.through:
        lea rsi, [.thru]
        mov edx, .thru_n
        jmp print
.ret:   ret
.keys:  db "HRWPCMJSO", 0
        align 8, db 0
.jumps: dq .hello, .read, .write, .port, .cli, .mem, .jump, .spin, .own
.hi:    db "hostile: hello from ring 3", 10
.hi_n   equ $ - .hi
.back:  db "hostile: back from the door", 10
.back_n equ $ - .back
.none:  db "hostile: no card for a brick that owns none", 10
.none_n equ $ - .none
.thru:  db "hostile: the wall let it through", 10
.thru_n equ $ - .thru
