; clock: the time a program reads (clock_gettime, gettimeofday). It never goes back, it
; moves in steps far under a millisecond, the two calls agree, and a short sleep takes its
; time. It prints "clock right", or "clock: step X wrong" at the first that goes wrong.
; Build: nasm -f elf64 clock.asm -o clock.o && ld clock.o -o clock
default rel

%macro STEP 2                           ; its letter, and the jump that means wrong
        mov bl, %1
        %2 wrong
%endmacro

section .text
global _start
_start:
        mov edi, 1
        call now
        mov r13, rax
        mov r12d, 20000                 ; reads
        xor r14d, r14d                  ; how many gave a new time
.r:     mov edi, 1
        call now
        cmp rax, r13
        STEP 'a', jb                    ; back in time
        je .same
        inc r14d
.same:  mov r13, rax
        dec r12d
        jnz .r
        cmp r14d, 5000                  ; it stood still for most of them
        STEP 'b', jb

        ; gettimeofday, between two clock_gettime
        xor edi, edi
        call now
        mov r13, rax
        lea rdi, [ts]
        xor esi, esi
        mov eax, 96
        syscall
        imul r14, [ts], 1000000
        add r14, [ts + 8]
        xor edi, edi
        call now
        mov rcx, 1000
        xor edx, edx
        div rcx
        cmp r14, rax
        STEP 'c', ja                    ; later than the read after it
        mov rax, r13
        xor edx, edx
        div rcx
        cmp r14, rax
        STEP 'd', jb                    ; or before the one before it

        mov r12d, 20                    ; sleeps of 2.5 ms, a millisecond early at most
.s:     mov edi, 1
        call now
        mov r13, rax
        mov qword [ts], 0
        mov qword [ts + 8], 2500000
        lea rdi, [ts]
        xor esi, esi
        mov eax, 35
        syscall
        mov edi, 1
        call now
        sub rax, r13
        cmp rax, 1500000
        STEP 'e', jb
        dec r12d
        jnz .s
        lea rsi, [good]
        mov edx, good_len
        jmp say
wrong:  mov [badl], bl
        lea rsi, [bad]
        mov edx, bad_len
say:    mov edi, 1
        mov eax, 1
        syscall
        xor edi, edi
        mov eax, 60
        syscall

now:    lea rsi, [ts]                   ; edi = a clock: rax = its time in ns
        mov eax, 228
        syscall
        imul rax, [ts], 1000000000
        add rax, [ts + 8]
        ret

section .data
good:   db "clock right", 10
good_len equ $ - good
bad:    db "clock: step "
badl:   db "? wrong", 10
bad_len equ $ - bad
section .bss
ts:     resq 2
