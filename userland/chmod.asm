; chmod: sets each file's mode, from digits (600, 0755) or letters (u+x, go-w,
; a=r,u+w). -R, -f, -v and -c are taken and do nothing. Brix OS keeps the mode of a
; file made while it runs; folders, devices and the files it started with keep
; theirs. Simpler has no call that sets a mode, so this tool is asm.
; Build: nasm -f elf64 chmod.asm -o chmod.o && ld chmod.o -o chmod
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        xor r12d, r12d                  ; r12 = the mode's text
        xor r13d, r13d                  ; r13 = the exit status
        xor r15d, r15d                  ; r15 = files named
        dec rbx
        jle usage
.arg:   mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'             ; -R, -f, -v, -c; -w is a mode
        jne .word
        cmp byte [rsi + 2], 0
        jne .word
        movzx eax, byte [rsi + 1]
        cmp al, 'R'
        je .nx
        cmp al, 'f'
        je .nx
        cmp al, 'v'
        je .nx
        cmp al, 'c'
        je .nx
.word:  test r12, r12
        jnz .file
        mov r12, rsi
        xor eax, eax                    ; a mode at all?
        xor r9d, r9d
        call apply
        jc usage
        jmp .nx
.file:  mov r14, rsi
        inc r15d
        call one
.nx:    dec rbx
        jnz .arg
        test r15d, r15d
        jz usage
        mov eax, 60
        mov edi, r13d
        syscall

one:                                    ; the file at r14
        mov eax, 4                      ; stat(file, st)
        mov rdi, r14
        lea rsi, [st]
        syscall
        test rax, rax
        js .no
        mov eax, [st + 24]
        mov ecx, eax
        and ecx, 0xF000
        xor r9d, r9d
        cmp ecx, 0x4000                 ; a folder: X gives it x
        sete r9b
        and eax, 0o7777
        call apply
        mov esi, eax
        mov eax, 90                     ; chmod(file, mode)
        mov rdi, r14
        syscall
        test rax, rax
        jns .r
.no:    lea rsi, [no]
        mov edx, no_len
        call say
        mov rsi, r14
        call slen
        call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov r13d, 1
.r:     ret

; apply: the mode text at r12 on the mode in eax (r9d = 1 for a folder). eax = the
; new mode; CF when the text is no mode.
apply:
        mov rsi, r12
        movzx ecx, byte [rsi]
        sub ecx, '0'
        cmp ecx, 7
        ja .sym
        xor eax, eax                    ; digits: up to 4 of them, 0 to 7
        xor edx, edx
.oct:   movzx ecx, byte [rsi]
        test ecx, ecx
        jz .ok
        sub ecx, '0'
        cmp ecx, 7
        ja .bad
        shl eax, 3
        or eax, ecx
        inc rsi
        inc edx
        cmp edx, 4
        ja .bad
        jmp .oct
.sym:   mov r10d, eax                   ; r10 = the mode so far
.who0:  xor r11d, r11d                  ; r11 = the bits the clause may change
.who:   movzx ecx, byte [rsi]
        mov edx, 0o4700
        cmp cl, 'u'
        je .w
        mov edx, 0o2070
        cmp cl, 'g'
        je .w
        mov edx, 0o1007
        cmp cl, 'o'
        je .w
        mov edx, 0o7777
        cmp cl, 'a'
        jne .op0
.w:     or r11d, edx
        inc rsi
        jmp .who
.op0:   test r11d, r11d                 ; none named: all
        jnz .op
        mov r11d, 0o7777
.op:    movzx r8d, byte [rsi]           ; r8 = + - or =
        cmp r8b, '+'
        je .o
        cmp r8b, '-'
        je .o
        cmp r8b, '='
        jne .bad
.o:     inc rsi
        xor edx, edx                    ; edx = the bits it names
.perm:  movzx ecx, byte [rsi]
        mov eax, 0o444
        cmp cl, 'r'
        je .p
        mov eax, 0o222
        cmp cl, 'w'
        je .p
        mov eax, 0o111
        cmp cl, 'x'
        je .p
        mov eax, 0o6000
        cmp cl, 's'
        je .p
        mov eax, 0o1000
        cmp cl, 't'
        je .p
        cmp cl, 'X'                     ; x for a folder, or a file run by someone
        jne .do
        xor eax, eax
        test r9d, r9d
        jnz .x
        test r10d, 0o111
        jz .p
.x:     mov eax, 0o111
.p:     or edx, eax
        inc rsi
        jmp .perm
.do:    and edx, r11d
        cmp r8b, '+'
        jne .minus
        or r10d, edx
        jmp .after
.minus: cmp r8b, '-'
        jne .eq
        not edx
        and r10d, edx
        jmp .after
.eq:    mov eax, r11d
        not eax
        and r10d, eax
        or r10d, edx
.after: movzx ecx, byte [rsi]           ; another op, a comma, or the end
        cmp cl, '+'
        je .op
        cmp cl, '-'
        je .op
        cmp cl, '='
        je .op
        test cl, cl
        jz .end
        cmp cl, ','
        jne .bad
        inc rsi
        jmp .who0
.end:   mov eax, r10d
.ok:    clc
        ret
.bad:   stc
        ret

slen:                                   ; edx = the length of the text at rsi
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .r
        inc edx
        jmp .l
.r:     ret

say:                                    ; write edx bytes at rsi to stderr
        mov eax, 1
        mov edi, 2
        syscall
        ret

usage:  lea rsi, [use]
        mov edx, use_len
        call say
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
no:     db "chmod: cannot change "
no_len  equ $ - no
use:    db "usage: chmod MODE file ...", 10
use_len equ $ - use
nl:     db 10

section .bss
st:     resb 144
