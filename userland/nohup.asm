; nohup: runs a command that goes on when its terminal hangs up, as Linux's nohup: SIGHUP is
; ignored, and output meant for the terminal goes to nohup.out. Called nice, the same
; program runs the command as it is: Brix OS gives every program the same share of the CPU,
; so -n N changes nothing, and nice alone prints 0. Called setsid, it runs the command in a
; session of its own, so the command outlives the terminal it came from.
; Build: nasm -f elf64 nohup.asm -o nohup.o && ld nohup.o -o nohup
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 8]              ; argv
        lea r15, [rbp + rbx * 8 + 8]    ; the settings
        mov rsi, [rbp]                  ; argv[0]: called nice?
        xor ecx, ecx
.n:     cmp byte [rsi + rcx], 0
        je .nend
        inc rcx
        jmp .n
.nend:  lea r12, [rbp + 8]              ; r12 = the command's argv
        cmp rcx, 4
        jb nohup
        cmp dword [rsi + rcx - 4], 'tsid'
        je setsid
        cmp dword [rsi + rcx - 4], 'nice'
        jne nohup

nice:   mov rsi, [r12]                  ; drop -n N, -nN and -N
        test rsi, rsi
        jz .zero
        cmp byte [rsi], '-'
        jne run
        add r12, 8
        cmp word [rsi], '-n'
        jne nice
        cmp byte [rsi + 2], 0
        jne nice
        cmp qword [r12], 0              ; -n and then its number
        je usage
        add r12, 8
        jmp nice
.zero:  mov eax, 1                      ; no command: the niceness, always 0
        mov edi, 1
        lea rsi, [zero]
        mov edx, 2
        syscall
        xor edi, edi
        jmp exit

setsid: cmp qword [r12], 0
        je usage
        mov eax, 112                    ; setsid
        syscall
        test eax, eax
        jns run
        mov eax, 57                     ; a group's leader may not: its child does it
        syscall
        test eax, eax
        jz setsid
        js run                          ; no room for a child: run it as it is
        xor edi, edi
        jmp exit

nohup:  cmp qword [r12], 0
        je usage
        mov eax, 13                     ; rt_sigaction(SIGHUP, SIG_IGN, 0, 8)
        mov edi, 1
        lea rsi, [ign]
        xor edx, edx
        mov r10d, 8
        syscall
        xor edi, edi                    ; input from a terminal: from /dev/null instead
        call tty
        jnc .out
        mov eax, 2
        lea rdi, [null]
        xor esi, esi
        syscall
        test eax, eax
        js .out
        mov edi, eax
        xor esi, esi
        mov eax, 33                     ; dup2(fd, 0)
        syscall
.out:   mov edi, 1                      ; output to a terminal: to nohup.out instead
        call tty
        jnc .err
        mov eax, 2                      ; open("nohup.out", O_WRONLY | O_CREAT | O_APPEND)
        lea rdi, [outf]
        mov esi, 0x441
        mov edx, 0o600
        syscall
        test eax, eax
        js cannot
        mov edi, eax
        mov esi, 1
        mov eax, 33                     ; dup2(fd, 1)
        syscall
        lea rsi, [m_out]
        mov edx, m_out_n
        call say
.err:   mov edi, 2                      ; errors to a terminal: where output goes
        call tty
        jnc run
        mov edi, 1
        mov esi, 2
        mov eax, 33                     ; dup2(1, 2)
        syscall

; run: the command at r12, from PATH when its name has no /.
run:    mov rsi, [r12]
        test rsi, rsi
        jz usage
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
        lea rcx, [pathbuf + 4096]
        cmp rdi, rcx
        jae .d                          ; a folder name longer than that is cut
        stosb
        jmp .d
.try:   push rsi
        push rax
        mov byte [rdi], '/'
        inc rdi
        mov rsi, [r12]
        mov ecx, 255
.c:     lodsb
        stosb
        test al, al
        jz .run
        dec ecx
        jnz .c
        mov byte [rdi], 0
.run:   lea rdi, [pathbuf]
        call exec
        pop rax
        pop rsi
        test al, al
        jnz .dirs
.no:    lea rsi, [m_run]
        mov edx, m_run_n
        call say
        mov rsi, [r12]
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .s
        inc edx
        jmp .l
.s:     call say
        lea rsi, [nl]
        mov edx, 1
        call say
        mov edi, 127
exit:   mov eax, 60
        syscall

exec:   mov eax, 59                     ; execve(rdi, argv, settings): back only if it failed
        mov rsi, r12
        mov rdx, r15
        syscall
        ret

tty:    mov eax, 16                     ; CF when fd edi is a terminal: ioctl(TCGETS)
        mov esi, 0x5401
        lea rdx, [termios]
        syscall
        test eax, eax
        js .no
        stc
        ret
.no:    clc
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

say:    mov eax, 1                      ; edx bytes at rsi to stderr
        mov edi, 2
        syscall
        ret

cannot: lea rsi, [m_open]
        mov edx, m_open_n
        call say
        mov edi, 125
        jmp exit
usage:  lea rsi, [m_use]
        mov edx, m_use_n
        call say
        mov edi, 125
        jmp exit

section .rodata
ign:    dq 1, 0, 0, 0                   ; SIG_IGN, no flags, no restorer, no mask
path_set: db "/bin:/usr/bin", 0
null:   db "/dev/null", 0
outf:   db "nohup.out", 0
zero:   db "0", 10
m_out:  db "nohup: output goes to nohup.out", 10
m_out_n equ $ - m_out
m_open: db "nohup: cannot open nohup.out", 10
m_open_n equ $ - m_open
m_run:  db "nohup: cannot run "
m_run_n equ $ - m_run
m_use:  db "usage: nohup COMMAND [ARG]...  or  nice [-n N] COMMAND [ARG]...  or  setsid COMMAND [ARG]...", 10
m_use_n equ $ - m_use
nl:     db 10

section .bss
termios: resb 64
        alignb 8
pathbuf: resb 4096 + 256
