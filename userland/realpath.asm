; realpath: the whole path of each file named, from /, with . and .. and double slashes gone,
; as Linux's realpath. The folder part must be there; with -e the file too. Called readlink,
; it does the same with -f or -e, and without them prints where a link points (only
; /proc/self/exe is a link on Brix OS), or nothing and status 1.
; It lets the kernel do the work: chdir to the folder, then getcwd gives its whole path.
; Build: nasm -f elf64 realpath.asm -o realpath.o && ld realpath.o -o realpath
default rel
section .text
global _start
_start:
        mov rbx, [rsp]                  ; argc
        lea rbp, [rsp + 16]             ; argv[1]
        mov rsi, [rsp + 8]              ; argv[0]: called readlink?
        xor ecx, ecx
.n:     cmp byte [rsi + rcx], 0
        je .nend
        inc rcx
        jmp .n
.nend:  cmp rcx, 8
        jb .opts
        mov rax, 'readlink'
        cmp [rsi + rcx - 8], rax
        jne .opts
        mov byte [link], 1
.opts:  lea r12, [rbp]                  ; first pass: the options
        mov r13, rbx
.o:     dec r13
        jz .go
        mov rsi, [r12]
        add r12, 8
        cmp byte [rsi], '-'
        jne .o
        inc rsi
.of:    lodsb
        test al, al
        jz .o
        cmp al, 'e'
        je .e
        cmp al, 'f'
        je .f
        cmp al, 'm'
        je .f
        cmp al, 'q'
        je .of
        cmp al, 's'
        je .of
        jmp usage
.e:     mov byte [must], 1
.f:     mov byte [link], 0              ; -f, -e, -m: readlink works as realpath
        jmp .of

.go:    mov eax, 79                     ; getcwd: to come back to between names
        lea rdi, [home]
        mov esi, 4096
        syscall
        xor r14d, r14d                  ; the exit status
        dec rbx
        jz usage
.arg:   mov rsi, [rbp]
        add rbp, 8
        cmp byte [rsi], '-'
        je .next
        cmp byte [rsi], 0
        je .bad
        mov [name], rsi
        cmp byte [link], 0
        jne .rl
        call one
        test eax, eax
        jz .next
.bad:   mov r14d, 1
.next:  dec rbx
        jnz .arg
        mov eax, 60
        mov edi, r14d
        syscall

.rl:    mov eax, 89                     ; readlink(name, out, 4095)
        mov rdi, rsi
        lea rsi, [out]
        mov edx, 4095
        syscall
        test eax, eax
        jle .bad
        lea rsi, [out]
        mov byte [rsi + rax], 10
        lea edx, [eax + 1]
        mov eax, 1
        mov edi, 1
        syscall
        jmp .next

; one: print the whole path of [name]. eax = 0, or 1 when it cannot be found.
one:    mov rsi, [name]                 ; a folder: chdir to it, getcwd
        call isdir
        jc .dir
        mov rsi, [name]                 ; else split at the last /
        xor ecx, ecx
        mov rdx, -1
.s:     mov al, [rsi + rcx]
        test al, al
        jz .split
        cmp al, '/'
        jne .s1
        mov rdx, rcx
.s1:    inc rcx
        jmp .s
.split: lea rdi, [dot]
        lea r8, [rsi]                   ; the last part
        test rdx, rdx
        js .chd                         ; no /: the folder is here
        lea r8, [rsi + rdx + 1]
        lea rdi, [part]                 ; the folder part, "/" when it is empty
        mov ecx, edx
        cmp ecx, 4000
        ja .no
        push rsi
        rep movsb
        pop rsi
        lea rax, [part]
        cmp rdi, rax
        jne .z
        mov byte [rdi], '/'
        inc rdi
.z:     mov byte [rdi], 0
        lea rdi, [part]
.chd:   push r8
        mov eax, 80                     ; chdir(folder)
        syscall
        pop r8
        test eax, eax
        js .no
        cmp byte [must], 0
        je .cwd
        push r8
        mov eax, 4                      ; stat(last part): -e wants it there
        mov rdi, r8
        lea rsi, [st]
        syscall
        pop r8
        test eax, eax
        js .no
.cwd:   call cwd                        ; rdi = the end of the folder's path
        lea rax, [out + 1]
        cmp rdi, rax
        je .cat                         ; the folder is /
        mov byte [rdi], '/'
        inc rdi
.cat:   mov rsi, r8
.c:     lodsb
        test al, al
        jz .say
        stosb
        jmp .c
.dir:   mov eax, 80                     ; chdir(name)
        mov rdi, [name]
        syscall
        test eax, eax
        js .no
        call cwd
.say:   mov byte [rdi], 10
        inc rdi
        lea rsi, [out]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        call back
        xor eax, eax
        ret
.no:    call back
        lea rsi, [m_none]               ; "realpath: NAME: No such file or directory"
        mov edx, m_none_n
        call say
        mov rsi, [name]
        xor edx, edx
.l:     cmp byte [rsi + rdx], 0
        je .l2
        inc edx
        jmp .l
.l2:    call say
        lea rsi, [m_none2]
        mov edx, m_none2_n
        call say
        mov eax, 1
        ret

cwd:    mov eax, 79                     ; getcwd(out): rdi = the end of the path
        lea rdi, [out]
        mov esi, 4096
        syscall
        lea rdi, [out]
        xor al, al
        mov ecx, 4096
        repne scasb
        dec rdi
        ret

back:   mov eax, 80                     ; chdir back to where it started
        lea rdi, [home]
        syscall
        ret

isdir:  mov eax, 4                      ; CF when the path at rsi is a folder
        mov rdi, rsi
        lea rsi, [st]
        syscall
        test eax, eax
        js .no
        mov eax, [st + 24]              ; st_mode
        and eax, 0xF000
        cmp eax, 0x4000
        jne .no
        stc
        ret
.no:    clc
        ret

say:    mov eax, 1                      ; edx bytes at rsi to stderr
        mov edi, 2
        syscall
        ret

usage:  lea rsi, [m_use]
        mov edx, m_use_n
        call say
        mov eax, 60
        mov edi, 1
        syscall

section .rodata
dot:     db ".", 0
m_none:  db "realpath: "
m_none_n equ $ - m_none
m_none2: db ": No such file or directory", 10
m_none2_n equ $ - m_none2
m_use:   db "usage: realpath [-e] [-m] FILE...", 10
m_use_n  equ $ - m_use

section .bss
name:   resq 1
link:   resb 1
must:   resb 1
        alignb 8
st:     resb 144
home:   resb 4096
part:   resb 4096
out:    resb 4096 + 256
