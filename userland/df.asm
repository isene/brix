; df: how much room is left for files, in MiB. Brix OS keeps files in memory (1 GiB
; at most) and saves them to the disk; a file may not take the last 32 MiB, which
; programs need to start, so that room is not counted as free. Simpler has no call
; for this.
; Build: nasm -f elf64 df.asm -o df.o && ld df.o -o df
default rel
section .text
global _start
_start:
        cld
        mov eax, 137                    ; statfs("/", buf)
        lea rdi, [root]
        lea rsi, [st]
        syscall
        test rax, rax
        js .bad
        mov rcx, [st + 8]               ; the block size
        mov rax, [st + 16]              ; blocks
        mul rcx
        shr rax, 20
        mov r12, rax                    ; r12 = the size in MiB
        mov rax, [st + 32]              ; blocks a program may still take
        mul rcx
        shr rax, 20
        mov r13, rax                    ; r13 = free MiB
        mov r14, r12
        sub r14, r13                    ; r14 = used MiB
        lea rdi, [out]
        lea rsi, [head]
        mov ecx, head_len
        rep movsb
        mov rax, r12
        mov ecx, 6
        call num
        mov rax, r14
        mov ecx, 7
        call num
        mov rax, r13
        mov ecx, 7
        call num
        xor eax, eax                    ; used in per cent, rounded up
        test r12, r12
        jz .p
        imul rax, r14, 100
        add rax, r12
        dec rax
        xor edx, edx
        div r12
.p:     mov ecx, 4
        call num
        lea rsi, [tail]
        mov ecx, tail_len
        rep movsb
        lea rsi, [out]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        xor edi, edi
        jmp .end
.bad:   mov eax, 1
        mov edi, 2
        lea rsi, [err]
        mov edx, err_len
        syscall
        mov edi, 1
.end:   mov eax, 60
        syscall

; num: writes rax at rdi, right-aligned in ecx places.
num:    lea rsi, [digits + 20]
        mov r8, rsi
        mov r9d, 10
.d:     xor edx, edx
        div r9
        add dl, '0'
        dec rsi
        mov [rsi], dl
        test rax, rax
        jnz .d
        mov rdx, r8
        sub rdx, rsi                    ; rdx = the digits
.sp:    cmp rdx, rcx
        jae .c
        mov byte [rdi], ' '
        inc rdi
        dec rcx
        jmp .sp
.c:     mov rcx, rdx
        rep movsb
        ret

section .rodata
root:   db "/", 0
head:   db "Files      MiB   Used   Free Use% On", 10, "memory  "
head_len equ $ - head
tail:   db "% /", 10
tail_len equ $ - tail
err:    db "df: this system cannot say how much room is left", 10
err_len equ $ - err

section .bss
st:     resq 15
digits: resb 24
out:    resb 128
