; ishplay: the ish brick on this machine, for test/ishplay.py, which plays the sensor hub.
; Reads records, each a kind, a length and bytes, and answers each with what the brick did
; and a last record 0xFF. In: 5 START, with the slot's 256 bytes of settings and the slot
; (0xFF: no hub); 3 a TICK at the ms given; 4 an IRQ on the line given; 2 bytes to put in
; the registers at an offset; 6 a look at the registers (answer 0xF6, the bytes). Out:
; 0xF2 a setting written (offset, value), 0xF5 the registers' physical address, 0xF3 a line
; printed, 0xF7 the brick cleared the hub's doorbell, 0xF1 a message to the hub (its
; doorbell and bytes; the hub takes it at once), 0xF4 the brick wants TICKs (every n ms).
BITS 64
DEFAULT ABS
%include "types.inc"
%define ISHPLAY
global _start
section .text
_start: cld
.rec:   lea rsi, [hdr]
        mov ecx, 3
        call rd
        movzx ecx, word [hdr + 1]
        lea rsi, [body]
        call rd
        lea rax, [outb]
        mov [outp], rax
        mov byte [wanted], 0
        mov eax, [regs + IH_OUT]
        mov [oldout], eax
        movzx eax, byte [hdr]
        cmp al, 2
        je .put
        cmp al, 3
        je .tick
        cmp al, 4
        je .irq
        cmp al, 5
        je .start
        cmp al, 6
        je .get
        jmp quit
.put:   movzx edi, word [body]
        lea rdi, [regs + rdi]
        lea rsi, [body + 2]
        movzx ecx, word [hdr + 1]
        sub ecx, 2
        rep movsb
        jmp .end
.get:   movzx esi, word [body]
        lea rsi, [regs + rsi]
        movzx ecx, word [body + 2]
        mov al, 0xF6
        call emit
        jmp .end
.tick:  mov dword [msg], TICK
        mov rax, [body]
        mov [msg + 8], rax
        jmp .call
.irq:   mov dword [msg], IRQ
        mov eax, [body]
        mov [msg + 4], eax
        jmp .call
.start: lea rsi, [body]
        lea rdi, [cfg]
        mov ecx, 256
        rep movsb
        movzx eax, byte [body + 256]
        mov [hubslot], eax
        mov dword [msg], START
.call:  lea rdi, [msg]
        call ish
        cld
        bt dword [oldout], 31   ; the hub's message was waiting, and the brick cleared it
        jnc .in
        cmp dword [regs + IH_OUT], 0
        jne .in
        mov al, 0xF7
        xor ecx, ecx
        call emit
.in:    mov edx, [regs + IH_IN]
        bt edx, 31
        jnc .tw
        mov [tmp], edx          ; a message to the hub: its doorbell and bytes
        lea rdi, [tmp + 4]
        lea rsi, [regs + IH_IMSG]
        mov ecx, edx
        and ecx, 0x3FF
        add ecx, 3
        and ecx, ~3
        push rcx
        rep movsb
        pop rcx
        add ecx, 4
        lea rsi, [tmp]
        mov al, 0xF1
        call emit
        mov dword [regs + IH_IN], 0     ; and the hub takes it
.tw:    cmp byte [wanted], 0
        je .end
        lea rsi, [wantms]
        mov ecx, 4
        mov al, 0xF4
        call emit
.end:   mov al, 0xFF
        xor ecx, ecx
        call emit
        mov eax, 1
        mov edi, 1
        lea rsi, [outb]
        mov rdx, [outp]
        sub rdx, rsi
        syscall
        jmp .rec
quit:   mov eax, 60
        xor edi, edi
        syscall

; rd: read ecx bytes to rsi, or end at the end of the input
rd:     test ecx, ecx
        jz .r
        push rsi
        push rcx
        xor eax, eax
        xor edi, edi
        mov edx, ecx
        syscall
        pop rcx
        pop rsi
        test rax, rax
        jle quit
        add rsi, rax
        sub ecx, eax
        jmp rd
.r:     ret

; emit: note record al with ecx bytes from rsi. Keeps every register.
emit:   push rax
        push rcx
        push rsi
        push rdi
        mov rdi, [outp]
        stosb
        mov [rdi], cx
        add rdi, 2
        rep movsb
        mov [outp], rdi
        pop rdi
        pop rsi
        pop rcx
        pop rax
        ret

; the doors the brick calls, and the four it brings its own of on Brix OS
pci:    mov eax, -1
        cmp ebx, [hubslot]
        jne .r
        cmp ecx, 256
        jae .r
        mov eax, ecx
        and eax, 0xFC
        mov [lastoff], eax
        mov eax, [cfg + rax]
.r:     ret
ih_out: push rax
        push rcx
        push rsi
        mov ecx, [lastoff]
        mov [cfg + rcx], eax
        mov [tmp], ecx
        mov [tmp + 4], eax
        lea rsi, [tmp]
        mov ecx, 8
        mov al, 0xF2
        call emit
        pop rsi
        pop rcx
        pop rax
        ret
ih_outw:
        push rax
        push rcx
        mov ecx, [lastoff]
        mov [cfg + rcx], ax
        mov eax, [cfg + rcx]
        call ih_out
        pop rcx
        pop rax
        ret
ih_window:
        mov [tmp], rax
        push rcx
        lea rsi, [tmp]
        mov ecx, 8
        mov al, 0xF5
        call emit
        pop rcx
        lea rax, [regs]
        ret
ih_ms:  ret
tick_want:
        mov [wantms], eax
        mov byte [wanted], 1
        ret
msi_on: mov eax, 0xFEE00000
        mov edx, 48
        ret
print:  push rax
        push rcx
        mov ecx, edx
        mov al, 0xF3
        call emit
        pop rcx
        pop rax
        ret
%include "bricks/ish.asm"
section .bss
        alignb 4096
regs:    resb 4096
cfg:     resb 260
hdr:     resb 4
body:    resb 65540
outb:    resb 16384
outp:    resq 1
msg:     resb 32
tmp:     resb 160
lastoff: resd 1
hubslot: resd 1
wantms:  resd 1
oldout:  resd 1
wanted:  resb 1
