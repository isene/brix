; A firmware of 64 KiB for test/kvmq.sh: QEMU's `-bios`. It says "KVM1" on the serial
; port, proves a write to its own memory and a read back, and ends QEMU through the
; isa-debug-exit card (port 0x501). The CPU starts at the last 16 bytes, in 16-bit mode.
        bits 16
        org 0
start:  mov dx, 0x3F8
        mov al, 'K'
        out dx, al
        mov al, 'V'
        out dx, al
        mov al, 'M'
        out dx, al
        xor ax, ax              ; RAM at 0x7000: write a byte, read it back
        mov ds, ax
        mov byte [0x7000], '1'
        mov al, [0x7000]
        out dx, al
        mov al, 10
        out dx, al
%ifdef LOOPS
        mov ecx, LOOPS          ; a speed check: each write to port 0x80 stops the guest
.l:     out 0x80, al            ; and goes all the way to QEMU and back
        dec ecx
        jnz .l
%endif
        mov dx, 0x501           ; isa-debug-exit: QEMU ends with (al << 1) | 1
        mov al, 0x10
        out dx, al
.h:     hlt
        jmp .h
        times 0xFFF0 - ($ - $$) db 0
        jmp 0xF000:start
        times 0x10000 - ($ - $$) db 0
