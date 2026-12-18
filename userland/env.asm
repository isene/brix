; env [-i] [-u NAME] [NAME=value]... [program [words]]: runs a program with settings added
; or changed, found by PATH. -i starts with no settings, -u NAME drops one. With no program it prints each
; setting (NAME=value), one a line. Simpler cannot list settings, so this tool is asm.
; Build: nasm -f elf64 env.asm -o env.o && ld env.o -o env
default rel
MAXE equ 1000                           ; settings at most

section .text
global _start
_start:
        mov rax, [rsp]                  ; argc
        lea r12, [rsp + 16]             ; r12 = the next word
        lea rbx, [rsp + 16 + rax * 8]   ; past argv and its 0: the settings
        lea r13, [evs]                  ; r13 = the end of our list of settings
        lea r15, [evs + MAXE * 8]
.cp:    mov rax, [rbx]
        test rax, rax
        jz .args
        cmp r13, r15
        jae .args
        mov [r13], rax
        add r13, 8
        add rbx, 8
        jmp .cp
.args:  mov rsi, [r12]
        test rsi, rsi
        jz .print
        cmp word [rsi], "-i"
        jne .du
        cmp byte [rsi + 2], 0
        jne .du
        lea r13, [evs]
        jmp .next
.du:    cmp word [rsi], "-u"
        jne .dd
        cmp byte [rsi + 2], 0
        jne .dd
        add r12, 8
        mov rsi, [r12]
        test rsi, rsi
        jz .print
        call unset
        jmp .next
.dd:    cmp word [rsi], "--"
        jne .as
        cmp byte [rsi + 2], 0
        jne .as
        add r12, 8
        jmp .run
.as:    xor ecx, ecx                    ; a word with = in it is a setting
.eq:    mov al, [rsi + rcx]
        test al, al
        jz .run
        inc ecx
        cmp al, '='
        jne .eq
        lea rdx, [evs]                  ; ecx = the length of "NAME=": one of that name
.fn:    cmp rdx, r13                    ; gives way to it
        jae .app
        mov rdi, [rdx]
        push rsi
        push rcx
        repe cmpsb
        pop rcx
        pop rsi
        je .set
        add rdx, 8
        jmp .fn
.app:   cmp r13, r15
        jae .next
        add r13, 8
.set:   mov [rdx], rsi
.next:  add r12, 8
        jmp .args

.run:   mov qword [r13], 0
        mov rsi, [r12]
        test rsi, rsi
        jz .print
        mov rdi, rsi                    ; a name with a / in it is a path
.sl:    mov al, [rdi]
        test al, al
        jz .path
        inc rdi
        cmp al, '/'
        jne .sl
        mov rdi, rsi
        call exec
        jmp .nf
.path:  lea r14, [defp]                 ; r14 = the folders to look in: PATH
        lea rdx, [evs]
.pf:    mov rax, [rdx]
        test rax, rax
        jz .dir
        add rdx, 8
        cmp dword [rax], "PATH"
        jne .pf
        cmp byte [rax + 4], '='
        jne .pf
        lea r14, [rax + 5]
.dir:   lea rdi, [buf]
.dc:    mov al, [r14]
        test al, al
        jz .de
        cmp al, ':'
        je .de
        inc r14
        lea rcx, [buf + 2000]
        cmp rdi, rcx
        jae .dc
        stosb
        jmp .dc
.de:    mov al, '/'
        stosb
        mov rsi, [r12]
.nc:    lea rcx, [buf + 4095]
        cmp rdi, rcx
        jae .nf
        lodsb
        stosb
        test al, al
        jnz .nc
        lea rdi, [buf]
        call exec
        cmp byte [r14], 0
        je .nf
        inc r14
        jmp .dir
.nf:    lea rdi, [buf]                  ; "env: NAME: not found"
        mov dword [rdi], "env:"
        mov byte [rdi + 4], ' '
        add rdi, 5
        mov rsi, [r12]
.n1:    lodsb
        test al, al
        jz .n2
        lea rcx, [buf + 4000]
        cmp rdi, rcx
        jae .n2
        stosb
        jmp .n1
.n2:    lea rsi, [nfs]
        mov ecx, nfl
        rep movsb
        lea rsi, [buf]
        mov rdx, rdi
        sub rdx, rsi
        mov eax, 1
        mov edi, 2
        syscall
        mov eax, 60
        mov edi, 127
        syscall

.print: mov qword [r13], 0
        lea rbx, [evs]
        lea rdi, [buf]                  ; rdi = where the next byte goes
.e:     mov rsi, [rbx]
        test rsi, rsi
        jz .done
        add rbx, 8
.c:     lodsb
        test al, al
        jz .nl
        stosb
        call room
        jmp .c
.nl:    mov byte [rdi], 10
        inc rdi
        call room
        jmp .e
.done:  call flush
        mov eax, 60
        xor edi, edi
        syscall

exec:                                   ; rdi = a path: become that program, or come back
        mov eax, 59
        mov rsi, r12
        lea rdx, [evs]
        syscall
        ret

unset:                                  ; rsi = a NAME: drop NAME=... from the list (r13 its end)
        lea rdx, [evs]
.u:     cmp rdx, r13
        jae .ur
        mov rdi, [rdx]
        xor ecx, ecx
.uc:    mov al, [rsi + rcx]
        test al, al
        jz .ue
        cmp al, [rdi + rcx]
        jne .un
        inc ecx
        jmp .uc
.ue:    cmp byte [rdi + rcx], '='
        jne .un
        lea rdi, [rdx + 8]              ; one of that name: the rest move up one
.um:    cmp rdi, r13
        jae .ud
        mov rax, [rdi]
        mov [rdi - 8], rax
        add rdi, 8
        jmp .um
.ud:    sub r13, 8
        jmp .u
.un:    add rdx, 8
        jmp .u
.ur:    ret

room:                                   ; write the buffer out when it is full
        lea rax, [buf + 4096]
        cmp rdi, rax
        jb .r
        call flush
.r:     ret

flush:                                  ; write what the buffer has to stdout
        push rsi
        lea rsi, [buf]
        mov rdx, rdi
        sub rdx, rsi
        jz .r
        mov eax, 1
        mov edi, 1
        syscall
.r:     lea rdi, [buf]
        pop rsi
        ret

section .rodata
defp:   db "/bin:/usr/bin", 0
nfs:    db ": not found", 10
nfl     equ $ - nfs

section .bss
buf:    resb 4096
evs:    resq MAXE + 2
