; xargs: runs a command with the words it reads as more arguments: find . | xargs grep x.
; The command is echo when none is given. When the words do not fit in one run, the
; command runs again with the rest. Exit status: 0, 123 when a run failed, 127 when the
; command cannot be found. Simpler cannot run a program it does not name, so this is asm.
; Build: nasm -f elf64 xargs.asm -o xargs.o && ld xargs.o -o xargs
default rel
IN_MAX   equ 262144                     ; the bytes of words it reads
RUN_MAX  equ 6000                       ; the bytes of words one run takes (Brix OS has 8 KiB)
WORDS    equ 1000                       ; the words one run takes
section .text
global _start
_start:
        mov rax, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        lea r15, [rsp + 16 + rax * 8]   ; r15 = the settings
        lea rdi, [vec]                  ; the command and its own arguments first
        lea rcx, [echo]
        dec eax
        jnz .a
        mov [rdi], rcx
        add rdi, 8
        jmp .read
.a:     mov rcx, [rbp]
        mov [rdi], rcx
        add rdi, 8
        add rbp, 8
        dec eax
        jnz .a
.read:  mov r14, rdi                    ; r14 = where the words read go in vec
        lea rsi, [inbuf]                ; read all of stdin
        xor ebx, ebx                    ; rbx = bytes read
.r:     xor eax, eax
        xor edi, edi
        lea rsi, [inbuf + rbx]
        mov edx, IN_MAX
        sub edx, ebx
        jz .full
        syscall
        test rax, rax
        jle .got
        add rbx, rax
        jmp .r
.full:  lea rsi, [toolong]
        mov edx, toolong_len
        call say
.got:   mov byte [inbuf + rbx], 0
        lea r12, [inbuf]                ; r12 = the next byte to look at
        lea r13, [inbuf + rbx]          ; r13 = the end
        mov dword [status], 0
        mov byte [ran], 0
.run:   mov rdi, r14                    ; gather one run's words
        xor ecx, ecx                    ; ecx = their bytes
        xor edx, edx                    ; edx = how many
.skip:  cmp r12, r13
        jae .go
        movzx eax, byte [r12]
        cmp al, ' '
        je .sp
        cmp al, 9
        je .sp
        cmp al, 10
        jne .word
.sp:    inc r12
        jmp .skip
.word:  test edx, edx
        jz .take                        ; a run takes at least one word
        cmp ecx, RUN_MAX
        jae .go
        cmp edx, WORDS
        jae .go
.take:  mov [rdi], r12
        add rdi, 8
        inc edx
.w:     inc r12
        inc ecx
        cmp r12, r13
        jae .go
        movzx eax, byte [r12]
        cmp al, ' '
        je .end
        cmp al, 9
        je .end
        cmp al, 10
        jne .w
.end:   mov byte [r12], 0
        inc r12
        inc ecx
        jmp .skip
.go:    test edx, edx
        jnz .now
        cmp byte [ran], 0
        jne .done                       ; no words left
.now:   mov qword [rdi], 0
        mov byte [ran], 1
        call run
        cmp r12, r13
        jb .run
.done:  mov eax, 60
        mov edi, [status]
        syscall

; run: the command in vec, in a program of its own; wait for it to end.
run:    mov eax, 57                     ; fork
        syscall
        test rax, rax
        jz child
        js .bad
        mov rdi, rax
        mov eax, 61                     ; wait4(pid, &how, 0, 0)
        lea rsi, [how]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, [how]
        test eax, 0x7F
        jnz .bad                        ; a signal ended it
        shr eax, 8
        and eax, 0xFF
        jz .r
        cmp eax, 127
        jne .bad
        mov eax, 60                     ; the command is not there: stop
        mov edi, 127
        syscall
.bad:   mov dword [status], 123
.r:     ret

child:  mov rsi, [vec]
        mov al, '/'
        call has
        jnc .path
        mov rdi, rsi                    ; a path: run it as it is
        call exec
        jmp .no
.path:  lea rsi, [path_set]             ; PATH from the settings, else /bin:/usr/bin
        mov r8, r15
.e:     mov rdi, [r8]
        test rdi, rdi
        jz .dirs
        add r8, 8
        mov rax, 'PATH=' & 0xFFFFFFFFFF
        mov rcx, [rdi]
        shl rcx, 24
        shr rcx, 24
        cmp rax, rcx
        jne .e
        lea rsi, [rdi + 5]
.dirs:  lea rdi, [pathbuf]              ; the next folder, then /, then the command
.d:     lodsb
        cmp al, ':'
        je .try
        test al, al
        jz .try
        stosb
        jmp .d
.try:   push rsi
        push rax
        mov byte [rdi], '/'
        inc rdi
        mov rsi, [vec]
.c:     lodsb
        stosb
        test al, al
        jnz .c
        lea rdi, [pathbuf]
        call exec
        pop rax
        pop rsi
        test al, al
        jnz .dirs
.no:    lea rsi, [cannot]
        mov edx, cannot_len
        call say
        mov rsi, [vec]
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .s
        inc edx
        jmp .l
.s:     call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov eax, 60
        mov edi, 127
        syscall

exec:   mov eax, 59                     ; execve(rdi, vec, settings): back only if it failed
        lea rsi, [vec]
        mov rdx, r15
        syscall
        ret

has:    push rsi                        ; CF when the text at rsi has the byte al
.l:     mov cl, [rsi]
        test cl, cl
        jz .no
        cmp cl, al
        je .yes
        inc rsi
        jmp .l
.yes:   pop rsi
        stc
        ret
.no:    pop rsi
        clc
        ret

say:                                    ; write edx bytes at rsi to stderr
        mov eax, 1
        mov edi, 2
        syscall
        ret

section .rodata
echo:   db "echo", 0
path_set: db "/bin:/usr/bin", 0
cannot: db "xargs: cannot run "
cannot_len equ $ - cannot
toolong: db "xargs: the input is too long; the first 256 KiB is used", 10
toolong_len equ $ - toolong
nl:     db 10

section .bss
status: resd 1
how:    resd 1
ran:    resb 1
        alignb 8
vec:    resq 4096 + WORDS + 1
pathbuf: resb 4096 + 256
inbuf:  resb IN_MAX + 1
