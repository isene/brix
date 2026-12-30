; chld: a test of SIGCHLD as sshd uses it to learn that a command has ended. SIGCHLD
; is blocked, with a handler set, and a child ends; ppoll lets SIGCHLD in with the mask
; it is given. ppoll must end with EINTR, the handler must have run, SIGCHLD must be
; blocked again after, and wait4 must give the child's exit code. It prints "chld: "
; and one letter a check, y when right and n when not; the right answer is "chld: yyyyyyy".
; The fifth letter: with SIGCHLD still blocked here, a second thread lets it in, and a
; second child ends. The handler must run in that thread, as Bun (Claude Code) needs
; to learn that a command has ended.
; The sixth letter: a signalfd's read names a third child, says that it ended by
; itself and with what, as util-linux's script needs before it ends.
; The seventh letter: waitid says the same of that child and collects it, so a second
; waitid finds no such child. glibc's posix_spawn needs it for a program it cannot start.
; Build: nasm -f elf64 chld.asm -o chld.o && ld chld.o -o chld
default rel
section .text
global _start
_start:
        lea r15, [msg + 6]              ; where the next letter goes
        mov eax, 13                     ; rt_sigaction(SIGCHLD, act, 0, 8)
        mov edi, 17
        lea rsi, [act]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 14                     ; rt_sigprocmask(SIG_BLOCK, {SIGCHLD}, 0, 8)
        xor edi, edi
        lea rsi, [chld]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 57                     ; fork: the child ends at once, with 7
        syscall
        test eax, eax
        jnz .parent
        mov eax, 60
        mov edi, 7
        syscall
.parent:
        mov ebx, eax                    ; ebx = the child
        mov eax, 271                    ; ppoll(0, 0, 2 s, {}): SIGCHLD comes in
        xor edi, edi
        xor esi, esi
        lea rdx, [two]
        lea r10, [none]
        mov r8d, 8
        syscall
        cmp rax, -4
        call put
        cmp byte [ran], 1
        call put
        mov eax, 14                     ; rt_sigprocmask(SIG_BLOCK, 0, &old, 8): still
        xor edi, edi                    ; blocked after
        xor esi, esi
        lea rdx, [old]
        mov r10d, 8
        syscall
        mov eax, [old]
        and eax, 1 << 16
        cmp eax, 1 << 16
        call put
        mov eax, 61                     ; wait4(child, &status, 0, 0): it ended with 7
        mov edi, ebx
        lea rsi, [status]
        xor edx, edx
        xor r10d, r10d
        syscall
        cmp eax, ebx
        jne .no
        cmp dword [status], 0x700
.no:    call put
        mov byte [ran], 0
        mov eax, 56                     ; clone: a thread in this program's memory
        mov edi, 0x10F00                ; VM, FS, FILES, SIGHAND, THREAD
        lea rsi, [stack + 4096]
        xor edx, edx
        xor r10d, r10d
        xor r8d, r8d
        syscall
        test eax, eax
        jz thread
        mov eax, 35                     ; the thread lets SIGCHLD in meanwhile
        lea rdi, [tenth]
        xor esi, esi
        syscall
        mov eax, 57                     ; the second child ends at once
        syscall
        test eax, eax
        jnz .p2
        mov eax, 60
        xor edi, edi
        syscall
.p2:    mov eax, 35
        lea rdi, [half]
        xor esi, esi
        syscall
        cmp byte [ran], 1               ; the handler ran, in the thread
        call put
        mov eax, 61                     ; wait4(-1): the second child is asked about
        mov edi, -1
        xor esi, esi
        xor edx, edx
        xor r10d, r10d
        syscall
        mov eax, 14                     ; SIGCHLD blocked again, for a signalfd
        xor edi, edi
        lea rsi, [chld]
        xor edx, edx
        mov r10d, 8
        syscall
        mov eax, 289                    ; signalfd4(-1, {SIGCHLD}, 8, 0)
        mov edi, -1
        lea rsi, [chld]
        mov edx, 8
        xor r10d, r10d
        syscall
        mov r13d, eax
        mov eax, 57                     ; a third child ends with 5
        syscall
        test eax, eax
        jnz .p3
        mov eax, 60
        mov edi, 5
        syscall
.p3:    mov ebx, eax
        mov r12d, 2                     ; an older SIGCHLD may still wait: two reads at most
.r6:    xor eax, eax                    ; read: 128 bytes that name the child, say that
        mov edi, r13d                   ; it ended by itself (code 1) and with what
        lea rsi, [info]
        mov edx, 128
        syscall
        cmp eax, 128
        jne .n6
        cmp [info + 12], ebx
        je .g6
        dec r12d
        jnz .r6
.g6:
        cmp dword [info], 17
        jne .n6
        cmp dword [info + 8], 1
        jne .n6
        cmp [info + 12], ebx
        jne .n6
        cmp dword [info + 40], 5
.n6:    call put
        mov eax, 247                    ; waitid(P_PID, child, info, WEXITED)
        mov edi, 1
        mov esi, ebx
        lea rdx, [info]
        mov r10d, 4
        xor r8d, r8d
        syscall
        test eax, eax
        jnz .n7
        cmp dword [info + 8], 1
        jne .n7
        cmp [info + 16], ebx
        jne .n7
        cmp dword [info + 24], 5
        jne .n7
        mov eax, 247                    ; collected, so it is gone now
        mov edi, 1
        mov esi, ebx
        xor edx, edx
        mov r10d, 5
        xor r8d, r8d
        syscall
        cmp eax, -10
.n7:    call put
        mov byte [r15], 10
        lea rdx, [r15 + 1]
        lea rsi, [msg]
        sub rdx, rsi
        mov eax, 1
        mov edi, 1
        syscall
        mov eax, 231                    ; exit_group: the thread goes too
        xor edi, edi
        syscall

thread: mov eax, 14                     ; rt_sigprocmask(SIG_UNBLOCK, {SIGCHLD}, 0, 8)
        mov edi, 1
        lea rsi, [chld]
        xor edx, edx
        mov r10d, 8
        syscall
        mov r12d, 20                    ; 2 s of short sleeps
.s:     mov eax, 35
        lea rdi, [tenth]
        xor esi, esi
        syscall
        dec r12d
        jnz .s
        mov eax, 60
        xor edi, edi
        syscall

handler:
        mov byte [ran], 1
        ret
restorer:
        mov eax, 15                     ; rt_sigreturn
        syscall

put:    mov cl, 'y'                     ; the next letter: y when ZF is set
        je .p
        mov cl, 'n'
.p:     mov [r15], cl
        inc r15
        ret

section .data
msg:    db "chld: nnnnnnn", 10
act:    dq handler, 0x04000000, restorer, 0     ; SA_RESTORER, no signal blocked
chld:   dq 1 << 16                      ; SIGCHLD
none:   dq 0
two:    dq 2, 0                         ; 2 s
tenth:  dq 0, 100000000
half:   dq 0, 500000000

section .bss
ran:    resb 1
old:    resq 1
status: resd 1
info:   resb 128
stack:  resb 4096
