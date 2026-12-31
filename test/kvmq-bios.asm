; A firmware of 64 KiB for test/kvmq.sh: QEMU's `-bios`. It says "KVM1" on the serial
; port, proves a write to its own memory and a read back, says "T" when TEST and CMP on a
; device's memory give the right flags ("F" if not), and ends QEMU through the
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
        cli                     ; 32-bit mode, for a device's memory: the IOAPIC's first
        o32 lgdt [cs:gdtr]      ; register, which QEMU keeps and which reads back as written
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp dword 8:0xF0000 + pm
        bits 32
pm:     mov ax, 16
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov fs, ax
        mov gs, ax
        mov ebx, 0xFEC00000
        mov dword [ebx], 0x10
        mov cl, 'F'
        test byte [ebx], 0x10   ; TEST and CMP read that memory and set only the flags
        jz .say
        test byte [ebx], 0x0F
        jnz .say
        cmp dword [ebx], 0x10
        jne .say
        cmp byte [ebx], 0x11
        jae .say
        cmp word [ebx], 0x1234
        jae .say
        mov eax, 0x10
        cmp [ebx], eax
        jne .say
        cmp eax, [ebx]
        jne .say
        test [ebx], eax
        jz .say
        mov eax, 0x11
        cmp eax, [ebx]
        jbe .say
        mov cl, 'T'
.say:   mov dx, 0x3F8
        mov al, cl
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
gdtr:   dw 23
        dd 0xF0000 + gdt
gdt:    dq 0, 0x00CF9B000000FFFF, 0x00CF93000000FFFF   ; marked as used: this is ROM
        times 0xFFF0 - ($ - $$) db 0
        bits 16
        jmp 0xF000:start
        times 0x10000 - ($ - $$) db 0
