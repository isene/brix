; welcome: says "Welcome to Brix OS" with its version, then becomes bare. The desk's first
; glass starts with it (programs/tilerc). The version is the one uname -v gives.
; Build: nasm -f elf64 welcome.asm -o welcome.o && ld welcome.o -o welcome
default rel
section .text
global _start
_start: mov rax, [rsp]                  ; argc
        lea r12, [rsp + rax * 8 + 16]   ; the environment, for bare
        mov eax, 63                     ; uname(buf): six names, 65 bytes each
        lea rdi, [uts]
        syscall
        lea rsi, [uts + 3 * 65 + 3]     ; the version, past its "#1 "
        lea rdi, [line + hello_len]
.c:     lodsb
        stosb
        test al, al
        jnz .c
        mov byte [rdi - 1], 10
        lea rsi, [line]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 59                     ; execve: bare takes over
        lea rdi, [bare]
        lea rsi, [argv]
        mov rdx, r12
        syscall
        mov eax, 60
        mov edi, 1
        syscall

section .data
line:   db "Welcome to "
hello_len equ $ - line
        times 70 db 0
bare:   db "/bin/bare", 0
argv:   dq bare, 0
section .bss
uts:    resb 6 * 65
