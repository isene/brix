; yes: prints y (or the words given) over and over until whoever reads it stops.
; A write that fails ends it with 1, so yes | head -3 stops after three lines, and
; yes > file on a full disk says that it did not finish.
; Build: nasm -f elf64 yes.asm -o yes.o && ld yes.o -o yes
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        lea rdi, [line]
        dec rbx
        jnz .w
        mov byte [rdi], 'y'             ; no words: y
        inc rdi
        jmp .end
.w:     mov rsi, [rbp]                  ; the words, with a space between
        add rbp, 8
.c:     lodsb
        test al, al
        jz .sp
        lea rcx, [line + 1000]
        cmp rdi, rcx
        jae .end                        ; a line longer than that is cut
        stosb
        jmp .c
.sp:    dec rbx
        jz .end
        mov byte [rdi], ' '
        inc rdi
        jmp .w
.end:   mov byte [rdi], 10
        inc rdi
        lea rsi, [line]
        sub rdi, rsi
        mov r12, rdi                    ; r12 = one line's length
        lea rdi, [buf]                  ; fill the buffer with whole lines
.f:     lea rax, [rdi + r12]
        lea rcx, [buf + 8192]
        cmp rax, rcx
        ja .full
        lea rsi, [line]
        mov rcx, r12
        rep movsb
        jmp .f
.full:  lea rsi, [buf]
        sub rdi, rsi
        mov r13, rdi                    ; r13 = the bytes of whole lines in buf
.out:   mov eax, 1
        mov edi, 1
        lea rsi, [buf]
        mov rdx, r13
        syscall
        test rax, rax
        jg .out
        mov eax, 60                     ; the reader has gone, or the disk is full
        mov edi, 1
        syscall

section .bss
line:   resb 1024
buf:    resb 8192
