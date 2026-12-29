; still: does the clock stand still while a program runs? It reads the clock for a
; second and prints the longest stretch, in us of the CPU's own counter, in which every
; read gave the same time.
; Build: nasm -f elf64 still.asm -o still.o && ld still.o -o still
default rel
global _start
section .bss
ts:     resq 2
buf:    resb 24
section .text
now:    mov eax, 228                    ; clock_gettime(CLOCK_MONOTONIC)
        mov edi, 1
        lea rsi, [ts]
        syscall
        imul rax, [ts], 1000000000
        add rax, [ts + 8]
        ret
tsc:    rdtsc
        shl rdx, 32
        or rax, rdx
        ret
_start: call now
        mov r12, rax                    ; the start: the clock, the counter
        mov r14, rax                    ; the time last read
        call tsc
        mov r13, rax
        mov r15, rax                    ; the counter when that time was first read
        xor ebx, ebx                    ; the longest stretch
.l:     call tsc                        ; before the read: another program's turn between a
        mov r8, rax                     ; read and its count would look like a stand-still
        call now
        mov rbp, rax
        call tsc
        cmp rbp, r14
        je .same
        mov r14, rbp
        mov r15, rax
        jmp .t
.same:  mov rax, r8
        sub rax, r15
        jb .t
        cmp rax, rbx
        cmova rbx, rax
.t:     mov rax, rbp
        sub rax, r12
        cmp rax, 1000000000
        jb .l
        push rax                        ; the ns that passed
        call tsc
        sub rax, r13
        mov rcx, rax                    ; the counts in them
        pop rax
        mul rbx
        div rcx
        xor edx, edx
        mov ecx, 1000
        div rcx                         ; the longest stretch in us
        lea rdi, [buf + 23]
        mov byte [rdi], 10
        mov ecx, 10
.d:     xor edx, edx
        div rcx
        add dl, '0'
        dec rdi
        mov [rdi], dl
        test rax, rax
        jnz .d
        lea rdx, [buf + 24]
        sub rdx, rdi
        mov rsi, rdi
        mov edi, 1
        mov eax, 1
        syscall
        mov eax, 60
        xor edi, edi
        syscall
