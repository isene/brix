; holes: a test of mmap handing out again the room munmap gave back. 40000 times it
; takes 4 MiB, checks that its first and last bytes read 0, writes them, takes one page
; above it, and gives back the 4 MiB and the page of the round before. The 4 MiB is
; never the top room, so without reuse 156 GiB of addresses go, more than a program has.
; It prints "HOLES ok", or "HOLES no" when mmap fails and "HOLES dirty" when room came
; back with old bytes in it.
; Build: nasm -f elf64 holes.asm -o holes.o && ld holes.o -o holes
default rel
BIG equ 4 << 20
section .text
global _start
_start: xor r15d, r15d                  ; the page of the round before
        mov r14d, 40000
.loop:  mov esi, BIG
        call map
        cmp rax, -4096
        ja .no
        mov r12, rax
        cmp byte [r12], 0
        jne .dirty
        cmp byte [r12 + BIG - 1], 0
        jne .dirty
        mov byte [r12], 0x55
        mov byte [r12 + BIG - 1], 0x55
        mov esi, 4096
        call map
        cmp rax, -4096
        ja .no
        mov r13, rax
        cmp byte [r13], 0
        jne .dirty
        mov byte [r13], 0x55
        mov eax, 11                     ; munmap the 4 MiB
        mov rdi, r12
        mov esi, BIG
        syscall
        test r15, r15
        jz .first
        mov eax, 11                     ; and the page before
        mov rdi, r15
        mov esi, 4096
        syscall
.first: mov r15, r13
        dec r14d
        jnz .loop
        lea rsi, [ok]
        mov edx, ok_len
        jmp say
.no:    lea rsi, [no]
        mov edx, no_len
        jmp say
.dirty: lea rsi, [dirty]
        mov edx, dirty_len
say:    mov eax, 1
        mov edi, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall

map:    mov eax, 9                      ; mmap(0, rsi, READ | WRITE, PRIVATE | ANONYMOUS, -1, 0)
        xor edi, edi
        mov edx, 3
        mov r10d, 0x22
        mov r8, -1
        xor r9d, r9d
        syscall
        ret

section .data
ok:     db "HOLES ok", 10
ok_len  equ $ - ok
no:     db "HOLES no", 10
no_len  equ $ - no
dirty:  db "HOLES dirty", 10
dirty_len equ $ - dirty
