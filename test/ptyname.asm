; ptyname: a test of what openpty and ttyname need, as sshd uses them for a login with a
; terminal. glibc's openpty opens /dev/ptmx and asks for the slave side with the ioctl
; TIOCGPTPEER; ttyname reads the link /proc/self/fd/N and checks that stat of that name
; gives the same file. Before, Brix OS answered TIOCGPTPEER with 0, and glibc took fd 0,
; the console, for the slave. Last a child calls setsid, as sshd does before it gives
; the login its terminal: /dev/tty must fail then, and lead to the slave once the child
; has opened it (what the child writes there, the master reads).
; It prints "ptyname: " and one letter a check, y when right and n when not. The right
; answer is "ptyname: yyyyyyyy".
; Build: nasm -f elf64 ptyname.asm -o ptyname.o && ld ptyname.o -o ptyname
default rel
section .text
global _start
_start:
        lea r15, [msg + 9]              ; where the next letter goes
        mov eax, 2                      ; open /dev/ptmx, O_RDWR | O_NOCTTY
        lea rdi, [ptmx]
        mov esi, 0x102
        syscall
        mov r12d, eax
        mov eax, 16                     ; ioctl TIOCSPTLCK: unlock it
        mov edi, r12d
        mov esi, 0x40045431
        lea rdx, [zero]
        syscall
        mov eax, 16                     ; ioctl TIOCGPTN: its number
        mov edi, r12d
        mov esi, 0x80045430
        lea rdx, [ptn]
        syscall
        mov eax, 16                     ; ioctl TIOCGPTPEER: the slave side, a new fd
        mov edi, r12d
        mov esi, 0x5441
        mov edx, 0x102
        syscall
        mov r13, rax
        cmp rax, 3                      ; not 0, 1 or 2, which are the console
        setge al
        call put
        cmp r13, 3
        jl out                          ; no slave: the rest stays n
        mov eax, 1                      ; what the slave writes, the master reads
        mov edi, r13d
        lea rsi, [okw]
        mov edx, 2
        syscall
        xor eax, eax
        mov edi, r12d
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp rax, 2
        sete al
        cmp word [buf], "ok"
        sete cl
        and al, cl
        call put
        lea rdi, [proc + 14]            ; readlink /proc/self/fd/<slave>: /dev/pts/<n>
        mov eax, r13d
        call itoa
        lea rdi, [name + 9]
        mov eax, [ptn]
        call itoa
        lea rdx, [name]
        sub rdi, rdx
        mov rbx, rdi                    ; the name's length
        mov eax, 89
        lea rdi, [proc]
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp rax, rbx
        sete al
        mov rcx, rbx
        lea rsi, [buf]
        lea rdi, [name]
        repe cmpsb
        sete cl
        and al, cl
        call put
        mov eax, 4                      ; stat of that name and fstat of the slave: one
        lea rdi, [name]                 ; terminal, the same device, inode and rdev
        lea rsi, [sta]
        syscall
        mov ebx, eax
        mov eax, 5
        mov edi, r13d
        lea rsi, [stb]
        syscall
        or eax, ebx
        sete al
        mov ecx, [sta + 24]
        and ecx, 0xF000
        cmp ecx, 0x2000                 ; S_IFCHR
        sete cl
        and al, cl
        mov rcx, [sta]
        cmp rcx, [stb]
        sete cl
        and al, cl
        mov rcx, [sta + 8]
        cmp rcx, [stb + 8]
        sete cl
        and al, cl
        mov rcx, [sta + 40]
        cmp rcx, [stb + 40]
        sete cl
        and al, cl
        call put
        mov eax, 16                     ; ioctl TCGETS on the slave: a terminal
        mov edi, r13d
        mov esi, 0x5401
        lea rdx, [buf]
        syscall
        test rax, rax
        sete al
        call put
        mov eax, 16                     ; TIOCGPTPEER on the slave: an error (Linux
        mov edi, r13d                   ; says EIO, Brix OS ENOTTY)
        mov esi, 0x5441
        mov edx, 0x102
        syscall
        test rax, rax
        sets al
        call put
        mov eax, 57                     ; fork: the child leaves its terminal
        syscall
        test eax, eax
        jz child
        mov edi, eax                    ; wait4(child, &status, 0, 0)
        mov eax, 61
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        mov ebx, [status]               ; its exit code has a bit for each check that
        test ebx, 0x7F                  ; failed; a child killed failed both
        jz .ex
        mov ebx, 0x300
.ex:    shr ebx, 8
        mov eax, 16                     ; FIONBIO: the master reads without waiting
        mov edi, r12d
        mov esi, 0x5421
        lea rdx, [one]
        syscall
        xor eax, eax
        mov edi, r12d
        lea rsi, [buf]
        mov edx, 64
        syscall
        cmp rax, 2
        jne .tn
        cmp word [buf], "tt"
        je .ty
.tn:    or ebx, 2
.ty:    test bl, 1
        sete al
        call put
        test bl, 2
        sete al
        call put
out:    mov eax, 1
        mov edi, 1
        lea rsi, [msg]
        mov edx, msg_len
        syscall
        mov eax, 60
        xor edi, edi
        syscall

child:  xor ebx, ebx                     ; ebx = a bit for each check that failed
        mov eax, 112                    ; setsid: no terminal now
        syscall
        mov eax, 2                      ; so /dev/tty says ENXIO
        lea rdi, [tty]
        mov esi, 2
        syscall
        cmp rax, -6
        je .c1
        or ebx, 1
.c1:    mov eax, 2                      ; open the slave with no O_NOCTTY: it becomes
        lea rdi, [name]                 ; the child's terminal
        mov esi, 2
        syscall
        mov eax, 2                      ; and /dev/tty opens it
        lea rdi, [tty]
        mov esi, 2
        syscall
        test rax, rax
        js .bad
        mov edi, eax                    ; "tt" there reaches the master
        mov eax, 1
        lea rsi, [ttw]
        mov edx, 2
        syscall
        cmp rax, 2
        je .c2
.bad:   or ebx, 2
.c2:    mov eax, 60
        mov edi, ebx
        syscall

put:    mov cl, 'n'                     ; the next letter: y when al is 1
        test al, al
        jz .p
        mov cl, 'y'
.p:     mov [r15], cl
        inc r15
        ret

itoa:   mov ecx, 10                     ; eax as digits at rdi, then a 0; rdi = that 0
        xor r8d, r8d
.d:     xor edx, edx
        div ecx
        add dl, '0'
        push rdx
        inc r8d
        test eax, eax
        jnz .d
.p:     pop rax
        stosb
        dec r8d
        jnz .p
        mov byte [rdi], 0
        ret

section .data
msg:    db "ptyname: nnnnnnnn", 10
msg_len equ $ - msg
ptmx:   db "/dev/ptmx", 0
tty:    db "/dev/tty", 0
okw:    db "ok"
ttw:    db "tt"
one:    dd 1
zero:   dd 0
proc:   db "/proc/self/fd/", 0, 0, 0, 0
name:   db "/dev/pts/", 0, 0, 0, 0, 0, 0, 0

section .bss
ptn:    resd 1
status: resd 1
buf:    resb 64
sta:    resb 144
stb:    resb 144
