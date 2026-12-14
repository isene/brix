; probe: a test of a connection whose other end goes quiet. Once DHCP gave an address it
; connects to 192.0.2.1 port 7, past the gateway, and asks for a quiet time of 2 s, a
; gap of 1 s and 3 tries (TCP_KEEPIDLE, TCP_KEEPINTVL, TCP_KEEPCNT). It sends one byte
; and waits up to 20 s for an answer. test/probe.py acks the byte, answers the first two
; asks and then no more: the read must end and SO_ERROR say ETIMEDOUT, and the program
; says "probe: timed out". With no asks it says "probe: waited" after 20 s.
; Build: nasm -f elf64 probe.asm -o probe.o && ld probe.o -o probe
default rel
section .text
global _start
_start:
        mov r12d, 100                   ; tries, 100 ms apart
.o:     mov eax, 41                     ; socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0)
        mov edi, 2
        mov esi, 0x801
        xor edx, edx
        syscall
        test eax, eax
        js .no
        mov r13d, eax
        mov ebx, 4                      ; options 4, 5 and 6 of TCP
.s:     mov edi, r13d                   ; setsockopt
        mov esi, 6
        mov edx, ebx
        lea rax, [set]
        lea r10, [rax + rbx*4 - 16]
        mov eax, 54
        mov r8d, 4
        syscall
        inc ebx
        cmp ebx, 6
        jbe .s
        mov eax, 42                     ; connect to 192.0.2.1:7
        mov edi, r13d
        lea rsi, [past]
        mov edx, 16
        syscall
        mov dword [len], 16
        mov eax, 51                     ; getsockname: an address yet?
        mov edi, r13d
        lea rsi, [buf]
        lea rdx, [len]
        syscall
        cmp dword [buf + 4], 0
        jne .on
        mov eax, 3                      ; none yet: close it, and 100 ms later again
        mov edi, r13d
        syscall
        mov eax, 35
        lea rdi, [ts]
        xor esi, esi
        syscall
        dec r12d
        jnz .o
        jmp .no
.on:    mov r12d, 40                    ; one byte, once the connection is made
.w:     mov eax, 1
        mov edi, r13d
        lea rsi, [zed]
        mov edx, 1
        syscall
        test eax, eax
        jg .sent
        mov eax, 35
        lea rdi, [ts]
        xor esi, esi
        syscall
        dec r12d
        jnz .w
        jmp .no
.sent:
        mov [pfd], r13d
        mov word [pfd + 4], 1           ; POLLIN
        mov eax, 7
        lea rdi, [pfd]
        mov esi, 1
        mov edx, 20000
        syscall
        xor eax, eax
        mov edi, r13d
        lea rsi, [buf]
        mov edx, 1
        syscall
        lea rsi, [tout]
        mov edx, toutlen
        mov dword [len], 4
        mov eax, 55                     ; getsockopt(SO_ERROR): why it ended
        mov edi, r13d
        mov esi, 1
        mov edx, 4
        lea r10, [buf]
        lea r8, [len]
        syscall
        lea rsi, [tout]
        mov edx, toutlen
        cmp dword [buf], 110            ; ETIMEDOUT
        je .say
.no:    lea rsi, [twait]
        mov edx, twaitlen
.say:   mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

section .data
tout:   db "probe: timed out", 10
toutlen equ $ - tout
twait:  db "probe: waited", 10
twaitlen equ $ - twait
zed:    db "z"
set:    dd 2, 1, 3
past:   dw 2, 7 << 8
        db 192, 0, 2, 1
        dq 0
ts:     dq 0, 100000000

section .bss
pfd:    resq 1
len:    resd 1
buf:    resb 64
